-- The Game Corner prize counters through the production field: the real
-- Goldenrod and Celadon prize scripts run over the saved coin wallet, the
-- live Bag, and the live party, with the points window open. Buying a TM, a
-- held item, or a prize mon debits exactly the script's price once and
-- grants exactly once; declining, falling short, a full Bag, and a full
-- party leave both owners untouched. Only audio, fades, and the save root
-- are host boundaries; scripts, menus, and the render trap stay production.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local GameVersion = require("romdump.src.source.GameVersion")
local RomImporter = require("romdump.src.source.RomImporter")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "message-bank:191",
      "map:536",
      "map-data:536",
      "message-bank:603",
      "script-member:910",
      "map:382",
      "map-data:382",
      "message-bank:509",
      "script-member:804",
    },
    tags = { "field", "script", "coins", "prize" },
  },
  tests = {},
}

local GOLDENROD_CORNER = "MAP_GOLDENROD_GAME_CORNER"
local CELADON_PRIZE = "MAP_CELADON_PRIZE_CORNER"

local GOLDENROD_ITEMS_SCRIPT = "vanilla.hgss.scr_seq.0910.script_003"
local GOLDENROD_MONS_SCRIPT = "vanilla.hgss.scr_seq.0910.script_004"
local GOLDENROD_SUIT_SCRIPT = "vanilla.hgss.scr_seq.0910.script_002"
local CELADON_ITEMS_SCRIPT = "vanilla.hgss.scr_seq.0804.script_003"
local CELADON_MONS_SCRIPT = "vanilla.hgss.scr_seq.0804.script_004"

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  return versions
end

---@param game table
---@return integer the saved coin balance the canonical profile owns
local function coins(game)
  local playerData = assert(game.runtime.playerData, "the runtime owns the player data")
  return assert(playerData.profile.coins, "the canonical profile owns its coins")
end

---@param game table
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

-- Answers one GetMenuChoice prompt: the provider keeps the cursor the
-- last answer left, so the live selection is read and walked to the
-- planned row (0 confirm, 1 cancel) before confirming.
---@param game table
---@param desired integer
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
  error("the menu choice never accepted row " .. tostring(desired), 0)
end

-- Focuses one generated source menu row with the direction pad and
-- confirms it, waiting until the menu is no longer the active one. A
-- confirm landing while the previous message is still open only settles
-- that message, so a still-open row is focused and confirmed again.
---@param game table
---@param row integer zero-based source row
local function clickMenuRow(game, row)
  local snapshot = game:snapshot()
  local menu = assert(snapshot.menu, "the prize rows own the field menu")
  local layout = assert(menu.layout, "the prize rows expose their production layout")
  Assert.isTrue(row < layout.itemCount, "the prize menu row exists")
  local host = assert(game.runtime.menuHost, "the field runtime owns its menu host")
  for _ = 1, 3 do
    for _ = 1, 24 do
      local presentation = host:presentation()
      if presentation == nil or presentation.status.selectedIndex == row then
        break
      end
      game:step({ direction = presentation.status.selectedIndex < row and "south" or "north" })
    end
    local presentation = host:presentation()
    Assert.isTrue(
      presentation ~= nil and presentation.status.selectedIndex == row,
      "the direction pad focuses prize row " .. tostring(row)
    )
    pressActionKey(game)
    for _ = 1, 90 do
      local current = game:snapshot().menu
      if current == nil or current.layout ~= layout or current.modal ~= true then
        return
      end
      game:step()
    end
  end
  local stuck = game:snapshot()
  error(
    "the prize menu kept row "
      .. tostring(row)
      .. " active; items="
      .. tostring(layout.itemCount)
      .. ", dialogue="
      .. tostring(stuck.dialogue.modal)
      .. "/"
      .. tostring(stuck.dialogue.messageId)
      .. ", foreground="
      .. tostring(stuck.foregroundScript),
    0
  )
end

---@class PrizeDrivePlan
---@field menus integer[] zero-based menu rows in the order the script opens them
---@field answers integer[]? Yes/No answers in order: 0 yes, 1 no
---@field onFirstMenu fun(game: table)? observed before the first menu row is clicked
---@field onMenu fun(game: table, menuIndex: integer)? observed before each menu row is clicked
---@field maxTicks integer?

-- Drives one prize-counter script the way a player does: dismiss printed
-- messages, click the planned menu rows, answer the planned Yes/No choices,
-- and let the script finish. Any published fault fails the scenario.
---@param game table
---@param scriptId string
---@param plan PrizeDrivePlan
---@return integer[] the printed message ids in order
-- Resolves one visible menu row by its zero-based source index.
---@param layout table
---@param itemIndex integer
---@return table
local function menuRow(layout, itemIndex)
  for _, row in ipairs(layout.rows) do
    if row.itemIndex == itemIndex then
      return row
    end
  end
  error("the menu layout has no visible row " .. tostring(itemIndex), 0)
end

-- The production prize rows split each name from its right-aligned coin
-- price column; every valued row shares the same value cell and right edge.
---@param game table
---@param itemIndex integer
---@return table layout
local function assertValuedMenuRow(game, itemIndex)
  local layout = assert(game:snapshot().menu.layout, "the prize rows expose their production layout")
  local row = menuRow(layout, itemIndex)
  Assert.notNil(row.valueRect, "prize row " .. tostring(itemIndex) .. " reserves a value cell")
  Assert.equal(
    row.labelRect.x + row.labelRect.width,
    row.valueRect.x - 8,
    "prize row " .. tostring(itemIndex) .. " keeps a tile gap after the label cell"
  )
  return layout
end

local function drivePrize(game, scriptId, plan)
  local printed = {}
  local lastPrinted = nil
  local menuIndex = 0
  local answerIndex = 0
  local ended = #game:recordsForScript(scriptId, "script.ended")
  for _ = 1, plan.maxTicks or 9000 do
    local faults = scriptFaults(game, scriptId)
    Assert.equal(#faults, 0, "the prize script completes every native operation: " .. table.concat(faults, ","))
    if #game:recordsForScript(scriptId, "script.ended") > ended then
      return printed
    end
    local snapshot = game:snapshot()
    if snapshot.dialogue.modal and snapshot.dialogue.messageId ~= nil then
      if snapshot.dialogue.messageId ~= lastPrinted then
        printed[#printed + 1] = snapshot.dialogue.messageId
        lastPrinted = snapshot.dialogue.messageId
      end
    else
      lastPrinted = nil
    end
    if game:contextChoiceStatus() ~= nil then
      answerIndex = answerIndex + 1
      local answer = assert(plan.answers and plan.answers[answerIndex], "the prize script asks an unplanned Yes/No")
      answerChoice(game, answer)
    elseif snapshot.menu ~= nil and snapshot.menu.modal == true then
      menuIndex = menuIndex + 1
      local row = assert(plan.menus[menuIndex], "the prize script opens an unplanned menu")
      if menuIndex == 1 and plan.onFirstMenu ~= nil then
        plan.onFirstMenu(game)
      end
      if plan.onMenu ~= nil then
        plan.onMenu(game, menuIndex)
      end
      clickMenuRow(game, row)
    elseif snapshot.dialogue.modal then
      pressActionKey(game)
    else
      game:step()
    end
  end
  error(
    "the prize script never finished; menu="
      .. tostring(game:snapshot().menu ~= nil)
      .. ", modal="
      .. tostring(game:snapshot().dialogue.modal)
      .. ", message="
      .. tostring(game:snapshot().dialogue.messageId)
      .. ", coins="
      .. tostring(coins(game))
      .. ", faults="
      .. table.concat(scriptFaults(game, scriptId), ",")
      .. ", printed="
      .. table.concat(printed, ",")
      .. ", menus="
      .. tostring(menuIndex)
      .. ", answers="
      .. tostring(answerIndex),
    0
  )
end

---@param value table
---@return table
local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, item in pairs(value) do
    copy[key] = deepCopy(item)
  end
  return copy
end

---@class PrizeOptions
---@field coins integer? the saved coin balance the scenario starts with
---@field coinCase boolean? seed the Coin Case into the live Bag
---@field fullTmBag boolean? fill the TM90 stack so it holds no further TM
---@field fullParty boolean? fill the party to six mons

---@param options PrizeOptions
---@param mapSymbol string
---@param tile { fieldX: integer, fieldZ: integer, facing: string }
---@param scriptId string
---@param body fun(game: table)
local function withPrize(options, mapSymbol, tile, scriptId, body)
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
    local bag = assert(game.runtime.bagService, "the field runtime owns the live Bag")
    if options.coinCase == true then
      Assert.isTrue(bag:add("COIN_CASE", 1), "the scenario seeds the Coin Case")
    end
    if options.fullTmBag == true then
      Assert.isTrue(bag:add("TM90", 99), "the scenario fills the TM90 stack")
      Assert.isFalse(bag:hasSpaceNative(417, 1), "the filled TM90 stack has no room for one more")
    end
    if options.fullParty == true then
      local mons = assert(game.runtime.monService, "the field runtime owns its mon service")
      local starters = { "CHIKORITA", "CYNDAQUIL", "TOTODILE" }
      for index = 1, 6 do
        mons:createStarter(starters[((index - 1) % #starters) + 1], {
          location = assert(game.runtime.runtimeMap, "the live map carries its identity").mapId,
          date = { year = 2000, month = 1, day = 1 },
        })
      end
      Assert.equal(mons:partyCount(), 6, "the scenario fills the party")
    end
    game:pressAction()
    Assert.equal(
      game:interaction().scriptId,
      scriptId,
      "the counter's own script answers the interaction, got " .. tostring(game:interaction().scriptId)
    )
    body(game)
    Assert.equal(game:renderAttempts(), 0, "the prize journey stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local GOLDENROD_ITEMS_TILE = { fieldX = 12, fieldZ = 5, facing = "east" }
local GOLDENROD_MONS_TILE = { fieldX = 11, fieldZ = 6, facing = "north" }
local GOLDENROD_SUIT_TILE = { fieldX = 7, fieldZ = 6, facing = "north" }
local CELADON_ITEMS_TILE = { fieldX = 3, fieldZ = 3, facing = "north" }
local CELADON_MONS_TILE = { fieldX = 6, fieldZ = 3, facing = "north" }

-- ---------------------------------------------------------------------------
-- Goldenrod: a TM at its exact price leaves the wallet and grants once,
-- with the points window showing the balance the script opened with.
-- ---------------------------------------------------------------------------

function T.tests.goldenrod_sells_a_tm_at_its_exact_price()
  withPrize(
    { coins = 2000, coinCase = true },
    GOLDENROD_CORNER,
    GOLDENROD_ITEMS_TILE,
    GOLDENROD_ITEMS_SCRIPT,
    function(game)
      drivePrize(game, GOLDENROD_ITEMS_SCRIPT, {
        menus = { 0, 0, 6, 2 },
        answers = { 0 },
        onFirstMenu = function(inner)
          local box = assert(inner.runtime.pointsBox, "the field runtime owns its points window")
          local shown = box:snapshot()
          Assert.isTrue(shown.visible, "the prize script opens the points window")
          Assert.equal(shown.displayedValue, 2000, "the points window shows the seeded balance")
        end,
        onMenu = function(inner, menuIndex)
          if menuIndex ~= 2 then
            return
          end
          local layout = assertValuedMenuRow(inner, 0)
          local first = menuRow(layout, 0)
          for itemIndex = 0, 5 do
            local row = menuRow(layout, itemIndex)
            local value = assert(layout.itemValues[itemIndex], "the prize row carries its display value")
            Assert.equal(row.valueRect.x, first.valueRect.x, "the prize rows share one value column")
            Assert.equal(
              row.valueRect.x + row.valueRect.width,
              first.valueRect.x + first.valueRect.width,
              "the prize values share one right edge"
            )
            Assert.isTrue(row.valueX >= row.valueRect.x, "the price fits its value cell")
            Assert.isTrue(row.valueX < row.valueRect.x + row.valueRect.width, "the right-aligned price starts inside its cell")
            Assert.isNil(value:find("[\r\n\f]"), "the price column carries no raw line break")
            Assert.isNil(value:find("{CURSOR_X", 1, true), "the price column carries no source cursor marker")
            Assert.isNil(layout.itemTexts[itemIndex]:find("{CURSOR_X", 1, true), "the name column carries no source cursor marker")
          end
        end,
      })
      Assert.equal(coins(game), 0, "the exact-price TM spend leaves no coins")
      Assert.equal(game.runtime.bagService:quantity("TM90"), 1, "the TM reaches the Bag exactly once")
      local box = assert(game.runtime.pointsBox, "the field runtime owns its points window")
      Assert.isFalse(box:snapshot().visible, "the script closes the points window")
    end
  )
end

function T.tests.goldenrod_sells_a_held_item_at_its_exact_price()
  withPrize(
    { coins = 1000, coinCase = true },
    GOLDENROD_CORNER,
    GOLDENROD_ITEMS_TILE,
    GOLDENROD_ITEMS_SCRIPT,
    function(game)
      drivePrize(game, GOLDENROD_ITEMS_SCRIPT, { menus = { 1, 0, 4, 2 }, answers = { 0 } })
      Assert.equal(coins(game), 0, "the held-item spend leaves no coins")
      Assert.equal(game.runtime.bagService:quantity("SILK_SCARF"), 1, "the held item reaches the Bag exactly once")
    end
  )
end

-- The middle Goldenrod prize species differs by edition at the same price;
-- every ready edition sells its own source species at level 15.
function T.tests.goldenrod_sells_its_edition_species_at_level_fifteen()
  local versions = readyVersions()
  Assert.isTrue(#versions > 0, "a ready version sells the Goldenrod prize mon")
  for _, versionId in ipairs(versions) do
    local harness = AcceptanceHarness.new({ versions = { versionId } })
    local createGame = harness.gameFactory
    harness.gameFactory = function(vId, map)
      local game = createGame(vId, map)
      game.location = {
        mapSymbol = GOLDENROD_CORNER,
        fieldX = GOLDENROD_MONS_TILE.fieldX,
        fieldZ = GOLDENROD_MONS_TILE.fieldZ,
        facing = GOLDENROD_MONS_TILE.facing,
      }
      game.playerData.profile.coins = 700
      return game
    end
    local game = harness:boot({
      versionId = versionId,
      map = GOLDENROD_CORNER,
      save = "fresh",
      fieldOptions = { recordingScriptHosts = true, audioHost = "recording" },
    })
    local ok, err = xpcall(function()
      game:waitForFieldEntry()
      Assert.isTrue(game.runtime.bagService:add("COIN_CASE", 1), "the scenario seeds the Coin Case")
      local partyBefore = assert(game.runtime.monService, "the field runtime owns its mon service"):partyCount()
      game:pressAction()
      Assert.equal(
        game:interaction().scriptId,
        GOLDENROD_MONS_SCRIPT,
        "the mon clerk's script answers, got " .. tostring(game:interaction().scriptId)
      )
      drivePrize(game, GOLDENROD_MONS_SCRIPT, {
        menus = { 1, 3 },
        answers = { 0 },
        onMenu = function(inner, menuIndex)
          if menuIndex ~= 1 then
            return
          end
          local layout = assertValuedMenuRow(inner, 0)
          local first = menuRow(layout, 0)
          local label, value = layout.itemTexts[0], assert(layout.itemValues[0], "the prize mon row carries its display value")
          Assert.isTrue(#label > 0 and #value > 0, "the source cursor column splits name and price")
          Assert.isNil(label:find("{CURSOR_X", 1, true), "the name column carries no source cursor marker")
          Assert.isNil(value:find("{CURSOR_X", 1, true), "the price column carries no source cursor marker")
          Assert.isTrue(first.valueX >= first.valueRect.x, "the prize mon value fits its cell")
          Assert.isTrue(first.valueX < first.valueRect.x + first.valueRect.width, "the shorter price is right-aligned")
        end,
      })
      Assert.equal(coins(game), 0, "the mon spend leaves no coins")
      local mons = assert(game.runtime.monService, "the field runtime owns its mon service")
      Assert.equal(mons:partyCount(), partyBefore + 1, "the prize mon joins the party once")
      local granted = assert(mons:partyMon(partyBefore), "the prize mon occupies the next slot")
      Assert.equal(
        granted.species,
        versionId == "heartgold" and "EKANS" or "SANDSHREW",
        "each edition sells its source middle species"
      )
      Assert.equal(granted.met.level, 15, "the prize mon arrives at the source level")
    end, debug.traceback)
    game:close()
    if not ok then
      error(err, 0)
    end
  end
end

-- The suit trades the Coin Case on a Yes and never twice on a repeated talk.
function T.tests.the_goldenrod_suit_gives_the_coin_case_once()
  withPrize({ coins = 0 }, GOLDENROD_CORNER, GOLDENROD_SUIT_TILE, GOLDENROD_SUIT_SCRIPT, function(game)
    drivePrize(game, GOLDENROD_SUIT_SCRIPT, { menus = {}, answers = { 0 } })
    Assert.equal(game.runtime.bagService:quantity("COIN_CASE"), 1, "the suit gives one Coin Case")
    game:waitForFieldEntry()
    game:pressAction()
    Assert.equal(game:interaction().scriptId, GOLDENROD_SUIT_SCRIPT, "the suit answers a repeated talk")
    drivePrize(game, GOLDENROD_SUIT_SCRIPT, { menus = {}, answers = {} })
    Assert.equal(game.runtime.bagService:quantity("COIN_CASE"), 1, "a repeated talk never gives a second Coin Case")
  end)
end

-- ---------------------------------------------------------------------------
-- Celadon: the prize corner sells its own TM and mon at their source prices.
-- ---------------------------------------------------------------------------

function T.tests.celadon_sells_a_tm_at_its_exact_price()
  withPrize(
    { coins = 2000, coinCase = true },
    CELADON_PRIZE,
    CELADON_ITEMS_TILE,
    CELADON_ITEMS_SCRIPT,
    function(game)
      drivePrize(game, CELADON_ITEMS_SCRIPT, { menus = { 0, 0, 6, 2 }, answers = { 0 } })
      Assert.equal(coins(game), 0, "the Celadon TM spend leaves no coins")
      Assert.equal(game.runtime.bagService:quantity("TM58"), 1, "the Celadon TM reaches the Bag exactly once")
    end
  )
end

function T.tests.celadon_sells_mr_mime_at_its_exact_price()
  withPrize(
    { coins = 3333, coinCase = true },
    CELADON_PRIZE,
    CELADON_MONS_TILE,
    CELADON_MONS_SCRIPT,
    function(game)
      local mons = assert(game.runtime.monService, "the field runtime owns its mon service")
      local partyBefore = mons:partyCount()
      drivePrize(game, CELADON_MONS_SCRIPT, { menus = { 0, 3 }, answers = { 0 } })
      Assert.equal(coins(game), 0, "the Mr. Mime spend leaves no coins")
      Assert.equal(mons:partyCount(), partyBefore + 1, "the prize mon joins the party once")
      local granted = assert(mons:partyMon(partyBefore), "the prize mon occupies the next slot")
      Assert.equal(granted.species, "MR_MIME", "the Celadon counter sells Mr. Mime")
      Assert.equal(granted.met.level, 15, "the prize mon arrives at the source level")
    end
  )
end

-- ---------------------------------------------------------------------------
-- Refusals: one short, a declined confirmation, a full Bag, and a full
-- party each leave the wallet and the granted goods untouched.
-- ---------------------------------------------------------------------------

function T.tests.falling_one_coin_short_refuses_the_exchange()
  withPrize(
    { coins = 1999, coinCase = true },
    GOLDENROD_CORNER,
    GOLDENROD_ITEMS_TILE,
    GOLDENROD_ITEMS_SCRIPT,
    function(game)
      drivePrize(game, GOLDENROD_ITEMS_SCRIPT, { menus = { 0, 0, 6, 2 }, answers = { 0 } })
      Assert.equal(coins(game), 1999, "the short wallet is never debited")
      Assert.equal(game.runtime.bagService:quantity("TM90"), 0, "nothing is granted on a short wallet")
    end
  )
end

function T.tests.declining_the_confirmation_refuses_the_exchange()
  withPrize(
    { coins = 2000, coinCase = true },
    GOLDENROD_CORNER,
    GOLDENROD_ITEMS_TILE,
    GOLDENROD_ITEMS_SCRIPT,
    function(game)
      drivePrize(game, GOLDENROD_ITEMS_SCRIPT, { menus = { 0, 0, 6, 2 }, answers = { 1 } })
      Assert.equal(
        coins(game),
        2000,
        "a declined confirmation never debits, got " .. tostring(coins(game))
      )
      Assert.equal(
        game.runtime.bagService:quantity("TM90"),
        0,
        "nothing is granted on a declined confirmation, got " .. tostring(game.runtime.bagService:quantity("TM90"))
      )
    end
  )
end

function T.tests.a_full_bag_refuses_the_exchange_without_debiting()
  withPrize(
    { coins = 2000, coinCase = true, fullTmBag = true },
    GOLDENROD_CORNER,
    GOLDENROD_ITEMS_TILE,
    GOLDENROD_ITEMS_SCRIPT,
    function(game)
      drivePrize(game, GOLDENROD_ITEMS_SCRIPT, { menus = { 0, 0, 6, 2 }, answers = {} })
      Assert.equal(coins(game), 2000, "a full Bag never debits")
      Assert.equal(game.runtime.bagService:quantity("TM90"), 99, "a full Bag never grants past its stack")
    end
  )
end

function T.tests.a_full_party_refuses_the_prize_mon_without_debiting()
  withPrize(
    { coins = 700, coinCase = true, fullParty = true },
    GOLDENROD_CORNER,
    GOLDENROD_MONS_TILE,
    GOLDENROD_MONS_SCRIPT,
    function(game)
      local mons = assert(game.runtime.monService, "the field runtime owns its mon service")
      Assert.equal(mons:partyCount(), 6, "the scenario fills the party")
      drivePrize(game, GOLDENROD_MONS_SCRIPT, { menus = { 1 }, answers = {} })
      Assert.equal(coins(game), 700, "a full party never debits")
      Assert.equal(mons:partyCount(), 6, "a full party gains no seventh mon")
    end
  )
end

-- Without the Coin Case and without coins the counter still answers, and
-- the short wallet refuses at the price check with nothing moved.
function T.tests.without_the_coin_case_or_coins_the_counter_refuses_at_the_price()
  withPrize(
    { coins = 0 },
    GOLDENROD_CORNER,
    GOLDENROD_ITEMS_TILE,
    GOLDENROD_ITEMS_SCRIPT,
    function(game)
      Assert.equal(game.runtime.bagService:quantity("COIN_CASE"), 0, "the scenario starts without the Coin Case")
      drivePrize(game, GOLDENROD_ITEMS_SCRIPT, { menus = { 0, 0, 6, 2 }, answers = { 0 } })
      Assert.equal(coins(game), 0, "an empty wallet stays empty")
      Assert.equal(game.runtime.bagService:quantity("TM90"), 0, "nothing is granted without the price")
    end
  )
end

return T
