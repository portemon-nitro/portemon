-- Off-battle particle overlays resolve through the same exact Gx target
-- the battle composition uses: same-ID translucent pixels reject the
-- repeat instead of double-blending, translucent order follows native
-- submission instead of far-first depth, and the (alpha5 + 1) / 32 weight
-- matches melonDS AlphaBlend. Synthetic fixtures only; no ROM data.

local Assert = require("tests.support.Assert")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local BattlePicturePass = require("libs.hgss.src.presentation.BattlePicturePass")

local T = {}

local function solidImage(scope, red, green, blue)
  local data = scope:own(love.image.newImageData(8, 8))
  for y = 0, 7 do
    for x = 0, 7 do
      data:setPixel(x, y, red, green, blue, 1)
    end
  end
  local image = scope:own(love.graphics.newImage(data))
  image:setFilter("nearest", "nearest")
  return image
end

-- One centered 128x96-pixel quad in clip units (w preserved per vertex so
-- the shared target divides exactly like the battle path).
---@param image table texture handle behind the primitive
---@param color5 table<string, integer> five-bit vertex color
---@param alpha5 integer effective five-bit alpha
---@param polygonId integer native polygon identity
---@param ordinal integer native submission order
---@param usage table<string, boolean>? compiled per-texture alpha coverage
---@param format integer? raw NSBTX texture format
---@param clipZ number? shared clip z, default 0
local function primitive(image, color5, alpha5, polygonId, ordinal, usage, format, clipZ)
  local z = clipZ or 0
  local quad = {
    { x = -2048, y = 1024, z = z, w = 4096 },
    { x = 2048, y = 1024, z = z, w = 4096 },
    { x = 2048, y = -1024, z = z, w = 4096 },
    { x = -2048, y = -1024, z = z, w = 4096 },
  }
  local vertices = {}
  for index, corner in ipairs(quad) do
    local u, v = 0, 0
    if index == 2 or index == 3 then
      u = 1
    end
    if index >= 3 then
      v = 1
    end
    vertices[#vertices + 1] = {
      clipX = corner.x,
      clipY = corner.y,
      clipZ = corner.z,
      clipW = corner.w,
      u = u,
      v = v,
    }
  end
  return {
    vertices = vertices,
    color5 = color5,
    alpha5 = alpha5,
    polygonId = polygonId,
    material = image,
    submissionOrdinal = ordinal,
    flags = { cullMode = "none", fogEnabled = false, translucentDepthWrite = false, depthEqual = false },
    alphaUsage = usage,
    textureFormat = format,
  }
end

local function partialUsage()
  return { hasZero = false, hasPartial = true, hasOpaque = false }
end

local function render(scope, graphics, pass, primitives)
  local canvas = pass:renderParticles(graphics, primitives)
  local data = scope:own(canvas:newImageData())
  return data
end

local function pixel(data, x, y)
  local red, green, blue, alpha = data:getPixel(x, y)
  return red, green, blue, alpha
end

-- The shared translucent contract in one pass setup: same-ID repeats
-- compose once (melonDS PlotTranslucentPixel rejects a pixel whose last
-- translucent polygon ID matches), distinct IDs blend twice, and order
-- follows native submission under GX_SORTMODE_MANUAL instead of
-- far-first depth.
function T.translucent_blend_follows_hardware_id_and_submission(scope)
  local graphics = love.graphics
  local pass = scope:own(BattlePicturePass.new(graphics))
  local white = solidImage(scope, 1, 1, 1)
  local red = { r = 31, g = 0, b = 0 }
  local blue = { r = 0, g = 0, b = 31 }

  local single = render(scope, graphics, pass, {
    primitive(white, red, 16, 7, 1, partialUsage(), 3),
  })
  local _, _, _, singleAlpha = pixel(single, 128, 96)
  Assert.near(singleAlpha, 16 / 31, 0.02, "one translucent quad lands its own alpha")
  local double = render(scope, graphics, pass, {
    primitive(white, red, 16, 7, 1, partialUsage(), 3),
    primitive(white, red, 16, 7, 2, partialUsage(), 3),
  })
  local dr, dg, db, da = pixel(double, 128, 96)
  local sr, sg, sb, sa = pixel(single, 128, 96)
  Assert.near(dr, sr, 0.02, "the repeat submission does not brighten red")
  Assert.near(dg, sg, 0.02, "the repeat submission does not brighten green")
  Assert.near(db, sb, 0.02, "the repeat submission does not brighten blue")
  Assert.near(da, sa, 0.02, "the repeat submission does not raise alpha")
  -- A positive control with distinct IDs must blend twice, proving the
  -- equality above comes from ID rejection rather than a dead second quad.
  -- The second quad carries alpha 24 so the max-alpha rule raises the
  -- composed alpha above the single-quad value.
  local distinct = render(scope, graphics, pass, {
    primitive(white, red, 16, 7, 1, partialUsage(), 3),
    primitive(white, red, 24, 8, 2, partialUsage(), 3),
  })
  local _, _, _, distinctAlpha = pixel(distinct, 128, 96)
  Assert.isTrue(distinctAlpha > sa + 0.1, "distinct polygon IDs blend the overlap twice")

  -- Far red (clip z +2048) submitted before near blue (clip z -2048): a
  -- far-first pass would paint blue over red in both orders. Alpha 8
  -- keeps the blend asymmetric enough to read: with w = 9 the top
  -- contributor keeps 9/32 of its channels instead of near-half.
  local redFar = primitive(white, red, 8, 7, 1, partialUsage(), 3, 2048)
  local blueNear = primitive(white, blue, 8, 8, 2, partialUsage(), 3, -2048)
  local redFirst = render(scope, graphics, pass, { redFar, blueNear })
  local blueFirst = render(scope, graphics, pass, { blueNear, redFar })
  local r1, _, b1 = pixel(redFirst, 128, 96)
  local r2, _, b2 = pixel(blueFirst, 128, 96)
  Assert.isTrue(math.abs(r1 - r2) > 0.1, "submission order selects the top contributor")
  Assert.isTrue(math.abs(b1 - b2) > 0.1, "submission order selects the top contributor on blue")
  -- The hardware weight is (alpha5 + 1) / 32 per melonDS AlphaBlend in
  -- six-bit channels: red over blue resolves to floor(63 * 9 / 32) = 17,
  -- not the host float mix.
  Assert.near(r2, 17 / 63, 0.03, "red over blue blends with the hardware weight")
end

return GraphicsSmoke.suite(T)
