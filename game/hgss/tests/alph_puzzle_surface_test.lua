-- The puzzle renderer's sprite draws: tiles and clear-pulse masks
-- ride their pooled leases through the palette-exact lease draw
-- (an indexed r8 lease drawn raw would render palette indices as
-- colors), anchored by each record's published origin rather than
-- a width/height guess. Graphics and leases are recording doubles
-- at the host seams; the renderer is the production one.

local Assert = require("tests.support.Assert")
local AlphPuzzleSurface = require("game.hgss.src.alph.AlphPuzzleSurface")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")

local T = {
  metadata = {
    tags = { "alph", "puzzle" },
  },
  tests = {},
}

local function color(r, g, b)
  return { r = r, g = g, b = b }
end

local function triple()
  return { foreground = color(1, 2, 3), shadow = color(4, 5, 6), background = color(7, 8, 9) }
end

-- A lease double mirroring the pool lease surface the renderer
-- borrows: an image plus the palette-exact draw.
local function fakeLease(image, records)
  return {
    image = image,
    width = 32,
    height = 32,
    draw = function(_, _, x, y, ...)
      records[#records + 1] = { via = "lease", image = image, x = x, y = y, args = { ... } }
    end,
  }
end

local function rendererWith(leases, clips, prepared)
  return AlphPuzzleSurface.newRenderer({
    manifest = {
      textColors = {
        hint = triple(),
        quit = { [0] = triple(), [1] = triple(), [2] = triple() },
        confirm = triple(),
      },
    },
    prepared = prepared or {},
    texts = {},
    clips = clips or {},
    patches = {},
    leases = leases,
    pulseLeases = leases,
    text1 = {},
    text4 = {},
    window = {},
    prompt = nil,
  })
end

function T.tests.tiles_draw_through_their_lease_at_the_published_origin()
  local leaseDraws = {}
  local rawDraws = {}
  local renderer = rendererWith({ ["tile.png"] = fakeLease("tileimg", leaseDraws) })
  local graphics = {
    draw = function(image, x, y, ...)
      rawDraws[#rawDraws + 1] = { image = image, x = x, y = y, args = { ... } }
    end,
  }
  local record = { image = "tile.png", width = 32, height = 32, offsetX = -16, offsetY = -16 }
  renderer:_drawTile(graphics, record, 100, 50, 0.25)
  Assert.equal(#rawDraws, 0, "tiles never draw their lease image raw")
  Assert.equal(#leaseDraws, 1, "the tile draws exactly once through its lease")
  local draw = leaseDraws[1]
  Assert.equal(draw.x, 84, "the tile anchors at cell + published origin x")
  Assert.equal(draw.y, 34, "the tile anchors at cell + published origin y")
  Assert.deepEqual(draw.args, { 0.25, 1, 1, 16, 16 }, "rotation pivots on the anchor")
end

function T.tests.cursors_draw_at_anchor_plus_the_frame_origin()
  local clip = MenuVisual.prepareClip({
    frames = {
      {
        visual = MenuVisual.visual({
          image = "cursor.png",
          width = 48,
          height = 32,
          offsetX = 5,
          offsetY = 7,
        }),
        durationTicks = 4,
      },
    },
    direction = "forward",
    playback = "once",
    loopFrom = 1,
  })
  local renderer = rendererWith({}, { [3] = clip }, { ["cursor.png"] = {} })
  local placements = {}
  local original = PreparedMenuVisual.drawPrepared
  PreparedMenuVisual.drawPrepared = function(_, _, placement)
    placements[#placements + 1] = placement
  end
  local ok, err = pcall(function()
    renderer:_drawCursor({}, 3, 48, 48, 0)
  end)
  PreparedMenuVisual.drawPrepared = original
  Assert.isTrue(ok, "the cursor draws: " .. tostring(err))
  Assert.equal(#placements, 1, "the cursor draws exactly once")
  Assert.equal(placements[1].x, 53, "the cursor honors the frame origin x")
  Assert.equal(placements[1].y, 55, "the cursor honors the frame origin y")
end

return T
