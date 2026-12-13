-- The Ruins of Alph inscription overlay surface: paints the prepared
-- legend screen over the live field's native pane, fills the source
-- text window (tile (9,10), 14x2) with its palette background slot, and
-- centers the clue's bank-198 tokens in font 3 at the source colors
-- (foreground 15, shadow 14, background 9 of the legend palette).
-- Draws only already-prepared borrows: no acquisition, glyph
-- rasterization, or allocation happens here beyond the text renderer's
-- lazy glyph quads, which preparation materializes for the finite clue
-- lines before adoption.

local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")

---@class AlphInscriptionSurface.Renderer
---@field private _manifest table<string, unknown> borrowed semantic manifest
---@field private _screen table<string, unknown> prepared screen visual
---@field private _text3 table<string, unknown> borrowed Font3 renderer
---@field private _released boolean
local Renderer = {}
Renderer.__index = Renderer

---@param opts table<string, unknown> { manifest, screenPrepared, text3 }
---@return AlphInscriptionSurface.Renderer
local function newRenderer(opts)
  assert(type(opts) == "table", "inscription renderer requires its options")
  assert(type(opts.manifest) == "table", "inscription renderer borrows its manifest")
  assert(type(opts.screenPrepared) == "table", "inscription renderer borrows its prepared screen")
  assert(type(opts.text3) == "table", "inscription renderer borrows its Font3 renderer")
  return setmetatable({
    _manifest = opts.manifest,
    _screen = opts.screenPrepared,
    _text3 = opts.text3,
    _released = false,
  }, Renderer)
end

---@param entry table<string, unknown> one palette entry { r, g, b } byte-valued
---@return table<string, number> normalized color for the host batch
local function normalized(entry)
  local r = assert(entry.r, "inscription palette entries carry their red")
  local g = assert(entry.g, "inscription palette entries carry their green")
  local b = assert(entry.b, "inscription palette entries carry their blue")
  return { r / 255, g / 255, b / 255, 1 }
end

-- Source text colors from the legend palette slots named by the manifest
-- window: MAKE_TEXT_COLOR(15, 14, 9) in the retail task.
---@param self AlphInscriptionSurface.Renderer
---@return { foreground: table<string, number>, shadow: table<string, number>, background: table<string, number> }
function Renderer:_palette()
  local window = assert(self._manifest.window, "the inscription manifest carries its window")
  local palette = assert(self._manifest.palette, "the inscription manifest carries its palette")
  local function slot(index)
    return assert(palette[index + 1], "inscription window palette slot " .. index .. " publishes")
  end
  return {
    foreground = slot(assert(window.foregroundIndex, "inscription window names its foreground slot")),
    shadow = slot(assert(window.shadowIndex, "inscription window names its shadow slot")),
    background = slot(assert(window.backgroundIndex, "inscription window names its background slot")),
  }
end

-- Draws the committed overlay for one clue inside the caller's native
-- pane transform (the field placement already maps the 256x192 pane).
---@param graphics love.graphics
---@param clueId integer authored clue 0..3
function Renderer:draw(graphics, clueId)
  assert(not self._released, "a released inscription renderer draws nothing")
  local manifest = self._manifest
  local window = assert(manifest.window, "the inscription manifest carries its window")
  local tokens = assert(manifest.messages[clueId], "inscription messages publish every authored clue")
  local palette = self:_palette()
  PreparedMenuVisual.drawPrepared(graphics, self._screen, { x = 0, y = 0 })
  local background = normalized(palette.background)
  graphics.setColor(background[1], background[2], background[3], 1)
  local windowX = assert(window.x, "inscription window carries its x")
  local windowY = assert(window.y, "inscription window carries its y")
  local windowWidth = assert(window.width, "inscription window carries its width")
  local windowHeight = assert(window.height, "inscription window carries its height")
  graphics.rectangle("fill", windowX, windowY, windowWidth, windowHeight)
  graphics.setColor(1, 1, 1, 1)
  local width = self._text3:lineWidth(tokens)
  local x = window.x + math.floor((window.width - width) / 2)
  self._text3:drawLineWithPalette(tokens, x, window.y, palette)
end

function Renderer:release()
  self._released = true
end

---@class AlphInscriptionSurface
local AlphInscriptionSurface = {}

AlphInscriptionSurface.newRenderer = newRenderer

return AlphInscriptionSurface
