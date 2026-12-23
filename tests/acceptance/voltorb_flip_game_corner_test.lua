-- The card game through the production field: the real Goldenrod and
-- Celadon corner scripts lock the field, fade, and hand over to the
-- native card game; winnings land in the live coin wallet, the score
-- owner is credited once per opened application, and the scripts
-- restore the field themselves on return. Preparation stays behind the
-- field runtime's bound lease seam with a headless-ready bundle, so the
-- journey stops before GPU rendering; scripts, input routing, wallet,
-- score, Bag, and saves are all production. Only audio, fades, and the
-- save root are host boundaries.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map:536",
      "map-data:536",
      "message-bank:603",
      "script-member:910",
      "script-member:906",
      "message-bank:599",
      "map:183",
      "map-data:183",
      "script-member:906",
      "message-bank:599",
      "map:183",
      "map-data:183",
      "map:537",
      "map-data:537",
      "message-bank:511",
      "message-bank:191",
      "script-member:806",
    },
    tags = { "field", "voltorb-flip", "game-corner" },
  },
  tests = {},
}

local GOLDENROD_CORNER = "MAP_GOLDENROD_GAME_CORNER"
local CELADON_CORNER = "MAP_CELADON_GAME_CORNER"
local GOLDENROD_GAME_SCRIPT = "vanilla.hgss.scr_seq.0910.script_000"
local CELADON_GAME_SCRIPT = "vanilla.hgss.scr_seq.0806.script_000"
local GOLDENROD_PRIZE_SCRIPT = "vanilla.hgss.scr_seq.0910.script_003"
-- Both corner machines stand on the tile the player faces from one step
-- south of the machine row.
local GAME_TILE = { fieldX = 7, fieldZ = 8, facing = "north" }
-- The items clerk stands behind the east counter; the walkable tile
-- facing him from the south is (13, 6).
local GOLDENROD_PRIZE_TILE = { fieldX = 13, fieldZ = 6, facing = "north" }
-- The slot room (MAP_T25R1101) holds the retail slot machines; the
-- first machine's BG stands at (4, 7), faced from the west at (3, 7).
local GOLDENROD_SLOT_MAP = "MAP_GOLDENROD_GAME_CORNER_JP"
local GOLDENROD_SLOT_SCRIPT = "vanilla.hgss.scr_seq.0906.script_010"
local GOLDENROD_SLOT_TILE = { fieldX = 3, fieldZ = 7, facing = "east" }
-- The slot room (MAP_T25R1101) holds the retail slot machines; the
-- first machine's front BG stands at (4, 8) in the west wall row,
-- faced from the south at (4, 9).

-- ---------------------------------------------------------------------------
-- Synthetic presentation bundle for the headless preparation seam, in the
-- published manifest shape: every role resolves to a shared test image.
-- ---------------------------------------------------------------------------

local MANIFEST_PATHS = {
  "assets/generated/voltorb-flip/screen-test.g4im",
  "assets/generated/voltorb-flip/cards-test.g4im",
  "assets/generated/voltorb-flip/sprites-test.g4im",
}

local function imageRecord(pathIndex, width, height)
  return { path = MANIFEST_PATHS[pathIndex], width = width, height = height, origin = { x = 0, y = 0 } }
end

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
  -- Source-shaped token programs for the messages whose breaks
  -- and substitutions drive workflow waits (bank 39 shapes): the
  -- quit receipt ends in a prompt break and the confirmation
  -- crosses a page break, so journeys must acknowledge them.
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
  messages[25] = cat(
    glyphs("VOLTORB Flip is a game in which you flip over cards."),
    pageBreak,
    glyphs("The first number you flip gives you that many Coins."),
    promptBreak,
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
  messages[33] = cat(glyphs("Game clear!"), promptBreak, glyphs("You've found all the hidden cards."), promptBreak)
  messages[34] = cat(
    glyphs("If you quit now, you will receive "),
    { substitution(53, 0) },
    glyphs(" Coin(s)."),
    pageBreak,
    glyphs("Will you quit?")
  )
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
  return {
    schema = "g4-voltorb-flip-v1",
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
end

-- ---------------------------------------------------------------------------
-- Boot through the production field at a corner machine tile.
-- ---------------------------------------------------------------------------

---@param game table
---@return integer coins the canonical profile owns
local function coins(game)
  local playerData = assert(game.runtime.playerData, "the runtime owns the player data")
  return assert(playerData.profile.coins, "the canonical profile owns its coins")
end

---@param game table
---@return integer the bounded script score total
local function score(game)
  local stats = assert(game.runtime.gameStats, "the field runtime owns its score owner")
  return stats:score()
end

---@param game table
---@param scriptId string
---@return string[] the named script's own published faults
local function scriptFaults(game, scriptId)
  local list = {}
  for _, record in ipairs(game:recordsForScript(scriptId, "script.error")) do
    local payload = record.payload or {}
    local context = payload.context or {}
    list[#list + 1] = string.format(
      "%s/%s/%s",
      tostring(payload.code),
      tostring(context.command or context.originalName or "unknown"),
      tostring(payload.message)
    )
  end
  return list
end

---@class CornerOptions
---@field coins integer?
---@field coinCase boolean?

---@param options CornerOptions
---@param mapSymbol string
---@param tile { fieldX: integer, fieldZ: integer, facing: string }
---@param body fun(game: table)
local function withCorner(options, mapSymbol, tile, body)
  local harness = AcceptanceHarness.new()
  local createGame = harness.gameFactory
  harness.gameFactory = function(versionId, map)
    local game = createGame(versionId, map)
    game.location = { mapSymbol = mapSymbol, fieldX = tile.fieldX, fieldZ = tile.fieldZ, facing = tile.facing }
    game.playerData.profile.coins = options.coins or 0
    return game
  end
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = mapSymbol,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true, audioHost = "recording" },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    if options.coinCase == true then
      local bag = assert(game.runtime.bagService, "the field runtime owns the live Bag")
      Assert.isTrue(bag:add("COIN_CASE", 1), "the scenario seeds the Coin Case")
    end
    body(game)
    Assert.equal(game:renderAttempts(), 0, "the card game journey stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

---@param game table
---@param scriptId string
---@param tile { fieldX: integer, fieldZ: integer, facing: string }
local function interactWithMachine(game, scriptId, tile)
  local player = game:snapshot().player
  Assert.deepEqual(
    { player.fieldX, player.fieldZ },
    { tile.fieldX, tile.fieldZ },
    "the player stands at the machine tile"
  )
  game:pressAction()
  Assert.equal(
    game:interaction().scriptId,
    scriptId,
    "the machine's own script answers the interaction, got " .. tostring(game:interaction().scriptId)
  )
end

-- Steps until the named script has released the field, dismissing its
-- dialogue the way a player does. Any published fault fails loudly.
---@param game table
---@param scriptId string
---@param label string
local function driveScriptToEnd(game, scriptId, label)
  local ended = #game:recordsForScript(scriptId, "script.ended")
  local faultsAtEntry = #scriptFaults(game, scriptId)
  for _ = 1, 9000 do
    local faults = scriptFaults(game, scriptId)
    Assert.equal(
      #faults,
      faultsAtEntry,
      "the corner script completes every native operation: " .. table.concat(faults, ",")
    )
    if #game:recordsForScript(scriptId, "script.ended") > ended then
      return
    end
    local snapshot = game:snapshot()
    if snapshot.dialogue.modal then
      game:pressAction()
    else
      game:step()
    end
  end
  error("the corner script never finished: " .. label, 0)
end

-- ---------------------------------------------------------------------------
-- Headless preparation binding at the field runtime's lease seam.
-- ---------------------------------------------------------------------------

---@class LeaseScript
---@field steps string[] "pending", "ready", or "failed" per prepare call

---@param runtime table
---@param steps string[]
---@return table lease harness {binding, unbind, acquires(), releases(), prepares()}
local function bindLease(runtime, steps)
  local bind = assert(
    runtime.bindVoltorbFlipPreparation,
    "the field runtime binds no card game preparation lease yet: no corner script can open the card game"
  )
  local unbind =
    assert(runtime.unbindVoltorbFlipPreparation, "the field runtime releases no card game preparation binding yet")
  local acquires, releases, prepares = 0, 0, 0
  local manifest = syntheticManifest()
  local binding = bind(runtime, function()
    acquires = acquires + 1
    return {
      prepare = function()
        prepares = prepares + 1
        local stepName = steps[math.min(prepares, #steps)]
        if stepName == "failed" then
          return { kind = "failed", error = "acceptance injected card game preparation failure" }
        end
        if stepName == "ready" then
          local port = { headlessTrap = true }
          function port.drawPair()
            error("the headless card game never draws through its renderer port", 0)
          end
          return {
            kind = "ready",
            assets = {
              manifest = manifest,
              images = {},
              renderer = port,
              prompt = { draw = function() end, release = function() end },
              continuationCursor = { path = "cursor", cycle = { 0 }, framePrinterTicks = 1, placement = { x = 0, y = 0 }, quads = {} },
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
      end,
    }
  end)
  return {
    binding = binding,
    unbind = function()
      unbind(runtime, binding)
    end,
    acquires = function()
      return acquires
    end,
    releases = function()
      return releases
    end,
    prepares = function()
      return prepares
    end,
  }
end

-- ---------------------------------------------------------------------------
-- Host observation and semantic driving, mirroring the word-editor lane:
-- confirm, cancel, and directions travel the production input edges and
-- the script task steps the one child; nothing calls the screen directly.
-- ---------------------------------------------------------------------------

---@param game table
---@return table host
local function hostOf(game)
  return assert(
    game.runtime.voltorbFlipScriptHost,
    "the field runtime composes no card game host yet: no corner script can open the card game"
  )
end

---@param game table
---@return table?
local function rawHost(game)
  local host = game.runtime.voltorbFlipScriptHost
  if type(host) == "table" then
    return host
  end
  return nil
end

---@param host table
---@return boolean
local function hostActive(host)
  return type(host.isActive) == "function" and host:isActive() == true
end

---@param gate table
---@param keys table<string, boolean>
---@return unknown
local function findKey(root, keys)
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
      if type(child) == "table" and key ~= "cards" then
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

---@param root table
---@return table status
local function statusOf(host)
  return assert(host:status(), "the card game host keeps its status while open")
end

---@param host table
---@return table view
local function viewOf(host)
  local status = statusOf(host)
  if type(status.view) == "table" then
    return status.view
  end
  return status
end

---@param root table
---@return integer?
local function messageOf(root)
  local value = findKey(root, {
    messageId = true,
    currentMessage = true,
    currentMessageId = true,
    message = true,
    msgId = true,
    msg = true,
  })
  if type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 43 then
    return value
  end
  if type(value) == "string" and value:match("^%d+$") then
    return tonumber(value)
  end
  return nil
end

---@param root table
---@return integer|string?
local function focusOf(root)
  local value = findKey(root, {
    focus = true,
    focusedCard = true,
    selectedCard = true,
    cursorCard = true,
    cardFocus = true,
  })
  if type(value) == "number" and value % 1 == 0 and value >= 0 and value <= 26 then
    if value == 25 then
      return "memo"
    end
    if value == 26 then
      return "quit"
    end
    return value
  end
  if type(value) == "string" then
    local lowered = value:lower()
    if lowered:find("memo", 1, true) then
      return "memo"
    end
    if lowered:find("quit", 1, true) then
      return "quit"
    end
    local digits = lowered:match("^(%d+)$") or lowered:match("^card(%d+)$")
    if digits then
      return tonumber(digits)
    end
  end
  return nil
end

---@param root table
---@param cardId integer
---@return table?
local function cardOf(root, cardId)
  local cards = type(root) == "table" and root.cards or nil
  if type(cards) ~= "table" then
    return nil
  end
  local card = cards[cardId + 1]
  if type(card) == "table" then
    return card
  end
  return nil
end

---@param root table
---@return integer[] options
local function optionsOf(root)
  local options = findKey(root, { options = true, menuItems = true, items = true })
  local ids = {}
  if type(options) == "table" then
    for _, entry in ipairs(options) do
      if type(entry) == "number" then
        ids[#ids + 1] = entry
      elseif type(entry) == "table" and type(entry.messageId) == "number" then
        ids[#ids + 1] = entry.messageId
      elseif type(entry) == "table" and type(entry.id) == "number" then
        ids[#ids + 1] = entry.id
      end
    end
  end
  return ids
end

---@param root table
---@return boolean prompt active
local function promptActive(root)
  local prompt = findKey(root, { prompt = true, yesNo = true, choice = true })
  return type(prompt) == "table" and prompt.active ~= false
end

---@param root table
---@return boolean board play accepts a fresh command
local function boardReady(root)
  if type(focusOf(root)) ~= "number" then
    return false
  end
  local message = messageOf(root)
  if
    message == 29
    or message == 30
    or message == 31
    or message == 32
    or message == 40
    or message == 41
    or message == 42
    or message == 43
  then
    return false
  end
  if promptActive(root) then
    return false
  end
  return true
end

---@param root table
---@return string summary
local function viewSummary(root)
  return "message="
    .. tostring(messageOf(root))
    .. " focus="
    .. tostring(focusOf(root))
    .. " options="
    .. table.concat(optionsOf(root), ",")
end

local DIRECTIONS = { up = "north", down = "south", left = "west", right = "east" }

---@param game table
---@param events table[]
local function send(game, events)
  for _, event in ipairs(events) do
    if event.type == "confirm" then
      game.runtime:pressAction("acceptance")
      game:step()
      game.runtime:releaseAction("acceptance")
    elseif event.type == "cancel" then
      game.runtime:pressCancel("acceptance")
      game:step()
      game.runtime:releaseCancel("acceptance")
    elseif event.type == "navigate" then
      game.runtime:press(DIRECTIONS[event.direction], "acceptance")
      game:step()
      game.runtime:release(DIRECTIONS[event.direction], "acceptance")
    else
      game:step()
    end
  end
end

local function confirmPress(game)
  send(game, { { type = "confirm" } })
end

local function cancelPress(game)
  send(game, { { type = "cancel" } })
end

---@param game table
---@param host table
---@param label string
local function waitReady(game, host, label)
  game:advanceUntil(label, function()
    local status = host:status()
    return status ~= nil and status.preparing ~= true and type(status.view) == "table" and messageOf(status.view) ~= nil
  end, 960)
  return statusOf(host)
end

-- After an open the script fades and locks before the host owns a child;
-- no input is needed beyond dismissing the corner greeting.
---@param game table
---@param scriptId string
---@param label string
---@return table host
local function openCardGame(game, scriptId, label)
  local faultsAtEntry = #scriptFaults(game, scriptId)
  for _ = 1, 4800 do
    local host = rawHost(game)
    if host ~= nil and hostActive(host) then
      return host
    end
    local faults = scriptFaults(game, scriptId)
    if #faults > faultsAtEntry then
      error("the corner script faulted before its card game opened: " .. table.concat(faults, ","), 0)
    end
    if game:snapshot().dialogue.modal then
      game:pressAction()
    else
      game:step()
    end
  end
  error("the corner script never opened its card game: " .. label, 0)
end

---@param game table
---@param host table
---@param label string
---@return table view at the board with card zero focused
local function enterBoard(game, host, label)
  game:advanceUntil(label .. ": the main menu opens", function()
    local view = viewOf(host)
    local options = optionsOf(view)
    local brightness = statusOf(host).brightness
    return #options == 3
      and options[1] == 17
      and options[2] == 18
      and options[3] == 19
      and (brightness == nil or brightness == 0)
  end, 4800)
  confirmPress(game)
  game:advanceUntil(label .. ": play opens the board", function()
    local view = viewOf(host)
    return focusOf(view) == 0 and cardOf(view, 0) ~= nil and messageOf(view) ~= 15
  end, 4800)
  return viewOf(host)
end

-- Presses acknowledgement again whenever the board has not settled back
-- into interactive play: a press skips counting, the next distinct press
-- acknowledges, and presses during animation are locked out.
---@param game table
---@param host table
---@param label string
---@return table view
local function settleBoard(game, host, label)
  for tick = 1, 2400 do
    local view = viewOf(host)
    if boardReady(view) or #optionsOf(view) > 0 then
      return view
    end
    if tick % 12 == 0 then
      confirmPress(game)
    else
      game:step()
    end
  end
  error(label .. " (last: " .. viewSummary(viewOf(host)) .. ")", 0)
end

---@class PlayState
---@field focus integer current tracked card focus

-- Moves board focus to one card through the source focus graph: down
-- wraps within the column, and right past the last column passes the
-- side control back to the first column of the same row.
---@param game table
---@param host table
---@param state PlayState
---@param cardId integer
local function moveFocus(game, host, state, cardId)
  local targetRow, targetCol = math.floor(cardId / 5), cardId % 5
  local currentRow, currentCol = math.floor(state.focus / 5), state.focus % 5
  local events = {}
  for _ = 1, (targetRow - currentRow) % 5 do
    events[#events + 1] = { type = "navigate", direction = "down" }
  end
  local rights
  if targetCol >= currentCol then
    rights = targetCol - currentCol
  else
    rights = (5 - currentCol) + 1 + targetCol
  end
  for _ = 1, rights do
    events[#events + 1] = { type = "navigate", direction = "right" }
  end
  send(game, events)
  game:advanceUntil("board focus reaches card " .. cardId, function()
    return focusOf(viewOf(host)) == cardId
  end, 480)
  state.focus = cardId
end

---@param root table
---@return integer payout product of the flipped faces in view
local function payoutOf(root)
  local payout = 1
  local any = false
  for cardId = 0, 24 do
    local card = cardOf(root, cardId)
    if card ~= nil and card.flipped == true then
      any = true
      payout = payout * assert(card.face, "a flipped card shows its face")
    end
  end
  if not any then
    return 0
  end
  return payout
end

---@class FlipOutcome
---@field cardId integer
---@field face integer?
---@field lost boolean
---@field payout integer product before this flip resolved terminal

-- Flips one card through the board controls. Hidden faces stay hidden
-- before the flip; a Voltorb settles the round as a loss.
---@param game table
---@param host table
---@param state PlayState
---@param cardId integer
---@return FlipOutcome
local function flipCard(game, host, state, cardId)
  local before = viewOf(host)
  for other = 0, 24 do
    local card = cardOf(before, other)
    if card ~= nil and card.flipped ~= true then
      Assert.isNil(card.face, "no hidden face leaks into the board view before a flip")
    end
  end
  local payoutBefore = payoutOf(before)
  moveFocus(game, host, state, cardId)
  confirmPress(game)
  -- Settle like settleBoard, but remember the face the moment it shows:
  -- a loss clears into a fresh successor board at the main menu, where
  -- the terminal face is no longer in view.
  local seenFace = nil
  local final = nil
  for tick = 1, 2400 do
    local view = viewOf(host)
    local seen = cardOf(view, cardId)
    if seen ~= nil and seen.face ~= nil then
      seenFace = seen.face
    end
    if boardReady(view) or #optionsOf(view) > 0 then
      final = view
      break
    end
    if tick % 12 == 0 then
      confirmPress(game)
    else
      game:step()
    end
  end
  final = assert(final, "card " .. cardId .. " settles")
  local card = assert(cardOf(final, cardId), "the flipped card stays in view")
  local face = card.face or seenFace
  local lost = type(face) == "number" and face == 0
  if not lost then
    Assert.isTrue(card.flipped == true, "a safe flip records its card")
    Assert.isTrue(type(face) == "number" and face >= 1 and face <= 3, "a safe card face is one, two, or three")
  end
  return { cardId = cardId, face = face, lost = lost, payout = payoutBefore }
end

-- Settles through the quit confirmation and the terminal reveal back to
-- a main menu gate inside the same open application.
---@param game table
---@param host table
---@param label string
local function quitRound(game, host, label)
  cancelPress(game)
  -- The confirmation message crosses a page break before the
  -- prompt opens: acknowledge printer waits, then accept Yes.
  for tick = 1, 9600 do
    local view = viewOf(host)
    if promptActive(view) then
      break
    end
    if tick % 24 == 0 then
      confirmPress(game)
    else
      game:step()
    end
  end
  Assert.isTrue(promptActive(viewOf(host)), label .. ": the quit confirmation opens")
  confirmPress(game)
  settleBoard(game, host, label .. ": the awarded round settles")
  game:advanceUntil(label .. ": the cleared board reaches the menu", function()
    local view = viewOf(host)
    return #optionsOf(view) > 0 or messageOf(view) == 14
  end, 9600)
end

-- Closes the application from its main menu and lets the corner script
-- restore the field itself.
---@param game table
---@param host table
---@param scriptId string
---@param label string
local function closeFromMenu(game, host, scriptId, label)
  -- The wait acknowledges printer prompt breaks on the way: the
  -- full-wallet refusal ends in one, and the gate exits only after
  -- the player acknowledges it (as the retail printer requires).
  local visible = false
  for _ = 1, 4800 do
    local status = host:status()
    if status == nil then
      visible = true
      break
    end
    local view = viewOf(host)
    local brightness = status.brightness
    if #optionsOf(view) > 0 and (brightness == nil or brightness == 0) then
      visible = true
      break
    end
    if view.printerWaiting == true then
      confirmPress(game)
    else
      game:step()
    end
  end
  Assert.isTrue(visible, label .. ": the menu is fully visible")
  cancelPress(game)
  driveScriptToEnd(game, scriptId, label)
  Assert.isFalse(hostActive(host), label .. ": the host released its child at close")
end

-- ---------------------------------------------------------------------------
-- Prize-counter driving after a card game return, reusing the counter's
-- own menus and confirmations.
-- ---------------------------------------------------------------------------

local function pressActionKey(game)
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
end

local function pressDirectionKey(game, direction)
  game.runtime:press(direction)
  game:step()
  game.runtime:release(direction)
end

local function answerChoice(game, desired)
  for _ = 1, 200 do
    local choice = game:contextChoiceStatus()
    if choice == nil or choice.state ~= "active" then
      return
    end
    if choice.selected ~= desired then
      pressDirectionKey(game, (choice.selected or 0) < desired and "down" or "up")
    else
      pressActionKey(game)
      for _ = 1, 60 do
        local current = game:contextChoiceStatus()
        if current == nil or current.state ~= "active" then
          return
        end
        game:step()
      end
    end
  end
  error("the menu choice never accepted", 0)
end

local function clickMenuRow(game, row)
  local snapshot = game:snapshot()
  local menu = assert(snapshot.menu, "the prize rows own the field menu")
  local layout = assert(menu.layout, "the prize rows expose their production layout")
  local host = assert(game.runtime.menuHost, "the field runtime owns its menu host")
  for _ = 1, 3 do
    for _ = 1, 24 do
      local presentation = host:presentation()
      if presentation == nil or presentation.status.selectedIndex == row then
        break
      end
      game:step({ direction = presentation.status.selectedIndex < row and "south" or "north" })
    end
    pressActionKey(game)
    for _ = 1, 90 do
      local current = game:snapshot().menu
      if current == nil or current.layout ~= layout or current.modal ~= true then
        return
      end
      game:step()
    end
  end
  error("the prize menu kept its row active", 0)
end

---@param game table
---@param scriptId string
---@param menus integer[]
---@param answers integer[]
local function drivePrize(game, scriptId, menus, answers)
  local menuIndex, answerIndex = 0, 0
  local ended = #game:recordsForScript(scriptId, "script.ended")
  for _ = 1, 9000 do
    local faults = scriptFaults(game, scriptId)
    Assert.equal(#faults, 0, "the prize script completes every native operation: " .. table.concat(faults, ","))
    if #game:recordsForScript(scriptId, "script.ended") > ended then
      return
    end
    local snapshot = game:snapshot()
    if game:contextChoiceStatus() ~= nil then
      answerIndex = answerIndex + 1
      answerChoice(game, assert(answers[answerIndex], "the prize script asks an unplanned Yes/No"))
    elseif snapshot.menu ~= nil and snapshot.menu.modal == true then
      menuIndex = menuIndex + 1
      clickMenuRow(game, assert(menus[menuIndex], "the prize script opens an unplanned menu"))
    elseif snapshot.dialogue.modal then
      pressActionKey(game)
    else
      game:step()
    end
  end
  error("the prize script never finished", 0)
end

-- ---------------------------------------------------------------------------
-- Both corner scripts open the real application and return through their
-- own restore commands; without the Coin Case no application opens, and
-- a full wallet reaches the full-wallet gate instead of a board.
-- ---------------------------------------------------------------------------

function T.tests.both_corners_open_the_card_game_and_return_to_the_field()
  -- Goldenrod: no case first, then a main-menu quit, a played round, and
  -- the full-wallet gate, each exactly one score award per open.
  withCorner({ coins = 100 }, GOLDENROD_CORNER, GAME_TILE, function(game)
    interactWithMachine(game, GOLDENROD_GAME_SCRIPT, GAME_TILE)
    driveScriptToEnd(game, GOLDENROD_GAME_SCRIPT, "the caseless machine refuses")
    Assert.equal(score(game), 0, "no score is awarded without the Coin Case")
    Assert.equal(coins(game), 100, "the caseless refusal moves no coins")
    local earlyHost = rawHost(game)
    Assert.isTrue(earlyHost == nil or not hostActive(earlyHost), "no application opens without the Coin Case")

    local bag = assert(game.runtime.bagService, "the field runtime owns the live Bag")
    Assert.isTrue(bag:add("COIN_CASE", 1), "the scenario seeds the Coin Case")
    local lease = bindLease(game.runtime, { "ready" })
    Assert.equal(lease.acquires(), 0, "nothing is demanded before the machine is used")
    interactWithMachine(game, GOLDENROD_GAME_SCRIPT, GAME_TILE)
    local host = openCardGame(game, GOLDENROD_GAME_SCRIPT, "the Goldenrod machine opens the card game")
    Assert.equal(lease.acquires(), 1, "one preparation lease is demanded at open")
    waitReady(game, host, "the Goldenrod card game becomes ready")
    Assert.equal(score(game), 1, "the opened application awards its score exactly once")
    Assert.isNil(game.runtime:captureGameSave(), "no save is captured under the modal application")
    closeFromMenu(game, host, GOLDENROD_GAME_SCRIPT, "the Goldenrod main-menu quit")
    Assert.equal(coins(game), 100, "quitting before play settles nothing")
    Assert.equal(lease.releases(), 1, "the per-open lease releases exactly once")
    lease.unbind()

    -- A played round: the first flip either loses (nothing credited) or
    -- banks its face through the quit confirmation, exactly.
    local lease2 = bindLease(game.runtime, { "ready" })
    interactWithMachine(game, GOLDENROD_GAME_SCRIPT, GAME_TILE)
    local host2 = openCardGame(game, GOLDENROD_GAME_SCRIPT, "the Goldenrod machine reopens the card game")
    waitReady(game, host2, "the reopened card game becomes ready")
    Assert.equal(score(game), 2, "the second open awards once more, never per round")
    enterBoard(game, host2, "the Goldenrod board")
    local state = { focus = 0 }
    local outcome = flipCard(game, host2, state, 0)
    if outcome.lost then
      settleBoard(game, host2, "the lost round settles")
      game:advanceUntil("the lost round reaches the menu", function()
        return #optionsOf(viewOf(host2)) > 0
      end, 9600)
      Assert.equal(coins(game), 100, "a loss credits nothing")
    else
      quitRound(game, host2, "the Goldenrod quit")
      Assert.equal(coins(game), 100 + outcome.face, "the quit credits exactly the flipped face")
    end
    local coinsAfterPlay = coins(game)
    closeFromMenu(game, host2, GOLDENROD_GAME_SCRIPT, "the Goldenrod played round returns")
    Assert.equal(coins(game), coinsAfterPlay, "returning to the field moves no coins")
    Assert.equal(lease2.releases(), 1, "the second per-open lease releases exactly once")
    lease2.unbind()

    -- The full wallet opens onto the full-wallet gate: score once, no
    -- board, no coin movement.
    game.runtime.playerData.profile.coins = 50000
    local lease3 = bindLease(game.runtime, { "ready" })
    interactWithMachine(game, GOLDENROD_GAME_SCRIPT, GAME_TILE)
    local host3 = openCardGame(game, GOLDENROD_GAME_SCRIPT, "the full wallet still opens the card game")
    waitReady(game, host3, "the full-wallet gate becomes ready")
    Assert.equal(score(game), 3, "the full-wallet open still awards its one score")
    game:advanceUntil("the full-wallet gate presents", function()
      return messageOf(viewOf(host3)) == 14
    end, 4800)
    closeFromMenu(game, host3, GOLDENROD_GAME_SCRIPT, "the full-wallet gate closes")
    Assert.equal(coins(game), 50000, "the full wallet is untouched")
    Assert.equal(lease3.releases(), 1, "the full-wallet lease releases exactly once")
    lease3.unbind()

    local snapshot = game:snapshot()
    Assert.deepEqual(
      { snapshot.player.fieldX, snapshot.player.fieldZ },
      { GAME_TILE.fieldX, GAME_TILE.fieldZ },
      "the player returns to the machine tile"
    )
    Assert.isFalse(snapshot.fieldLocked, "the corner script releases the field")
    Assert.notNil(game.runtime:captureGameSave(), "ordinary saves resume after the return")
  end)

  -- Celadon: the same machine shape in the second city.
  withCorner({ coins = 100 }, CELADON_CORNER, GAME_TILE, function(game)
    interactWithMachine(game, CELADON_GAME_SCRIPT, GAME_TILE)
    driveScriptToEnd(game, CELADON_GAME_SCRIPT, "the caseless Celadon machine refuses")
    Assert.equal(score(game), 0, "no Celadon score is awarded without the Coin Case")

    local bag = assert(game.runtime.bagService, "the field runtime owns the live Bag")
    Assert.isTrue(bag:add("COIN_CASE", 1), "the scenario seeds the Coin Case")
    local lease = bindLease(game.runtime, { "ready" })
    interactWithMachine(game, CELADON_GAME_SCRIPT, GAME_TILE)
    local host = openCardGame(game, CELADON_GAME_SCRIPT, "the Celadon machine opens the card game")
    waitReady(game, host, "the Celadon card game becomes ready")
    Assert.equal(score(game), 1, "the Celadon open awards its score exactly once")
    closeFromMenu(game, host, CELADON_GAME_SCRIPT, "the Celadon main-menu quit")
    Assert.equal(coins(game), 100, "the Celadon quit before play settles nothing")
    Assert.equal(lease.releases(), 1, "the Celadon per-open lease releases exactly once")
    lease.unbind()
  end)
end

-- ---------------------------------------------------------------------------
-- Earnings from a real round join the same wallet the prize counter
-- debits, the score survives an ordinary save, a loss after earning
-- credits nothing, and no save is captured while the application owns
-- the field.
-- ---------------------------------------------------------------------------

function T.tests.earnings_spend_at_the_prize_counter_and_survive_a_save()
  withCorner({ coins = 2000, coinCase = true }, GOLDENROD_CORNER, GAME_TILE, function(game)
    local lease = bindLease(game.runtime, { "ready" })
    interactWithMachine(game, GOLDENROD_GAME_SCRIPT, GAME_TILE)
    local host = openCardGame(game, GOLDENROD_GAME_SCRIPT, "the earnings round opens")
    waitReady(game, host, "the earnings round becomes ready")
    enterBoard(game, host, "the earnings board")
    Assert.isNil(game.runtime:captureGameSave(), "no save is captured in the middle of a round")

    local state = { focus = 0 }
    local settled = nil
    for _round = 1, 3 do
      local payoutBeforeLoss = 0
      local lost = false
      for cardId = 0, 24 do
        if cardOf(viewOf(host), cardId).flipped ~= true then
          local outcome = flipCard(game, host, state, cardId)
          payoutBeforeLoss = outcome.payout
          if outcome.lost then
            lost = true
            break
          end
          if payoutOf(viewOf(host)) >= 3 then
            break
          end
        end
      end
      if lost and payoutBeforeLoss == 0 then
        -- A first-card Voltorb proves no loss-after-earning fact; play
        -- the next board the application deals inside the same open.
        settleBoard(game, host, "the scoreless loss settles")
        game:advanceUntil("the next deal reaches the menu", function()
          return #optionsOf(viewOf(host)) > 0
        end, 9600)
        confirmPress(game)
        game:advanceUntil("the next board opens", function()
          return cardOf(viewOf(host), 0) ~= nil and cardOf(viewOf(host), 0).flipped ~= true
        end, 4800)
        state.focus = focusOf(viewOf(host))
        Assert.isTrue(type(state.focus) == "number", "the next board focuses a card")
      elseif lost then
        settled = { lost = true, payout = payoutBeforeLoss }
        break
      else
        settled = { lost = false, payout = payoutOf(viewOf(host)) }
        break
      end
    end
    Assert.notNil(settled, "the earnings round reaches a collectable or losing end")
    settled = assert(settled)
    Assert.isTrue(settled.payout > 0 or settled.lost, "the round resolves with earnings at stake")

    if settled.lost then
      settleBoard(game, host, "the losing round settles")
      game:advanceUntil("the losing round reaches the menu", function()
        return #optionsOf(viewOf(host)) > 0
      end, 9600)
      Assert.equal(coins(game), 2000, "a loss after earning credits nothing")
    else
      quitRound(game, host, "the earnings quit")
      Assert.equal(
        coins(game),
        math.min(50000, 2000 + settled.payout),
        "the collect credits exactly the capped round product"
      )
    end
    local coinsAfterApp = coins(game)
    local scoreAfterApp = score(game)
    Assert.equal(scoreAfterApp, 1, "the whole application awards its score once across rounds")
    closeFromMenu(game, host, GOLDENROD_GAME_SCRIPT, "the earnings round returns")
    Assert.equal(lease.releases(), 1, "the earnings lease releases exactly once")
    lease.unbind()

    -- The same wallet spends at the prize counter on the same map.
    game:moveTo({ fieldX = GOLDENROD_PRIZE_TILE.fieldX, fieldZ = GOLDENROD_PRIZE_TILE.fieldZ })
    game:face(GOLDENROD_PRIZE_TILE.facing)
    game:pressAction()
    Assert.equal(
      game:interaction().scriptId,
      GOLDENROD_PRIZE_SCRIPT,
      "the prize clerk's script answers, got " .. tostring(game:interaction().scriptId)
    )
    drivePrize(game, GOLDENROD_PRIZE_SCRIPT, { 0, 0, 6, 2 }, { 0 })
    Assert.equal(game.runtime.bagService:quantity("TM90"), 1, "the prize TM reaches the Bag exactly once")
    Assert.equal(coins(game), coinsAfterApp - 2000, "the prize spend debits the same wallet exactly once")

    game:save()
    game:restart()
    game:waitForFieldEntry()
    Assert.equal(coins(game), coinsAfterApp - 2000, "the coin balance survives an ordinary save and continue")
    Assert.equal(game.runtime.bagService:quantity("TM90"), 1, "the granted prize survives the save")
    Assert.equal(score(game), scoreAfterApp, "the score survives the save exactly once")
  end)
end

-- ---------------------------------------------------------------------------
-- Preparation is gated inside the real modal lane: pending preparation
-- owns input and refuses saves without scoring, a preparation failure
-- faults the owning script with its original cause and releases the
-- lease, cancellation releases without publishing, and the lane reopens
-- cleanly afterwards.
-- ---------------------------------------------------------------------------

function T.tests.preparation_gates_input_failure_and_cancellation_release_cleanly()
  -- Pending preparation: the field stays frozen and scoreless until the
  -- bundle commits, then the application runs normally.
  withCorner({ coins = 100, coinCase = true }, GOLDENROD_CORNER, GAME_TILE, function(game)
    local lease = bindLease(game.runtime, { "pending", "pending", "pending", "ready" })
    interactWithMachine(game, GOLDENROD_GAME_SCRIPT, GAME_TILE)
    local host = openCardGame(game, GOLDENROD_GAME_SCRIPT, "the pending machine opens the card game")
    local sawPending = false
    for _ = 1, 240 do
      local status = host:status()
      if status ~= nil and status.preparing == true then
        sawPending = true
        Assert.equal(score(game), 0, "no score is awarded while preparation is pending")
        Assert.isNil(game.runtime:captureGameSave(), "a pending application refuses save capture")
        break
      end
      game:step()
    end
    Assert.isTrue(sawPending, "the open passes through pending preparation")
    local before = game:snapshot().player
    game.runtime:press("east", "acceptance")
    for _ = 1, 30 do
      game:step()
    end
    game.runtime:release("east", "acceptance")
    local held = game:snapshot().player
    Assert.deepEqual(
      { held.fieldX, held.fieldZ, held.facing },
      { before.fieldX, before.fieldZ, before.facing },
      "field input moves nobody while preparation owns the modal lane"
    )
    waitReady(game, host, "the pending card game becomes ready")
    Assert.equal(score(game), 1, "the committed open awards its score once")
    closeFromMenu(game, host, GOLDENROD_GAME_SCRIPT, "the pending-open quit")
    Assert.equal(coins(game), 100, "the pending-open quit settles nothing")
    Assert.equal(lease.releases(), 1, "the pending-open lease releases exactly once")
    lease.unbind()
  end)

  -- A failed preparation faults the owning script with the original
  -- cause, publishes nothing, and leaves the lane free to reopen.
  withCorner({ coins = 100, coinCase = true }, GOLDENROD_CORNER, GAME_TILE, function(game)
    local lease = bindLease(game.runtime, { "failed" })
    interactWithMachine(game, GOLDENROD_GAME_SCRIPT, GAME_TILE)
    local released = false
    for _ = 1, 9600 do
      local snapshot = game:snapshot()
      if #scriptFaults(game, GOLDENROD_GAME_SCRIPT) > 0 and not snapshot.fieldLocked then
        released = true
        break
      end
      if snapshot.dialogue.modal then
        game:pressAction()
      else
        game:step()
      end
    end
    Assert.isTrue(released, "the failed open releases the field")
    local faults = scriptFaults(game, GOLDENROD_GAME_SCRIPT)
    Assert.isTrue(#faults > 0, "a preparation failure faults its owning script: " .. table.concat(faults, ","))
    Assert.isTrue(
      table.concat(faults, ","):find("acceptance injected card game preparation failure", 1, true) ~= nil,
      "the fault carries the original preparation cause"
    )
    local host = rawHost(game)
    Assert.isTrue(host == nil or not hostActive(host), "the failed open owns no live child")
    Assert.equal(lease.releases(), 1, "the failed open releases its lease exactly once")
    Assert.equal(score(game), 0, "a failed open awards no score")
    Assert.equal(coins(game), 100, "a failed open moves no coins")
    Assert.notNil(game.runtime:captureGameSave(), "the failed open hands the save owner back")
    lease.unbind()

    local lease2 = bindLease(game.runtime, { "ready" })
    interactWithMachine(game, GOLDENROD_GAME_SCRIPT, GAME_TILE)
    local host2 = openCardGame(game, GOLDENROD_GAME_SCRIPT, "the lane reopens after the failure")
    waitReady(game, host2, "the reopened card game becomes ready")
    Assert.equal(score(game), 1, "the reopened open awards once")
    closeFromMenu(game, host2, GOLDENROD_GAME_SCRIPT, "the reopened quit")
    Assert.equal(lease2.releases(), 1, "the reopened lease releases exactly once")
    lease2.unbind()
  end)

  -- Cancelling the owning script during pending preparation releases
  -- the child and its lease, publishes nothing, and is not a fault.
  withCorner({ coins = 100, coinCase = true }, GOLDENROD_CORNER, GAME_TILE, function(game)
    local lease = bindLease(game.runtime, { "pending" })
    interactWithMachine(game, GOLDENROD_GAME_SCRIPT, GAME_TILE)
    local host = openCardGame(game, GOLDENROD_GAME_SCRIPT, "the cancelled machine opens the card game")
    game:advanceUntil("preparation is pending", function()
      local status = host:status()
      return status ~= nil and status.preparing == true
    end, 960)
    -- Pointer capture cancellation is part of the host protocol even
    -- when no pointer is down; it must be a harmless no-op here.
    if type(host.cancelPointerCapture) == "function" then
      host:cancelPointerCapture()
    end
    local scheduler = assert(game.runtime.scripts.scheduler, "the field owns its script scheduler")
    local environmentId = assert(scheduler:foregroundEnvironmentId(), "the corner script owns the foreground")
    scheduler:cancelEnvironment(environmentId, "acceptance injected owner cancellation")
    game:advanceUntil("the cancelled owner releases the field", function(snapshot)
      return snapshot.foregroundScript == nil and not snapshot.fieldLocked
    end, 4800)
    Assert.isFalse(hostActive(host), "cancellation releases the owned card game child")
    Assert.equal(lease.releases(), 1, "cancellation releases the per-open lease exactly once")
    Assert.equal(score(game), 0, "a cancelled pending open awards no score")
    Assert.equal(coins(game), 100, "a cancelled pending open settles nothing")
    Assert.equal(#scriptFaults(game, GOLDENROD_GAME_SCRIPT), 0, "an owner cancellation is not a script fault")
    Assert.notNil(game.runtime:captureGameSave(), "the cancelled child hands the save owner back")
    lease.unbind()
  end)
end

-- Drives a slot script to its end: the refusal message waits on an
-- explicit button press after its printer break, so the driver
-- keeps pressing action while the field stays locked.
---@param game table
---@param label string
local function driveSlotScript(game, label)
  local ended = #game:recordsForScript(GOLDENROD_SLOT_SCRIPT, "script.ended")
  for tick = 1, 9000 do
    if #game:recordsForScript(GOLDENROD_SLOT_SCRIPT, "script.ended") > ended then
      return
    end
    local snapshot = game:snapshot()
    if snapshot.dialogue.modal or (snapshot.fieldLocked and tick % 3 == 0) then
      game:pressAction()
    else
      game:step()
    end
  end
  error("the slot script never finished: " .. label, 0)
end

-- The slot machines gate stricter than the suit machine: the shared
-- slot check requires the Coin Case and at least three coins before
-- the application launches. Two coins refuse with no open and no
-- score; three coins open exactly like the suit machine.
function T.tests.slot_machine_requires_three_coins()
  withCorner({ coins = 2, coinCase = true }, GOLDENROD_SLOT_MAP, GOLDENROD_SLOT_TILE, function(game)
    interactWithMachine(game, GOLDENROD_SLOT_SCRIPT, GOLDENROD_SLOT_TILE)
    driveSlotScript(game, "the two-coin slot refuses")
    Assert.equal(score(game), 0, "no score is awarded at the two-coin slot")
    Assert.equal(coins(game), 2, "the refusal moves no coins")
    local host = rawHost(game)
    Assert.isTrue(host == nil or not hostActive(host), "no application opens at the two-coin slot")
  end)

  withCorner({ coins = 3, coinCase = true }, GOLDENROD_SLOT_MAP, GOLDENROD_SLOT_TILE, function(game)
    local lease = bindLease(game.runtime, { "ready" })
    interactWithMachine(game, GOLDENROD_SLOT_SCRIPT, GOLDENROD_SLOT_TILE)
    local host = openCardGame(game, GOLDENROD_SLOT_SCRIPT, "the three-coin slot opens the card game")
    waitReady(game, host, "the slot card game becomes ready")
    Assert.equal(score(game), 1, "the slot open awards its score exactly once")
    closeFromMenu(game, host, GOLDENROD_SLOT_SCRIPT, "the slot main-menu quit")
    Assert.equal(coins(game), 3, "quitting before play settles nothing")
    Assert.equal(lease.releases(), 1, "the slot lease releases exactly once")
    lease.unbind()
  end)
end

---@param root table
---@return integer?
local function payoutDisplayOf(root)
  local value = findKey(root, { payoutDisplay = true })
  if type(value) == "number" then
    return value
  end
  return nil
end

---@param root table
---@return integer?
local function totalDisplayOf(root)
  local value = findKey(root, { totalDisplay = true })
  if type(value) == "number" then
    return value
  end
  return nil
end

-- ---------------------------------------------------------------------------
-- A quit award through the production field pays the live wallet one
-- coin per tick: while the count runs, no save captures and the
-- displayed wallet is the live wallet; the completed balance is the
-- one an ordinary save and continue keeps. Lost retry rounds before
-- the observed quit credit nothing.
-- ---------------------------------------------------------------------------

function T.tests.a_quit_award_pays_the_live_wallet_and_saves_only_when_complete()
  withCorner({ coins = 100, coinCase = true }, GOLDENROD_CORNER, GAME_TILE, function(game)
    local lease = bindLease(game.runtime, { "ready" })
    interactWithMachine(game, GOLDENROD_GAME_SCRIPT, GAME_TILE)
    local host = openCardGame(game, GOLDENROD_GAME_SCRIPT, "the live award opens the card game")
    waitReady(game, host, "the live award application becomes ready")
    -- Bank a quit payout of at least four coins, retrying lost rounds
    -- whose losses credit nothing.
    local payout = 0
    local attempts = 0
    while payout < 4 and attempts < 8 do
      enterBoard(game, host, "the live award board")
      local state = { focus = 0 }
      payout = 0
      local cardId = 0
      local lost = false
      while payout < 4 and not lost and cardId < 25 do
        local outcome = flipCard(game, host, state, cardId)
        cardId = cardId + 1
        if outcome.lost then
          lost = true
        else
          payout = outcome.payout == 0 and outcome.face or outcome.payout * outcome.face
        end
      end
      if lost then
        attempts = attempts + 1
        Assert.equal(coins(game), 100, "a lost retry round credits nothing")
        settleBoard(game, host, "the lost retry round settles")
        game:advanceUntil("the lost retry reaches the menu", function()
          return #optionsOf(viewOf(host)) > 0
        end, 9600)
      end
    end
    Assert.isTrue(payout >= 4, "a retry round banks at least four coins to observe")
    -- Confirm the quit, then watch the award tick by tick with no input.
    cancelPress(game)
    for tick = 1, 9600 do
      if promptActive(viewOf(host)) then
        break
      end
      if tick % 24 == 0 then
        confirmPress(game)
      else
        game:step()
      end
    end
    Assert.isTrue(promptActive(viewOf(host)), "the live award quit confirmation opens")
    confirmPress(game)
    local fullBalance = 100 + payout
    local previousCoins = coins(game)
    Assert.isTrue(previousCoins <= 101, "the award moves at most the first coin before its counting ticks")
    local sawPartial = false
    local finished = false
    for _ = 1, 400 do
      game:step()
      local view = viewOf(host)
      local now = coins(game)
      Assert.isTrue(now >= previousCoins and now - previousCoins <= 1, "each field award tick grants at most one coin")
      local shownPayout = payoutDisplayOf(view)
      if messageOf(view) == 40 then
        Assert.isNil(game.runtime:captureGameSave(), "no save captures while the award count runs")
        Assert.equal(totalDisplayOf(view), now, "the displayed wallet is the live wallet during the field award")
        if shownPayout ~= nil then
          Assert.equal(now + shownPayout, fullBalance, "live wallet plus displayed remainder is the quit payout")
        end
      end
      if now > 100 and now < fullBalance then
        sawPartial = true
      end
      previousCoins = now
      if now == fullBalance and shownPayout == 0 then
        finished = true
        break
      end
    end
    Assert.isTrue(finished, "the field award count reaches the full quit payout")
    Assert.isTrue(sawPartial, "the field award is observed mid-payment, not only at its endpoints")
    settleBoard(game, host, "the completed award settles the round")
    game:advanceUntil("the completed award reaches the menu", function()
      return #optionsOf(viewOf(host)) > 0 or messageOf(viewOf(host)) == 14
    end, 9600)
    Assert.equal(coins(game), fullBalance, "the completed quit award credits exactly the flipped payout")
    Assert.isNil(game.runtime:captureGameSave(), "no save captures while the application still owns the field")
    closeFromMenu(game, host, GOLDENROD_GAME_SCRIPT, "the live award returns to the field")
    Assert.equal(lease.releases(), 1, "the live award lease releases exactly once")
    lease.unbind()
    Assert.notNil(game.runtime:captureGameSave(), "ordinary saves resume after the completed award")
    game:save()
    game:restart()
    game:waitForFieldEntry()
    Assert.equal(coins(game), fullBalance, "the completed award balance survives an ordinary save and continue")
  end)
end

return T
