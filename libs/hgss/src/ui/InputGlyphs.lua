-- Semantic input-glyph lookup: the same gameplay token resolves to the
-- artwork matching the actually observed input family. Nintendo, Xbox, and
-- synthetic sources use the printed token; PlayStation uses its positional
-- symbols; the keyboard uses its real configured aliases; pointer-only
-- contexts resolve to nothing so no invented hint is drawn. The lookup
-- borrows the generated section and never owns gameplay mappings.

local HgssInputBindings = require("libs.hgss.src.ui.HgssInputBindings")

---@class InputGlyphs
---@field _glyphs table<string, table<string, integer>> borrowed semantic rects by glyph key
---@field _asset string the generated atlas asset key
---@field _image table<string, unknown>? borrowed atlas image handle
---@field resolve fun(self: InputGlyphs, token: string, profile: table<string, unknown>?): table<string, integer>? borrowed semantic rect, nil when unproven or pointer-only
local InputGlyphs = {}
InputGlyphs.__index = InputGlyphs

-- PlayStation keeps positional identity: the artwork follows the button
-- position, never printed letters.
local PLAYSTATION_SYMBOLS = { a = "psCross", b = "psCircle", x = "psSquare", y = "psTriangle" }

-- The keyboard draws its real configured aliases: confirm, cancel, menu,
-- and the registered slot key when the section carries it.
local KEYBOARD_ART = { a = "keyReturn", b = "keyEscape", x = "keyTab", y = "keyY" }

local REQUIRED_GLYPHS = {
  "a",
  "b",
  "x",
  "y",
  "psCross",
  "psCircle",
  "psSquare",
  "psTriangle",
  "keyTab",
  "keyEscape",
  "keyReturn",
}

local FACE_GLYPHS =
  { a = true, b = true, x = true, y = true, psCross = true, psCircle = true, psSquare = true, psTriangle = true }

---@param rect unknown
---@param what string
local function assertRect(rect, what)
  assert(type(rect) == "table", "the badge section carries its " .. what .. " rectangle")
  for _, field in ipairs({ "x", "y", "width", "height" }) do
    assert(
      type(rect[field]) == "number" and rect[field] % 1 == 0 and rect[field] >= 0,
      "the badge section carries an integral non-negative " .. what .. "." .. field
    )
  end
  assert(rect.width >= 1 and rect.height >= 1, "the badge section carries a non-empty " .. what .. " rectangle")
end

---@param section table<string, unknown> generated badge section with semantic glyph rects
---@param image table<string, unknown>? borrowed atlas image handle, owned by the caller
---@return InputGlyphs
function InputGlyphs.new(section, image)
  assert(type(section) == "table", "the badge lookup requires its generated section")
  assert(type(section.glyphs) == "table", "the badge section carries its glyph table")
  local glyphs = section.glyphs
  for _, key in ipairs(REQUIRED_GLYPHS) do
    assertRect(glyphs[key], key)
  end
  for key in pairs(FACE_GLYPHS) do
    local rect = glyphs[key]
    assert(rect.width == 16 and rect.height == 16, "a narrowed face badge fails admission instead of drawing stretched")
  end
  -- The keyboard art must stay truthful to the shared alias authority: a
  -- drifted confirm/cancel/menu alias fails here, never as a wrong hint.
  assert(HgssInputBindings.isActionKey("return"), "the badge lookup needs the confirm alias")
  assert(HgssInputBindings.isCancelKey("escape"), "the badge lookup needs the cancel alias")
  assert(HgssInputBindings.isMenuKey("tab"), "the badge lookup needs the menu alias")
  return setmetatable({ _glyphs = glyphs, _asset = section.asset, _image = image }, InputGlyphs)
end

---@param token string normalized gameplay token
---@param profile table<string, unknown>? observed host input snapshot
---@return table<string, integer>? borrowed semantic rect, nil for pointer-only or unproven bindings
function InputGlyphs:resolve(token, profile)
  local family = type(profile) == "table" and profile.family or nil
  local key = nil
  if family == "nintendo" or family == "xbox" or family == "virtual" then
    key = token
  elseif family == "playstation" then
    key = PLAYSTATION_SYMBOLS[token]
  elseif family == "keyboard" then
    key = KEYBOARD_ART[token]
  else
    return nil
  end
  if key == nil then
    return nil
  end
  local rect = self._glyphs[key]
  if rect == nil then
    return nil
  end
  return rect
end

return InputGlyphs
