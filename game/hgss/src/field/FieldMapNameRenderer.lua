-- Paints the transient area-name banner against the actual host screen: the
-- authored 256x192 MAIN surface is fitted to the real screen bounds with its
-- top row on the screen's top edge, the compiled 136x32 skin sits at logical
-- x0 displaced by the banner's scroll offset, and the centered native title
-- draws through the style's own text palette. Placement, clip, and the single
-- logical transform come from the shared PixelScale/LogicalSurface primitives;
-- the renderer resolves no map data and owns no GPU image.

local LogicalSurface = require("libs.ui.src.LogicalSurface")
local PixelScale = require("libs.ui.src.PixelScale")

---@class FieldMapNameRenderer
---@field private _graphics love.graphics
---@field private _text FieldTextRenderer
---@field private _imageFor fun(styleKey: integer): { image: love.Image, palette: FieldEntryAssetCache.BannerTextPalette }
local FieldMapNameRenderer = {}
FieldMapNameRenderer.__index = FieldMapNameRenderer

-- The source field screen the banner is authored against and the literal
-- source text placement: skin at logical x0, first glyph at inset 4, baseline
-- row 8, centered over the 132-pixel text span.
FieldMapNameRenderer.REFERENCE_WIDTH = 256
FieldMapNameRenderer.REFERENCE_HEIGHT = 192
local BANNER_TEXT_SPAN = 132
local TEXT_INSET = 4
local TEXT_Y = 8
-- The compiled skin's logical size, matching the generated banner asset.
local SKIN_WIDTH = 136
local SKIN_HEIGHT = 32
-- The corner overlay is fitted whole and pinned to the screen's top edge, so a
-- whole-pixel overdraw crop never cuts the plate and the enter/exit
-- displacement clips at the screen edge itself.
local BANNER_FIT = {
  maxOverdraw = { left = 0, right = 0, top = 0, bottom = 0 },
  verticalAnchor = "top",
}

---@param opts { graphics: love.graphics, text: FieldTextRenderer, imageFor: fun(styleKey: integer): { image: love.Image, palette: FieldEntryAssetCache.BannerTextPalette } }
---@return FieldMapNameRenderer
function FieldMapNameRenderer.new(opts)
  assert(type(opts) == "table", "the map-name renderer needs its options")
  assert(opts.graphics and opts.graphics.newImage, "the map-name renderer needs the host graphics namespace")
  assert(type(opts.text) == "table", "the map-name renderer borrows the field text renderer")
  assert(type(opts.imageFor) == "function", "the map-name renderer needs its banner image source")
  return setmetatable({ _graphics = opts.graphics, _text = opts.text, _imageFor = opts.imageFor }, FieldMapNameRenderer)
end

-- Renders one banner status against the actual screen bounds. The authored
-- surface is fitted whole and top-anchored, so the enter/exit scroll
-- displacement clips at the screen's top edge; the skin and title share that
-- displacement, the title is centered by the source X formula at local row 8
-- and painted through the style palette.
---@param status FieldMapNameBanner.Status
---@param bounds LayoutGeometry.Rect actual host screen bounds
---@param coverAlpha number? black-cover alpha painted over the skin (the area
-- preview's fade-in cover; nil or zero leaves the banner fully revealed)
function FieldMapNameRenderer:draw(status, bounds, coverAlpha)
  local placement = PixelScale.placeFixed(
    bounds,
    FieldMapNameRenderer.REFERENCE_WIDTH,
    FieldMapNameRenderer.REFERENCE_HEIGHT,
    BANNER_FIT
  )
  if placement == nil then
    return
  end
  local skin = self._imageFor(status.styleKey)
  local offset = status.scrollOffset
  local text = self._text
  local textX = math.floor((BANNER_TEXT_SPAN - text:textWidth(status.title)) / 2) + TEXT_INSET
  local graphics = self._graphics
  LogicalSurface.draw(graphics, placement, function()
    graphics.setColor(1, 1, 1, 1)
    graphics.draw(skin.image, 0, -offset)
    text:drawTextWithPalette(status.title, textX, TEXT_Y - offset, skin.palette)
    if coverAlpha ~= nil and coverAlpha > 0 then
      graphics.setColor(0, 0, 0, coverAlpha)
      graphics.rectangle("fill", 0, -offset, SKIN_WIDTH, SKIN_HEIGHT)
    end
  end)
end

return FieldMapNameRenderer
