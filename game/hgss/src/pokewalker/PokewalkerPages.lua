-- Pure composition of the Pokewalker's LCD pages (home, menu, text,
-- course picker, and a notice over an activity frame) over the
-- PokewalkerLcd compositor and the product-authored art. Pages are
-- plain data; composing one clears the compositor and returns its
-- 96x64 index frame.

local PokewalkerArt = require("game.hgss.src.pokewalker.PokewalkerArt")
local PokewalkerLcd = require("game.hgss.src.pokewalker.PokewalkerLcd")

---@alias PokewalkerRaster { width: integer, height: integer, pixels: string }

---@class PokewalkerHomePage
---@field kind "home"
---@field motif PokewalkerRaster? course picture; the empty scene when absent
---@field companion PokewalkerRaster? walking companion frame
---@field steps integer?
---@field alert boolean

---@class PokewalkerMenuPage
---@field kind "menu"
---@field item "radar"|"dowsing"|"card"|"items"|"status"
---@field watts integer
---@field alert boolean

---@class PokewalkerTextPage
---@field kind "text"
---@field message integer? cartridge message raster drawn on the first row, above the lines
---@field lines string[] the rows left after the message row; at most three with choices, four without
---@field choices string[]? side by side on the last row
---@field cursor integer? selected choice
---@field alert boolean? status alert at the top-right corner
---@field pages { index: integer, count: integer }? body page marks down the right edge

---@class PokewalkerCoursePage
---@field kind "course"
---@field motif PokewalkerRaster?
---@field name string
---@field index integer
---@field count integer

---@class PokewalkerNoticePage
---@field kind "notice"
---@field frame string 96x64 index frame the notice covers
---@field line string drawn framed on the bottom row

---@alias PokewalkerPage PokewalkerHomePage|PokewalkerMenuPage|PokewalkerTextPage|PokewalkerCoursePage|PokewalkerNoticePage

local M = {}

local WIDTH = 96
local ROW_HEIGHT = 16
local CHOICE_Y = 48
local CURSOR_INSET = 8
local CURSOR_DROP = 4
local NO_BORDERS = 0
local ALL_BORDERS = PokewalkerLcd.BORDER_TOP
  + PokewalkerLcd.BORDER_BOTTOM
  + PokewalkerLcd.BORDER_LEFT
  + PokewalkerLcd.BORDER_RIGHT

local PAGE_MARK_X, PAGE_MARK_STEP = 93, 4
local MOTIF_X, COMPANION_X, SCENE_Y = 4, 60, 6
local GROUND_Y = 30
local STEPS_X, STEPS_Y = 88, 40
local HOME_ALERT_X, MENU_ALERT_X = 88, 80

local MENU_NAMES = { card = "CARD", items = "ITEMS", status = "STATUS" }
local MENU_WATTS_Y = 48
local MENU_WATTS_X, MENU_WATTS_DIGITS_X = 80, 72

local COURSE_MOTIF_X, COURSE_MOTIF_Y = 32, 8
local COURSE_NAME_Y, COURSE_HINT_Y = 32, 48

---@param lcd PokewalkerLcd
---@param page PokewalkerHomePage
local function composeHome(lcd, page)
  lcd:blit(MOTIF_X, SCENE_Y, page.motif or PokewalkerArt.rasters["home.empty"])
  if page.companion ~= nil then
    lcd:blit(COMPANION_X, SCENE_Y, page.companion)
  end
  lcd:fillRect(0, GROUND_Y, WIDTH, 1, 3)
  if page.steps ~= nil then
    lcd:decimal(STEPS_X, STEPS_Y, page.steps)
  end
  if page.alert then
    lcd:blit(HOME_ALERT_X, 0, PokewalkerArt.rasters["status.alert"])
  end
end

---@param lcd PokewalkerLcd
---@param page PokewalkerMenuPage
local function composeMenu(lcd, page)
  lcd:blit(0, 0, lcd:raster("cursor.left.0"))
  lcd:blit(WIDTH - 8, 0, lcd:raster("cursor.right.0"))
  if page.alert then
    lcd:blit(MENU_ALERT_X, 0, PokewalkerArt.rasters["status.alert"])
  end
  local item = page.item
  if item == "radar" or item == "dowsing" then
    lcd:blit(40, 8, lcd:raster("menu." .. item .. ".icon"))
    lcd:blit(8, 32, lcd:raster("menu." .. item .. ".label"))
  else
    local name = assert(MENU_NAMES[item], "unknown menu item " .. tostring(item))
    lcd:blit(40, 8, PokewalkerArt.rasters["menu." .. item .. ".icon"])
    lcd:name(8, 32, name, 80, NO_BORDERS)
  end
  lcd:decimal(MENU_WATTS_DIGITS_X, MENU_WATTS_Y, page.watts)
  lcd:blit(MENU_WATTS_X, MENU_WATTS_Y, lcd:raster("watts"))
end

---@param page PokewalkerTextPage
---@return integer? slot width of each choice
local function choiceWidth(page)
  if page.choices == nil then
    return nil
  end
  assert(#page.choices >= 1, "a text page with choices needs at least one")
  return math.floor(WIDTH / #page.choices)
end

---@param lcd PokewalkerLcd
---@param page PokewalkerTextPage
local function composeText(lcd, page)
  local choices = page.choices
  local slot = choiceWidth(page)
  local first = page.message ~= nil and 1 or 0
  assert(first + #page.lines <= (choices ~= nil and 3 or 4), "a text page has four rows including its choices")
  if page.message ~= nil then
    lcd:message(0, page.message, NO_BORDERS, false, 0)
  end
  for row, line in ipairs(page.lines) do
    lcd:name(0, (first + row - 1) * ROW_HEIGHT, line, WIDTH, NO_BORDERS)
  end
  if page.alert then
    lcd:blit(HOME_ALERT_X, 0, PokewalkerArt.rasters["status.alert"])
  end
  local marks = page.pages
  if marks ~= nil then
    -- One dot per body page on a cleared margin, the current one dark.
    lcd:fillRect(PAGE_MARK_X - 1, 0, WIDTH - PAGE_MARK_X + 1, marks.count * PAGE_MARK_STEP + 1, 0)
    for mark = 1, marks.count do
      lcd:fillRect(PAGE_MARK_X, 1 + (mark - 1) * PAGE_MARK_STEP, 2, 2, mark == marks.index and 3 or 1)
    end
  end
  if choices == nil or slot == nil then
    return
  end
  for index, choice in ipairs(choices) do
    local x = (index - 1) * slot
    lcd:name(x + CURSOR_INSET, CHOICE_Y, choice, slot - CURSOR_INSET, NO_BORDERS)
    if index == page.cursor then
      lcd:blit(x, CHOICE_Y + CURSOR_DROP, lcd:raster("cursor.right.0"))
    end
  end
end

---@param lcd PokewalkerLcd
---@param page PokewalkerCoursePage
local function composeCourse(lcd, page)
  assert(page.count >= 1 and page.index >= 1 and page.index <= page.count, "the course index is within its count")
  if page.count > 1 then
    lcd:blit(0, 0, lcd:raster("cursor.left.0"))
    lcd:blit(WIDTH - 8, 0, lcd:raster("cursor.right.0"))
  end
  if page.motif ~= nil then
    lcd:blit(COURSE_MOTIF_X, COURSE_MOTIF_Y, page.motif)
  end
  lcd:name(0, COURSE_NAME_Y, page.name, WIDTH, NO_BORDERS)
  lcd:name(0, COURSE_HINT_Y, "\226\151\143 GO", WIDTH, NO_BORDERS)
end

---@param lcd PokewalkerLcd
---@param page PokewalkerNoticePage
local function composeNotice(lcd, page)
  lcd:blit(0, 0, { width = WIDTH, height = 64, pixels = page.frame })
  lcd:name(0, CHOICE_Y, page.line, WIDTH, ALL_BORDERS)
end

local COMPOSERS = {
  home = composeHome,
  menu = composeMenu,
  text = composeText,
  course = composeCourse,
  notice = composeNotice,
}

---@param lcd PokewalkerLcd
---@param page PokewalkerPage
---@return string frame 6144 index bytes
function M.compose(lcd, page)
  local composer = assert(COMPOSERS[page.kind], "unknown LCD page kind " .. tostring(page.kind))
  lcd:clear()
  composer(lcd, page)
  return lcd:frame()
end

-- The LCD-pixel rectangle of one choice on a text page, for touch targets.
---@param page PokewalkerTextPage
---@param index integer
---@return { x: integer, y: integer, width: integer, height: integer }
function M.choiceRect(page, index)
  local slot = assert(choiceWidth(page), "only a page with choices has choice rectangles")
  assert(index >= 1 and index <= #page.choices, "the choice index is within the page")
  return { x = (index - 1) * slot, y = CHOICE_Y, width = slot, height = ROW_HEIGHT }
end

-- The LCD-pixel rectangle of the status alert icon, for its touch
-- target, or nil when the page draws none.
---@param page PokewalkerPage
---@return { x: integer, y: integer, width: integer, height: integer }?
function M.alertRect(page)
  if page.kind == "course" or page.kind == "notice" or not page.alert then
    return nil
  end
  local icon = PokewalkerArt.rasters["status.alert"]
  local x = page.kind == "menu" and MENU_ALERT_X or HOME_ALERT_X
  return { x = x, y = 0, width = icon.width, height = icon.height }
end

return M
