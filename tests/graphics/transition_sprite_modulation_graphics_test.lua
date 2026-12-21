-- Verifies transition sprite tint and opacity through the real field renderer.

local Assert = require("tests.support.Assert")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local GxRenderer = require("libs.nds.src.love.GxRenderer")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local Overlay117Effect = require("libs.hgss.src.transition.battle.Overlay117Effect")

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

-- A fully open ordinary wipe covers the whole destination whatever its
-- shape: tall viewports keep no black bars above or below the centred
-- native rectangle, closed wipes stay black everywhere, and partial wipes
-- follow the open scanlines.
function T.ordinary_wipe_covers_the_full_destination_on_any_viewport(scope)
  local function fullRows()
    local rows = {}
    for _ = 1, 192 do
      rows[#rows + 1] = { { 0, 256 } }
    end
    return rows
  end
  local function closedRows()
    local rows = {}
    for _ = 1, 192 do
      rows[#rows + 1] = {}
    end
    return rows
  end
  local function halfRows()
    local rows = {}
    for y = 1, 192 do
      rows[#rows + 1] = y <= 96 and { { 0, 256 } } or {}
    end
    return rows
  end
  local function drawTo(width, height, rows)
    local world = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", dpiscale = 1 }))
    local target = scope:own(love.graphics.newCanvas(width, height, { format = "rgba8", dpiscale = 1 }))
    local gxRenderer = GxRenderer.new()
    scope:own(gxRenderer)
    local renderer = FieldRenderer.new({ gxRenderer = gxRenderer, graphics = love.graphics })
    love.graphics.push("all")
    love.graphics.setCanvas(world)
    love.graphics.clear(1, 1, 1, 1)
    love.graphics.setCanvas({ target, stencil = true })
    love.graphics.clear(0, 0, 0, 1)
    renderer:drawTransition({ world = world }, {
      wipe = { rows = rows, gatesBackgroundOnly = false },
    }, { x = 0, y = 0, width = width, height = height })
    love.graphics.setCanvas()
    love.graphics.pop()
    return scope:own(target:newImageData())
  end
  local tall = drawTo(256, 384, fullRows())
  Assert.near(
    tall:getPixel(128, 10),
    1,
    0.05,
    "a fully open wipe reveals the field above the native rectangle"
  )
  Assert.near(
    tall:getPixel(128, 200),
    1,
    0.05,
    "a fully open wipe reveals the field inside the native rectangle"
  )
  Assert.near(
    tall:getPixel(128, 373),
    1,
    0.05,
    "a fully open wipe reveals the field below the native rectangle"
  )
  local shut = drawTo(256, 384, closedRows())
  Assert.near(shut:getPixel(128, 10), 0, 0.05, "a fully closed wipe stays black above the native rectangle")
  Assert.near(shut:getPixel(128, 200), 0, 0.05, "a fully closed wipe stays black inside the native rectangle")
  Assert.near(shut:getPixel(128, 373), 0, 0.05, "a fully closed wipe stays black below the native rectangle")
  local half = drawTo(256, 384, halfRows())
  Assert.near(half:getPixel(128, 50), 1, 0.05, "a partial wipe reveals the field through its open scanlines")
  Assert.near(half:getPixel(128, 330), 0, 0.05, "a partial wipe keeps its closed scanlines black")
  local wide = drawTo(512, 192, fullRows())
  Assert.near(wide:getPixel(10, 96), 1, 0.05, "a fully open wipe reveals the field at the wide left edge")
  Assert.near(wide:getPixel(501, 96), 1, 0.05, "a fully open wipe reveals the field at the wide right edge")
  local doubled = drawTo(512, 384, fullRows())
  Assert.near(doubled:getPixel(256, 10), 1, 0.05, "a fully open wipe reveals the field on a doubled viewport")
  Assert.near(doubled:getPixel(256, 373), 1, 0.05, "a fully open wipe covers the doubled bottom margin")
end

local function rocketSpriteResources(prefix, red, green, blue)
  local resources = {
    [prefix .. "-palette"] = {
      colors = { { r = 0, g = 0, b = 0 }, { r = red, g = green, b = blue } },
    },
    [prefix .. "-character"] = { depth = 3, tiles = string.rep(string.char(0x11), 32) },
    [prefix .. "-cell"] = {
      cells = { { objs = { { tile = 0, width = 8, height = 8, x = -4, y = -4, palette = 0 } } } },
    },
    [prefix .. "-animation"] = {
      anims = {
        {
          frames = {
            { cell = 0, duration = 100, translateX = 0, translateY = 0, scaleX = 1, scaleY = 1, rotation = 0 },
          },
        },
      },
    },
  }
  return resources
end

local function rocketBackgroundMap()
  local entries = {}
  for index = 1, 32 * 24 do
    entries[index] = { tile = 0, palette = 0, flipH = false, flipV = false }
  end
  return { width = 256, height = 192, entries = entries }
end

local function stepEffectTo(effect, phase, bound)
  local ticks = 0
  while effect:frame().sourcePhase < phase and ticks < bound do
    if effect:stepSourceTick() then
      break
    end
    ticks = ticks + 1
  end
end

-- The composed Rocket executive frame carries its banner screen, its
-- settled portrait, and its name window through the real field renderer.
function T.rocket_executive_composes_portrait_banner_and_name_window(scope)
  local resources = rocketSpriteResources("executive", 0, 255, 0)
  resources["bg-palette"] = {
    colors = { { r = 0, g = 0, b = 0 }, { r = 0, g = 0, b = 255 } },
  }
  resources["bg-character"] = { depth = 3, tiles = string.rep(string.char(0x11), 32) }
  resources["bg-map-scroll"] = rocketBackgroundMap()
  resources["bg-map-banner"] = rocketBackgroundMap()
  resources["bg-map-slide"] = rocketBackgroundMap()
  resources["name-palette"] = {
    colors = {
      { r = 0, g = 0, b = 0 },
      { r = 248, g = 248, b = 248 },
      { r = 80, g = 80, b = 80 },
    },
  }
  local route = {
    key = "trainer/archer",
    role = "trainer-transition",
    messages = { "transition/trainer-name" },
    assetGroups = {
      record = {
        palette = "executive-palette",
        character = "executive-character",
        cell = "executive-cell",
        animation = "executive-animation",
      },
      background = {
        palette = "bg-palette",
        character = "bg-character",
        maps = { "bg-map-scroll", "bg-map-banner", "bg-map-slide" },
      },
      nameWindow = { palette = "name-palette" },
    },
  }
  local effect = Overlay117Effect.new(route, resources, {
    messageText = { ["transition/trainer-name"] = "ARCHER" },
  })
  effect:prepareGraphics(love.graphics)
  effect:start()
  stepEffectTo(effect, 9, 300)
  Assert.equal(effect:frame().sourcePhase, 9, "the executive worker settles before composition")

  local world = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", dpiscale = 1 }))
  local target = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", dpiscale = 1 }))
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
  renderer:drawTransition({ world = world }, effect:frame(), { x = 0, y = 0, width = 256, height = 192 }, text)
  love.graphics.setCanvas()
  love.graphics.pop()

  Assert.notNil(printed, "the executive window prints through the field font services")
  Assert.equal(printed.content, "ARCHER", "the composed window prints the trainer name")
  Assert.equal(printed.x, 136, "the name follows the settled portrait")
  Assert.equal(printed.y, 160, "the name sits on the worker window row")
  local image = scope:own(target:newImageData())
  local bannerRed, _, bannerBlue = image:getPixel(10, 10)
  Assert.near(bannerBlue, 1, 0.03, "the banner screen covers the field behind the portrait")
  Assert.near(bannerRed, 0, 0.03, "the banner screen replaces the field colour")
  local _, portraitGreen = image:getPixel(128, 128)
  Assert.near(portraitGreen, 1, 0.03, "the settled portrait draws over the banner")
  effect:dispose()
end

-- Grunt sprites fly to the center and hide there: mid-flight frames show
-- a sprite in transit, and the settled frame shows no resting row of tiles.
function T.rocket_grunt_flight_composes_without_a_resting_sprite_row(scope)
  local resources = rocketSpriteResources("grunt", 255, 0, 0)
  local route = {
    key = "trainer/team-rocket",
    role = "trainer-transition",
    assetGroups = {
      sprite = {
        palette = "grunt-palette",
        character = "grunt-character",
        cell = "grunt-cell",
        animation = "grunt-animation",
      },
    },
  }
  local effect = Overlay117Effect.new(route, resources, {})
  effect:prepareGraphics(love.graphics)
  effect:start()
  local world = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", dpiscale = 1 }))
  local target = scope:own(love.graphics.newCanvas(256, 192, { format = "rgba8", dpiscale = 1 }))
  local gxRenderer = GxRenderer.new()
  scope:own(gxRenderer)
  local renderer = FieldRenderer.new({ gxRenderer = gxRenderer, graphics = love.graphics })
  local function drawFrame()
    love.graphics.push("all")
    love.graphics.setCanvas(world)
    love.graphics.clear(1, 1, 1, 1)
    love.graphics.setCanvas(target)
    love.graphics.clear(0, 0, 0, 1)
    renderer:drawTransition({ world = world }, effect:frame(), { x = 0, y = 0, width = 256, height = 192 })
    love.graphics.setCanvas()
    love.graphics.pop()
    return scope:own(target:newImageData())
  end
  local function redPixels(image)
    local count = 0
    for y = 0, 191 do
      for x = 0, 255 do
        local r, g, b, a = image:getPixel(x, y)
        if r > 0.9 and g < 0.1 and b < 0.1 and a > 0.9 then
          count = count + 1
        end
      end
    end
    return count
  end
  local sawFlight = false
  local ticks = 0
  while effect:frame().sourcePhase < 5 and ticks < 300 do
    effect:stepSourceTick()
    ticks = ticks + 1
    if redPixels(drawFrame()) > 0 then
      sawFlight = true
    end
  end
  Assert.isTrue(sawFlight, "grunt sprites render while flying")
  Assert.equal(redPixels(drawFrame()), 0, "no grunt tile rests on screen once every sprite has landed")
  effect:dispose()
end

return GraphicsSmoke.suite(T)
