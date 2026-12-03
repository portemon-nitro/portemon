-- Semantic input-glyph lookup: the same gameplay token resolves to the
-- artwork matching the actually observed input family. Nintendo, Xbox, and
-- synthetic sources use the printed token; PlayStation uses its positional
-- symbols; the keyboard uses its real configured aliases; pointer-only
-- contexts resolve to nothing so no invented hint is drawn. The lookup
-- borrows the generated section and never owns gameplay mappings.

local HgssInputBindings = require("libs.hgss.src.ui.HgssInputBindings")

---@class InputGlyphs
---@field _glyphs table<string, table<string, integer>> borrowed semantic rects by glyph key
---@field resolve fun(self: InputGlyphs, token: string, profile: table<string, unknown>?): table<string, integer>? borrowed semantic rect, nil when unproven or pointer-only
local InputGlyphs = {}
InputGlyphs.__index = InputGlyphs

-- PlayStation keeps positional identity: the artwork follows the button
-- position, never printed letters.
local PLAYSTATION_SYMBOLS = { a = "psCross", b = "psCircle", x = "psSquare", y = "psTriangle" }

-- The keyboard draws its real configured aliases: confirm, cancel, menu,
-- and the registered slot key when the section carries it.
local KEYBOARD_ART = { a = "keyReturn", b = "keyEscape", x = "keyTab", y = "keyY" }

---@param section table<string, unknown> generated badge section with semantic glyph rects
---@return InputGlyphs
function InputGlyphs.new(section)
  assert(type(section) == "table", "the badge lookup requires its generated section")
  assert(type(section.glyphs) == "table", "the badge section carries its glyph table")
  local glyphs = section.glyphs
  -- Admission never polices artwork geometry: the lookup borrows the
  -- generated section verbatim and missing art resolves to nothing at
  -- draw time, so trimmed compiler output and touch-only families stay
  -- admissible.
  -- The keyboard art must stay truthful to the shared alias authority: a
  -- drifted confirm/cancel/menu alias fails here, never as a wrong hint.
  assert(HgssInputBindings.isActionKey("return"), "the badge lookup needs the confirm alias")
  assert(HgssInputBindings.isCancelKey("escape"), "the badge lookup needs the cancel alias")
  assert(HgssInputBindings.isMenuKey("tab"), "the badge lookup needs the menu alias")
  return setmetatable({ _glyphs = glyphs }, InputGlyphs)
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
