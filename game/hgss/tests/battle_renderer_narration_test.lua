-- Battle narration matches the retail message window and its font palette.

local Assert = require("tests.support.Assert")
local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")

local T = {}

function T.narration_uses_the_retail_window_and_font_background()
  local drawnWindow, drawnColors = nil, nil
  local palette = {}
  for index = 0, 15 do
    palette[index + 1] = { r = index, g = index * 2, b = index * 3 }
  end
  local graphics = {}
  function graphics.getColor()
    return 1, 1, 1, 1
  end
  function graphics.setColor() end
  function graphics.transformPoint(x, y)
    return x, y
  end
  function graphics.push() end
  function graphics.pop() end
  function graphics.intersectScissor() end
  function graphics.draw() end
  BattleRenderer.drawPane({
    graphics = graphics,
    text = {
      drawTextForRole = function(role, _, _, _, colors)
        Assert.equal(role, "narration", "battle message uses the narration font")
        drawnColors = colors
      end,
    },
    windows = {
      drawWindow = function(box, _, background)
        drawnWindow = { box = box, background = background }
      end,
    },
    assets = {
      drawable = function()
        return nil
      end,
      renderPictures = function(_, drawGraphics, frame)
        local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
        CompositionFrameDrain.drain(drawGraphics, frame)
        return { handle = "picture-composite" }
      end,
    },
    frameKey = "default",
  }, {
    battlers = {},
    effectInstances = {},
    hudPatchSpans = {},
    message = "message",
    textPalettes = { narration = { colors = palette } },
  }, "detail", {})

  Assert.deepEqual(drawnWindow.box, { x = 16, y = 152, width = 216, height = 32 }, "retail message window bounds")
  Assert.deepEqual(
    drawnWindow.background,
    { 15 / 255, 30 / 255, 45 / 255, 1 },
    "the window fills with message palette color 15"
  )
  Assert.deepEqual(drawnColors.foreground, { r = 1, g = 2, b = 3 }, "message prints in palette color 1")
  Assert.deepEqual(drawnColors.shadow, { r = 2, g = 4, b = 6 }, "message shadows in palette color 2")
  Assert.deepEqual(drawnColors.background, { r = 15, g = 30, b = 45 }, "glyph cells match the window fill")
end

function T.narration_window_uses_its_live_source_scroll()
  local drawnWindow = nil
  local palette = {}
  for index = 0, 15 do
    palette[index + 1] = { r = index, g = index * 2, b = index * 3 }
  end
  local graphics = {}
  function graphics.getColor()
    return 1, 1, 1, 1
  end
  function graphics.setColor() end
  function graphics.transformPoint(x, y)
    return x, y
  end
  function graphics.push() end
  function graphics.pop() end
  function graphics.intersectScissor() end
  function graphics.draw() end
  BattleRenderer.drawPane({
    graphics = graphics,
    text = { drawTextForRole = function() end },
    windows = {
      drawWindow = function(box)
        drawnWindow = box
      end,
    },
    assets = {
      drawable = function()
        return nil
      end,
      renderPictures = function(_, drawGraphics, frame)
        local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
        CompositionFrameDrain.drain(drawGraphics, frame)
        return { handle = "picture-composite" }
      end,
    },
    frameKey = "default",
  }, {
    battlers = {},
    effectInstances = {},
    hudPatchSpans = {},
    message = "message",
    messageScrollY = -51,
    textPalettes = { narration = { colors = palette } },
  }, "detail", {})

  Assert.equal(drawnWindow.y, 101, "the retail message window begins 51 pixels below its resting position")
end

-- render_text.c ScrollWindow: a \f scroll moves the printed lines up
-- inside the fixed window, clipped to it, while the frame stays put.
function T.narration_text_scrolls_inside_its_fixed_window()
  local drawnWindow, lines, scissors = nil, {}, {}
  local palette = {}
  for index = 0, 15 do
    palette[index + 1] = { r = index, g = index, b = index }
  end
  local graphics = {}
  function graphics.getColor()
    return 1, 1, 1, 1
  end
  function graphics.setColor() end
  function graphics.transformPoint(x, y)
    return x, y
  end
  function graphics.push() end
  function graphics.pop() end
  function graphics.intersectScissor(x, y, width, height)
    scissors[#scissors + 1] = { x = x, y = y, width = width, height = height }
  end
  function graphics.draw() end
  BattleRenderer.drawPane({
    graphics = graphics,
    text = {
      drawTextForRole = function(_, content, x, y)
        lines[#lines + 1] = { content = content, x = x, y = y }
      end,
    },
    windows = {
      drawWindow = function(box)
        drawnWindow = box
      end,
    },
    assets = {
      drawable = function()
        return nil
      end,
      renderPictures = function(_, drawGraphics, frame)
        local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
        CompositionFrameDrain.drain(drawGraphics, frame)
        return { handle = "picture-composite" }
      end,
    },
    frameKey = "default",
  }, {
    battlers = {},
    effectInstances = {},
    hudPatchSpans = {},
    message = "AB\nCD",
    messageTextScrollY = 8,
    textPalettes = { narration = { colors = palette } },
  }, "detail", {})

  Assert.deepEqual(drawnWindow, { x = 16, y = 152, width = 216, height = 32 }, "the window frame never scrolls")
  Assert.deepEqual(lines, {
    { content = "AB", x = 16, y = 144 },
    { content = "CD", x = 16, y = 160 },
  }, "both lines rise by the scroll offset")
  Assert.deepEqual(
    scissors[#scissors],
    { x = 16, y = 152, width = 216, height = 32 },
    "the rising lines clip to the window"
  )
end

-- Retail raises the level-up stat window's BG over the HP boxes by
-- dropping every box to OAM priority 1 while the window is open, so the
-- window covers the player box instead of drawing under it.
function T.level_up_stats_window_draws_over_the_hud()
  local palette = {}
  for index = 0, 15 do
    palette[index + 1] = { r = index, g = index, b = index }
  end
  local graphics = {}
  function graphics.getColor()
    return 1, 1, 1, 1
  end
  function graphics.setColor() end
  function graphics.transformPoint(x, y)
    return x, y
  end
  function graphics.push() end
  function graphics.pop() end
  function graphics.intersectScissor() end
  function graphics.draw() end
  local function composedFrame(levelUpStats)
    local captured = nil
    BattleRenderer.drawPane({
      graphics = graphics,
      text = { drawTextForRole = function() end },
      windows = { drawWindow = function() end },
      assets = {
        drawable = function()
          return nil
        end,
        renderPictures = function(_, _, frame)
          captured = frame
          return { handle = "picture-composite" }
        end,
      },
      frameKey = "default",
    }, {
      battlers = {},
      effectInstances = {},
      hudPatchSpans = {},
      message = "message",
      levelUpStats = levelUpStats,
      textPalettes = { narration = { colors = palette } },
    }, "detail", {})
    return assert(captured, "the detail pane composes one main frame")
  end

  local plain = composedFrame(nil)
  local windowPriority = plain.animation.priority.window --[[@as integer]]
  -- Detail composes the ball on its own translucent-capable fragment
  -- ahead of the HUD fragment so the capture fade can blend the ball
  -- while HUD stays normal. The invariant is HUD priority relative to
  -- the stat window, not a particular submission-order integer or an
  -- unnecessary empty draw pass: only the HUD drops to priority 1
  -- while the window is open, and the ball fragment (when present)
  -- stays at 0.
  local function priorities(frame)
    local values = {}
    for _, fragment in ipairs(frame.objects) do
      if type(fragment) == "table" and type(fragment.objPriority) == "number" then
        values[#values + 1] = fragment.objPriority
      end
    end
    return values
  end
  local function countPriority(frame, priority)
    local found = 0
    for _, value in ipairs(priorities(frame)) do
      if value == priority then
        found = found + 1
      end
    end
    return found
  end
  Assert.isTrue(#plain.objects >= 1, "the detail frame carries its HUD fragment with or without a ball pass")
  Assert.equal(countPriority(plain, 1), 0, "no HUD drops behind the window without the stat window")
  Assert.isTrue(countPriority(plain, windowPriority) >= 1, "the HUD shares the window's top priority and wins ties")

  local leveled = composedFrame({ rows = { { label = "Max. HP", value = "+3" } } })
  Assert.equal(leveled.animation.priority.window, windowPriority, "the stat window keeps its top BG priority")
  Assert.equal(countPriority(leveled, 1), 1, "exactly the HUD drops behind the open level-up stat window")
end

-- The successful-catch fade runs the ball as a translucent OBJ with the
-- native EVA/EVB pair: the production compositor blends the translucent
-- ball against the second planes with first-target NONE, keeping every
-- native second plane eligible so world3d/window/transition stay
-- translucent alongside the battlefield. A scripted compositor blend
-- never replaces the live capture coefficients, and the retired actor
-- returns control to the ordinary scene blend.
function T.capture_fade_projects_native_register_through_production_composition()
  local palette = {}
  for index = 0, 15 do
    palette[index + 1] = { r = index, g = index, b = index }
  end
  local graphics = {}
  function graphics.getColor()
    return 1, 1, 1, 1
  end
  function graphics.setColor() end
  function graphics.transformPoint(x, y)
    return x, y
  end
  function graphics.push() end
  function graphics.pop() end
  function graphics.intersectScissor() end
  function graphics.draw() end
  local function composedCapture(spriteBlend, compositorBlend, ballThrow, systemBlend)
    local captured = nil
    BattleRenderer.drawPane({
      graphics = graphics,
      text = { drawTextForRole = function() end },
      windows = { drawWindow = function() end },
      assets = {
        drawable = function()
          return nil
        end,
        renderPictures = function(_, _, frame)
          captured = frame
          return { handle = "picture-composite" }
        end,
      },
      frameKey = "default",
    }, {
      battlers = {},
      effectInstances = {},
      hudPatchSpans = {},
      message = "message",
      textPalettes = { narration = { colors = palette } },
      spriteBlend = spriteBlend,
      openingPresentation = ballThrow ~= nil and { ballThrow = ballThrow } or nil,
      sceneAnimation = {
        main = {
          systemBlend = systemBlend,
          compositor = compositorBlend ~= nil and { blend = compositorBlend } or {},
        },
      },
    }, "detail", {})
    return assert(captured, "the detail pane composes one main frame")
  end
  local cases = {
    { a = 15, b = 1 },
    { a = 8, b = 8 },
    { a = 1, b = 15 },
    { a = 0, b = 16 },
  }
  for _, sample in ipairs(cases) do
    -- A live translucent capture actor owns the register: its
    -- coefficients win over an explicit compositor write and every
    -- native second plane stays eligible with first-target NONE.
    -- The conflicting ordinary system masks ride the composed frame
    -- to prove the capture branch replaces rather than overlays them.
    local ball = { visible = true, oamMode = "translucent", fadeAlpha = sample.a, fadeBeta = sample.b }
    local conflictingSystem = {
      blend = nil,
      firstTarget = { world3d = true },
      secondTarget = { battlefield = true },
      objTargets = { first = true },
    }
    local frame = composedCapture(
      { blendCoefficientA = sample.a, blendCoefficientB = sample.b },
      { mode = "alpha", eva = 8, evb = 8, evy = 0 },
      ball,
      conflictingSystem
    )
    local blend = assert(frame.animation.blend, "the capture frame carries its blend register")
    Assert.equal(blend.mode, "alpha", "the capture fade blends as translucent OBJ")
    Assert.equal(blend.eva, sample.a, "the capture fade carries native EVA")
    Assert.equal(blend.evb, sample.b, "the capture fade carries native EVB")
    local targets = assert(frame.animation.secondTarget, "the capture frame carries its second-target mask")
    Assert.isTrue(targets.battlefield == true, "the battlefield stays eligible under the fade")
    Assert.isTrue(targets.world3d == true, "world3d stays eligible under the fade")
    Assert.isTrue(targets.window == true, "the window plane stays eligible under the fade")
    Assert.isTrue(targets.transition == true, "the transition plane stays eligible under the fade")
    local first = frame.animation.firstTarget or {}
    Assert.isTrue(next(first) == nil, "the capture fade marks no first-target plane")
    local objs = assert(frame.animation.objTargets, "the capture frame carries its OBJ mask")
    Assert.isTrue(objs.second == true, "the capture fade blends the OBJ second plane")
    Assert.isTrue(objs.first ~= true, "the capture fade never marks the OBJ first plane")
  end
  -- An ordinary scalar move patch without the capture actor keeps the
  -- generic arbitration: the explicit compositor blend wins and no
  -- capture second-target expansion applies.
  do
    local generic = composedCapture(
      { blendCoefficientA = 15, blendCoefficientB = 1 },
      { mode = "alpha", eva = 8, evb = 8, evy = 0 },
      nil,
      nil
    )
    Assert.equal(
      generic.animation.blend.eva,
      8,
      "the ordinary task keeps compositor precedence without the capture actor"
    )
    Assert.equal(
      generic.animation.blend.evb,
      8,
      "the ordinary task keeps compositor precedence without the capture actor"
    )
    local firstOrdinary = assert(generic.animation.firstTarget, "the ordinary task marks its first-target plane")
    Assert.isTrue(firstOrdinary.world3d == true, "the ordinary scalar patch marks the world first-target")
    local secondOrdinary = assert(generic.animation.secondTarget, "the ordinary task marks its second-target plane")
    Assert.isTrue(secondOrdinary.battlefield == true, "the ordinary scalar patch keeps the battlefield second-target")
  end
  local retired = composedCapture(nil, nil, nil, nil)
  Assert.isTrue(
    retired.animation.blend.mode ~= "alpha" or retired.animation.blend.eva ~= 0,
    "the retired fade releases the capture register"
  )
end

-- Strip quads segregate by graphics namespace and strip dimensions: the same
-- tile index through another namespace allocates a distinct quad, a modded
-- wider strip allocates wider geometry, and returning to the original width
-- reuses the original quad object without reallocation.
function T.strip_quads_segregate_by_graphics_namespace_and_strip_dimensions()
  local FakeGraphics = require("tests.support.FakeGraphics")
  local palette = {}
  for index = 0, 15 do
    palette[index + 1] = { r = index, g = index, b = index }
  end
  local stripWidth = 128
  local art = {
    getWidth = function()
      return stripWidth
    end,
    getHeight = function()
      return 8
    end,
  }
  local assets = {
    drawable = function()
      return art
    end,
  }
  local objects = { { tile = 0, width = 256, height = 64, x = 0, y = 0 } }
  local view = {
    hudPatchSpans = {
      nickname = {
        {
          sideType = 0,
          spans = {
            { tile = 0, count = 8 },
            { tile = 8, count = 8 },
            { tile = 16, count = 8 },
            { tile = 24, count = 8 },
          },
        },
      },
      level = { { sideType = 0, spans = { { tile = 100, count = 3 }, { tile = 110, count = 3 } } } },
    },
    textPalettes = { hud = { colors = palette } },
  }
  local section = { digitBase = 200 }
  local battler = { name = "ABC", level = 5 }
  local text = { drawTextForRole = function() end }
  local transform = { x = 0, y = 0, scale = 1 }
  local function instrumented()
    local graphics = FakeGraphics.new()
    local calls = 0
    local originalNewQuad = graphics.newQuad
    graphics.newQuad = function(x, y, w, h, imgW, imgH)
      calls = calls + 1
      return originalNewQuad(x, y, w, h, imgW, imgH)
    end
    return graphics, function()
      return calls
    end
  end
  local graphicsA, callsA = instrumented()
  local graphicsB, callsB = instrumented()
  local function drawWith(graphics)
    BattleRenderer.drawCompactHudPrinters(
      graphics,
      text,
      assets,
      view,
      "hud",
      section,
      objects,
      battler,
      0,
      false,
      transform
    )
  end
  drawWith(graphicsA)
  Assert.isTrue(callsA() > 0, "the first draw allocates quads for its geometry")
  local quadsA = {}
  for _, record in ipairs(graphicsA.draws) do
    if record.quad ~= nil then
      quadsA[#quadsA + 1] = record.quad
    end
  end
  drawWith(graphicsB)
  Assert.equal(callsB(), callsA(), "another namespace allocates its own quads")
  local quadsB = {}
  for _, record in ipairs(graphicsB.draws) do
    if record.quad ~= nil then
      quadsB[#quadsB + 1] = record.quad
    end
  end
  Assert.equal(#quadsB, #quadsA, "both namespaces draw the same quad sequence")
  for index, quad in ipairs(quadsA) do
    Assert.isTrue(quad ~= quadsB[index], "quads never leak across graphics namespaces")
    Assert.deepEqual(
      { quadsB[index].x, quadsB[index].y, quadsB[index].w, quadsB[index].h },
      { quad.x, quad.y, quad.w, quad.h },
      "the other namespace draws the same quad geometry"
    )
  end
  stripWidth = 256
  local beforeWide = callsA()
  drawWith(graphicsA)
  Assert.isTrue(callsA() > beforeWide, "a modded wider strip allocates new quads")
  local wideQuad = nil
  for _, record in ipairs(graphicsA.draws) do
    if record.quad ~= nil and record.quad.imgW == 256 then
      wideQuad = record.quad
    end
  end
  Assert.notNil(wideQuad, "the wider strip draws with wider quad geometry")
  Assert.equal(wideQuad.imgW, 256, "the modded strip width reaches the quad")
  stripWidth = 128
  local beforeReuse = callsA()
  local drawsBefore = #graphicsA.draws
  drawWith(graphicsA)
  Assert.equal(callsA(), beforeReuse, "returning to the original width allocates no new quads")
  local position = 0
  for index = drawsBefore + 1, #graphicsA.draws do
    local record = graphicsA.draws[index]
    if record.quad ~= nil then
      position = position + 1
      Assert.isTrue(record.quad == quadsA[position], "the original width reuses its original quad object")
    end
  end
  Assert.equal(position, #quadsA, "the redraw draws the full original quad sequence")
end

return { tests = T }
