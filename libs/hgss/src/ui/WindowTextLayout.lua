-- Pure window-local positioned text layout: converts one formatted
-- message token stream into positioned lines inside a fixed-width
-- native window, honouring the source printer controls that carry
-- spatial meaning. Line breaks advance one font line height;
-- CURSOR_X/CURSOR_Y pin the window-relative cursor absolutely;
-- ALN_CENTER/ALN_RIGHT align each line inside the window width;
-- EOS is terminal. Every other control token rides its line at zero
-- width so glyph colour and style semantics survive untouched. The
-- print origin (opts.x/opts.y) is the native AddTextPrinter origin
-- inside the window; returned line x/y are window-local coordinates
-- that already include that origin, ready for the caller to offset
-- by the window's own pane origin.

local FieldMessageText = require("libs.assets.src.field.FieldMessageText")

---@class WindowTextLayout
local WindowTextLayout = {}

---@class WindowTextLayout.Line
---@field tokens MessageToken[]
---@field width number measured glyph advance of the line
---@field x number window-local line origin x
---@field y number window-local line origin y

---@param token MessageToken
---@param fontDef FieldFontDef
---@return number
local function glyphWidth(token, fontDef)
  local glyph = fontDef.glyphs[token.code] or fontDef.glyphs[0]
  assert(glyph ~= nil, "window text layout needs a fallback glyph")
  return glyph.advance + (fontDef.letterSpacing or 0)
end

-- Lays out one formatted token stream for one native window print.
---@param tokens MessageToken[]
---@param fontDef FieldFontDef generated font definition carrying glyphs and line height
---@param opts { width: integer, x?: number, y?: number } window width and print origin inside it
---@return WindowTextLayout.Line[]
function WindowTextLayout.layout(tokens, fontDef, opts)
  assert(type(tokens) == "table", "window text layout requires a token stream")
  assert(
    type(fontDef) == "table" and type(fontDef.glyphs) == "table",
    "window text layout requires its font definition"
  )
  assert(type(opts) == "table", "window text layout requires its window")
  local width = assert(opts.width, "window text layout requires the window width")
  assert(type(width) == "number" and width > 0, "window text layout width must be positive")
  local printX = opts.x or 0
  local y = opts.y or 0
  local lineHeight = fontDef.lineHeight or 16
  assert(type(lineHeight) == "number" and lineHeight > 0, "window text layout requires a positive line height")

  local lines = {}
  local current = {}
  local currentWidth = 0
  local hasGlyph = false
  local align = "left"
  local pinnedX = nil

  local function flush()
    if #current == 0 then
      return
    end
    local x
    if pinnedX ~= nil then
      x = pinnedX
    elseif align == "center" then
      x = math.floor((width - currentWidth) / 2)
    elseif align == "right" then
      x = width - currentWidth
    else
      x = printX
    end
    lines[#lines + 1] = { tokens = current, width = currentWidth, x = x, y = y }
    current = {}
    currentWidth = 0
    hasGlyph = false
    pinnedX = nil
  end

  for _, token in ipairs(tokens) do
    if token.kind == "eos" then
      flush()
      break
    elseif token.kind == "line_break" then
      flush()
      y = y + lineHeight
    elseif token.kind == "glyph" then
      current[#current + 1] = token
      currentWidth = currentWidth + glyphWidth(token, fontDef)
      hasGlyph = true
    elseif token.control == FieldMessageText.ALN_CENTER then
      align = "center"
      current[#current + 1] = token
    elseif token.control == FieldMessageText.ALN_RIGHT then
      align = "right"
      current[#current + 1] = token
    elseif token.control == FieldMessageText.CURSOR_X then
      local pin = assert(token.args and token.args[1], "CURSOR_X carries its window-relative x")
      if hasGlyph then
        flush()
      end
      pinnedX = pin
      current[#current + 1] = token
    elseif token.control == FieldMessageText.CURSOR_Y then
      local pin = assert(token.args and token.args[1], "CURSOR_Y carries its window-relative y")
      if hasGlyph then
        flush()
      end
      y = pin
      current[#current + 1] = token
    else
      current[#current + 1] = token
    end
  end
  flush()
  return lines
end

return WindowTextLayout
