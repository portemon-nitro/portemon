-- Field host backdrop: host pixels outside worldViewport must stay black on
-- every field map instead of falling back to the application background
-- color. The world still renders inside worldViewport.

local Assert = require("tests.support.Assert")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local WindowConfig = require("game.src.WindowConfig")

local T = {}

-- No choice is ever presented on these draw paths: the shared host stays
-- idle and fails loudly if a choice layout is ever requested.
local function idleChoiceHost()
  return {
    isModal = function()
      return false
    end,
    presentation = function()
      return nil
    end,
    layoutFor = function()
      error("no choice is active in this fixture", 0)
    end,
  }
end

local function drawableState(environment, worldViewport, windowWidth, windowHeight)
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = windowWidth, height = windowHeight },
    touch = false,
    role = "world",
  })
  local viewport = {
    width = windowWidth,
    height = windowHeight,
    worldViewport = worldViewport,
    referenceFrame = worldViewport,
  }
  local runtime = {
    errorText = nil,
    uiManifest = {
      dialogueFrames = { continueCursor = { placement = { x = 240, y = 168, width = 16, height = 16 } } },
    },
    runtimeMap = {
      mapId = 1,
      mapSymbol = "MAP_TEST",
      sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} },
      fieldData = {
        transitionEnvironment = environment,
      },
    },
    player = { fieldX = 0, fieldZ = 0, worldY = 0, surfaceId = 0, facing = "east", motion = "idle" },
    session = {
      renderAlpha = function()
        return 0.5
      end,
    },
    overworld = {
      isPresent = function()
        return true
      end,
    },
    destinationWorldPresentable = function()
      return true
    end,
    acknowledgeDestinationPresentation = function() end,
    viewport = viewport,
    camera = { zoom = 1 },
    transition = { fadeAlpha = 0 },
    fieldPixelScale = {
      resolvedScale = function()
        return 3
      end,
    },
    fishingHost = { updateFixed = function() end, notice = function() end },
    fieldEntranceIndicator = {
      status = function()
        return { visible = false }
      end,
    },
    dialogue = {
      isModal = function()
        return false
      end,
    },
    scripts = {
      dialogueHost = {
        yesNoPresentation = function()
          return nil
        end,
      },
    },
    signpost = {
      isModal = function()
        return false
      end,
    },
    applicationHost = {
      isActive = function()
        return false
      end,
      status = function()
        return { fadeAlpha = 0 }
      end,
    },
    pcApplicationHost = {
      isActive = function()
        return false
      end,
    },
    menuHost = {
      presentation = function()
        return nil
      end,
    },
    yesNoHost = idleChoiceHost(),
    contextChoiceProvider = {
      status = function()
        return nil
      end,
    },
    contextChoicePresentation = function()
      return nil
    end,
    resizePresentation = function() end,
  }
  local state = setmetatable({
    runtime = runtime,
    -- The depicted scene's actor visuals are ready, so the draw presents
    -- the world inside the viewport instead of holding it behind the cover.
    _actorDesiredReady = true,
    topologyProvider = function()
      return topology
    end,
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    presentationResources = {
      drawMart = function() end,
      closedHudPlan = function()
        return nil
      end,
      renderer = {
        draw = function(_, _, _, _, _, drawViewport)
          local world = drawViewport.worldViewport
          love.graphics.setColor(1, 1, 1, 1)
          love.graphics.rectangle("fill", world.x, world.y, world.width, world.height)
        end,
      },
      dialogueRenderer = {
        draw = function() end,
      },
      signpostRenderer = {
        draw = function() end,
      },
      startMenuRenderer = {
        draw = function() end,
      },
      trainerCardRenderer = {
        draw = function() end,
      },
      menuRenderer = {
        draw = function() end,
      },
      fieldEntranceIndicatorRenderer = {
        drawItems = function()
          return {}
        end,
      },
      fieldEmoteRenderer = {
        drawItems = function()
          return {}
        end,
      },
    },
    actorPresentation = {
      drawItems = function()
        return {}
      end,
      records = function()
        return {}
      end,
    },
  }, FieldState)
  return state
end

local function quantize(value)
  return math.floor(value * 255 + 0.5)
end

local function renderOnCanvas(scope, environment)
  local windowWidth, windowHeight = love.graphics.getDimensions()
  local worldViewport = {
    x = math.floor(windowWidth / 4),
    y = math.floor(windowHeight / 4),
    width = math.floor(windowWidth / 2),
    height = math.floor(windowHeight / 2),
  }
  Assert.isTrue(worldViewport.x > 0 and worldViewport.y > 0, "world viewport must leave host area outside")
  local state = drawableState(environment, worldViewport, windowWidth, windowHeight)
  local canvas = scope:own(love.graphics.newCanvas(windowWidth, windowHeight))
  love.graphics.setCanvas(canvas)
  local bg = WindowConfig.BACKGROUND_COLOR
  love.graphics.clear(bg[1], bg[2], bg[3], bg[4] or 1)
  local ok, err = pcall(function()
    state:draw()
  end)
  love.graphics.setCanvas()
  Assert.isTrue(ok, "FieldState draw must not throw: " .. tostring(err))
  local image = scope:own(canvas:newImageData())
  return image, worldViewport, windowWidth, windowHeight
end

function T.portrait_expanded_viewport_fills_host_without_backdrop_strips(scope)
  local windowWidth, windowHeight = 720, 1280
  local viewport = FieldViewport.new(windowWidth, windowHeight, { mode = "expanded" })
  Assert.deepEqual(viewport.worldViewport, { x = 0, y = 0, width = 720, height = 1280 })
  Assert.deepEqual(viewport.referenceFrame, { x = 0, y = 370, width = 720, height = 540 })

  local state = drawableState("outdoors", viewport.worldViewport, windowWidth, windowHeight)
  state.runtime.viewport.referenceFrame = viewport.referenceFrame
  local canvas = scope:own(love.graphics.newCanvas(windowWidth, windowHeight))
  love.graphics.setCanvas(canvas)
  local bg = WindowConfig.BACKGROUND_COLOR
  love.graphics.clear(bg[1], bg[2], bg[3], bg[4] or 1)
  local ok, err = pcall(function()
    state:draw()
  end)
  love.graphics.setCanvas()
  Assert.isTrue(ok, "portrait FieldState draw must not throw: " .. tostring(err))

  local image = scope:own(canvas:newImageData())
  local topRed, topGreen, topBlue = image:getPixel(2, 2)
  Assert.equal(quantize(topRed), 255, "portrait world must reach the top host edge")
  Assert.equal(quantize(topGreen), 255, "portrait world must reach the top host edge")
  Assert.equal(quantize(topBlue), 255, "portrait world must reach the top host edge")
  local bottomRed, bottomGreen, bottomBlue = image:getPixel(2, windowHeight - 2)
  Assert.equal(quantize(bottomRed), 255, "portrait world must reach the bottom host edge")
  Assert.equal(quantize(bottomGreen), 255, "portrait world must reach the bottom host edge")
  Assert.equal(quantize(bottomBlue), 255, "portrait world must reach the bottom host edge")
end

-- Host pixels outside worldViewport stay black on every field map instead of
-- falling back to the application background color, while the world still
-- renders inside. One test loops both environments instead of one boot per
-- transition environment: the backdrop contract never varies by map.
function T.maps_paint_host_area_black_while_world_still_renders(scope)
  for _, environment in ipairs({ "building", "outdoors" }) do
    local image, world, windowWidth, windowHeight = renderOnCanvas(scope, environment)
    local outsideX, outsideY = 2, 2
    Assert.isTrue(
      outsideX < world.x and outsideY < world.y,
      environment .. " outside sample must be outside worldViewport at " .. windowWidth .. "x" .. windowHeight
    )
    local r, g, b = image:getPixel(outsideX, outsideY)
    Assert.notNil(r, environment .. " outside pixel must be readable")
    Assert.equal(quantize(r), 0, environment .. " host area r must be black")
    Assert.equal(quantize(g), 0, environment .. " host area g must be black")
    Assert.equal(quantize(b), 0, environment .. " host area b must be black")
    local insideX = math.floor(world.x + world.width / 2)
    local insideY = math.floor(world.y + world.height / 2)
    local ir, ig, ib = image:getPixel(insideX, insideY)
    Assert.equal(quantize(ir), 255, environment .. " world rendering must still appear inside worldViewport")
    Assert.equal(quantize(ig), 255, environment .. " world rendering must still appear inside worldViewport")
    Assert.equal(quantize(ib), 255, environment .. " world rendering must still appear inside worldViewport")
  end
end

-- The visual-hold cover paints black over a not-yet-presentable world,
-- but the cover must not leak its tint into the caller's graphics
-- state: later paints in the same process inherit the caller's color,
-- and a leaked black would multiply every later texel to opaque black.
function T.visual_hold_cover_restores_the_caller_tint(scope)
  local windowWidth, windowHeight = love.graphics.getDimensions()
  local worldViewport = { x = 0, y = 0, width = windowWidth, height = windowHeight }
  local state = drawableState("outdoors", worldViewport, windowWidth, windowHeight)
  state._actorDesiredReady = false
  local canvas = scope:own(love.graphics.newCanvas(windowWidth, windowHeight))
  love.graphics.setCanvas(canvas)
  love.graphics.setColor(0.25, 0.5, 0.75, 0.875)
  love.graphics.clear(1, 1, 1, 1)
  local ok, err = pcall(function()
    state:draw()
  end)
  local red, green, blue, alpha = love.graphics.getColor()
  love.graphics.setCanvas()
  Assert.isTrue(ok, "FieldState draw must not throw: " .. tostring(err))
  Assert.equal(red, 0.25, "the visual-hold cover restores the caller tint red")
  Assert.equal(green, 0.5, "the visual-hold cover restores the caller tint green")
  Assert.equal(blue, 0.75, "the visual-hold cover restores the caller tint blue")
  Assert.equal(alpha, 0.875, "the visual-hold cover restores the caller tint alpha")
  local image = scope:own(canvas:newImageData())
  local coverR, coverG, coverB = image:getPixel(2, 2)
  Assert.equal(quantize(coverR), 0, "the visual-hold cover still paints black red")
  Assert.equal(quantize(coverG), 0, "the visual-hold cover still paints black green")
  Assert.equal(quantize(coverB), 0, "the visual-hold cover still paints black blue")
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.capabilities = { "graphics" }
return suite
