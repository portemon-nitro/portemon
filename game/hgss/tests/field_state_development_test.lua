-- Dev-mode behavior over the developer overlay. Product mode (the
-- default) never renders the overlay and the diagnostics toggle is inert
-- there; dev mode starts with the overlay hidden and the host-driven
-- toggle shows it. Frame pacing belongs to the host performance strip,
-- never to this HUD. The zoom keys are product camera controls and stay
-- available in both modes.

local AssetNeedsRegistry = require("libs.hgss.src.field.AssetNeedsRegistry")
local Assert = require("tests.support.Assert")
local FieldReflections = require("libs.hgss.src.world.FieldReflections")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local InactiveMonNaming = require("tests.support.InactiveMonNaming")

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

-- A bare FieldState (no boot) shaped like a live presentation state: the
-- canonical runtime fields the draw path touches, a stubbed renderer, and the
-- development flag under test. The player visual record is invisible, so the
-- actor assembly never touches the presentation asset provider.
local function drawableState(development)
  return setmetatable({
    development = development == true,
    -- The depicted scene's actor visuals are ready, so the draw presents
    -- the world instead of holding it behind the cover.
    _actorDesiredReady = true,
    _developmentOverlayVisible = false,
    runtime = {
      assetNeeds = AssetNeedsRegistry.new(),
      monNaming = InactiveMonNaming.new(),
      runtimeMap = {
        mapId = 61,
        mapSymbol = "MAP_NEW_BARK",
        sceneRuntime = { mapDraws = {}, staticBuildingDraws = {}, animatedBuildingDraws = {} },
      },
      player = { fieldX = 3, fieldZ = 7, worldY = 1.5, surfaceId = 0, facing = "east", motion = "idle" },
      fieldReflections = FieldReflections.new(),
      playerVisual = {
        drawRecord = function()
          return { visible = false }
        end,
      },
      actors = {
        drawRecords = function()
          return {}
        end,
      },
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
      viewport = FieldViewport.new(640, 480, { mode = "expanded" }),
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
      contextChoiceProvider = {
        status = function()
          return nil
        end,
      },
      contextChoicePresentation = function()
        return nil
      end,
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
          return { phase = "closed", fadeAlpha = 0 }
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
      resizePresentation = function() end,
    },
    topologyProvider = function()
      return ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 640, height = 480 },
        touch = false,
        role = "world",
      })
    end,
    worldParts = {},
    worldActorItems = {},
    spriteItems = {},
    presentationResources = {
      drawMart = function() end,
      renderer = { draw = function() end },
      closedHudPlan = function()
        return nil
      end,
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
end

-- Counts the HUD's graphics calls through the real offscreen graphics host,
-- restoring print/rectangle on every path.
local function withHudGraphicsSpy(fn)
  local graphics = love.graphics
  local counts = { print = 0, rectangle = 0 }
  local original = {}
  for name in pairs(counts) do
    original[name] = graphics[name]
    graphics[name] = function()
      counts[name] = counts[name] + 1
    end
  end
  local ok, err = pcall(fn)
  for name in pairs(original) do
    graphics[name] = original[name]
  end
  if not ok then
    error(err, 0)
  end
  return counts
end

-- Records every HUD print line through the real offscreen graphics host,
-- restoring print/rectangle on every path.
local function withHudTextSpy(fn)
  local graphics = love.graphics
  local texts = {}
  local rectangles = 0
  local originalPrint, originalRectangle = graphics.print, graphics.rectangle
  graphics.print = function(text)
    texts[#texts + 1] = tostring(text)
  end
  graphics.rectangle = function()
    rectangles = rectangles + 1
  end
  local ok, err = pcall(fn)
  graphics.print, graphics.rectangle = originalPrint, originalRectangle
  if not ok then
    error(err, 0)
  end
  return { texts = texts, rectangles = rectangles }
end

-- A development drawable state with stubbed host input/update edges so the
-- overlay toggle can be driven deterministically: empty alias sets, a
-- recording semantic-input spy, a no-op runtime update, and a no-op
-- actor-presentation sync. Rendering still goes through the real draw path.
local function overlayFixture(development)
  local state = drawableState(development)
  state.runtime.actionKeys = {}
  state.runtime.cancelKeys = {}
  state.runtime.menuKeys = {}
  local calls = {}
  local function record(name)
    return function()
      calls[#calls + 1] = name
    end
  end
  -- The spy intentionally implements only the pressed-edge subset the
  -- overlay toggle must not reach; the held-state machine stays with the
  -- real input owner. An open record keeps the partial spy free of static
  -- missing-fields diagnostics.
  ---@type table<string, any>
  local input = {
    calls = calls,
    pressAction = record("action"),
    pressCancel = record("cancel"),
    pressMenu = record("menu"),
    pressDirection = record("direction"),
  }
  state.runtime.input = input
  state.runtime.update = function() end
  state.actorPresentation.sync = function()
    return true
  end
  return state
end

-- Names the semantic-input edges the spy recorded. The call log lives
-- beside the pressed-edge subset on the test spy, not on the production
-- input owner.
---@param state table<string, any>
---@return string[]
local function inputCalls(state)
  return state.runtime.input.calls
end

-- The diagnostics toggle starts hidden, shows, and hides again without
-- reaching gameplay input: one lifecycle test covers the whole toggle.
-- The HUD reports map, player, and controls only; frame pacing lives on
-- the host strip and save status stays out of the frame.
function T.dev_mode_diagnostics_toggle_lifecycle_starts_hidden()
  local hidden = withHudGraphicsSpy(function()
    overlayFixture(true):draw()
  end)
  Assert.equal(hidden.print, 0, "dev mode must start with the overlay hidden")
  Assert.equal(hidden.rectangle, 0, "a hidden overlay draws no backdrop")

  local state = overlayFixture(true)
  state:toggleDeveloperDiagnostics()
  local shown = withHudTextSpy(function()
    state:draw()
  end)
  Assert.equal(#shown.texts, 3, "the toggle shows the map, player, and controls lines")
  local sawFailureLine = false
  for _, line in ipairs(shown.texts) do
    Assert.isNil(line:find("fps"), "frame pacing stays out of the developer HUD")
    Assert.isNil(line:find("save"), "save status must not appear in the overlay")
    if line:find("asset need", 1, true) then
      sawFailureLine = true
    end
  end
  Assert.isFalse(sawFailureLine, "a healthy run lists no asset failures")
  local mentionsToggle = false
  for _, line in ipairs(shown.texts) do
    if line:find("Shift+F3", 1, true) then
      mentionsToggle = true
    end
  end
  Assert.isTrue(mentionsToggle, "controls mention the Shift+F3 diagnostics toggle")
  state:toggleDeveloperDiagnostics()
  local toggled = withHudGraphicsSpy(function()
    state:draw()
  end)
  Assert.equal(toggled.print, 0, "the toggle hides the overlay again")
  Assert.equal(#inputCalls(state), 0, "the toggle reaches no gameplay input")

  local product = overlayFixture(false)
  product:toggleDeveloperDiagnostics()
  local counts = withHudGraphicsSpy(function()
    product:draw()
  end)
  Assert.equal(counts.print, 0, "the toggle stays inert outside dev mode")
end

-- A background asset preparation that failed is surfaced where a developer
-- looks, instead of being swallowed.
function T.dev_mode_overlay_lists_failed_asset_needs()
  local state = overlayFixture(true)
  local assetNeeds = state.runtime.assetNeeds
  assetNeeds:register("probe", {
    start = function()
      return {
        step = function()
          error("boom", 0)
        end,
        cancel = function() end,
      }
    end,
  })
  assetNeeds:enroll("probe:x")
  assetNeeds:step(1)
  state:toggleDeveloperDiagnostics()
  local spy = withHudTextSpy(function()
    state:draw()
  end)
  Assert.equal(#spy.texts, 4, "the overlay adds one line for the failed need")
  local listed = false
  for _, line in ipairs(spy.texts) do
    listed = listed
      or (
        line:find("asset need failed", 1, true) ~= nil
        and line:find("probe:x", 1, true) ~= nil
        and line:find("boom", 1, true) ~= nil
      )
  end
  Assert.isTrue(listed, "the line names the need and its failure")
end

-- Product mode (the default) renders no developer overlay.
function T.product_mode_draw_renders_no_developer_overlay()
  local counts = withHudGraphicsSpy(function()
    drawableState(false):draw()
  end)
  Assert.equal(counts.print, 0, "product mode must not print the developer overlay")
  Assert.equal(counts.rectangle, 0, "product mode must not draw the HUD backdrop")
end

-- Dev mode shows the developer overlay only after the diagnostics toggle.
function T.dev_mode_draw_shows_the_developer_overlay_after_toggle()
  local state = drawableState(true)
  state:toggleDeveloperDiagnostics()
  local counts = withHudGraphicsSpy(function()
    state:draw()
  end)
  Assert.equal(counts.print, 3, "one toggle shows the three developer overlay lines")
  Assert.equal(counts.rectangle, 1, "a visible overlay keeps the HUD backdrop")
end

-- Product mode ignores every developer bind: the F1/F2 persistence binds
-- never reach gameplay or render anything, and the field owns no frame
-- shortcut of its own: the host consumes that key before game routing.
function T.product_mode_ignores_all_developer_binds()
  local saves, resets = 0, 0
  local state = setmetatable({
    runtime = {
      actionKeys = {},
      cancelKeys = {},
      menuKeys = {},
      saveSession = function()
        saves = saves + 1
      end,
      reset = function()
        resets = resets + 1
      end,
    },
  }, FieldState)
  state:keypressed("f1")
  state:keypressed("f2")
  Assert.equal(saves, 0, "product mode must ignore the F1 developer save bind")
  Assert.equal(resets, 0, "product mode must ignore the F2 developer reset bind")

  local f3 = overlayFixture(false)
  f3:keypressed("f3")
  local counts = withHudGraphicsSpy(function()
    f3:draw()
  end)
  Assert.equal(counts.print, 0, "product mode never renders the overlay")
  Assert.equal(#inputCalls(f3), 0, "the field owns no frame shortcut")
  local dev = overlayFixture(true)
  dev:keypressed("f3")
  local devCounts = withHudGraphicsSpy(function()
    dev:draw()
  end)
  Assert.equal(devCounts.print, 0, "the field never toggles its overlay from a frame key")
  Assert.equal(#inputCalls(dev), 0, "an unbound frame key reaches no gameplay input")
end

-- The zoom keys are product camera controls and stay available in both modes.
function T.product_mode_keeps_the_documented_zoom_controls()
  local zooms = {}
  local changes = 0
  local state = setmetatable({
    runtime = {
      actionKeys = {},
      cancelKeys = {},
      menuKeys = {},
      fieldPixelScale = {
        zoomOut = function()
          zooms[#zooms + 1] = "out"
        end,
        zoomIn = function()
          zooms[#zooms + 1] = "in"
        end,
        reset = function()
          zooms[#zooms + 1] = "reset"
        end,
      },
      applyFieldPixelScaleChange = function()
        changes = changes + 1
      end,
    },
  }, FieldState)
  state:keypressed("-")
  state:keypressed("=")
  state:keypressed("0")
  Assert.deepEqual(zooms, { "out", "in", "reset" }, "zoom keys are product controls, not gated")
  Assert.equal(changes, 3, "each zoom key reapplies the camera projection")
end

return { tests = T }
