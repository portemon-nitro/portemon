-- Decodes one staged battle message entry from the verified presentation
-- manifest into printable glyph text and its source printer controls.
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

local BattleStagedText = {}

-- render_text.c RenderText window controls, as charmap.txt spells them:
-- \r (0x25BC) waits, clears the window, and prints from its top; \f
-- (0x25BD) waits and scrolls one line, so the cursor keeps its row.
local CLEAR = "\r"
local SCROLL = "\f"

---@class BattleStagedText.PrinterControls
---@field controls table<integer, table<string, unknown>> ordered source printer controls
---@field glyphCount integer rendered glyph count under substitution

---@param manifest table<string, unknown> planning manifest with staged message entries
---@param key string semantic message key
---@param substitutions string[] values for source string-variable tokens
---@param printerControls BattleStagedText.PrinterControls? collect source pause/callback controls
---@return string printable source message: glyphs, line breaks, and mid-message window controls
function BattleStagedText.decode(manifest, key, substitutions, printerControls)
  local messages = assert(manifest.messages, "battle narration requires staged message entries")
  local entries = assert(messages.entries, "battle narration requires semantic message entries")
  local record = assert(entries[key], "battle narration message is staged: " .. key)
  local sourceTokens = record.tokens --[[@as table<integer, table<string, unknown>>]]
  -- A page/prompt break with nothing printable after it is the
  -- end-of-message wait-for-acknowledgement control the timeline
  -- already owns through its ackable/hold flow, so it stays dropped.
  -- An earlier break keeps its charmap escape (BattleStagedText.pages).
  local lastPrintable = 0
  for index, token in ipairs(sourceTokens) do
    if token.kind == "glyph" or token.kind == "substitution" or token.kind == "line_break" then
      lastPrintable = index
    end
  end
  local out = {}
  local substitutionIndex = 1
  for index, token in ipairs(sourceTokens) do
    if token.kind == "eos" then
      break
    elseif token.kind == "glyph" then
      out[#out + 1] = token.text
      if printerControls ~= nil then
        for _ in Utf8Glyphs.iter(token.text) do
          printerControls.glyphCount = printerControls.glyphCount + 1
        end
      end
    elseif token.kind == "line_break" then
      out[#out + 1] = "\n"
      if printerControls ~= nil then
        printerControls.glyphCount = printerControls.glyphCount + 1
      end
    elseif token.kind == "substitution" then
      local substitution = assert(substitutions[substitutionIndex], "source message substitution is supplied: " .. key)
      out[#out + 1] = substitution
      if printerControls ~= nil then
        for _ in Utf8Glyphs.iter(substitution) do
          printerControls.glyphCount = printerControls.glyphCount + 1
        end
      end
      substitutionIndex = substitutionIndex + 1
    elseif token.kind == "page_break" or token.kind == "prompt_break" then
      if index < lastPrintable then
        out[#out + 1] = token.kind == "prompt_break" and CLEAR or SCROLL
        if printerControls ~= nil then
          printerControls.glyphCount = printerControls.glyphCount + 1
        end
      end
    elseif printerControls ~= nil and token.kind == "pause" then
      printerControls.controls[#printerControls.controls + 1] = {
        glyphIndex = printerControls.glyphCount,
        kind = "pause",
        updates = assert(token.args and token.args[1], "pause tokens carry their update count"),
      }
    elseif printerControls ~= nil and token.kind == "printer_callback" then
      local callback = assert(token.args and token.args[1], "printer callbacks carry their source id")
      assert(callback >= 1 and callback <= 5, "printer callback ids are source-defined")
      printerControls.controls[#printerControls.controls + 1] = {
        glyphIndex = printerControls.glyphCount,
        kind = "callback",
        callback = callback,
        wait = callback == 1 or callback == 2,
      }
    end
    -- Style, pause, printer-callback, continuation, trailing
    -- page/prompt-break and focus tokens have no glyphs: narration
    -- paces itself on the timeline and the command child draws its
    -- own Yes/No choices.
  end
  assert(
    substitutionIndex == #substitutions + 1,
    "source message " .. key .. " consumes " .. (substitutionIndex - 1) .. " substitutions, got " .. #substitutions
  )
  return table.concat(out)
end

---@class BattleStagedText.Page
---@field text string window content once the page has printed
---@field carried integer leading glyphs already on screen when the page starts
---@field scrolled boolean the page enters by scrolling the previous one up a line

-- Splits decoded text into the message-window pages its source controls
-- print. Line breaks never page: the retail window only pages on its
-- clear/scroll controls. A scroll keeps every line below the first and
-- continues printing on the cursor's row.
---@param text string decoded staged message
---@return BattleStagedText.Page[] pages in print order, never empty
function BattleStagedText.pages(text)
  local pages = {}
  local carry = ""
  local scrolled = false
  local start = 1
  while true do
    local at = text:find("[\r\f]", start)
    local body = carry .. text:sub(start, at ~= nil and at - 1 or #text)
    local carried = 0
    for _ in Utf8Glyphs.iter(carry) do
      carried = carried + 1
    end
    pages[#pages + 1] = { text = body, carried = carried, scrolled = scrolled }
    if at == nil then
      return pages
    end
    carry = ""
    scrolled = text:sub(at, at) == SCROLL
    if scrolled then
      local newline = body:find("\n", 1, true)
      if newline ~= nil then
        carry = body:sub(newline + 1) .. "\n"
      end
    end
    start = at + 1
  end
end

-- The window a fully printed message leaves on screen: its final page.
---@param text string decoded staged message
---@return string final window content
function BattleStagedText.window(text)
  local pages = BattleStagedText.pages(text)
  return pages[#pages].text
end

return BattleStagedText
