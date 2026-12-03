-- The closed-field Menu badge uses the palette-aware draw lease.
local Assert = require("tests.support.Assert")
local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")

local T = { tests = {} }

function T.tests.closed_menu_badge_draws_through_its_image_lease()
  local rawDraws = 0
  local drawnLease = nil
  local graphics = {
    push = function() end,
    pop = function() end,
    origin = function() end,
    intersectScissor = function() end,
    translate = function() end,
    scale = function() end,
    setColor = function() end,
    rectangle = function() end,
    newQuad = function(_, _, _, _, width, height)
      Assert.equal(width, 64, "the quad uses the atlas lease width")
      Assert.equal(height, 16, "the quad uses the atlas lease height")
      return {}
    end,
    draw = function()
      rawDraws = rawDraws + 1
    end,
  }
  local lease = {
    width = 64,
    height = 16,
    drawQuad = function(self, drawGraphics)
      Assert.equal(drawGraphics, graphics, "the lease receives the host graphics namespace")
      drawnLease = self
    end,
  }
  local resources = setmetatable({
    textRenderer = {
      fontDef = { palette = { [2] = { 1, 1, 1 }, [3] = { 0, 0, 0 }, [16] = { 0, 0, 0 } } },
      drawTextWithPalette = function() end,
      windowBackgroundColor = function()
        return { r = 0, g = 0, b = 0 }
      end,
    },
    windowRenderer = { drawWindow = function() end },
    applicationFrameIndex = 1,
    _inputGlyphLease = lease,
  }, FieldPresentationResources)
  local originalGraphics = love.graphics
  love.graphics = graphics
  local ok, failure = xpcall(function()
    resources:drawClosedHudMenu({
      visualLogical = { x = 0, y = 0, width = 100, height = 32 },
      hint = { x = 0, y = 0, width = 16, height = 16 },
    }, {
      frame = { x = 0, y = 0, width = 100, height = 32 },
      scale = 1,
      origin = { x = 0, y = 0 },
      clipRect = { x = 0, y = 0, width = 100, height = 32 },
    })
  end, debug.traceback)
  love.graphics = originalGraphics
  if not ok then
    error(failure, 0)
  end
  Assert.equal(drawnLease, lease, "the menu badge is drawn by its pooled lease")
  Assert.equal(rawDraws, 0, "the menu never draws the indexed source texture directly")
end

return T
