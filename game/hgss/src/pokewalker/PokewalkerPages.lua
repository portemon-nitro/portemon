-- Pure composition of the Pokewalker's LCD pages (home, pictogram menu,
-- text, walk inventory, course picker, and a notice over an activity
-- frame) over the PokewalkerLcd compositor and the product-authored
-- art, laid out at the accessory firmware's LCD positions. Pages are
-- plain data; composing one clears the compositor and returns its
-- 96x64 index frame. Blinking and bobbing elements follow the page's
-- UI frame, the firmware's quarter-second refresh counter.

local PokewalkerArt = require("game.hgss.src.pokewalker.PokewalkerArt")
local PokewalkerLcd = require("game.hgss.src.pokewalker.PokewalkerLcd")

---@alias PokewalkerRaster { width: integer, height: integer, pixels: string }

---@class PokewalkerHomePage
---@field kind "home"
---@field motif PokewalkerRaster? course background; the empty scene when absent
---@field companion PokewalkerRaster? 32x24 walk frame, already facing its way
---@field companionX integer left edge of the companion sprite
---@field large boolean drawn doubled (64x48) from the top, else 32x24 on the ground row
---@field steps integer? daily steps
---@field feeling integer? pending social offer bubble index 0..6
---@field caught integer carried catches (at most three)
---@field carried integer carried items (at most three)
---@field alert boolean
---@field uiFrame integer

---@alias PokewalkerMenuItem "radar"|"dowsing"|"connect"|"card"|"items"|"status"

---@class PokewalkerMenuPage
---@field kind "menu"
---@field items PokewalkerMenuItem[] drawn left to right on the arch
---@field selected integer
---@field watts integer balance
---@field cost integer? Watt fee of the selected item
---@field error integer|string|nil cartridge message id or walker-font line in the bottom panel
---@field alert boolean
---@field uiFrame integer

---@alias PokewalkerTextRow string|{ icon: string, text: string }

---@class PokewalkerTextPage
---@field kind "text"
---@field title string? header strip text
---@field message integer? cartridge message raster drawn as the header instead
---@field nav { left: ("return"|"left")?, right: boolean? }? page arrows on the header row
---@field rows PokewalkerTextRow[]? list rows under the header
---@field choices string[]? side by side on the row under the header
---@field cursor integer? selected choice
---@field box string[]? one or two lines in the bottom message box
---@field prompt boolean? the box blinks its next prompt
---@field alert boolean? status alert at the top-right corner
---@field backdrop PokewalkerPage? page composed under the box
---@field uiFrame integer

---@class PokewalkerSocialPage
---@field kind "social"
---@field sprite PokewalkerRaster? companion or generated mon sprite at the detail
---@field feeling integer? feeling bubble index 0..6
---@field treasure boolean draw the 8x8 treasure icon (terminal reward frames)
---@field upper ("name"|"item"|"watts")? upper strip selector; nil leaves it empty
---@field name string? upper strip: the companion or generated mon name
---@field itemName string? upper strip: the awarded item name
---@field watts integer? upper strip: the awarded Watt amount
---@field lowerMessage integer cartridge message id on the lower strip
---@field uiFrame integer

---@class PokewalkerItemsPage
---@field kind "items"
---@field held boolean? entry one is the held companion, before catches and items
---@field caught integer
---@field carried integer
---@field selected integer held first, then catches, then items
---@field name string the selected entry's name
---@field sprite PokewalkerRaster? selected held/catch entry's detail sprite
---@field alert boolean
---@field uiFrame integer

---@class PokewalkerCoursePage
---@field kind "course"
---@field motif PokewalkerRaster?
---@field name string
---@field index integer
---@field count integer
---@field uiFrame integer

---@class PokewalkerNoticePage
---@field kind "notice"
---@field frame string 96x64 index frame the notice covers
---@field line string drawn framed on the bottom row

---@alias PokewalkerPage PokewalkerHomePage|PokewalkerMenuPage|PokewalkerTextPage|PokewalkerItemsPage|PokewalkerSocialPage|PokewalkerCoursePage|PokewalkerNoticePage

---@alias PokewalkerRect { x: integer, y: integer, width: integer, height: integer }

local M = {}

local WIDTH, HEIGHT = 96, 64
local ROW = 16
local NO_BORDERS = 0
local TOP, BOTTOM = PokewalkerLcd.BORDER_TOP, PokewalkerLcd.BORDER_BOTTOM
local LEFT, RIGHT = PokewalkerLcd.BORDER_LEFT, PokewalkerLcd.BORDER_RIGHT
local ALL_BORDERS = TOP + BOTTOM + LEFT + RIGHT
-- Carry slots the home strip and the walk inventory draw.
local CARRY_SLOTS = 3

-- Header row: page arrows at either edge, the label strip between.
local LABEL_X, LABEL_WIDTH = 8, 80
local RIGHT_ARROW_X = 88
-- The status alert blinks like the firmware's low-battery mark: at the
-- top-left on home, the top-right elsewhere.
local HOME_ALERT_X, ALERT_X = 0, 88

local GROUND_Y = 24
local STEP_RULE_Y = 48
local STEPS_X = 88
local CAUGHT_X, CARRIED_X, CARRY_Y = 0, 24, 56

local MENU_LABELS = { connect = "CONNECT", card = "TRAINER CARD", items = "ITEMS", status = "STATUS" }
local ICON_STRIP_Y = 16
-- Icon tops inside the strip by distance from its nearer end.
local ICON_ARCH = { 8, 11, 13 }
local COST_X, COST_WATTS_X, SLASH_X = 8, 24, 40
local BALANCE_X, BALANCE_WATTS_X = 72, 80

local CHOICE_Y = ROW
local CURSOR_INSET, CURSOR_DROP = 8, 4

local SLOT_X, SLOT_STEP = 24, 8
local CAUGHT_SLOT_Y, CARRIED_SLOT_Y = 24, 40
local DETAIL_X, DETAIL_Y = 60, 24

local COURSE_MOTIF_X, COURSE_MOTIF_Y = 32, 16

---@param uiFrame integer
---@return integer the alternating arrow variant
local function variant(uiFrame)
  return uiFrame % 2
end

---@param uiFrame integer
---@return boolean the alert's on phase (one second on, one off)
local function alertShown(uiFrame)
  return math.floor(uiFrame / 4) % 2 == 0
end

-- Nearest-neighbour 2x enlargement.
---@param raster PokewalkerRaster
---@return PokewalkerRaster
local function doubled(raster)
  local rows = {}
  for y = 0, raster.height - 1 do
    local row = {}
    for x = 1, raster.width do
      local char = raster.pixels:sub(y * raster.width + x, y * raster.width + x)
      row[#row + 1] = char .. char
    end
    local line = table.concat(row)
    rows[#rows + 1] = line
    rows[#rows + 1] = line
  end
  return { width = raster.width * 2, height = raster.height * 2, pixels = table.concat(rows) }
end

-- Rasters copied into one detached cell, so overlapping parts are
-- composed off-frame and blitted once page aligned.
---@param width integer
---@param height integer
---@param parts { x: integer, y: integer, raster: PokewalkerRaster }[]
---@return PokewalkerRaster
local function cell(width, height, parts)
  local pixels = {}
  for index = 1, width * height do
    pixels[index] = 0
  end
  for _, part in ipairs(parts) do
    local raster = part.raster
    for y = 0, raster.height - 1 do
      for x = 0, raster.width - 1 do
        pixels[(part.y + y) * width + part.x + x + 1] = string.byte(raster.pixels, y * raster.width + x + 1)
      end
    end
  end
  local out = {}
  for index = 1, #pixels do
    out[index] = string.char(pixels[index])
  end
  return { width = width, height = height, pixels = table.concat(out) }
end

-- A walker-font label in the cartridge labels' style: the text
-- centred in a closed one-pixel frame, at the header's label strip.
---@param lcd PokewalkerLcd
---@param text string
local function drawLabel(lcd, text)
  local plain = lcd:strip(text, LABEL_WIDTH, NO_BORDERS)
  local last = 0
  for index = 1, #plain.pixels do
    if string.byte(plain.pixels, index) ~= 0 then
      last = math.max(last, (index - 1) % LABEL_WIDTH)
    end
  end
  -- Ink starts two columns in, at the strip's pen origin.
  local shift = math.max(0, math.floor((LABEL_WIDTH - 3 - last) / 2))
  local rows = {}
  for y = 0, ROW - 1 do
    rows[y + 1] = string.rep("\0", shift) .. plain.pixels:sub(y * LABEL_WIDTH + 1, (y + 1) * LABEL_WIDTH - shift)
  end
  lcd:blit(LABEL_X, 0, { width = LABEL_WIDTH, height = ROW, pixels = table.concat(rows) })
  lcd:fillRect(LABEL_X, 0, LABEL_WIDTH, 1, 3)
  lcd:fillRect(LABEL_X, ROW - 1, LABEL_WIDTH, 1, 3)
  lcd:fillRect(LABEL_X, 0, 1, ROW, 3)
  lcd:fillRect(LABEL_X + LABEL_WIDTH - 1, 0, 1, ROW, 3)
end

---@param lcd PokewalkerLcd
---@param page { alert: boolean?, uiFrame: integer }
---@param x integer
local function drawAlert(lcd, page, x)
  if page.alert and alertShown(page.uiFrame) then
    lcd:blit(x, 0, PokewalkerArt.rasters["status.alert"])
  end
end

---@param lcd PokewalkerLcd
---@param text string
---@param edgeFlags integer
---@param y integer
---@param prompt boolean
---@param uiFrame integer
local function boxLine(lcd, y, text, edgeFlags, prompt, uiFrame)
  lcd:framed(y, lcd:strip(text, WIDTH, NO_BORDERS), edgeFlags, prompt, uiFrame)
end

---@param lcd PokewalkerLcd
---@param page PokewalkerHomePage
local function composeHome(lcd, page)
  lcd:blit(0, GROUND_Y, page.motif or PokewalkerArt.rasters["home.empty"])
  local companion = page.companion
  if companion ~= nil then
    if page.large then
      lcd:blit(page.companionX, 0, doubled(companion))
    else
      lcd:blit(page.companionX, GROUND_Y, companion)
    end
  end
  lcd:fillRect(0, STEP_RULE_Y, WIDTH, 1, 3)
  lcd:fillRect(0, STEP_RULE_Y + 1, WIDTH, 7, 0)
  assert(page.caught <= CARRY_SLOTS and page.carried <= CARRY_SLOTS, "home shows at most three of each carry")
  for index = 1, page.caught do
    lcd:blit(CAUGHT_X + (index - 1) * SLOT_STEP, CARRY_Y, lcd:raster("ball"))
  end
  for index = 1, page.carried do
    lcd:blit(CARRIED_X + (index - 1) * SLOT_STEP, CARRY_Y, lcd:raster("treasure"))
  end
  if page.steps ~= nil then
    lcd:decimal(STEPS_X, STEP_RULE_Y, page.steps)
  end
  if page.feeling ~= nil then
    lcd:blit(4, 4, PokewalkerArt.rasters["feeling." .. page.feeling])
  end
  drawAlert(lcd, page, HOME_ALERT_X)
end

---@param lcd PokewalkerLcd
---@param item PokewalkerMenuItem
---@param part "icon"|"label"
---@return PokewalkerRaster
local function menuRaster(lcd, item, part)
  if item == "radar" or item == "dowsing" then
    return lcd:raster("menu." .. item .. "." .. part)
  end
  return PokewalkerArt.rasters["menu." .. item .. "." .. part]
end

---@param lcd PokewalkerLcd
---@param page PokewalkerMenuPage
local function composeMenu(lcd, page)
  local items = page.items
  local count = #items
  assert(count >= 1 and page.selected >= 1 and page.selected <= count, "the menu selects one of its items")
  local selected = items[page.selected]
  if selected == "radar" or selected == "dowsing" then
    lcd:blit(LABEL_X, 0, menuRaster(lcd, selected, "label"))
  else
    drawLabel(lcd, assert(MENU_LABELS[selected], "unknown menu item " .. selected))
  end
  lcd:blit(0, 0, PokewalkerArt.rasters["nav.left"])
  lcd:blit(RIGHT_ARROW_X, 0, PokewalkerArt.rasters["nav.right"])
  local left = math.floor((WIDTH - count * 16) / 2)
  for index, item in ipairs(items) do
    local top = ICON_ARCH[math.min(index - 1, count - index) + 1]
    local parts = { { x = 0, y = top, raster = menuRaster(lcd, item, "icon") } }
    if index == page.selected then
      parts[2] = { x = 4, y = top - 8, raster = lcd:raster("cursor.down." .. variant(page.uiFrame)) }
    end
    lcd:blit(left + (index - 1) * 16, ICON_STRIP_Y, cell(16, 32, parts))
  end
  local error = page.error
  if type(error) == "number" then
    lcd:message(STEP_RULE_Y, error, ALL_BORDERS, true, page.uiFrame)
  elseif type(error) == "string" then
    boxLine(lcd, STEP_RULE_Y, error, ALL_BORDERS, true, page.uiFrame)
  else
    if page.cost ~= nil then
      lcd:decimal(COST_X, STEP_RULE_Y, page.cost, true)
      lcd:blit(COST_WATTS_X, STEP_RULE_Y, lcd:raster("watts"))
      lcd:blit(SLASH_X, STEP_RULE_Y, PokewalkerArt.rasters.slash)
    end
    lcd:decimal(BALANCE_X, STEP_RULE_Y, page.watts, true)
    lcd:blit(BALANCE_WATTS_X, STEP_RULE_Y, lcd:raster("watts"))
  end
  drawAlert(lcd, page, ALERT_X)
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
---@param nav { left: ("return"|"left")?, right: boolean? }?
local function drawNav(lcd, nav)
  if nav == nil then
    return
  end
  if nav.left == "return" then
    lcd:blit(0, 0, lcd:raster("returnArrow"))
  elseif nav.left == "left" then
    lcd:blit(0, 0, PokewalkerArt.rasters["nav.left"])
  end
  if nav.right then
    lcd:blit(RIGHT_ARROW_X, 0, PokewalkerArt.rasters["nav.right"])
  end
end

local COMPOSERS

---@param lcd PokewalkerLcd
---@param page PokewalkerTextPage
local function composeText(lcd, page)
  local backdrop = page.backdrop
  if backdrop ~= nil then
    assert(backdrop.kind ~= "text" or backdrop.backdrop == nil, "a backdrop has no backdrop of its own")
    COMPOSERS[backdrop.kind](lcd, backdrop)
  end
  if page.message ~= nil then
    lcd:message(0, page.message, NO_BORDERS, false, 0)
  elseif page.title ~= nil then
    drawLabel(lcd, page.title)
  end
  drawNav(lcd, page.nav)
  local y = ROW
  local choices = page.choices
  local slot = choiceWidth(page)
  if choices ~= nil and slot ~= nil then
    for index, choice in ipairs(choices) do
      local x = (index - 1) * slot
      lcd:name(x + CURSOR_INSET, CHOICE_Y, choice, slot - CURSOR_INSET, NO_BORDERS)
      if index == page.cursor then
        lcd:blit(x, CHOICE_Y + CURSOR_DROP, lcd:raster("cursor.right." .. variant(page.uiFrame)))
      end
    end
    y = y + ROW
  end
  for _, row in ipairs(page.rows or {}) do
    if type(row) == "table" then
      lcd:blit(0, y, PokewalkerArt.rasters[row.icon])
      lcd:name(16, y, row.text, WIDTH - 16, NO_BORDERS)
    else
      lcd:name(0, y, row, WIDTH, NO_BORDERS)
    end
    y = y + ROW
  end
  local box = page.box or {}
  assert(#box <= 2, "the message box holds two lines")
  assert(y <= HEIGHT - #box * ROW, "the rows and the message box share the page")
  local prompt = page.prompt == true
  if #box == 1 then
    boxLine(lcd, STEP_RULE_Y, box[1], ALL_BORDERS, prompt, page.uiFrame)
  elseif #box == 2 then
    boxLine(lcd, STEP_RULE_Y - ROW, box[1], TOP + LEFT + RIGHT, false, page.uiFrame)
    boxLine(lcd, STEP_RULE_Y, box[2], BOTTOM + LEFT + RIGHT, prompt, page.uiFrame)
  end
  drawAlert(lcd, page, ALERT_X)
end

---@param lcd PokewalkerLcd
---@param page PokewalkerItemsPage
local function composeItems(lcd, page)
  local caught, carried = page.caught, page.carried
  assert(caught <= CARRY_SLOTS and carried <= CARRY_SLOTS, "the inventory holds at most three of each")
  local offset = page.held == true and 1 or 0
  assert(page.selected >= 1 and page.selected <= offset + caught + carried, "the inventory selects a carried entry")
  drawLabel(lcd, MENU_LABELS.items)
  local isHeld = offset == 1 and page.selected == 1
  local isCatch = not isHeld and page.selected - offset <= caught
  if isHeld or isCatch then
    if page.sprite ~= nil then
      lcd:blit(DETAIL_X, DETAIL_Y, page.sprite)
    end
    lcd:nameFrame(true)
    lcd:name(0, STEP_RULE_Y, page.name, LABEL_WIDTH, TOP + BOTTOM + LEFT)
  else
    lcd:blit(DETAIL_X, DETAIL_Y, PokewalkerArt.rasters["item.treasure"])
    lcd:name(0, STEP_RULE_Y, page.name, WIDTH, ALL_BORDERS)
  end
  if isHeld then
    lcd:blit(SLOT_X - 16, CAUGHT_SLOT_Y - 8, lcd:raster("cursor.down." .. variant(page.uiFrame)))
  else
    local slot = isCatch and page.selected - offset or page.selected - offset - caught
    local slotY = isCatch and CAUGHT_SLOT_Y or CARRIED_SLOT_Y
    lcd:blit(SLOT_X + (slot - 1) * SLOT_STEP, slotY - 8, lcd:raster("cursor.down." .. variant(page.uiFrame)))
  end
  lcd:blit(0, 0, lcd:raster("returnArrow"))
  if page.held == true then
    lcd:blit(SLOT_X - 16, CAUGHT_SLOT_Y, lcd:raster("ball"))
  end
  for index = 1, caught do
    lcd:blit(SLOT_X + (index - 1) * SLOT_STEP, CAUGHT_SLOT_Y, lcd:raster("ball"))
  end
  for index = 1, carried do
    lcd:blit(SLOT_X + (index - 1) * SLOT_STEP, CARRIED_SLOT_Y, lcd:raster("treasure"))
  end
  drawAlert(lcd, page, ALERT_X)
end

---@param lcd PokewalkerLcd
---@param page PokewalkerCoursePage
local function composeCourse(lcd, page)
  assert(page.count >= 1 and page.index >= 1 and page.index <= page.count, "the course index is within its count")
  drawLabel(lcd, "COURSE")
  if page.count > 1 then
    drawNav(lcd, { left = "left", right = true })
  end
  if page.motif ~= nil then
    lcd:blit(COURSE_MOTIF_X, COURSE_MOTIF_Y, page.motif)
  end
  boxLine(lcd, STEP_RULE_Y, page.name, ALL_BORDERS, true, page.uiFrame)
end

---@param lcd PokewalkerLcd
---@param page PokewalkerNoticePage
local function composeNotice(lcd, page)
  lcd:blit(0, 0, { width = WIDTH, height = HEIGHT, pixels = page.frame })
  lcd:name(0, STEP_RULE_Y, page.line, WIDTH, ALL_BORDERS)
end

-- The social reward sequence (SocialRender): sprite upper-centre,
-- feeling bubble top-left, the 8x8 treasure on terminal frames, one
-- upper strip (name, item, or Watts), and the blinking cartridge
-- lower message. A record with no upper strip boxes the whole message.
---@param lcd PokewalkerLcd
---@param page PokewalkerSocialPage
local function composeSocial(lcd, page)
  if page.sprite ~= nil then
    lcd:blit(32, 4, page.sprite)
  end
  if page.feeling ~= nil then
    lcd:blit(4, 4, PokewalkerArt.rasters["feeling." .. page.feeling])
  end
  if page.treasure == true then
    lcd:blit(20, 20, lcd:raster("treasure"))
  end
  if page.upper == "watts" then
    local watts = assert(page.watts, "a Watts reveal carries its amount")
    lcd:nameFrame(false)
    lcd:fillRect(1, 40, 94, 8, 0)
    lcd:decimal(10, 32, watts, false)
    lcd:blit(18, 32, lcd:raster("watts"))
  elseif page.upper == "item" then
    lcd:name(0, 32, assert(page.itemName, "an item reveal carries its name"), WIDTH, TOP + LEFT + RIGHT)
  elseif page.upper == "name" then
    lcd:nameFrame(false)
    lcd:name(0, 32, assert(page.name, "a named reveal carries its name"), LABEL_WIDTH, TOP + LEFT)
  end
  local edges = page.upper == nil and ALL_BORDERS or (BOTTOM + LEFT + RIGHT)
  lcd:message(STEP_RULE_Y, page.lowerMessage, edges, true, page.uiFrame)
end

COMPOSERS = {
  social = composeSocial,
  home = composeHome,
  menu = composeMenu,
  text = composeText,
  items = composeItems,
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
---@return PokewalkerRect
function M.choiceRect(page, index)
  local slot = assert(choiceWidth(page), "only a page with choices has choice rectangles")
  assert(index >= 1 and index <= #page.choices, "the choice index is within the page")
  return { x = (index - 1) * slot, y = CHOICE_Y, width = slot, height = ROW }
end

-- The LCD-pixel rectangle of the status alert icon, for its touch
-- target (steady while the icon blinks), or nil when the page draws
-- none.
---@param page PokewalkerPage
---@return PokewalkerRect?
function M.alertRect(page)
  if page.kind == "course" or page.kind == "notice" or not page.alert then
    return nil
  end
  local icon = PokewalkerArt.rasters["status.alert"]
  local x = page.kind == "home" and HOME_ALERT_X or ALERT_X
  return { x = x, y = 0, width = icon.width, height = icon.height }
end

return M
