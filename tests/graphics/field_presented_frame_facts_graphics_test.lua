-- Presented-frame facts through the real draw path: the normal world draw
-- publishes copied view/projection, the host-logical viewport, and
-- actor facts; transition captures never replace them and release clears
-- them. Real matrices and viewports, no scene compilation.

local Assert = require("tests.support.Assert")
local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local FieldViewport = require("libs.hgss.src.presentation.FieldViewport")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local Matrix4 = require("libs.math.src.Matrix4")
local loveGraphics = love.graphics

local table32 = {}
for index = 1, 32 do
  table32[index] = 0
end

local T = {}

local function realCamera()
  local eye = { 0, 9, 11 }
  local center = { 0, 0, 1 }
  local up = { 0, 1, 0 }
  return {
    zoom = 1,
    view = function()
      return Matrix4.lookAt(eye, center, up)
    end,
    projection = function()
      return Matrix4.perspective(math.rad(60), 64 / 48, 0.5, 100)
    end,
    billboardProjection = function()
      return Matrix4.perspective(math.rad(60), 64 / 48, 0.5, 100)
    end,
  }
end

local function environment()
  return {
    edgeColors = { [0] = 0, 0, 0, 0, 0, 0, 0, 0 },
    fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = table32 },
  }
end

function T.normal_draw_publishes_copied_frame_facts(scope)
  local renderer = scope:own(FieldRenderer.new())
  local target = scope:own(loveGraphics.newCanvas(64, 48, { format = "rgba8", dpiscale = 1 }))
  loveGraphics.setCanvas(target)
  loveGraphics.clear(0, 0, 0, 1)

  local camera = realCamera()
  local viewport = FieldViewport.new(64, 48, { mode = "strict" })
  renderer:draw(environment(), camera, {}, nil, viewport, 0)

  local facts = renderer:presentedFrameFacts()
  Assert.notNil(facts, "a normal world draw publishes pick facts")
  Assert.equal(#facts.view, 16)
  Assert.equal(#facts.projection, 16)
  Assert.equal(facts.worldViewport.width, viewport.worldViewport.width)
  Assert.equal(facts.worldViewport.height, viewport.worldViewport.height)
  Assert.isTrue(#facts.actors == 0, "a sprite-less frame publishes no actor facts")
  -- Copies, not live camera buffers: mutating the camera afterwards must
  -- not move the published frame.
  local firstView, firstProjection = facts.view[1], facts.projection[1]
  renderer:draw(environment(), camera, {}, nil, viewport, 0)
  local again = renderer:presentedFrameFacts()
  Assert.isTrue(again ~= facts, "each normal draw replaces the facts record")
  Assert.isTrue(again.view ~= facts.view, "matrix copies are never retained live views")
  Assert.equal(again.view[1], firstView, "a stable camera republishes stable values")
  Assert.equal(again.projection[1], firstProjection)
end

function T.capture_draws_never_replace_pick_facts(scope)
  local renderer = scope:own(FieldRenderer.new())
  local target = scope:own(loveGraphics.newCanvas(64, 48, { format = "rgba8", dpiscale = 1 }))
  loveGraphics.setCanvas(target)
  loveGraphics.clear(0, 0, 0, 1)

  local camera = realCamera()
  local viewport = FieldViewport.new(64, 48, { mode = "strict" })
  renderer:draw(environment(), camera, {}, nil, viewport, 0)
  local facts = assert(renderer:presentedFrameFacts(), "a normal draw publishes facts first")
  renderer:captureTransitionLayers(environment(), camera, {}, nil, viewport, 0)
  Assert.isTrue(
    renderer:presentedFrameFacts() == facts,
    "transition capture keeps the previous normal frame's facts"
  )
end

return GraphicsSmoke.suite(T)
