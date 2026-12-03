-- The single native sentence geometry behind the word editor: mode 0
-- reserves one centered field, mode 1 reserves two fixed fields, and mode
-- 2 reserves one field per template substitution at the source pen
-- positions. The controller owns when the layout is recomputed; the
-- renderer draws the same immutable value. Word identities never reshape
-- geometry. Pure: no love, no catalog mutation, no saves.

local EasyChatLayout = {}

EasyChatLayout.WINDOW = { x = 24, y = 8, width = 216, height = 32 }
EasyChatLayout.LINE_HEIGHT = 16
EasyChatLayout.SLOT_ADVANCE = 100
EasyChatLayout.SLOT_SIZE = { width = 96, height = 16 }

-- Fixed single-mode anchors (src/application/easy_chat_app_panels.c
-- sentence window and slot geometry): the window origin plus the local
-- slot centers carried beside each field.
local SINGLE_CENTER = { x = 104, y = 16 }
local PAIR_CENTERS = { { x = 48, y = 16 }, { x = 160, y = 16 } }

---@param _ integer? ignored advance query
---@return number zero advance
local function zeroAdvance(_)
  return 0
end

---@param metrics table<string, unknown>? graphics-free advance facts
---@return fun(code: integer): number advance
---@return number letterSpacing
local function advanceOf(metrics)
  if type(metrics) ~= "table" then
    return zeroAdvance, 0
  end
  local glyphWidth = metrics.glyphWidth
  local advance
  if type(glyphWidth) == "function" then
    advance = glyphWidth
  else
    advance = zeroAdvance
  end
  local letterSpacing = metrics.letterSpacing
  if type(letterSpacing) ~= "number" then
    letterSpacing = 0
  end
  return advance, letterSpacing
end

---@param x number window-local pen position
---@param y number window-local pen position
---@param slots table<integer, table<string, unknown>>
local function reserveSlot(x, y, slots)
  slots[#slots + 1] = {
    -- Source slot geometry: each substitution reserves a 96x16 field at
    -- the pen plus a 2px inset, and the cursor anchors at the source
    -- GetSlotCursorPos (center plus half the window origin).
    rect = { x = 24 + x + 2, y = 8 + y, width = 96, height = 16 },
    cursor = { x = x + 50 + 24, y = y + 8 + 8 },
  }
end

---@param run table<string, unknown>? open literal run
---@param runs table<integer, table<string, unknown>>
local function flushRun(run, runs)
  if run ~= nil and #run.tokens > 0 then
    runs[#runs + 1] = run
  end
end

---@param template table<string, unknown> generated sentence template
---@param metrics table<string, unknown>? graphics-free advance facts
---@return table<string, unknown> immutable sentence layout in native coordinates
local function sentenceFromTemplate(template, metrics)
  assert(type(template) == "table", "sentence mode requires its template")
  local tokens = template.tokens
  assert(type(tokens) == "table", "sentence mode requires its template tokens")
  local advance, letterSpacing = advanceOf(metrics)
  local runs, slots = {}, {}
  local x, y = 0, 0
  local run = nil
  local substitutions = 0
  for _, token in ipairs(tokens) do
    assert(type(token) == "table", "sentence template tokens are records")
    local kind = token.kind
    if kind == "eos" then
      break
    elseif kind == "substitution" then
      flushRun(run, runs)
      run = nil
      reserveSlot(x, y, slots)
      substitutions = substitutions + 1
      x = x + EasyChatLayout.SLOT_ADVANCE
    elseif kind == "newline" or kind == "line_break" then
      flushRun(run, runs)
      run = nil
      x = 0
      y = y + EasyChatLayout.LINE_HEIGHT
    elseif kind == "glyph" then
      assert(type(token.code) == "number", "sentence literal glyphs carry their code")
      if run == nil then
        run = { tokens = {}, x = x, y = y }
      end
      run.tokens[#run.tokens + 1] = token
      x = x + advance(token.code) + letterSpacing
    else
      error("sentence template carries an unexpected control token " .. tostring(kind), 0)
    end
  end
  flushRun(run, runs)
  if type(template.wordCount) == "number" then
    assert(
      substitutions == template.wordCount,
      "sentence template bank "
        .. tostring(template.bank)
        .. " number "
        .. tostring(template.number)
        .. " reserves "
        .. substitutions
        .. " fields; expected "
        .. template.wordCount
    )
  end
  return {
    window = { x = 24, y = 8, width = 216, height = 32 },
    runs = runs,
    slots = slots,
    emptyCursor = { x = 128, y = 24 },
  }
end

-- Produces the native sentence layout for one mode: fixed fields for the
-- word modes, parsed literal runs and substitution slots for sentence
-- mode. Template is required in mode 2 and ignored otherwise; metrics
-- carries the Font1 advance facts (a missing advance measures zero).
---@param mode integer 0 single word, 1 pair, 2 sentence
---@param template table<string, unknown>? generated sentence template for mode 2
---@param metrics table<string, unknown>? graphics-free advance facts
---@return table<string, unknown> immutable sentence layout in native coordinates
function EasyChatLayout.sentence(mode, template, metrics)
  if mode == 0 then
    local rect = { x = 24 + SINGLE_CENTER.x - 48, y = 8 + SINGLE_CENTER.y - 8, width = 96, height = 16 }
    return {
      window = { x = 24, y = 8, width = 216, height = 32 },
      runs = {},
      slots = { { rect = rect, cursor = { x = SINGLE_CENTER.x + 24, y = SINGLE_CENTER.y + 8 } } },
      emptyCursor = { x = 128, y = 24 },
    }
  end
  if mode == 1 then
    local slots = {}
    for _, center in ipairs(PAIR_CENTERS) do
      slots[#slots + 1] = {
        rect = { x = 24 + center.x - 48, y = 8 + center.y - 8, width = 96, height = 16 },
        cursor = { x = center.x + 24, y = center.y + 8 },
      }
    end
    return {
      window = { x = 24, y = 8, width = 216, height = 32 },
      runs = {},
      slots = slots,
      emptyCursor = { x = 128, y = 24 },
    }
  end
  if mode == 2 then
    if type(template) ~= "table" then
      error("sentence mode requires its template", 0)
    end
    return sentenceFromTemplate(template, metrics)
  end
  error("the sentence geometry knows no mode " .. tostring(mode), 0)
end

return EasyChatLayout
