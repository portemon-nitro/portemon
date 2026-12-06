-- Indexed battle pictures resolve their source indices through the exact
-- staged palette before alpha discard in the isolated Pokepic pass.

local Assert = require("tests.support.Assert")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local BattlePicturePass = require("libs.hgss.src.presentation.BattlePicturePass")
local GxRenderer = require("libs.nds.src.love.GxRenderer")

local T = {}

local WIDTH, HEIGHT = 256, 192

local function solidImage(graphics, scope, red, green, blue)
  local data = love.image.newImageData(8, 8)
  for y = 0, 7 do
    for x = 0, 7 do
      data:setPixel(x, y, red, green, blue, 1)
    end
  end
  local image = scope:own(graphics.newImage(data))
  image:setFilter("nearest", "nearest")
  return image
end

local SAMPLER = { minFilter = "nearest", magFilter = "nearest", wrapX = "clamp", wrapY = "clamp" }

local function fullQuad(texture, color5, alpha5, kind)
  return {
    kind = kind or "picture",
    vertices = {
      { clipX = -4096, clipY = 4096, clipZ = 0, clipW = 4096, u = 0, v = 0 },
      { clipX = 4096, clipY = 4096, clipZ = 0, clipW = 4096, u = 1, v = 0 },
      { clipX = 4096, clipY = -4096, clipZ = 0, clipW = 4096, u = 1, v = 1 },
      { clipX = -4096, clipY = -4096, clipZ = 0, clipW = 4096, u = 0, v = 1 },
    },
    color5 = color5 or { r = 31, g = 0, b = 0 },
    alpha5 = alpha5 == nil and 31 or alpha5,
    polygonId = 5,
    image = texture,
    sampler = SAMPLER,
    flags = { cullMode = "none", fogEnabled = false },
  }
end

local function smallQuad(texture, half, color5)
  return {
    kind = "picture",
    vertices = {
      { clipX = -half, clipY = half, clipZ = 0, clipW = 4096, u = 0, v = 0 },
      { clipX = half, clipY = half, clipZ = 0, clipW = 4096, u = 1, v = 0 },
      { clipX = half, clipY = -half, clipZ = 0, clipW = 4096, u = 1, v = 1 },
      { clipX = -half, clipY = -half, clipZ = 0, clipW = 4096, u = 0, v = 1 },
    },
    color5 = color5 or { r = 31, g = 0, b = 0 },
    alpha5 = 31,
    polygonId = 5,
    image = texture,
    sampler = SAMPLER,
    flags = { cullMode = "none", fogEnabled = false },
  }
end

local function compositionFrame(overrides)
  local frame = {
    sourceTick = 1,
    engine = "main",
    animation = {},
    primitives = {},
    planes = {},
    objects = {},
    layout = { scale = 1, offsetX = 0, offsetY = 0 },
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      frame[key] = value
    end
  end
  return frame
end

-- Counts one host graphics entry point while the body runs, delegating
-- everything else to the real host. Restored even when the body fails.
---@param real table host graphics namespace
---@param name string graphics entry point under observation
---@param onCall fun(...: unknown) observer invoked before delegation
---@return table proxy namespace routing every other entry to the host
local function countingGraphics(real, name, onCall)
  local proxy = {}
  return setmetatable(proxy, {
    __index = function(_, key)
      local value = real[key]
      if key == name and type(value) == "function" then
        return function(...)
          onCall(...)
          return value(...)
        end
      end
      return value
    end,
  })
end

local function pixelOf(canvas, x, y)
  local data = canvas:newImageData()
  local red, green, blue, alpha = data:getPixel(x, y)
  data:release()
  return red, green, blue, alpha
end

local function checkSolid(red, green, blue, alpha, er, eg, eb, why)
  Assert.near(red, er, 0.02, why .. ": red")
  Assert.near(green, eg, 0.02, why .. ": green")
  Assert.near(blue, eb, 0.02, why .. ": blue")
  Assert.isTrue(alpha > 0.5, why .. ": output stays opaque")
end

function T.sub_menu_skips_world_staging_and_keeps_menu_pixels(scope)
  local graphics = love.graphics
  local redImage = solidImage(graphics, scope, 1, 0, 0)
  local pass = scope:own(BattlePicturePass.new(graphics))
  local staged = 0
  local originalDraw = GxRenderer.draw
  GxRenderer.draw = function(self, frame)
    staged = staged + 1
    return originalDraw(self, frame)
  end
  local ok, err = pcall(function()
    -- The sub engine draws first here: lazy 3D resources stay
    -- unbuilt while the menu still resolves exactly.
    local canvas = pass:render(
      graphics,
      compositionFrame({
        engine = "sub",
        planes = { menu = { color = { 1, 0, 0 } } },
      })
    )
    Assert.equal(staged, 0, "the sub menu never runs the discarded world staging path")
    local red, green, blue, alpha = pixelOf(canvas, 128, 96)
    checkSolid(red, green, blue, alpha, 1, 0, 0, "the menu plane still resolves solid red")
    pass:render(
      graphics,
      compositionFrame({
        primitives = { fullQuad(redImage) },
        planes = { battlefield = { color = { 0, 0, 1 } } },
      })
    )
    Assert.equal(staged, 1, "the main world stages once through the shared target")
  end)
  GxRenderer.draw = originalDraw
  if not ok then
    error(err, 0)
  end
end

function T.mosaic_only_menu_collapses_row_resolve(scope)
  local graphics = love.graphics
  local pass = scope:own(BattlePicturePass.new(graphics))
  local rowScissors = 0
  local proxy = countingGraphics(graphics, "setScissor", function(a, b, c, d)
    if d == 1 then
      rowScissors = rowScissors + 1
    end
  end)
  local function stripedMenu(lg)
    lg.setColor(0, 0, 1, 1)
    lg.rectangle("fill", 0, 0, WIDTH, HEIGHT)
    lg.setColor(1, 0, 0, 1)
    lg.rectangle("fill", 1, 0, 4, HEIGHT)
    lg.rectangle("fill", 9, 0, 4, HEIGHT)
  end
  local canvas = pass:render(
    proxy,
    compositionFrame({
      engine = "sub",
      planes = { menu = { draw = stripedMenu } },
      mosaic = { size = 4, layers = { menu = true } },
    })
  )
  Assert.equal(rowScissors, 0, "mosaic-only menu resolves in one pass without per-row scissors")
  local function at(x, y)
    return pixelOf(canvas, x, y)
  end
  local red, green, blue, alpha = at(6, 96)
  checkSolid(red, green, blue, alpha, 1, 0, 0, "mosaic samples the block origin (red rect)")
  red, green, blue, alpha = at(0, 96)
  checkSolid(red, green, blue, alpha, 0, 0, 1, "mosaic samples the block origin (blue fill)")
  red, green, blue, alpha = at(8, 96)
  checkSolid(red, green, blue, alpha, 0, 0, 1, "the next block starts from its own origin")
end

function T.combined_scanline_and_mosaic_keeps_row_order(scope)
  local graphics = love.graphics
  local pass = scope:own(BattlePicturePass.new(graphics))
  local rowScissors = 0
  local proxy = countingGraphics(graphics, "setScissor", function(a, b, c, d)
    if d == 1 then
      rowScissors = rowScissors + 1
    end
  end)
  local function stripedMenu(lg)
    lg.setColor(0, 0, 1, 1)
    lg.rectangle("fill", 0, 0, WIDTH, HEIGHT)
    lg.setColor(1, 0, 0, 1)
    lg.rectangle("fill", 1, 0, 4, HEIGHT)
    lg.rectangle("fill", 9, 0, 4, HEIGHT)
  end
  local rows = {}
  for row = 1, HEIGHT do
    if row <= 96 then
      rows[row] = { x = 0, y = 0 }
    else
      rows[row] = { x = 8, y = 0 }
    end
  end
  local canvas = pass:render(
    proxy,
    compositionFrame({
      engine = "sub",
      planes = { menu = { draw = stripedMenu } },
      scanlines = rows,
      scanlineLayer = "menu",
      mosaic = { size = 4, layers = { menu = true } },
    })
  )
  Assert.equal(rowScissors, 0, "contiguous scanline runs share one draw instead of per-row scissors")
  local red, green, blue, alpha = pixelOf(canvas, 6, 50)
  checkSolid(red, green, blue, alpha, 1, 0, 0, "the unscrolled half keeps its mosaic origin")
  red, green, blue, alpha = pixelOf(canvas, 6, 150)
  checkSolid(red, green, blue, alpha, 0, 0, 1, "the scrolled half samples through its own offset")
end

function T.stable_primitives_skip_identical_staging(scope)
  local graphics = love.graphics
  local redImage = solidImage(graphics, scope, 1, 0, 0)
  local pass = scope:own(BattlePicturePass.new(graphics))
  local staged = 0
  local originalDraw = GxRenderer.draw
  GxRenderer.draw = function(self, frame)
    staged = staged + 1
    return originalDraw(self, frame)
  end
  local ok, err = pcall(function()
    local frame = compositionFrame({
      primitives = { smallQuad(redImage, 1024) },
      planes = { battlefield = { color = { 0, 0, 1 } } },
    })
    pass:render(graphics, frame)
    Assert.equal(staged, 1, "the first world stages through the shared target")
    pass:render(graphics, frame)
    Assert.equal(staged, 1, "identical rows never restage the shared target")
    -- Rebuilt equal inputs with fresh table identities must also hit: the
    -- cache compares consumed values, never allocation identities. Sampler
    -- identity is not a rasterization input and is ignored.
    local rebuilt = compositionFrame({
      primitives = {
        {
          kind = "picture",
          vertices = {
            { clipX = -1024, clipY = 1024, clipZ = 0, clipW = 4096, u = 0, v = 0 },
            { clipX = 1024, clipY = 1024, clipZ = 0, clipW = 4096, u = 1, v = 0 },
            { clipX = 1024, clipY = -1024, clipZ = 0, clipW = 4096, u = 1, v = 1 },
            { clipX = -1024, clipY = -1024, clipZ = 0, clipW = 4096, u = 0, v = 1 },
          },
          color5 = { r = 31, g = 0, b = 0 },
          alpha5 = 31,
          polygonId = 5,
          image = redImage,
          sampler = { minFilter = "nearest", magFilter = "nearest", wrapX = "clamp", wrapY = "clamp" },
          flags = { cullMode = "none", fogEnabled = false },
        },
      },
      planes = { battlefield = { color = { 0, 0, 1 } } },
    })
    pass:render(graphics, rebuilt)
    Assert.equal(staged, 1, "rebuilt equal pictures reuse the world staging")
    -- Separately allocated equal alpha facts also hit by value.
    local function alphaQuad(usage)
      return {
        kind = "picture",
        vertices = {
          { clipX = -1024, clipY = 1024, clipZ = 0, clipW = 4096, u = 0, v = 0 },
          { clipX = 1024, clipY = 1024, clipZ = 0, clipW = 4096, u = 1, v = 0 },
          { clipX = 1024, clipY = -1024, clipZ = 0, clipW = 4096, u = 1, v = 1 },
          { clipX = -1024, clipY = -1024, clipZ = 0, clipW = 4096, u = 0, v = 1 },
        },
        color5 = { r = 31, g = 0, b = 0 },
        alpha5 = 31,
        polygonId = 5,
        image = redImage,
        alphaUsage = usage,
        flags = { cullMode = "none", fogEnabled = false },
      }
    end
    pass:render(graphics, compositionFrame({
      primitives = { alphaQuad({ hasZero = true, hasOpaque = true }) },
      planes = { battlefield = { color = { 0, 0, 1 } } },
    }))
    local beforeAlpha = staged
    pass:render(graphics, compositionFrame({
      primitives = { alphaQuad({ hasZero = true, hasOpaque = true }) },
      planes = { battlefield = { color = { 0, 0, 1 } } },
    }))
    Assert.equal(staged, beforeAlpha, "equal alpha facts reuse the world staging by value")
  end)
  GxRenderer.draw = originalDraw
  if not ok then
    error(err, 0)
  end
end

function T.changed_primitive_content_renders_exactly(scope)
  local graphics = love.graphics
  local greenImage = solidImage(graphics, scope, 0, 1, 0)
  local whiteImage = solidImage(graphics, scope, 1, 1, 1)
  local pass = scope:own(BattlePicturePass.new(graphics))
  local staged = 0
  local originalDraw = GxRenderer.draw
  GxRenderer.draw = function(self, frame)
    staged = staged + 1
    return originalDraw(self, frame)
  end
  local ok, err = pcall(function()
    local base = 0
    local frame = compositionFrame({
      primitives = { smallQuad(whiteImage, 1024) },
      planes = { battlefield = { color = { 0, 0, 1 } } },
    })
    local canvas = pass:render(graphics, frame)
    base = staged
    local red, green, blue, alpha = pixelOf(canvas, 128, 96)
    checkSolid(red, green, blue, alpha, 1, 0, 0, "the centered quad covers the battlefield")
    red, green, blue, alpha = pixelOf(canvas, 10, 10)
    checkSolid(red, green, blue, alpha, 0, 0, 1, "the corner keeps the battlefield")
    frame.primitives = { smallQuad(whiteImage, 1024, { r = 0, g = 31, b = 0 }) }
    canvas = pass:render(graphics, frame)
    Assert.isTrue(staged > base, "mutated material restages the world")
    base = staged
    red, green, blue, alpha = pixelOf(canvas, 128, 96)
    checkSolid(red, green, blue, alpha, 0, 1, 0, "the recolored quad updates its pixels")
    frame.primitives = {
      {
        kind = "picture",
        vertices = {
          { clipX = -4096, clipY = 4096, clipZ = 0, clipW = 4096, u = 0, v = 0 },
          { clipX = 4096, clipY = 4096, clipZ = 0, clipW = 4096, u = 1, v = 0 },
          { clipX = 0, clipY = -4096, clipZ = 0, clipW = 4096, u = 0.5, v = 1 },
        },
        color5 = { r = 31, g = 31, b = 31 },
        alpha5 = 31,
        polygonId = 5,
        image = whiteImage,
        sampler = SAMPLER,
        flags = { cullMode = "none", fogEnabled = false },
      },
    }
    canvas = pass:render(graphics, frame)
    Assert.isTrue(staged > base, "changed vertex count rebuilds the mesh")
    red, green, blue, alpha = pixelOf(canvas, 128, 40)
    checkSolid(red, green, blue, alpha, 1, 1, 1, "the triangle keeps its interior")
    red, green, blue, alpha = pixelOf(canvas, 10, 180)
    checkSolid(red, green, blue, alpha, 0, 0, 1, "no stale mesh tail draws past the triangle")
    frame.primitives = { smallQuad(greenImage, 1024, { r = 31, g = 31, b = 31 }) }
    canvas = pass:render(graphics, frame)
    red, green, blue, alpha = pixelOf(canvas, 128, 96)
    checkSolid(red, green, blue, alpha, 0, 1, 0, "the switched texture reaches the target")
    frame.primitives = {}
    canvas = pass:render(graphics, frame)
    red, green, blue, alpha = pixelOf(canvas, 128, 96)
    checkSolid(red, green, blue, alpha, 0, 0, 1, "the removed primitive leaves the battlefield")
  end)
  GxRenderer.draw = originalDraw
  if not ok then
    error(err, 0)
  end
end

function T.keyed_planes_and_obj_survive_main_sub_alternation(scope)
  local graphics = love.graphics
  local pass = scope:own(BattlePicturePass.new(graphics))
  local counts = { bg = 0, win = 0, obj = 0, wild = 0 }
  local function battlefield(lg)
    counts.bg = counts.bg + 1
    lg.setColor(0, 0, 1, 1)
    lg.rectangle("fill", 0, 0, WIDTH, HEIGHT)
  end
  local function narration(lg)
    counts.win = counts.win + 1
    lg.setColor(1, 0, 0, 1)
    lg.rectangle("fill", 16, 152, 216, 32)
  end
  local function hud(lg)
    counts.obj = counts.obj + 1
    lg.setColor(0, 1, 0, 1)
    lg.rectangle("fill", 10, 10, 20, 20)
  end
  local function wild(lg)
    counts.wild = counts.wild + 1
    lg.setColor(1, 1, 0, 1)
    lg.rectangle("fill", 200, 160, 20, 20)
  end
  local function mainFrame(windowKey, wildKey)
    local wildFragment = {
      objPriority = 0,
      submissionOrder = 2,
      oamMode = "normal",
      draw = wild,
    }
    if wildKey ~= nil then
      wildFragment.contentKey = wildKey
    end
    return compositionFrame({
      primitives = {},
      planes = {
        battlefield = { draw = battlefield, contentKey = "bg-stable" },
        window = { draw = narration, contentKey = windowKey },
      },
      objects = {
        { objPriority = 0, submissionOrder = 1, oamMode = "normal", draw = hud, contentKey = "hud-stable" },
        wildFragment,
      },
    })
  end
  local canvas = pass:render(graphics, mainFrame("win-one", "wild-stable"))
  Assert.deepEqual(counts, { bg = 1, win = 1, obj = 1, wild = 1 }, "the first frame paints every stage")
  canvas = pass:render(graphics, mainFrame("win-one", "wild-stable"))
  Assert.deepEqual(counts, { bg = 1, win = 1, obj = 1, wild = 1 }, "trusted stages reuse across identical frames")
  canvas = pass:render(graphics, mainFrame("win-two", "wild-stable"))
  Assert.deepEqual(counts, { bg = 1, win = 2, obj = 1, wild = 1 }, "only the changed window rerasterizes")
  canvas = pass:render(
    graphics,
    compositionFrame({
      engine = "sub",
      planes = { menu = { color = { 1, 0, 0 } } },
    })
  )
  canvas = pass:render(graphics, mainFrame("win-two", "wild-stable"))
  Assert.deepEqual(counts, { bg = 1, win = 2, obj = 1, wild = 1 }, "the sub engine never disturbs main caches")
  canvas = pass:render(graphics, mainFrame("win-two"))
  Assert.deepEqual(
    counts,
    { bg = 1, win = 2, obj = 2, wild = 2 },
    "keyless content reruns beside retained keyed stages"
  )
  local red, green, blue, alpha = pixelOf(canvas, 20, 20)
  checkSolid(red, green, blue, alpha, 0, 1, 0, "the retained object still covers the battlefield")
  red, green, blue, alpha = pixelOf(canvas, 100, 160)
  checkSolid(red, green, blue, alpha, 1, 0, 0, "the retained window still covers the battlefield")
  red, green, blue, alpha = pixelOf(canvas, 210, 170)
  checkSolid(red, green, blue, alpha, 1, 1, 0, "the volatile object repaints at its latest pixels")
end

function T.retained_stages_invalidate_on_failure_and_release_cleanly(scope)
  local graphics = love.graphics
  local greenImage = solidImage(graphics, scope, 0, 1, 0)
  local pass = scope:own(BattlePicturePass.new(graphics))
  local counts = { bg = 0, win = 0 }
  local shade = { 0, 0, 1 }
  local function battlefield(lg)
    counts.bg = counts.bg + 1
    lg.setColor(shade[1], shade[2], shade[3], 1)
    lg.rectangle("fill", 0, 0, WIDTH, HEIGHT)
  end
  local broken = false
  local function narration(lg)
    counts.win = counts.win + 1
    if broken then
      error("narration paint failed", 0)
    end
    lg.setColor(1, 0, 0, 1)
    lg.rectangle("fill", 16, 152, 216, 32)
  end
  local function frame(windowKey)
    return compositionFrame({
      primitives = {},
      planes = {
        battlefield = { draw = battlefield, contentKey = "bg-stable" },
        window = { draw = narration, contentKey = windowKey },
      },
    })
  end
  pass:render(graphics, frame("win-stable"))
  Assert.deepEqual(counts, { bg = 1, win = 1 }, "the first frame paints every stage")
  pass:render(graphics, frame("win-stable"))
  Assert.deepEqual(counts, { bg = 1, win = 1 }, "stable stages reuse while nothing changes")
  shade = { 0, 1, 0 }
  local canvas = pass:render(
    graphics,
    compositionFrame({
      primitives = {},
      planes = {
        battlefield = { draw = battlefield },
        window = { draw = narration, contentKey = "win-stable" },
      },
    })
  )
  Assert.deepEqual(counts, { bg = 2, win = 1 }, "keyless content stays fresh beside retained stages")
  local kept = canvas:newImageData()
  local kr, kg, kb = kept:getPixel(10, 10)
  kept:release()
  checkSolid(kr, kg, kb, 1, 0, 1, 0, "the changed battlefield reaches the output")
  broken = true
  local failure = Assert.throws(function()
    pass:render(graphics, frame("win-new"))
  end, "a failing callback propagates")
  Assert.isTrue(
    string.find(tostring(failure), "narration paint failed") ~= nil,
    "the original failure reaches the caller"
  )
  Assert.deepEqual(counts, { bg = 2, win = 2 }, "the failed stage attempted its repaint")
  broken = false
  shade = { 0, 0, 1 }
  canvas = pass:render(graphics, frame("win-stable"))
  Assert.deepEqual(counts, { bg = 3, win = 3 }, "the failed stage reruns while nothing valid is lost")
  canvas = pass:render(graphics, frame("win-stable"))
  Assert.deepEqual(counts, { bg = 3, win = 3 }, "recovered stages revalidate")
  local red, green, blue, alpha = pixelOf(canvas, 10, 10)
  checkSolid(red, green, blue, alpha, 0, 0, 1, "no partial failure output is ever published")
  pass:release()
  pass:release()
  local rebuilt = BattlePicturePass.new(graphics)
  scope:own(rebuilt)
  canvas = rebuilt:render(
    graphics,
    compositionFrame({
      primitives = { fullQuad(greenImage, { r = 31, g = 31, b = 31 }) },
      planes = { battlefield = { color = { 0, 0, 1 } } },
    })
  )
  red, green, blue, alpha = pixelOf(canvas, 128, 96)
  checkSolid(red, green, blue, alpha, 0, 1, 0, "a rebuilt pass renders after release")
end

-- F06: a keyed plane that fails while replaced by a volatile painter must
-- not keep its old valid claim behind corrupted pixels. After catching the
-- volatile failure, rendering the original key (with a changed resolve)
-- repaints from the keyed painter and matches a fresh renderer.
function T.keyed_to_volatile_failure_invalidates_before_retry(scope)
  local graphics = love.graphics
  local pass = scope:own(BattlePicturePass.new(graphics))
  local paints = 0
  local function keyed(lg)
    paints = paints + 1
    lg.setColor(1, 0, 0, 1)
    lg.rectangle("fill", 0, 0, WIDTH, HEIGHT)
  end
  local function frame(entry)
    return compositionFrame({ primitives = {}, planes = { battlefield = entry } })
  end
  pass:render(graphics, frame({ draw = keyed, contentKey = "bg-key" }))
  Assert.equal(paints, 1, "the keyed plane paints once")
  pass:render(graphics, frame({ draw = keyed, contentKey = "bg-key" }))
  Assert.equal(paints, 1, "the stable keyed plane reuses")
  local volatileThrows = false
  local function volatile(lg)
    lg.setColor(0, 1, 0, 1)
    lg.rectangle("fill", 0, 0, WIDTH, HEIGHT)
    if volatileThrows then
      error("volatile paint failed", 0)
    end
  end
  volatileThrows = true
  local failure = Assert.throws(function()
    pass:render(graphics, frame({ draw = volatile }))
  end, "a failing volatile repaint propagates")
  Assert.isTrue(string.find(tostring(failure), "volatile paint failed") ~= nil)
  local canvas = pass:render(graphics, frame({ draw = keyed, contentKey = "bg-key" }))
  Assert.isTrue(paints >= 2, "the keyed painter repaints after the volatile failure")
  local red, green, blue, alpha = pixelOf(canvas, 10, 10)
  checkSolid(red, green, blue, alpha, 1, 0, 0, "the retried keyed plane restores its pixels")
end

function T.indexed_picture_uses_palette_alpha_and_color(scope, context)
  local graphics = love.graphics
  if not graphics.getImageFormats().r8 then
    context:skip("this host reports no indexed (r8) texture support")
  end

  local indices = {}
  for y = 0, 7 do
    for x = 0, 7 do
      indices[#indices + 1] = string.char(x < 4 and 0 or 1)
    end
  end
  local source = scope:own(graphics.newImage(love.image.newImageData(8, 8, "r8", table.concat(indices))))
  local paletteData = love.image.newImageData(2, 1)
  paletteData:setPixel(0, 0, 1, 0, 1, 0)
  paletteData:setPixel(1, 0, 0.25, 0.5, 0.75, 1)
  local palette = scope:own(graphics.newImage(paletteData))
  source:setFilter("nearest", "nearest")
  palette:setFilter("nearest", "nearest")

  local pass = scope:own(BattlePicturePass.new(graphics))
  local canvas = pass:render(graphics, {
    {
      kind = "picture",
      image = source,
      palette = palette,
      imageKind = "r8",
      centerX = 128,
      centerY = 96,
      zCenter = 0,
      width = 8,
      height = 8,
      tintR = 1,
      tintG = 1,
      tintB = 1,
      alpha = 1,
    },
  })
  local pixels = canvas:newImageData()
  local _, _, _, transparentAlpha = pixels:getPixel(125, 96)
  local red, green, blue, opaqueAlpha = pixels:getPixel(131, 96)
  Assert.equal(transparentAlpha, 0, "palette index zero keeps its transparent alpha")
  Assert.near(red, 0.25, 1 / 255, "opaque indexed pixels resolve the palette red")
  Assert.near(green, 0.5, 1 / 255, "opaque indexed pixels resolve the palette green")
  Assert.near(blue, 0.75, 1 / 255, "opaque indexed pixels resolve the palette blue")
  Assert.equal(opaqueAlpha, 1, "opaque indexed pixels keep their palette alpha")
end

-- A failed primitive sync must discard the retained slots through
-- their owner so the next synchronization rebuilds instead of reusing a
-- signature from a partially applied update. Warm a valid quad, fail a
-- changed same-size quad with an indexed image but no palette (material
-- validation throws), retry the original, and compare against a fresh
-- pass. Repeat with a resized fan to cover the replacement/release path.
function T.failed_primitive_sync_discards_slots_and_rebuilds(scope)
  local graphics = love.graphics
  local redImage = solidImage(graphics, scope, 1, 0, 0)
  local pass = scope:own(BattlePicturePass.new(graphics))
  local function frameFor(primitives)
    return compositionFrame({
      primitives = primitives,
      planes = { battlefield = { color = { 0, 0, 1 } } },
    })
  end
  local quadA = fullQuad(redImage, { r = 31, g = 0, b = 0 })
  local first = pass:render(graphics, frameFor({ quadA }))
  local fr, fg, fb, fa = pixelOf(first, 128, 96)
  checkSolid(fr, fg, fb, fa, 1, 0, 0, "the warmed quad renders red")
  -- Same-size failure: changed UVs with an indexed image but no palette.
  local badSame = fullQuad(redImage, { r = 0, g = 31, b = 0 })
  badSame.vertices = {
    { clipX = -4096, clipY = 4096, clipZ = 0, clipW = 4096, u = 0.25, v = 0 },
    { clipX = 4096, clipY = 4096, clipZ = 0, clipW = 4096, u = 1, v = 0 },
    { clipX = 4096, clipY = -4096, clipZ = 0, clipW = 4096, u = 1, v = 1 },
    { clipX = -4096, clipY = -4096, clipZ = 0, clipW = 4096, u = 0, v = 1 },
  }
  badSame.imageKind = "r8"
  badSame.palette = nil
  local failure = Assert.throws(function()
    pass:render(graphics, frameFor({ badSame }))
  end, "indexed composition without a palette fails")
  Assert.isTrue(string.find(tostring(failure), "palette") ~= nil, "the palette assertion reaches the caller")
  local retried = pass:render(graphics, frameFor({ quadA }))
  local rr, rg, rb, ra = pixelOf(retried, 128, 96)
  checkSolid(rr, rg, rb, ra, 1, 0, 0, "retrying the original quad restores red")
  local fresh = scope:own(BattlePicturePass.new(graphics))
  local expected = fresh:render(graphics, frameFor({ quadA }))
  local er, eg, eb, ea = pixelOf(expected, 128, 96)
  Assert.near(rr, er, 0.02, "retried red matches a fresh pass")
  Assert.near(rg, eg, 0.02, "retried green matches a fresh pass")
  Assert.near(rb, eb, 0.02, "retried blue matches a fresh pass")
  -- Resized failure: a five-vertex fan with the same palette violation.
  local badSized = fullQuad(redImage, { r = 0, g = 0, b = 31 })
  badSized.vertices = {
    { clipX = -4096, clipY = 4096, clipZ = 0, clipW = 4096, u = 0, v = 0 },
    { clipX = 0, clipY = 4096, clipZ = 0, clipW = 4096, u = 0.5, v = 0 },
    { clipX = 4096, clipY = 4096, clipZ = 0, clipW = 4096, u = 1, v = 0 },
    { clipX = 4096, clipY = -4096, clipZ = 0, clipW = 4096, u = 1, v = 1 },
    { clipX = -4096, clipY = -4096, clipZ = 0, clipW = 4096, u = 0, v = 1 },
  }
  badSized.imageKind = "r8"
  badSized.palette = nil
  local sizedFailure = Assert.throws(function()
    pass:render(graphics, frameFor({ badSized }))
  end, "a resized indexed primitive without a palette fails")
  Assert.isTrue(string.find(tostring(sizedFailure), "palette") ~= nil)
  local retriedAgain = pass:render(graphics, frameFor({ quadA }))
  local sr, sg, sb, sa = pixelOf(retriedAgain, 128, 96)
  checkSolid(sr, sg, sb, sa, 1, 0, 0, "retry after a resized failure restores red")
  -- Two-primitive failure: a first valid mutation followed by an invalid
  -- second primitive must still discard the earlier mutation.
  local mutated = fullQuad(redImage, { r = 0, g = 31, b = 0 })
  mutated.vertices = {
    { clipX = -4096, clipY = 4096, clipZ = 0, clipW = 4096, u = 0.25, v = 0 },
    { clipX = 4096, clipY = 4096, clipZ = 0, clipW = 4096, u = 1, v = 0 },
    { clipX = 4096, clipY = -4096, clipZ = 0, clipW = 4096, u = 1, v = 1 },
    { clipX = -4096, clipY = -4096, clipZ = 0, clipW = 4096, u = 0, v = 1 },
  }
  local badSecond = fullQuad(redImage, { r = 0, g = 0, b = 31 })
  badSecond.imageKind = "r8"
  badSecond.palette = nil
  local twoFailure = Assert.throws(function()
    pass:render(graphics, frameFor({ mutated, badSecond }))
  end, "a second invalid primitive fails after a first mutation")
  Assert.isTrue(string.find(tostring(twoFailure), "palette") ~= nil)
  local retriedTwo = pass:render(graphics, frameFor({ quadA }))
  local tr, tg, tb, ta = pixelOf(retriedTwo, 128, 96)
  checkSolid(tr, tg, tb, ta, 1, 0, 0, "retry after a two-primitive failure restores red")
  local freshTwo = scope:own(BattlePicturePass.new(graphics))
  local expectedTwo = freshTwo:render(graphics, frameFor({ quadA }))
  local xr, xg, xb, _ = pixelOf(expectedTwo, 128, 96)
  Assert.near(tr, xr, 0.02, "two-primitive retry matches a fresh pass")
  Assert.near(tg, xg, 0.02, "two-primitive retry green matches")
  Assert.near(tb, xb, 0.02, "two-primitive retry blue matches")
end

return GraphicsSmoke.suite(T)
