-- Graphics contract for the concrete option-control painters: selected
-- and unselected choice states sample their own source frames through the
-- shared image-pool leases, pressed arrow and footer states resolve their
-- compiled frames by animation age, and the project-authored slider draws
-- only its rail, fill, and borrowed bag thumb on the logical pixel
-- grid: a focused row is marked by the list selection strip, never by an
-- extra slider outline. Missing
-- art fails explicitly and every draw restores the borrowed graphics
-- state; releasing the borrowed leases returns pool references to
-- baseline.

local Assert = require("tests.support.Assert")
local LuaWriter = require("libs.codec.src.LuaWriter")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")

local T = {}

local function widgetsModule()
  local ok, mod = pcall(require, "game.hgss.src.ui.OptionsWidgets")
  Assert.isTrue(ok, "OptionsWidgets missing: " .. tostring(mod))
  return mod
end

local function sliderModule()
  local ok, mod = pcall(require, "libs.ui.src.Slider")
  Assert.isTrue(ok, "Slider missing: " .. tostring(mod))
  return mod
end

local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

local function preparedQuadFor(manifest, chrome)
  local image = assert(chrome.image, "the chrome lease carries its resolved image")
  local width, height = image:getWidth(), image:getHeight()
  local map = {}
  local slices = {}
  local function add(sequence)
    for _, frame in ipairs(assert(sequence.frames, "sequences carry frames")) do
      if map[frame] == nil then
        map[frame] =
          love.graphics.newQuad(frame.atlas.x, frame.atlas.y, frame.atlas.width, frame.atlas.height, width, height)
      end
    end
  end
  local function addSlices(sequence)
    for _, frame in ipairs(assert(sequence.frames, "sequences carry frames")) do
      if slices[frame] == nil then
        local atlas = assert(frame.atlas, "action frames carry their atlas rect")
        local slice = 3
        slices[frame] = {
          left = love.graphics.newQuad(atlas.x, atlas.y, slice, atlas.height, width, height),
          center = love.graphics.newQuad(
            atlas.x + slice,
            atlas.y,
            atlas.width - slice * 2,
            atlas.height,
            width,
            height
          ),
          right = love.graphics.newQuad(atlas.x + atlas.width - slice, atlas.y, slice, atlas.height, width, height),
        }
      end
    end
  end
  for _, size in ipairs({ "small", "wide" }) do
    add(manifest.options.choices[size].unselected)
    add(manifest.options.choices[size].selected)
  end
  for _, side in ipairs({ "left", "right" }) do
    add(manifest.options.arrows[side].idle)
    add(manifest.options.arrows[side].pressed)
  end
  for _, state in ipairs({ "normal", "focused", "pressed", "pressedFocused" }) do
    add(manifest.options.actions[state])
    addSlices(manifest.options.actions[state])
  end
  return function(frame, slice)
    if slice ~= nil then
      local prepared = slices[frame]
      Assert.notNil(prepared, "the caller prepares every drawn action slice")
      local quad = prepared[slice]
      Assert.notNil(quad, "the caller prepares the requested action slice")
      return quad
    end
    local quad = map[frame]
    Assert.notNil(quad, "the caller prepares every drawn frame")
    return quad
  end
end

-- The widget fixture's own manifest, chrome and slider thumb as a fixture-only
-- resident view: one resident reader serves the renderer's manifest and the
-- pool worker's payload, and no shared prepared path is read or written.
---@return GeneratedCacheFixture.ResidentView view
---@return table<string, unknown> manifest
local function optionsCache()
  local manifest = FieldUiFixture.manifest()
  FieldUiFixture.addOptionsContract(manifest)
  local view = GeneratedCacheFixture.resident("heartgold", {
    [FieldUiAssetCache.manifestPath()] = assert(LuaWriter.encode(manifest)),
    [FieldUiFixture.OPTIONS_CHROME_PATH] = FieldUiFixture.optionsChromeBytes(),
    [FieldUiFixture.OPTIONS_SLIDER_THUMB_PATH] = FieldUiFixture.optionsSliderThumbBytes(),
  })
  return view, manifest
end

local function acquireChrome(scope, pool, manifest)
  local entry = assert(manifest.assets[FieldUiAssetCache.ASSET.OPTIONS_CHROME])
  local token = pool:request(entry.image, POOLED_SAMPLER, "demand")
  local stalled = 0
  while true do
    local ok, status, failure = pcall(pool.poll, pool, token)
    if ok and status == "ready" then
      local lease = pool:acquire(token)
      return scope:own({
        release = function()
          pool:release(lease)
        end,
        lease = lease,
      }).lease
    end
    Assert.isTrue(
      ok and status == "pending",
      "chrome resolves through the pool worker: " .. tostring(status) .. " / " .. tostring(failure)
    )
    stalled = stalled + 1
    Assert.isTrue(stalled < 10000, "chrome acquisition stalls")
    if love.timer ~= nil then
      love.timer.sleep(0.001)
    end
  end
end

local function acquireThumb(scope, pool)
  local visual = FieldUiFixture.optionsSliderThumbVisual()
  local token = pool:request(visual.image, POOLED_SAMPLER, "demand")
  local stalled = 0
  while true do
    local ok, status, failure = pcall(pool.poll, pool, token)
    if ok and status == "ready" then
      local lease = pool:acquire(token)
      return scope:own({
        release = function()
          pool:release(lease)
        end,
        lease = lease,
      }).lease
    end
    Assert.isTrue(
      ok and status == "pending",
      "thumb resolves through the pool worker: " .. tostring(status) .. " / " .. tostring(failure)
    )
    stalled = stalled + 1
    Assert.isTrue(stalled < 10000, "thumb acquisition stalls")
    if love.timer ~= nil then
      love.timer.sleep(0.001)
    end
  end
end

local function setup(scope)
  local view, manifest = optionsCache()
  -- The session image owner borrows the selected CPU pair: one worker and one
  -- decoded budget for the test's lifetime, released after the pool.
  local runtime = SelectedAssetRuntimeFixture.new(view.reader, scope)
  local pool = ImageAssetPool.new(view.reader, { queue = runtime.preparationQueue, decoded = runtime.decoded })
  scope:own({
    release = function()
      pool:dispose()
      GeneratedCacheFixture.close(view)
    end,
  })
  local chrome = acquireChrome(scope, pool, manifest)
  local thumb = acquireThumb(scope, pool)
  return manifest, chrome, thumb
end

local function renderInto(scope, width, height, draw)
  local canvas = scope:own(love.graphics.newCanvas(width, height))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  draw()
  love.graphics.setCanvas()
  return scope:own(canvas:newImageData())
end

local function pixel(image, x, y)
  local r, g, b, a = image:getPixel(x, y)
  local function quantize(v)
    return math.floor(v * 255 + 0.5)
  end
  return { quantize(r), quantize(g), quantize(b), quantize(a) }
end

local function graphicsState()
  local r, g, b, a = love.graphics.getColor()
  local blend, blendAlpha = love.graphics.getBlendMode()
  return {
    canvas = love.graphics.getCanvas(),
    shader = love.graphics.getShader(),
    color = { r, g, b, a },
    blend = { blend, blendAlpha },
    lineWidth = love.graphics.getLineWidth(),
  }
end

local function assertSameState(before, after, label)
  Assert.isTrue(before.canvas == after.canvas, label .. " restores its canvas")
  Assert.isTrue(before.shader == after.shader, label .. " restores its shader")
  Assert.deepEqual(after.color, before.color, label .. " restores its color")
  Assert.deepEqual(after.blend, before.blend, label .. " restores its blend mode")
  Assert.equal(after.lineWidth, before.lineWidth, label .. " restores its line width")
end

function T.choice_and_pressed_states_sample_their_compiled_frames(scope)
  local Widgets = widgetsModule()
  local manifest, chrome = setup(scope)
  local quadFor = preparedQuadFor(manifest, chrome)
  local choice = assert(manifest.options.choices.small)
  local anchor = { x = 40, y = 30 }
  local function draw(selected)
    return renderInto(scope, 128, 64, function()
      Widgets.drawChoice(love.graphics, chrome, quadFor, choice, anchor, selected, 0)
    end)
  end
  local unselected = draw(false)
  local selected = draw(true)
  Assert.deepEqual(pixel(unselected, 40, 30), { 200, 40, 40, 255 }, "unselected samples its own patch frame")
  Assert.deepEqual(pixel(selected, 40, 30), { 40, 200, 40, 255 }, "selected samples its own pill frame")
  Assert.deepEqual(
    pixel(selected, 36, 30),
    { 40, 200, 40, 255 },
    "selected honors the signed source offset left of its anchor"
  )
  Assert.deepEqual(pixel(selected, 31, 30), { 0, 0, 0, 0 }, "pixels outside the frame rect stay untouched")
  -- Pressed states resolve their compiled frames by age through the same
  -- leases: a fresh press samples the first pressed frame, an aged press
  -- the second, and a one-shot press holds its terminal frame instead of
  -- wrapping while the unpressed side stays idle.
  local arrows = assert(manifest.options.arrows)
  local function drawPressed(side, age)
    return renderInto(scope, 128, 64, function()
      Widgets.drawCycle(love.graphics, chrome, quadFor, arrows, { x = 8, y = 24 }, { x = 104, y = 24 }, side, age)
    end)
  end
  local idle = drawPressed(nil, 0)
  Assert.deepEqual(pixel(idle, 10, 26), { 200, 40, 200, 255 }, "idle samples the idle arrow frame")
  local early = drawPressed("left", 0)
  Assert.deepEqual(pixel(early, 10, 26), { 40, 200, 200, 255 }, "a fresh press samples the first pressed frame")
  local late = drawPressed("left", 4)
  Assert.deepEqual(pixel(late, 10, 26), { 150, 80, 20, 255 }, "an aged press samples the second pressed frame")
  local clamped = drawPressed("left", 100000)
  Assert.deepEqual(
    pixel(clamped, 10, 26),
    { 150, 80, 20, 255 },
    "a one-shot press holds its terminal frame instead of wrapping"
  )
  local right = drawPressed("right", 0)
  Assert.deepEqual(pixel(right, 10, 26), { 200, 40, 200, 255 }, "the unpressed side stays idle")
  Assert.deepEqual(pixel(right, 106, 26), { 20, 150, 80, 255 }, "the pressed side samples its own arrow frames")
  local actions = assert(manifest.options.actions)
  local pressed = renderInto(scope, 128, 64, function()
    Widgets.drawAction(love.graphics, chrome, quadFor, actions, { x = 32, y = 40 }, "pressed", 3)
  end)
  Assert.deepEqual(pixel(pressed, 34, 42), { 200, 200, 90, 255 }, "an aged footer press samples its second frame")
end

function T.widened_action_stretches_its_middle_between_the_source_edges(scope)
  local Widgets = widgetsModule()
  local manifest, chrome = setup(scope)
  local quadFor = preparedQuadFor(manifest, chrome)
  local actions = assert(manifest.options.actions)
  local drawn = renderInto(scope, 128, 48, function()
    Widgets.drawAction(love.graphics, chrome, quadFor, actions, { x = 8, y = 8 }, "normal", 0, 80)
  end)
  Assert.deepEqual(pixel(drawn, 10, 12), { 90, 90, 200, 255 }, "a widened action paints its left edge")
  Assert.deepEqual(pixel(drawn, 50, 12), { 90, 90, 200, 255 }, "a widened action paints its stretched middle")
  Assert.deepEqual(pixel(drawn, 86, 12), { 90, 90, 200, 255 }, "a widened action paints its right edge")
  Assert.deepEqual(pixel(drawn, 88, 12), { 0, 0, 0, 0 }, "a widened action stops at its target width")
end

-- The slider thumb is the borrowed 32x24 bag visual drawn centered on
-- the track value: the caller prepares the full-image viewport once and
-- lends it with the borrowed visual extent, mirroring the renderer
-- contract.
local function thumbFor(thumbLease)
  local visual = FieldUiFixture.optionsSliderThumbVisual()
  local image = assert(thumbLease.image, "the thumb lease carries its resolved image")
  local width, height = image:getWidth(), image:getHeight()
  Assert.equal(width, visual.width, "the thumb resolves its borrowed visual width")
  Assert.equal(height, visual.height, "the thumb resolves its borrowed visual height")
  local quad = love.graphics.newQuad(0, 0, width, height, width, height)
  return {
    lease = thumbLease,
    quad = quad,
    width = width,
    height = height,
  }
end

function T.slider_thumb_centers_the_borrowed_bag_visual_on_the_track(scope)
  local Widgets = widgetsModule()
  local Slider = sliderModule()
  local _, _, thumbLease = setup(scope)
  local thumb = thumbFor(thumbLease)
  local resolved =
    Slider.resolve({ rect = { x = 10, y = 20, width = 210, height = 30 }, count = 5, index = 4, knobExtent = 32 })
  local style = {
    rail = { r = 0, g = 0, b = 1, a = 1 },
    fill = { r = 0, g = 1, b = 0, a = 1 },
  }
  -- The thumb ink is the fixture's flat borrowed-thumb color.
  local thumbInk = { 20, 170, 190, 255 }
  local before = graphicsState()
  local unfocused = renderInto(scope, 256, 64, function()
    Widgets.drawSlider(love.graphics, resolved, style, thumb)
  end)
  assertSameState(before, graphicsState(), "slider painting")
  local thumbRect = resolved.thumbRect
  local centerX = math.floor(thumbRect.x + thumbRect.width / 2)
  local centerY = math.floor(resolved.centerY)
  Assert.deepEqual(pixel(unfocused, centerX, centerY), thumbInk, "the thumb centers on the track value")
  Assert.deepEqual(
    pixel(unfocused, math.floor(resolved.trackStartX) + 2, centerY),
    { 0, 255, 0, 255 },
    "the traveled rail samples the fill treatment"
  )
  Assert.deepEqual(
    pixel(unfocused, math.floor(resolved.trackEndX) - 2, centerY),
    { 0, 0, 255, 255 },
    "the untraveled rail samples the rail treatment"
  )
  Assert.deepEqual(
    pixel(unfocused, resolved.rect.x, resolved.rect.y),
    { 0, 0, 0, 0 },
    "no focus outline leaks outside an unfocused slider"
  )
  -- The borrowed thumb draws at half size above the rail with its tip
  -- in the bar: the 12px-tall thumb spans the stop center minus 11 up
  -- to the bar, stays 16 wide, and leaves the bar below its tip and
  -- the fringe beside it clear while pixels clear of it keep the
  -- backdrop.
  Assert.deepEqual(pixel(unfocused, centerX, centerY - 3), thumbInk, "the thumb body covers the rail at the stop")
  Assert.deepEqual(pixel(unfocused, centerX, centerY - 11), thumbInk, "the thumb reaches its top edge above the rail")
  Assert.deepEqual(
    pixel(unfocused, centerX, centerY - 13),
    { 0, 0, 0, 0 },
    "the thumb stays inside its row above its top edge"
  )
  Assert.deepEqual(
    pixel(unfocused, centerX, centerY + 2),
    { 0, 0, 0, 0 },
    "the thumb tip stops in the bar instead of hanging below the rail"
  )
  Assert.deepEqual(
    pixel(unfocused, centerX + 9, centerY - 5),
    { 0, 0, 0, 0 },
    "the half-size thumb stays 16 wide around the stop center"
  )
  local focused = renderInto(scope, 256, 64, function()
    Widgets.drawSlider(love.graphics, resolved, style, thumb)
  end)
  local function hasFocusTone(image)
    for y = 0, 63 do
      for x = 0, 255 do
        local sampled = pixel(image, x, y)
        if sampled[1] == 255 and sampled[2] == 255 and sampled[3] == 0 and sampled[4] == 255 then
          return true, x, y
        end
      end
    end
    return false
  end
  local leaked, leakX, leakY = hasFocusTone(focused)
  Assert.isFalse(leaked, "a focused slider paints no extra outline beyond its rail and thumb")
  local thumbCenter = math.floor(thumbRect.x + thumbRect.width / 2)
  local railCenter = math.floor(resolved.centerY)
  Assert.deepEqual(pixel(focused, thumbCenter, railCenter), thumbInk, "the focused thumb keeps its center on the track")
  Assert.deepEqual(
    pixel(focused, math.floor(resolved.trackStartX) + 2, railCenter),
    { 0, 255, 0, 255 },
    "the focused traveled rail keeps its fill treatment"
  )
  Assert.deepEqual(
    pixel(focused, math.floor(resolved.trackEndX) - 2, railCenter),
    { 0, 0, 255, 255 },
    "the focused untraveled rail keeps its rail treatment"
  )
  assertSameState(before, graphicsState(), "focused slider painting")
end

function T.missing_art_fails_without_touching_graphics_state(scope)
  local Widgets = widgetsModule()
  local manifest, chrome = setup(scope)
  local quadFor = preparedQuadFor(manifest, chrome)
  local broken = {
    unselected = manifest.options.choices.small.unselected,
    selected = {
      frames = {
        {
          image = manifest.options.choices.small.selected.frames[1].image,
          atlas = { x = 100000, y = 0, width = 24, height = 16 },
          offset = { x = 0, y = 0 },
          ticks = 1,
        },
      },
      loop = true,
      bounds = { x = 0, y = 0, width = 24, height = 16 },
    },
  }
  local before = graphicsState()
  local ok, err = pcall(Widgets.drawChoice, love.graphics, chrome, quadFor, broken, { x = 8, y = 8 }, true, 0)
  Assert.isFalse(ok, "a frame outside its atlas must fail")
  Assert.isTrue(tostring(err):find("atlas", 1, true) ~= nil, "the failure names the atlas rect")
  assertSameState(before, graphicsState(), "failed choice painting")
  local okQuad, errQuad = pcall(Widgets.drawChoice, love.graphics, chrome, function()
    return nil
  end, manifest.options.choices.small, { x = 8, y = 8 }, false, 0)
  Assert.isFalse(okQuad, "a missing prepared quad must fail loudly")
  Assert.isTrue(tostring(errQuad):find("never prepared", 1, true) ~= nil, "the failure names the unmet preparation")
  assertSameState(before, graphicsState(), "failed quad lookup painting")
end

function T.release_returns_pool_references_to_baseline(scope)
  widgetsModule()
  local view, manifest = optionsCache()
  local settledImages = love.graphics.getStats().images
  local runtime = SelectedAssetRuntimeFixture.new(view.reader, scope)
  local pool = ImageAssetPool.new(view.reader, { queue = runtime.preparationQueue, decoded = runtime.decoded })
  local entry = assert(manifest.assets[FieldUiAssetCache.ASSET.OPTIONS_CHROME])
  local token = pool:request(entry.image, POOLED_SAMPLER, "demand")
  local chrome = nil
  for _ = 1, 10000 do
    local ok, status = pcall(pool.poll, pool, token)
    if ok and status == "ready" then
      chrome = pool:acquire(token)
      break
    end
    if love.timer ~= nil then
      love.timer.sleep(0.001)
    end
  end
  Assert.notNil(chrome, "chrome resolves through its lease")
  pool:release(chrome)
  pool:dispose()
  GeneratedCacheFixture.close(view)
  Assert.equal(love.graphics.getStats().images, settledImages, "disposing the pool releases its images")
end

return GraphicsSmoke.suite(T)
