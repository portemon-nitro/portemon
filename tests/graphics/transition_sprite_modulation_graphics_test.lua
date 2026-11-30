-- Verifies transition sprite tint and opacity through the real field renderer.

local Assert = require("tests.support.Assert")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local GxRenderer = require("libs.nds.src.love.GxRenderer")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")

local T = {}

function T.transition_sprite_applies_source_color_and_alpha(scope)
  local world = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", dpiscale = 1 }))
  local target = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", dpiscale = 1 }))
  local imageData = scope:own(love.image.newImageData(1, 1))
  imageData:setPixel(0, 0, 1, 1, 1, 1)
  local sprite = scope:own(love.graphics.newImage(imageData))
  sprite:setFilter("nearest", "nearest")
  local gxRenderer = GxRenderer.new()
  scope:own(gxRenderer)
  local renderer = FieldRenderer.new({ gxRenderer = gxRenderer, graphics = love.graphics })

  love.graphics.push("all")
  love.graphics.setCanvas(world)
  love.graphics.clear(0, 0, 0, 1)
  love.graphics.setCanvas(target)
  love.graphics.clear(0, 0, 0, 1)
  renderer:drawTransition({ world = world }, {
    sprites = {
      {
        visible = true,
        imageHandle = sprite,
        image = { origin = { x = 0, y = 0 } },
        position = { x = 128 * 4096, y = 96 * 4096 },
        affine = { translateX = 0, translateY = 0, scaleX = 1, scaleY = 1, rotation = 0 },
        tint = { r = 1, g = 0, b = 0 },
        opacity = 0.5,
      },
    },
  }, { x = 0, y = 0, width = 256, height = 192 })
  love.graphics.setCanvas()
  love.graphics.pop()

  local image = scope:own(target:newImageData())
  local red, green, blue = image:getPixel(128, 96)
  Assert.near(red, 0.5, 0.03, "transition sprite preserves source particle red × opacity")
  Assert.near(green, 0, 0.03, "transition sprite tint suppresses source green")
  Assert.near(blue, 0, 0.03, "transition sprite tint suppresses source blue")
end

-- A wide field viewport letterboxes nothing: native 256x192 source units map
-- uniformly from the viewport height and centre horizontally, while BG
-- planes that wrap on hardware (the leader band) repeat out to both sides.
function T.wide_viewport_keeps_native_aspect_and_repeats_the_band(scope)
  local world = scope:own(love.graphics.newCanvas(512, 192, { format = "rgba8", dpiscale = 1 }))
  local target = scope:own(love.graphics.newCanvas(512, 192, { format = "rgba8", dpiscale = 1 }))
  local function solidImage(width, height, r, g, b)
    local data = scope:own(love.image.newImageData(width, height))
    data:mapPixel(function()
      return r, g, b, 1
    end)
    local image = scope:own(love.graphics.newImage(data))
    image:setFilter("nearest", "nearest")
    return image
  end
  -- 256x16 band, opaque blue only on rows 8..15 so the top rows show the field.
  local bandData = scope:own(love.image.newImageData(256, 16))
  bandData:mapPixel(function(_, y)
    if y >= 8 then
      return 0, 0, 1, 1
    end
    return 0, 0, 0, 0
  end)
  local band = scope:own(love.graphics.newImage(bandData))
  band:setFilter("nearest", "nearest")
  local sprite = solidImage(4, 2, 1, 1, 1)
  local gxRenderer = GxRenderer.new()
  scope:own(gxRenderer)
  local renderer = FieldRenderer.new({ gxRenderer = gxRenderer, graphics = love.graphics })
  local printed = nil
  local text = {
    drawTextWithPalette = function(content, x, y, palette)
      local screenX, screenY = love.graphics.transformPoint(x, y)
      printed = { content = content, x = screenX, y = screenY, palette = palette }
    end,
  }

  love.graphics.push("all")
  love.graphics.setCanvas(world)
  love.graphics.clear(1, 1, 1, 1)
  love.graphics.setCanvas(target)
  love.graphics.clear(0, 0, 0, 1)
  renderer:drawTransition({ world = world }, {
    background = { visible = true, imageHandle = band, scrollX = 0 },
    blend = { brightness = -8, planes = { "bg0", "backdrop" } },
    window = { visible = true, x = 0, y = 10, scrollX = -122, text = "FALKNER", palette = { foreground = {} } },
    sprites = {
      {
        visible = true,
        imageHandle = sprite,
        image = { origin = { x = 0, y = 0 } },
        position = { x = 128 * 4096, y = 96 * 4096 },
        affine = { translateX = 0, translateY = 0, scaleX = 1, scaleY = 1, rotation = 0 },
        paletteBlend = 12,
      },
    },
  }, { x = 0, y = 0, width = 512, height = 192 }, text)
  love.graphics.setCanvas()
  love.graphics.pop()

  Assert.equal(printed.content, "FALKNER", "the visible BG2 window prints its text")
  Assert.equal(printed.x, 128 + 122, "the window prints at its scrolled native X inside the centred screen")
  Assert.equal(printed.y, 80, "the window prints at its native tile row")
  local image = scope:own(target:newImageData())
  local r = image:getPixel(256, 96)
  Assert.near(r, 0.25, 0.03, "native X=128 lands at the viewport centre, blended 12/16 toward black")
  Assert.near(image:getPixel(259, 96), 0.25, 0.03, "the 4-pixel sprite stays 4 pixels wide")
  local outside = image:getPixel(260, 96)
  Assert.near(outside, 0.5, 0.03, "beyond the sprite the darkened field shows: no horizontal stretch")
  local _, _, leftBlue = image:getPixel(5, 12)
  local _, _, rightBlue = image:getPixel(506, 12)
  Assert.near(leftBlue, 1, 0.03, "the band repeats into the left side area")
  Assert.near(rightBlue, 1, 0.03, "the band repeats into the right side area")
  local fieldRed = image:getPixel(5, 4)
  Assert.near(fieldRed, 0.5, 0.03, "transparent band pixels show the BG0-darkened field")
end

return GraphicsSmoke.suite(T)
