-- Pure LCD page composition over the synthetic walker LCD catalog: every
-- page kind fills a full legal frame, each element lands at the
-- firmware's LCD position, blinking elements follow the UI frame, and
-- the authored art matches the compositor's raster contract.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")
local PokewalkerArt = require("game.hgss.src.pokewalker.PokewalkerArt")
local PokewalkerLcd = require("game.hgss.src.pokewalker.PokewalkerLcd")
local PokewalkerPages = require("game.hgss.src.pokewalker.PokewalkerPages")

local T = {}

local ALL_BORDERS = 15

local function newLcd()
  return Fixture.lcdModule().new(Fixture.lcdCatalog().lcd)
end

local function pixel(frame, x, y)
  return string.byte(frame, y * 96 + x + 1)
end

-- First and last row where two frames differ, or nil when identical.
local function diffRows(a, b)
  local first, last
  for y = 0, 63 do
    for x = 0, 95 do
      if pixel(a, x, y) ~= pixel(b, x, y) then
        first = first or y
        last = y
        break
      end
    end
  end
  return first, last
end

-- Every pixel where two frames differ lies inside the rectangle.
local function differsOnlyInside(a, b, rect, label)
  for y = 0, 63 do
    for x = 0, 95 do
      if pixel(a, x, y) ~= pixel(b, x, y) then
        Assert.isTrue(
          x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height,
          label .. " (" .. x .. "," .. y .. ")"
        )
      end
    end
  end
end

-- The frame holds the raster at (x, y), optionally with a forced
-- darkest top row.
local function assertRasterAt(frame, raster, x, y, label, topRule)
  for ry = 0, raster.height - 1 do
    for rx = 0, raster.width - 1 do
      local expected = string.byte(raster.pixels, ry * raster.width + rx + 1)
      if topRule and ry == 0 then
        expected = 3
      end
      Assert.equal(pixel(frame, x + rx, y + ry), expected, label .. " at +" .. rx .. ",+" .. ry)
    end
  end
end

local function rasterOf(width, height, value)
  return Fixture.lcdRaster(width, height, function(x, y)
    return (x + y + value) % 4
  end)
end

local function catalogRaster(key)
  return assert(Fixture.lcdCatalog().lcd.rasters[key], key)
end

local function homePage(overrides)
  local page = {
    kind = "home",
    motif = rasterOf(32, 24, 1),
    companion = rasterOf(32, 24, 2),
    companionX = 32,
    large = true,
    steps = 12345,
    caught = 2,
    carried = 3,
    alert = false,
    uiFrame = 0,
  }
  for key, value in pairs(overrides or {}) do
    page[key] = value ~= false and value or nil
  end
  if overrides ~= nil and overrides.large == false then
    page.large = false
  end
  if overrides ~= nil and overrides.alert == false then
    page.alert = false
  end
  return page
end

local MENU_ITEMS = { "radar", "dowsing", "connect", "card", "items", "status" }

local function menuPage(selected, overrides)
  local page = { kind = "menu", items = MENU_ITEMS, selected = selected, watts = 1234, alert = false, uiFrame = 0 }
  for key, value in pairs(overrides or {}) do
    page[key] = value
  end
  return page
end

local function choicePage(cursor)
  return {
    kind = "text",
    title = "SEND BACK?",
    choices = { "YES", "NO" },
    cursor = cursor or 1,
    box = { "GIFTS STAY", "IN THE WALKER" },
    uiFrame = 0,
  }
end

local function itemsPage(selected)
  return { kind = "items", caught = 2, carried = 3, selected = selected, name = "POTION", uiFrame = 0, alert = false }
end

function T.every_kind_composes_a_full_legal_frame()
  local lcd = newLcd()
  local pages = {
    homePage(),
    homePage({ motif = false, companion = false, steps = false, alert = true, caught = 0, carried = 0 }),
    homePage({ large = false, companionX = 48, uiFrame = 3 }),
    menuPage(1),
    menuPage(2, { cost = 3 }),
    menuPage(3, { alert = true, uiFrame = 1 }),
    menuPage(4, { error = 22 }),
    menuPage(5, { error = "NOT NOW", uiFrame = 2 }),
    { kind = "menu", items = { "radar", "dowsing", "card", "items" }, selected = 4, watts = 0, uiFrame = 0 },
    { kind = "text", title = "CARD", rows = { { icon = "card.course", text = "COURSE" }, "TODAY 5" }, uiFrame = 0 },
    { kind = "text", box = { "HELLO", "WORLD" }, prompt = true, uiFrame = 2, backdrop = homePage() },
    choicePage(),
    { kind = "text", message = 66, choices = { "NO", "", "STAT" }, cursor = 1, box = { "POTION" }, uiFrame = 0 },
    itemsPage(1),
    itemsPage(4),
    { kind = "course", motif = rasterOf(32, 24, 3), name = "COURSE 4", index = 2, count = 5, uiFrame = 0 },
    { kind = "course", name = "COURSE 1", index = 1, count = 1, uiFrame = 0 },
  }
  for index, page in ipairs(pages) do
    local frame = PokewalkerPages.compose(lcd, page)
    Assert.equal(#frame, 6144, "page " .. index .. " is a full frame")
    local ink = false
    for byte = 1, #frame do
      local value = string.byte(frame, byte)
      Assert.isTrue(value <= 3, "page " .. index .. " stays in the LCD range")
      ink = ink or value ~= 0
    end
    Assert.isTrue(ink, "page " .. index .. " draws something")
  end
end

function T.compose_does_not_inherit_the_previous_page()
  local lcd = newLcd()
  PokewalkerPages.compose(lcd, homePage())
  local reused = PokewalkerPages.compose(lcd, choicePage())
  Assert.equal(reused, PokewalkerPages.compose(newLcd(), choicePage()), "a page composes from a cleared frame")
end

function T.home_places_its_elements_at_the_firmware_positions()
  local lcd = newLcd()
  local page = homePage()
  local frame = PokewalkerPages.compose(lcd, page)
  assertRasterAt(frame, page.motif, 0, 24, "the course background sits at (0,24)")
  -- The large companion is the walk frame doubled to 64x48 at (x, 0).
  for y = 0, 23 do
    for x = 0, 31 do
      local value = string.byte(page.companion.pixels, y * 32 + x + 1)
      Assert.equal(pixel(frame, 32 + 2 * x + 1, 2 * y + 1), value, "the large companion doubles its frame")
    end
  end
  for x = 0, 95 do
    Assert.equal(pixel(frame, x, 48), 3, "the step strip rule is black across row 48")
  end
  for y = 49, 55 do
    for x = 0, 47 do
      Assert.equal(pixel(frame, x, y), 0, "the step strip under the rule is blank left of the digits")
    end
  end
  assertRasterAt(frame, catalogRaster("digit.5"), 88, 48, "the daily steps' last digit sits at (88,48)", true)
  assertRasterAt(frame, catalogRaster("digit.1"), 56, 48, "the daily steps grow leftwards", true)
  local ball, treasure = catalogRaster("ball"), catalogRaster("treasure")
  assertRasterAt(frame, ball, 0, 56, "the first caught ball sits at (0,56)")
  assertRasterAt(frame, ball, 8, 56, "the second caught ball sits at (8,56)")
  assertRasterAt(frame, treasure, 24, 56, "the first carried treasure sits at (24,56)")
  assertRasterAt(frame, treasure, 40, 56, "the third carried treasure sits at (40,56)")
  for y = 56, 63 do
    for x = 16, 23 do
      Assert.equal(pixel(frame, x, y), 0, "no third ball is drawn for two catches")
    end
  end

  local small = homePage({ large = false, companionX = 44 })
  local smallFrame = PokewalkerPages.compose(lcd, small)
  assertRasterAt(smallFrame, small.companion, 44, 24, "the small companion sits at (x,24)")
  for y = 0, 23 do
    for x = 32, 95 do
      Assert.equal(pixel(smallFrame, x, y), 0, "the small companion leaves the sky blank")
    end
  end
  local empty = PokewalkerPages.compose(lcd, homePage({ motif = false, companion = false, steps = false }))
  local counted = PokewalkerPages.compose(lcd, homePage({ motif = false, companion = false, steps = 7 }))
  Assert.isTrue(empty ~= counted, "the daily steps show only when known")
end

function T.home_alert_blinks_at_the_top_left_corner()
  local lcd = newLcd()
  local quiet = PokewalkerPages.compose(lcd, homePage({ alert = false }))
  local shown = PokewalkerPages.compose(lcd, homePage({ alert = true, uiFrame = 0 }))
  local hidden = PokewalkerPages.compose(lcd, homePage({ alert = true, uiFrame = 4 }))
  Assert.isTrue(quiet ~= shown, "the alert icon appears")
  Assert.equal(hidden, quiet, "the alert blinks off on alternate seconds")
  differsOnlyInside(quiet, shown, { x = 0, y = 0, width = 8, height = 8 }, "the alert sits at (0,0)")
end

function T.alert_rect_covers_the_drawn_icon_on_every_page_that_shows_it()
  local lcd = newLcd()
  local pages = {
    homePage({ alert = true }),
    menuPage(3, { alert = true }),
    { kind = "text", message = 66, choices = { "GO", "NO" }, cursor = 1, alert = true, uiFrame = 0 },
    { kind = "items", caught = 1, carried = 0, selected = 1, name = "PICHU", alert = true, uiFrame = 0 },
  }
  for _, page in ipairs(pages) do
    local quiet = {}
    for key, value in pairs(page) do
      quiet[key] = value
    end
    quiet.alert = false
    Assert.isNil(PokewalkerPages.alertRect(quiet), page.kind .. " without an alert has no alert rect")
    local rect = assert(PokewalkerPages.alertRect(page), page.kind .. " with an alert has an alert rect")
    local without = PokewalkerPages.compose(lcd, quiet)
    local with = PokewalkerPages.compose(lcd, page)
    Assert.isTrue(without ~= with, page.kind .. " draws its alert")
    differsOnlyInside(without, with, rect, page.kind .. " alert ink lies inside its rect")
  end
end

function T.menu_places_label_arrows_icons_and_watts_like_the_firmware()
  local lcd = newLcd()
  local frame = PokewalkerPages.compose(lcd, menuPage(1))
  assertRasterAt(frame, catalogRaster("menu.radar.label"), 8, 0, "the selected label strip sits at (8,0)")
  assertRasterAt(frame, PokewalkerArt.rasters["nav.left"], 0, 0, "the left arrow sits at (0,0)")
  assertRasterAt(frame, PokewalkerArt.rasters["nav.right"], 88, 0, "the right arrow sits at (88,0)")
  assertRasterAt(frame, catalogRaster("watts"), 80, 48, "the Watt icon sits at (80,48)")
  assertRasterAt(frame, catalogRaster("digit.4"), 72, 48, "the balance's last digit sits at (72,48) unruled")
  assertRasterAt(frame, catalogRaster("digit.1"), 48, 48, "the balance grows leftwards")
  local function icon(item)
    if item == "radar" or item == "dowsing" then
      return catalogRaster("menu." .. item .. ".icon")
    end
    return PokewalkerArt.rasters["menu." .. item .. ".icon"]
  end
  -- Six icons fill the strip on the firmware's gentle arch.
  for index, top in ipairs({ 8, 11, 13, 13, 11, 8 }) do
    assertRasterAt(frame, icon(MENU_ITEMS[index]), (index - 1) * 16, 16 + top, MENU_ITEMS[index] .. " on the arch")
  end
  assertRasterAt(frame, catalogRaster("cursor.down.0"), 4, 16, "the cursor bobs above the selected icon")
  local nextFrame = PokewalkerPages.compose(lcd, menuPage(1, { uiFrame = 1 }))
  assertRasterAt(nextFrame, catalogRaster("cursor.down.1"), 4, 16, "the cursor alternates its variant per UI frame")
  -- Five icons are centred on the same arch.
  local five = { "radar", "dowsing", "connect", "card", "items" }
  local centred = PokewalkerPages.compose(lcd, menuPage(1, { items = five }))
  for index, top in ipairs({ 8, 11, 13, 11, 8 }) do
    assertRasterAt(centred, icon(five[index]), 8 + (index - 1) * 16, 16 + top, five[index] .. " centred on the arch")
  end
  local card = PokewalkerPages.compose(lcd, menuPage(3))
  assertRasterAt(card, catalogRaster("cursor.down.0"), 36, 21, "the CONNECT cursor sits above the arch's top")
  for _, corner in ipairs({ { 8, 0 }, { 87, 0 }, { 8, 15 }, { 87, 15 }, { 8, 8 }, { 87, 8 } }) do
    Assert.equal(pixel(card, corner[1], corner[2]), 3, "a walker-font label is framed like the cartridge labels")
  end
  for y = 16, 23 do
    for x = 4, 11 do
      Assert.equal(pixel(card, x, y), 0, "only the selected item carries the cursor")
    end
  end
  for y = 48, 63 do
    for x = 0, 47 do
      Assert.equal(pixel(card, x, y), 0, "items without a fee leave the cost row blank")
    end
  end
end

function T.paid_items_show_their_fee_against_the_balance()
  local lcd = newLcd()
  local frame = PokewalkerPages.compose(lcd, menuPage(1, { cost = 10 }))
  assertRasterAt(frame, catalogRaster("digit.0"), 8, 48, "the fee's last digit sits at (8,48)")
  assertRasterAt(frame, catalogRaster("digit.1"), 0, 48, "the fee grows leftwards")
  assertRasterAt(frame, catalogRaster("watts"), 24, 48, "the fee's Watt icon sits at (24,48)")
  assertRasterAt(frame, PokewalkerArt.rasters.slash, 40, 48, "the slash sits at (40,48)")
  assertRasterAt(frame, catalogRaster("watts"), 80, 48, "the balance keeps its Watt icon")
end

function T.menu_errors_replace_the_bottom_row_and_blink()
  local lcd = newLcd()
  local plain = PokewalkerPages.compose(lcd, menuPage(4))
  local shown = PokewalkerPages.compose(lcd, menuPage(4, { error = 22, uiFrame = 2 }))
  local first = diffRows(plain, shown)
  Assert.equal(first, 48, "the error panel replaces the bottom row")
  local expected = newLcd()
  expected:message(48, 22, ALL_BORDERS, true, 2)
  local panel = expected:frame()
  for y = 48, 63 do
    for x = 0, 95 do
      Assert.equal(pixel(shown, x, y), pixel(panel, x, y), "the cartridge message box fills the bottom row")
    end
  end
  local text = PokewalkerPages.compose(lcd, menuPage(1, { error = "NOT NOW", uiFrame = 0 }))
  local textBlink = PokewalkerPages.compose(lcd, menuPage(1, { error = "NOT NOW", uiFrame = 2 }))
  Assert.equal(pixel(text, 0, 50), 3, "a walker-font error is boxed too")
  Assert.isTrue(text ~= textBlink, "the error panel blinks its next prompt")
  differsOnlyInside(text, textBlink, { x = 88, y = 56, width = 8, height = 8 }, "only the prompt blinks")
end

function T.text_pages_use_the_title_choice_row_and_message_box()
  local lcd = newLcd()
  local page = choicePage(1)
  local frame = PokewalkerPages.compose(lcd, page)
  local rect = PokewalkerPages.choiceRect(page, 1)
  Assert.deepEqual(rect, { x = 0, y = 16, width = 48, height = 16 }, "choices tile the row under the title")
  assertRasterAt(frame, catalogRaster("cursor.right.0"), 0, 20, "the selection arrow points at the choice")
  for x = 0, 95 do
    Assert.equal(pixel(frame, x, 32), 3, "the two-line box opens with its top border")
    Assert.equal(pixel(frame, x, 63), 3, "the two-line box closes with its bottom border")
  end
  for y = 32, 63 do
    Assert.equal(pixel(frame, 0, y), 3, "the box has its left border")
    Assert.equal(pixel(frame, 95, y), 3, "the box has its right border")
  end
  local second = PokewalkerPages.compose(lcd, choicePage(2))
  differsOnlyInside(frame, second, { x = 0, y = 16, width = 96, height = 16 }, "the cursor moves along its row")
  local blink = { kind = "text", box = { "ONE LINE" }, prompt = true, uiFrame = 0 }
  local off = PokewalkerPages.compose(lcd, blink)
  blink.uiFrame = 2
  local on = PokewalkerPages.compose(lcd, blink)
  Assert.equal(pixel(off, 40, 48), 3, "a one-line box sits on the bottom row")
  Assert.isTrue(off ~= on, "the next prompt blinks")
  differsOnlyInside(off, on, { x = 88, y = 56, width = 8, height = 8 }, "the prompt blinks at the box corner")
end

function T.text_rows_list_under_the_title_with_their_icons()
  local lcd = newLcd()
  local page = {
    kind = "text",
    title = "CARD",
    nav = { left = "return", right = true },
    rows = { { icon = "card.course", text = "ROUTE" }, "TODAY 5" },
    uiFrame = 0,
  }
  local frame = PokewalkerPages.compose(lcd, page)
  assertRasterAt(frame, catalogRaster("returnArrow"), 0, 0, "the return arrow sits at (0,0)")
  assertRasterAt(frame, PokewalkerArt.rasters["nav.right"], 88, 0, "the right arrow sits at (88,0)")
  assertRasterAt(frame, PokewalkerArt.rasters["card.course"], 0, 16, "a row icon sits at the row's left")
  local plain = { kind = "text", title = "CARD", rows = { "ROUTE", "TODAY 5" }, uiFrame = 0 }
  local first, last = diffRows(PokewalkerPages.compose(lcd, plain), PokewalkerPages.compose(lcd, page))
  Assert.equal(first, 0, "the arrows change the title row")
  Assert.isTrue(last <= 31, "the second row is unchanged")
end

function T.text_rows_are_bounded()
  local lcd = newLcd()
  Assert.throws(function()
    PokewalkerPages.compose(lcd, { kind = "text", title = "A", rows = { "B", "C" }, box = { "D", "E" }, uiFrame = 0 })
  end, "rows and the box share the page")
  Assert.throws(function()
    PokewalkerPages.compose(lcd, { kind = "text", rows = { "A", "B", "C", "D" }, uiFrame = 0 })
  end, "at most three rows under the title row")
  Assert.throws(function()
    PokewalkerPages.compose(lcd, { kind = "text", box = { "A", "B", "C" }, uiFrame = 0 })
  end, "the box holds two lines")
  PokewalkerPages.compose(lcd, { kind = "text", title = "A", rows = { "B", "C", "D" }, uiFrame = 0 })
end

function T.long_titles_choice_labels_and_course_names_stay_in_their_bands()
  local lcd = newLcd()
  local long = string.rep("WONDERFUL COURSE ", 4)
  local first, last = diffRows(
    PokewalkerPages.compose(lcd, { kind = "course", name = long, index = 1, count = 1, uiFrame = 0 }),
    PokewalkerPages.compose(lcd, { kind = "course", name = "A", index = 1, count = 1, uiFrame = 0 })
  )
  Assert.isTrue(first >= 48 and last <= 63, "a long course name stays inside its name box")
  local page = { kind = "text", title = "RETURN HOME?", choices = { "A", "B", "C" }, cursor = 3, uiFrame = 0 }
  local longPage =
    { kind = "text", title = page.title, choices = { "LASTKNOWNSTEPS", "B", "C" }, cursor = 3, uiFrame = 0 }
  differsOnlyInside(
    PokewalkerPages.compose(lcd, page),
    PokewalkerPages.compose(lcd, longPage),
    PokewalkerPages.choiceRect(longPage, 1),
    "a long choice label stays inside its choice rect"
  )
  local titled = { kind = "text", title = long, uiFrame = 0 }
  first, last = diffRows(
    PokewalkerPages.compose(lcd, titled),
    PokewalkerPages.compose(lcd, { kind = "text", title = "A", uiFrame = 0 })
  )
  Assert.isTrue(first >= 0 and last <= 15, "a long title stays on the title row")
end

function T.a_message_header_draws_the_cartridge_raster_above_the_choices()
  local lcd = newLcd()
  local plain = { kind = "text", choices = { "NO", "GO" }, cursor = 2, box = { "POTION" }, uiFrame = 0 }
  local titled = { kind = "text", message = 66, choices = { "NO", "GO" }, cursor = 2, box = { "POTION" }, uiFrame = 0 }
  local first, last = diffRows(PokewalkerPages.compose(lcd, plain), PokewalkerPages.compose(lcd, titled))
  Assert.notNil(first, "the message raster is drawn")
  Assert.isTrue(first >= 0 and last <= 15, "the message raster fills only the header row")
end

function T.a_backdrop_page_shows_above_its_message_box()
  local lcd = newLcd()
  local home = homePage()
  local over = { kind = "text", box = { "A", "B" }, prompt = true, uiFrame = 0, backdrop = home }
  local first = diffRows(PokewalkerPages.compose(lcd, home), PokewalkerPages.compose(lcd, over))
  Assert.equal(first, 32, "the backdrop shows above the box")
end

function T.items_place_slots_cursor_and_name_like_the_walk_inventory()
  local lcd = newLcd()
  local frame = PokewalkerPages.compose(lcd, itemsPage(2))
  local ball, treasure = catalogRaster("ball"), catalogRaster("treasure")
  assertRasterAt(frame, catalogRaster("returnArrow"), 0, 0, "the return arrow sits at (0,0)")
  assertRasterAt(frame, ball, 24, 24, "the first catch sits at (24,24)")
  assertRasterAt(frame, ball, 32, 24, "the second catch sits at (32,24)")
  assertRasterAt(frame, treasure, 24, 40, "the first item sits at (24,40)")
  assertRasterAt(frame, treasure, 40, 40, "the third item sits at (40,40)")
  assertRasterAt(frame, catalogRaster("cursor.down.0"), 32, 16, "the cursor sits above the selected catch")
  Assert.equal(pixel(frame, 0, 48), 3, "the name sits in the bottom frame")
  local item = PokewalkerPages.compose(lcd, itemsPage(5))
  assertRasterAt(item, catalogRaster("cursor.down.0"), 40, 32, "the cursor sits above the selected item")
  assertRasterAt(item, PokewalkerArt.rasters["item.treasure"], 60, 24, "the item detail sits at (60,24)")
  for y = 16, 23 do
    for x = 24, 47 do
      Assert.equal(pixel(item, x, y), 0, "one cursor at a time")
    end
  end
end

function T.course_picker_shows_the_background_arrows_and_name_box()
  local lcd = newLcd()
  local motif = rasterOf(32, 24, 3)
  local many = PokewalkerPages.compose(
    lcd,
    { kind = "course", motif = motif, name = "COURSE 1", index = 1, count = 3, uiFrame = 0 }
  )
  local solo = PokewalkerPages.compose(
    lcd,
    { kind = "course", motif = motif, name = "COURSE 1", index = 1, count = 1, uiFrame = 0 }
  )
  assertRasterAt(many, motif, 32, 16, "the course background sits centred under the title")
  assertRasterAt(many, PokewalkerArt.rasters["nav.left"], 0, 0, "the left arrow offers the previous course")
  assertRasterAt(many, PokewalkerArt.rasters["nav.right"], 88, 0, "the right arrow offers the next course")
  local first, last = diffRows(solo, many)
  Assert.notNil(first, "the cycle arrows show only with a choice")
  Assert.isTrue(last <= 15, "the arrows sit on the title row")
  Assert.equal(pixel(many, 0, 48), 3, "the name sits in a box on the bottom row")
end

function T.a_notice_replaces_only_the_bottom_row_of_a_frame()
  local lcd = newLcd()
  local frame = PokewalkerPages.compose(lcd, homePage())
  local noticed = PokewalkerPages.compose(lcd, { kind = "notice", frame = frame, line = "COULD NOT SAVE" })
  local first, last = diffRows(frame, noticed)
  Assert.notNil(first, "the notice is drawn")
  Assert.isTrue(first >= 48 and last <= 63, "the notice covers only the bottom row")
end

function T.authored_art_matches_the_raster_contract()
  local expected = {
    ["menu.connect.icon"] = { 16, 16 },
    ["menu.card.icon"] = { 16, 16 },
    ["menu.items.icon"] = { 16, 16 },
    ["menu.status.icon"] = { 16, 16 },
    ["card.course"] = { 16, 16 },
    ["item.treasure"] = { 32, 24 },
    ["nav.left"] = { 8, 16 },
    ["nav.right"] = { 8, 16 },
    slash = { 8, 16 },
    ["status.alert"] = { 8, 8 },
    ["home.empty"] = { 32, 24 },
  }
  for key, size in pairs(expected) do
    local raster = PokewalkerArt.rasters[key]
    Assert.notNil(raster, key .. " is authored")
    Assert.equal(raster.width, size[1], key .. " width")
    Assert.equal(raster.height, size[2], key .. " height")
    Assert.equal(#raster.pixels, raster.width * raster.height, key .. " pixel count")
    local ink = false
    for index = 1, #raster.pixels do
      local value = string.byte(raster.pixels, index)
      Assert.isTrue(value <= 3, key .. " stays in the LCD range")
      ink = ink or value ~= 0
    end
    Assert.isTrue(ink, key .. " draws something")
  end
  for key, raster in pairs(PokewalkerArt.rasters) do
    Assert.equal(#raster.pixels, raster.width * raster.height, key .. " pixel count")
  end
end

-- The pack detail draws the selected entry's sprite at the firmware
-- detail position for the held companion and for catches; items
-- keep the treasure icon there.
function T.items_detail_draws_the_selected_sprite()
  local lcd = newLcd()
  local sprite = rasterOf(32, 24, 3)
  local held = PokewalkerPages.compose(lcd, {
    kind = "items",
    held = true,
    caught = 1,
    carried = 1,
    selected = 1,
    name = "LEAF",
    sprite = sprite,
    uiFrame = 0,
  })
  assertRasterAt(held, sprite, 60, 24, "the held companion detail")
  local caught = PokewalkerPages.compose(lcd, {
    kind = "items",
    held = true,
    caught = 1,
    carried = 1,
    selected = 2,
    name = "PICHU",
    sprite = sprite,
    uiFrame = 0,
  })
  assertRasterAt(caught, sprite, 60, 24, "the caught detail")
  local item = PokewalkerPages.compose(lcd, {
    kind = "items",
    held = true,
    caught = 1,
    carried = 1,
    selected = 3,
    name = "POTION",
    uiFrame = 0,
  })
  assertRasterAt(item, PokewalkerArt.rasters["item.treasure"], 60, 24, "the item detail")
end

-- The social reward page draws the companion sprite, feeling
-- bubble, and treasure at the firmware's positions; the home page
-- draws the pending offer's bubble at the top-left.
function T.social_page_and_home_feeling_draw_at_firmware_positions()
  local lcd = newLcd()
  local sprite = rasterOf(32, 24, 3)
  local social = PokewalkerPages.compose(lcd, {
    kind = "social",
    sprite = sprite,
    feeling = 2,
    upper = "name",
    name = "LEAF",
    lowerMessage = 50,
    uiFrame = 0,
  })
  -- The treasure icon overlaps the sprite's lower-left on terminal
  -- frames (the firmware draws it after the sprite too, and its
  -- unaligned blit clears its page band); the rows above still
  -- carry the sprite.
  for ry = 0, 11 do
    for rx = 0, 31 do
      local expected = string.byte(sprite.pixels, ry * 32 + rx + 1)
      Assert.equal(pixel(social, 32 + rx, 4 + ry), expected, "the social sprite at +" .. rx .. ",+" .. ry)
    end
  end
  assertRasterAt(social, PokewalkerArt.rasters["feeling.2"], 4, 4, "the social feeling")
  local terminal = PokewalkerPages.compose(lcd, {
    kind = "social",
    sprite = sprite,
    feeling = 2,
    treasure = true,
    lowerMessage = 24,
    uiFrame = 0,
  })
  assertRasterAt(terminal, catalogRaster("treasure"), 20, 20, "the 8x8 social treasure sits at (20,20)")
  for y = 28, 43 do
    for x = 28, 51 do
      Assert.equal(pixel(terminal, x, y), 0, "the treasure does not spill past its 8x8 icon at " .. x .. "," .. y)
    end
  end
  local home = PokewalkerPages.compose(lcd, homePage({ feeling = 3 }))
  assertRasterAt(home, PokewalkerArt.rasters["feeling.3"], 4, 4, "the home offer feeling")
end

-- Each social record draws its upper strip and lower cartridge message
-- with the firmware's frames, borders, and blinking continuation prompt.
function T.social_records_use_cartridge_messages_and_name_frames()
  local lcd = newLcd()
  local function expectedPage(draw)
    local expected = newLcd()
    expected:clear()
    draw(expected)
    return expected:frame()
  end
  local nameOnly = expectedPage(function(expected)
    expected:nameFrame(false)
    expected:name(0, 32, "LEAF", 80, PokewalkerLcd.BORDER_TOP + PokewalkerLcd.BORDER_LEFT)
    expected:message(48, 50, PokewalkerLcd.BORDER_BOTTOM + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT, true, 0)
  end)
  Assert.equal(
    PokewalkerPages.compose(lcd, {
      kind = "social",
      upper = "name",
      name = "LEAF",
      lowerMessage = 50,
      uiFrame = 0,
    }),
    nameOnly,
    "a named offer draws the 80-wide name frame over a side-bordered lower message"
  )
  local reveal = expectedPage(function(expected)
    expected:message(
      48,
      63,
      PokewalkerLcd.BORDER_TOP + PokewalkerLcd.BORDER_BOTTOM + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT,
      true,
      2
    )
  end)
  Assert.equal(
    PokewalkerPages.compose(lcd, { kind = "social", lowerMessage = 63, uiFrame = 2 }),
    reveal,
    "a record without an upper strip boxes the whole lower message"
  )
  local item = expectedPage(function(expected)
    expected:name(
      0,
      32,
      "POTION",
      96,
      PokewalkerLcd.BORDER_TOP + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT
    )
    expected:message(48, 24, PokewalkerLcd.BORDER_BOTTOM + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT, true, 0)
  end)
  Assert.equal(
    PokewalkerPages.compose(lcd, {
      kind = "social",
      upper = "item",
      itemName = "POTION",
      lowerMessage = 24,
      uiFrame = 0,
    }),
    item,
    "the item reveal draws its 96-wide strip over the side-bordered lower message"
  )
  local watts = expectedPage(function(expected)
    expected:nameFrame(false)
    expected:fillRect(1, 40, 94, 8, 0)
    expected:decimal(10, 32, 10)
    expected:blit(18, 32, expected:raster("watts"))
    expected:message(48, 24, PokewalkerLcd.BORDER_BOTTOM + PokewalkerLcd.BORDER_LEFT + PokewalkerLcd.BORDER_RIGHT, true, 0)
  end)
  local wattsFrame = PokewalkerPages.compose(lcd, {
    kind = "social",
    upper = "watts",
    watts = 10,
    lowerMessage = 24,
    uiFrame = 0,
  })
  Assert.equal(wattsFrame, watts, "a Watts reveal right-aligns at x=10 inside its frame and icon")
  assertRasterAt(wattsFrame, catalogRaster("digit.0"), 10, 32, "the ones digit starts at x=10", true)
  assertRasterAt(wattsFrame, catalogRaster("digit.1"), 2, 32, "the tens digit stays visible at x=2", true)
  assertRasterAt(wattsFrame, catalogRaster("watts"), 18, 32, "the Watt icon sits beside the amount")
end

return { tests = T }
