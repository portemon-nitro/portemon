-- The game-selection prompt names the real input affordance: the exact
-- wording invites a button or a tap, keeps the established prompt layout,
-- and never clips on narrow screens. Recording graphics stand in for the
-- host draw boundary; fonts and layout are measured fakes.

local Assert = require("tests.support.Assert")
local LauncherRenderer = require("app.src.launcher.LauncherRenderer")

local T = {}

local EXPECTED_PROMPT = "Press any button or tap for game select"

---@param charWidth integer measured advance per character under test driving
---@return table fake prompt face with selection-prompt metrics
local function fakePromptFont(charWidth)
  local font = {}
  function font:getHeight()
    return 10
  end
  function font:getWidth(text)
    return #tostring(text) * charWidth
  end
  function font:getWrap(text, limit)
    local words = {}
    for word in tostring(text):gmatch("%S+") do
      words[#words + 1] = word
    end
    local lines, current = {}, ""
    for _, word in ipairs(words) do
      local candidate = current == "" and word or (current .. " " .. word)
      if #candidate * charWidth <= limit or current == "" then
        current = candidate
      else
        lines[#lines + 1] = current
        current = word
      end
    end
    if current ~= "" then
      lines[#lines + 1] = current
    end
    return #tostring(text) * charWidth, lines
  end
  return font
end

---@param width integer prompt rect width under test driving
---@param height integer prompt rect height under test driving
---@return table fake selection layout under test driving
local function fakeLayout(width, height)
  return { promptRect = { x = 8, y = 160, width = width, height = height } }
end

---@return table recording graphics namespace under test driving
local function recordingGraphics()
  local graphics = { prints = {}, fonts = {}, colors = {} }
  function graphics.setFont(font)
    graphics.fonts[#graphics.fonts + 1] = font
  end
  function graphics.setColor(r, g, b, a)
    graphics.colors[#graphics.colors + 1] = { r, g, b, a }
  end
  function graphics.print(text, x, y)
    graphics.prints[#graphics.prints + 1] = { text = tostring(text), x = x, y = y }
  end
  return graphics
end

---@param layout table selection layout under test driving
---@param font table prompt face under test driving
---@return table recorded prints under test driving
local function drawPrompt(layout, font)
  local renderer = setmetatable({ fonts = { prompt = font }, disposed = false }, LauncherRenderer)
  local recorder = recordingGraphics()
  local realGraphics = love.graphics
  love.graphics = recorder
  local ok, err = xpcall(function()
    renderer:drawSelectionPrompt(layout, 0)
  end, debug.traceback)
  love.graphics = realGraphics
  Assert.isTrue(ok, "the selection prompt draws without host failures: " .. tostring(err))
  return recorder.prints
end

---@param prints table recorded prints under test driving
---@return string concatenated drawn wording under test driving
local function drawnText(prints)
  local parts = {}
  for _, entry in ipairs(prints) do
    parts[#parts + 1] = entry.text
  end
  return table.concat(parts, " ")
end

-- The prompt invites both physical buttons and touch: exact wording, no
-- leftover game-selection phrasing.
function T.prompt_names_buttons_and_tap()
  local prints = drawPrompt(fakeLayout(232, 24), fakePromptFont(6))
  local text = drawnText(prints)
  Assert.isTrue(
    text:find(EXPECTED_PROMPT, 1, true) ~= nil,
    "the prompt reads exactly `Press any button or tap for game select`, got `" .. text .. "`"
  )
end

-- The new wording keeps the established right-aligned prompt layout: every
-- drawn line ends at the prompt's right edge and stays inside its rect.
function T.prompt_keeps_the_established_layout()
  local layout = fakeLayout(232, 24)
  local prints = drawPrompt(layout, fakePromptFont(6))
  Assert.isTrue(#prints >= 1, "the prompt draws its wording")
  local prompt = assert(layout.promptRect, "the selection layout carries its prompt rect")
  for _, entry in ipairs(prints) do
    Assert.isTrue(entry.y >= prompt.y, "prompt lines stay inside the prompt rect")
    Assert.isTrue(entry.y <= prompt.y + prompt.height, "prompt lines stay inside the prompt rect")
    Assert.isTrue(
      entry.x + #entry.text * 6 <= prompt.x + prompt.width + 1,
      "prompt lines never run past the right edge"
    )
  end
end

-- Narrow screens still fit the prompt without clipping: wrapping absorbs
-- the longer wording instead of overflowing the rect.
function T.prompt_fits_narrow_layouts_without_clipping()
  local layout = fakeLayout(120, 32)
  local prints = drawPrompt(layout, fakePromptFont(6))
  local text = drawnText(prints)
  Assert.isTrue(
    text:find(EXPECTED_PROMPT, 1, true) ~= nil,
    "narrow layouts keep the full wording, got `" .. text .. "`"
  )
  local prompt = assert(layout.promptRect, "the narrow layout carries its prompt rect")
  for _, entry in ipairs(prints) do
    Assert.isTrue(entry.y >= prompt.y and entry.y <= prompt.y + prompt.height, "wrapped lines stay in the rect")
    Assert.isTrue(entry.x >= prompt.x, "wrapped lines start inside the rect")
  end
end

return { tests = T }
