-- Pure LCD page composition over the synthetic walker LCD catalog: every
-- page kind fills a full legal frame, regions stay inside their bands,
-- and the authored art matches the compositor's raster contract.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")
local PokewalkerArt = require("game.hgss.src.pokewalker.PokewalkerArt")
local PokewalkerPages = require("game.hgss.src.pokewalker.PokewalkerPages")

local T = {}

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

local function rasterOf(width, height, value)
  return Fixture.lcdRaster(width, height, function(x, y)
    return (x + y + value) % 4
  end)
end

local function homePage(overrides)
  local page = {
    kind = "home",
    motif = rasterOf(32, 24, 1),
    companion = rasterOf(32, 24, 2),
    steps = 12345,
    alert = false,
  }
  for key, value in pairs(overrides or {}) do
    page[key] = value ~= false and value or nil
  end
  return page
end

local function textPage(lines, cursor)
  return { kind = "text", lines = lines, choices = { "YES", "NO" }, cursor = cursor or 1 }
end

function T.every_kind_composes_a_full_legal_frame()
  local lcd = newLcd()
  local pages = {
    homePage(),
    homePage({ motif = false, companion = false, steps = false, alert = true }),
    { kind = "menu", item = "radar", watts = 123, alert = false },
    { kind = "menu", item = "dowsing", watts = 0, alert = true },
    { kind = "menu", item = "card", watts = 9999, alert = false },
    { kind = "menu", item = "items", watts = 1, alert = false },
    { kind = "menu", item = "status", watts = 1, alert = true },
    { kind = "text", lines = { "HELLO", "WORLD" } },
    textPage({ "SEND BACK?" }),
    { kind = "course", motif = rasterOf(32, 24, 3), name = "COURSE 4", index = 2, count = 5 },
    { kind = "course", name = "COURSE 1", index = 1, count = 1 },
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
  local reused = PokewalkerPages.compose(lcd, textPage({ "ABC" }))
  Assert.equal(reused, PokewalkerPages.compose(newLcd(), textPage({ "ABC" })), "a page composes from a cleared frame")
end

function T.home_shows_the_companion_and_steps_in_their_bands()
  local lcd = newLcd()
  local with = PokewalkerPages.compose(lcd, homePage())
  local without = PokewalkerPages.compose(lcd, homePage({ companion = false }))
  Assert.isTrue(with ~= without, "a companion on the right changes the home page")
  local a = PokewalkerPages.compose(lcd, homePage({ steps = 12345 }))
  local b = PokewalkerPages.compose(lcd, homePage({ steps = 12346 }))
  local first, last = diffRows(a, b)
  Assert.notNil(first, "different steps differ")
  Assert.isTrue(first >= 40 and last <= 55, "steps differ only inside the digit band")
  local empty = PokewalkerPages.compose(lcd, homePage({ motif = false, companion = false, steps = false }))
  Assert.isTrue(empty ~= PokewalkerPages.compose(lcd, homePage({ motif = false, companion = false, steps = 0 })))
end

function T.home_alert_marks_the_top_right_corner()
  local lcd = newLcd()
  local quiet = PokewalkerPages.compose(lcd, homePage({ alert = false }))
  local alert = PokewalkerPages.compose(lcd, homePage({ alert = true }))
  local first, last = diffRows(quiet, alert)
  Assert.notNil(first, "the alert icon appears")
  Assert.isTrue(last <= 7, "the alert icon stays on the status row")
  for y = 0, 63 do
    for x = 0, 87 do
      Assert.equal(pixel(quiet, x, y), pixel(alert, x, y), "the alert touches only the top-right corner")
    end
  end
end

function T.alert_rect_covers_the_drawn_icon_on_every_page_that_shows_it()
  local lcd = newLcd()
  local pages = {
    homePage({ alert = true }),
    { kind = "menu", item = "card", watts = 0, alert = true },
    { kind = "text", lines = { "REWARD" }, choices = { "GO", "NO" }, cursor = 1, alert = true },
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
    for y = 0, 63 do
      for x = 0, 95 do
        if pixel(without, x, y) ~= pixel(with, x, y) then
          Assert.isTrue(
            x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height,
            page.kind .. " alert ink lies inside its rect"
          )
        end
      end
    end
  end
end

function T.menu_items_are_distinct_and_watts_stay_in_their_row()
  local lcd = newLcd()
  local seen = {}
  for _, item in ipairs({ "radar", "dowsing", "card", "items", "status" }) do
    local frame = PokewalkerPages.compose(lcd, { kind = "menu", item = item, watts = 5, alert = false })
    Assert.isNil(seen[frame], item .. " page is distinct")
    seen[frame] = true
  end
  local a = PokewalkerPages.compose(lcd, { kind = "menu", item = "card", watts = 5, alert = false })
  local b = PokewalkerPages.compose(lcd, { kind = "menu", item = "card", watts = 6, alert = false })
  local first, last = diffRows(a, b)
  Assert.isTrue(first >= 48 and last <= 63, "watts differ only in the watts row")
end

function T.text_clips_long_lines_without_bleeding_below()
  local lcd = newLcd()
  local long = string.rep("ABCDEFGHIJ", 4)
  local clipped = string.sub(long, 1, 16)
  local a = PokewalkerPages.compose(lcd, textPage({ long, "SECOND" }))
  local b = PokewalkerPages.compose(lcd, textPage({ clipped, "SECOND" }))
  Assert.equal(a, b, "text beyond the 96 pixel edge is clipped, not wrapped or bled")
  local short = PokewalkerPages.compose(lcd, textPage({ string.sub(long, 1, 10), "SECOND" }))
  local first, last = diffRows(a, short)
  Assert.isTrue(first >= 0 and last <= 15, "a longer first line changes only its own row")
end

function T.text_rows_are_bounded()
  local lcd = newLcd()
  Assert.throws(function()
    PokewalkerPages.compose(
      lcd,
      { kind = "text", lines = { "A", "B", "C", "D" }, choices = { "YES", "NO" }, cursor = 1 }
    )
  end, "choices leave three line rows")
  Assert.throws(function()
    PokewalkerPages.compose(lcd, { kind = "text", lines = { "A", "B", "C", "D", "E" } })
  end, "at most four rows")
  PokewalkerPages.compose(lcd, { kind = "text", lines = { "A", "B", "C", "D" } })
end

function T.choice_cursor_moves_between_disjoint_rects()
  local lcd = newLcd()
  local one = textPage({ "SEND BACK?" }, 1)
  local two = textPage({ "SEND BACK?" }, 2)
  local a = PokewalkerPages.compose(lcd, one)
  local b = PokewalkerPages.compose(lcd, two)
  Assert.isTrue(a ~= b, "the cursor marks the selected choice")
  local r1 = PokewalkerPages.choiceRect(one, 1)
  local r2 = PokewalkerPages.choiceRect(one, 2)
  for _, r in ipairs({ r1, r2 }) do
    Assert.isTrue(r.x >= 0 and r.y >= 0 and r.width > 0 and r.height > 0, "a choice rect is a real area")
    Assert.isTrue(r.x + r.width <= 96 and r.y + r.height <= 64, "a choice rect lies inside the LCD")
  end
  Assert.isTrue(r1.x + r1.width <= r2.x or r2.x + r2.width <= r1.x, "choice rects are disjoint")
  for y = 0, 63 do
    for x = 0, 95 do
      if pixel(a, x, y) ~= pixel(b, x, y) then
        local inside = false
        for _, r in ipairs({ r1, r2 }) do
          inside = inside or (x >= r.x and x < r.x + r.width and y >= r.y and y < r.y + r.height)
        end
        Assert.isTrue(inside, "cursor changes stay inside the choice rects")
      end
    end
  end
  local three = { kind = "text", lines = { "RECALL?" }, choices = { "A", "B", "C" }, cursor = 3 }
  local x = -1
  for index = 1, 3 do
    local r = PokewalkerPages.choiceRect(three, index)
    Assert.isTrue(r.x > x and r.x + r.width <= 96, "three choices tile left to right")
    x = r.x + r.width - 1
  end
end

function T.course_cycle_arrows_appear_only_with_alternatives()
  local lcd = newLcd()
  local solo = PokewalkerPages.compose(lcd, { kind = "course", name = "COURSE 1", index = 1, count = 1 })
  local many = PokewalkerPages.compose(lcd, { kind = "course", name = "COURSE 1", index = 1, count = 3 })
  Assert.isTrue(solo ~= many, "the cycle arrows show when there is a choice")
  local first, last = diffRows(solo, many)
  Assert.isTrue(last <= 7, "the arrows sit on the top row")
  Assert.notNil(first)
end

function T.long_course_names_and_choice_labels_stay_in_their_bands()
  local lcd = newLcd()
  local long = string.rep("WONDERFUL COURSE ", 4)
  local first, last = diffRows(
    PokewalkerPages.compose(lcd, { kind = "course", name = long, index = 1, count = 1 }),
    PokewalkerPages.compose(lcd, { kind = "course", name = "A", index = 1, count = 1 })
  )
  Assert.isTrue(first >= 32 and last <= 47, "a long course name stays inside its name band")
  local page = { kind = "text", lines = { "RETURN HOME?" }, choices = { "A", "B", "C" }, cursor = 3 }
  local longPage = { kind = "text", lines = page.lines, choices = { "LASTKNOWNSTEPS", "B", "C" }, cursor = 3 }
  local short = PokewalkerPages.compose(lcd, page)
  local wide = PokewalkerPages.compose(lcd, longPage)
  local rect = PokewalkerPages.choiceRect(longPage, 1)
  for y = 0, 63 do
    for x = 0, 95 do
      if pixel(short, x, y) ~= pixel(wide, x, y) then
        Assert.isTrue(
          x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height,
          "a long choice label stays inside its choice rect"
        )
      end
    end
  end
end

function T.a_message_row_draws_the_cartridge_raster_above_the_lines()
  local lcd = newLcd()
  local plain = { kind = "text", lines = { "", "POTION" }, choices = { "NO", "GO" }, cursor = 2 }
  local titled = { kind = "text", message = 66, lines = { "POTION" }, choices = { "NO", "GO" }, cursor = 2 }
  local first, last = diffRows(PokewalkerPages.compose(lcd, plain), PokewalkerPages.compose(lcd, titled))
  Assert.notNil(first, "the message raster is drawn")
  Assert.isTrue(first >= 0 and last <= 15, "the message raster fills only the first row; the lines follow it")
  Assert.throws(function()
    PokewalkerPages.compose(lcd, { kind = "text", message = 66, lines = { "A", "B", "C" }, choices = { "NO" } })
  end, "the message row counts against the page rows")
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
    ["menu.card.icon"] = { 16, 16 },
    ["menu.items.icon"] = { 16, 16 },
    ["menu.status.icon"] = { 16, 16 },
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

return { tests = T }
