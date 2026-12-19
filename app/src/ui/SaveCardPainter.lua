-- Product save-card paint shared by the startup Main Menu and the
-- standalone Pokewalker picker: the skinned card, its heading, and a
-- centered block of label/value rows or a wrapped error, plus the picker's
-- message card and walker LCD thumbnail, all in logical units under the
-- caller's single presentation transform.

local ProductMenuSkin = require("app.src.ui.ProductMenuSkin")

local SaveCardPainter = {}

local CARD_INSET = 10
-- Centered profile-block share of the card body width.
local PROFILE_BLOCK_WIDTH_FRACTION = 0.62
local ROW_GAP = 8
-- Generated font defs carry their ROM line advance (font-0: 16). Headless
-- text doubles carry no fontDef, so fall back to that same advance.
local FALLBACK_LINE_HEIGHT = 16
-- A lone error starts this far below the heading top.
local ERROR_OFFSET = 20
local THUMBNAIL_BEZEL = { 0x1D / 255, 0x1E / 255, 0x21 / 255, 1 }
local THUMBNAIL_BORDER = 2

---@class SaveCardPainter.Row
---@field label string
---@field value string? right-aligned to the block edge when present

---@class SaveCardPainter.Rows
---@field heading string
---@field error string? drawn after the rows in the error role, wrapped to the body
---@field [integer] SaveCardPainter.Row

---@param text table<string, function>
---@param value string
---@param width number
---@return string[] value split on spaces into lines no wider than width (a lone long word keeps its line)
local function wrap(text, value, width)
  local lines = {}
  local line = nil
  for word in value:gmatch("%S+") do
    local candidate = line == nil and word or line .. " " .. word
    if line ~= nil and text:textWidth(candidate) > width then
      lines[#lines + 1] = line
      line = word
    else
      line = candidate
    end
  end
  lines[#lines + 1] = line
  return lines
end

-- The widest label/value row of one card, measured in the generated
-- font; a list passes its cards' maximum to draw so their row blocks align.
---@param text table<string, function>
---@param rows SaveCardPainter.Rows
---@return number
function SaveCardPainter.rowWidth(text, rows)
  local widest = 0
  for _, row in ipairs(rows) do
    local width = text:textWidth(row.label)
    if row.value ~= nil then
      width = width + ROW_GAP + text:textWidth(row.value)
    end
    widest = math.max(widest, width)
  end
  return widest
end

---@param graphics love.graphics
---@param text table<string, function> the field text renderer (palette drawing and measure)
---@param skin ProductMenuSkin
---@param card { button: table<string, unknown>, body: { x: number, y: number, width: number, height: number } } the resolved card button and its row body
---@param rows SaveCardPainter.Rows
---@param state { focused: boolean, enabled: boolean }
---@param rowWidth number? a list-wide minimum row width (see rowWidth)
function SaveCardPainter.draw(graphics, text, skin, card, rows, state, rowWidth)
  ProductMenuSkin.drawCard(graphics, skin, card.button, "normal", state.focused, not state.enabled)
  local frame = card.button.rect --[[@as { x: number, y: number, width: number, height: number }]]
  local body = card.body
  local shapedText = text --[[@as { fontDef: FieldFontDef|nil }]]
  local lineHeight = (shapedText.fontDef and shapedText.fontDef.lineHeight) or FALLBACK_LINE_HEIGHT
  local headingY = frame.y + CARD_INSET
  ProductMenuSkin.drawText(graphics, text, skin, "normal", rows.heading, frame.x + CARD_INSET, headingY)

  local widest = math.max(SaveCardPainter.rowWidth(text, rows), rowWidth or 0)
  local blockWidth = math.min(body.width - CARD_INSET * 2, math.max(body.width * PROFILE_BLOCK_WIDTH_FRACTION, widest))
  local blockLeft = body.x + (body.width - blockWidth) / 2
  local blockRight = blockLeft + blockWidth

  if #rows == 0 then
    if rows.error ~= nil then
      local errorX = frame.x + CARD_INSET
      for index, line in ipairs(wrap(text, rows.error, body.x + body.width - CARD_INSET - errorX)) do
        ProductMenuSkin.drawText(
          graphics,
          text,
          skin,
          "error",
          line,
          errorX,
          headingY + ERROR_OFFSET + (index - 1) * lineHeight
        )
      end
    end
    return
  end
  -- The area between the heading and the bottom inset splits into equal
  -- bands, one per row and error line, each vertically centered on the
  -- font line advance.
  local lines = {}
  for _, row in ipairs(rows) do
    lines[#lines + 1] = row
  end
  if rows.error ~= nil then
    for _, line in ipairs(wrap(text, rows.error, body.x + body.width - CARD_INSET - blockLeft)) do
      lines[#lines + 1] = { label = line, error = true }
    end
  end
  local regionTop = headingY + lineHeight
  local regionBottom = body.y + body.height - CARD_INSET
  local bandHeight = (regionBottom - regionTop) / #lines
  for index, line in ipairs(lines) do
    local y = regionTop + (index - 1) * bandHeight + (bandHeight - lineHeight) / 2
    ProductMenuSkin.drawText(graphics, text, skin, line.error and "error" or "information", line.label, blockLeft, y)
    if line.value ~= nil then
      local valueWidth = text:textWidth(line.value)
      ProductMenuSkin.drawText(graphics, text, skin, "information", line.value, blockRight - valueWidth, y)
    end
  end
end

---@param text table<string, function>|nil
---@return number
function SaveCardPainter.lineHeight(text)
  local shapedText = text --[[@as { fontDef: FieldFontDef|nil }|nil]]
  return (shapedText and shapedText.fontDef and shapedText.fontDef.lineHeight) or FALLBACK_LINE_HEIGHT
end

---@param text table<string, function>|nil
---@param message string
---@param width number
---@return string[]
function SaveCardPainter.noticeLines(text, message, width)
  if text ~= nil and type(text.textWidth) == "function" then
    return wrap(text, message, width)
  end
  local approximated = {}
  local lineWidth = math.max(1, math.floor(width / 7))
  local line = nil
  for word in message:gmatch("%S+") do
    local candidate = line == nil and word or line .. " " .. word
    if line ~= nil and #candidate > lineWidth then
      approximated[#approximated + 1] = line
      line = word
    else
      line = candidate
    end
  end
  if line ~= nil then
    approximated[#approximated + 1] = line
  end
  return approximated
end

-- A message card: the skinned card chrome with the message wrapped in the
-- error role from its top-left inset, clipped to the fitted line budget.
---@param graphics love.graphics
---@param text table<string, function>
---@param skin ProductMenuSkin
---@param button table<string, unknown> the card button resolved from its layout rectangle
---@param message string
function SaveCardPainter.drawNotice(graphics, text, skin, button, message)
  ProductMenuSkin.drawCard(graphics, skin, button, "normal", false, false)
  local rect = button.rect --[[@as { x: number, y: number, width: number, height: number }]]
  local lineHeight = SaveCardPainter.lineHeight(text)
  local x = rect.x + CARD_INSET
  local maxWidth = rect.width - CARD_INSET * 2
  local maxLines = math.max(1, math.floor((rect.height - 12) / lineHeight))
  local lines = SaveCardPainter.noticeLines(text, message, maxWidth)
  local used = math.min(#lines, maxLines)
  for index = 1, used do
    local line = lines[index]
    if index == used and #lines > maxLines and type(text.textWidth) == "function" then
      local trimmed = line
      while #trimmed > 1 and text:textWidth(trimmed .. "...") > maxWidth do
        trimmed = trimmed:sub(1, #trimmed - 1)
      end
      line = trimmed .. "..."
    end
    ProductMenuSkin.drawText(graphics, text, skin, "error", line, x, rect.y + 6 + (index - 1) * lineHeight)
  end
end

-- One walker LCD frame at 1x inside a black bezel: the image is the
-- 32x24 LCD raster (its shade-0 pixels are the LCD face), centered in
-- rect with a two-unit border.
---@param graphics love.graphics
---@param image love.Image
---@param rect { x: number, y: number, width: number, height: number }
function SaveCardPainter.drawThumbnail(graphics, image, rect)
  graphics.setColor(THUMBNAIL_BEZEL[1], THUMBNAIL_BEZEL[2], THUMBNAIL_BEZEL[3], THUMBNAIL_BEZEL[4])
  graphics.rectangle("fill", rect.x, rect.y, rect.width, rect.height, 3, 3)
  graphics.setColor(1, 1, 1, 1)
  graphics.draw(image, rect.x + THUMBNAIL_BORDER, rect.y + THUMBNAIL_BORDER)
end

return SaveCardPainter
