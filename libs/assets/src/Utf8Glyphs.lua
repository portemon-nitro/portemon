-- Iterates the UTF-8 glyphs of a string: the leading byte determines the
-- sequence width (1..4 bytes), matching the generated field font's text
-- iteration, and a truncated final sequence yields the remaining bytes. The
-- one tiny shared glyph rule for player-name validation, text measurement, and
-- rendering, so no consumer ever iterates text bytes again: `iter` yields
-- glyphs through a closure, while `each` is the allocation-free stateless
-- form for per-frame text paths. Pure module: no love dependency, no
-- generalized Unicode library.

local Utf8Glyphs = {}

-- The one iterator: yields every full glyph substring in order.
---@param text string
---@return fun(): string?
function Utf8Glyphs.iter(text)
  assert(type(text) == "string", "Utf8Glyphs.iter requires a string")
  local position = 1
  local function nextGlyph()
    local nextPosition, glyph = Utf8Glyphs.step(text, position)
    if nextPosition == nil then
      return nil
    end
    position = nextPosition
    return glyph
  end
  return nextGlyph
end

-- One glyph at a byte position: the position after it and the glyph
-- substring, or nil past the end.
---@param text string
---@param position integer one-based byte position of the glyph
---@return integer? nextPosition
---@return string? glyph
function Utf8Glyphs.step(text, position)
  if position > #text then
    return nil
  end
  local byte = text:byte(position)
  local width = byte < 0x80 and 1 or byte < 0xE0 and 2 or byte < 0xF0 and 3 or 4
  return position + width, text:sub(position, math.min(position + width - 1, #text))
end

-- The stateless glyph iteration: `for _, glyph in Utf8Glyphs.each(text)`
-- yields the same glyphs as iter without allocating an iterator.
---@param text string
---@return fun(text: string, position: integer): integer?, string?
---@return string text
---@return integer start position
function Utf8Glyphs.each(text)
  assert(type(text) == "string", "Utf8Glyphs.each requires a string")
  return Utf8Glyphs.step, text, 1
end

return Utf8Glyphs
