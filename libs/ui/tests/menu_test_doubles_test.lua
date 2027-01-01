-- Shared menu test doubles: one graphics/pool/font/measurement set
-- replaces the hand-built fakes new menus otherwise repeat. These
-- tests prove the doubles satisfy the real consumers -- the menu
-- visual bundle over the image scope, prepared menu text, and the
-- application presentation session -- not merely that they construct.

local Assert = require("tests.support.Assert")
local Doubles = require("tests.support.MenuTestDoubles")

local T = { tests = {} }

local PATH = "assets/generated/menu/double.g4im"

function T.tests.graphics_records_state_quads_and_draws_then_resets()
  local graphics = Doubles.graphics()
  graphics.setColor(0.25, 0.5, 0.75, 1)
  local r, g, b, a = graphics.getColor()
  Assert.deepEqual({ r, g, b, a }, { 0.25, 0.5, 0.75, 1 }, "setColor stores the current color")
  local shader = { tag = "fake-shader" }
  graphics.setShader(shader)
  Assert.isTrue(graphics.getShader() == shader, "setShader stores the current shader")

  local quad = graphics.newQuad(4, 2, 16, 8, 64, 32)
  local vx, vy, vw, vh = quad:getViewport()
  Assert.deepEqual({ vx, vy, vw, vh }, { 4, 2, 16, 8 }, "the fake quad reports its viewport")
  local tw, th = quad:getTextureDimensions()
  Assert.deepEqual({ tw, th }, { 64, 32 }, "the fake quad reports its texture dimensions")
  Assert.equal(quad.releaseCount, 0, "a fresh quad is unreleased")
  quad:release()
  Assert.equal(quad.releaseCount, 1, "quad release is recorded")

  graphics.rectangle("fill", 1, 2, 3, 4)
  graphics.push("all")
  graphics.translate(5, 6)
  graphics.scale(2, 3)
  graphics.origin()
  graphics.pop()
  local image = { tag = "fake-image" }
  graphics.draw(image, quad, 10, 20)
  Assert.equal(graphics.count("draw"), 1, "draw is recorded once")
  local draw = graphics.calls("draw")[1]
  Assert.isTrue(draw[1] == image and draw[2] == quad, "draw records its image and quad by identity")
  Assert.deepEqual({ draw[3], draw[4] }, { 10, 20 }, "draw records its position")
  Assert.equal(graphics.count("rectangle"), 1, "rectangle is recorded")
  Assert.equal(graphics.count("push"), 1, "push is recorded")
  Assert.equal(graphics.count("pop"), 1, "pop is recorded")
  Assert.equal(graphics.count("translate"), 1, "translate is recorded")
  Assert.equal(graphics.count("scale"), 1, "scale is recorded")
  Assert.equal(graphics.count("origin"), 1, "origin is recorded")

  Assert.throws(function()
    graphics.newQuad(0, 0, 0, 8, 64, 32)
  end, "a zero-width quad is rejected")
  Assert.throws(function()
    graphics.setColor("red", 0, 0, 1)
  end, "a non-numeric color is rejected")
  Assert.throws(function()
    graphics.pop()
  end, "popping an empty transform stack is rejected")

  graphics.reset()
  Assert.equal(graphics.count("draw"), 0, "reset clears recorded draws")
  Assert.equal(#graphics.quads, 0, "reset clears recorded quads")
  local cr, cg, cb, ca = graphics.getColor()
  Assert.deepEqual({ cr, cg, cb, ca }, { 1, 1, 1, 1 }, "reset restores the default color")
  Assert.isNil(graphics.getShader(), "reset clears the current shader")
end

function T.tests.image_pool_acquires_releases_once_and_reports_configured_failure()
  local pool = Doubles.imagePool({ [PATH] = { width = 64, height = 32 } })
  local sampler = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
  local token = pool:request(PATH, sampler, "demand")
  Assert.equal(pool:poll(token), "ready", "a staged double polls ready")
  local lease = pool:acquire(token)
  Assert.equal(lease.path, PATH, "the lease names its path")
  Assert.equal(lease.width, 64, "the lease carries the registered width")
  Assert.equal(lease.height, 32, "the lease carries the registered height")
  Assert.equal(lease.image:getWidth(), 64, "the lease image reports its width")
  Assert.equal(lease.image:getHeight(), 32, "the lease image reports its height")
  local iw, ih = lease.image:getDimensions()
  Assert.deepEqual({ iw, ih }, { 64, 32 }, "the lease image reports its dimensions")
  Assert.equal(#pool.requests, 1, "the request is recorded")
  Assert.isTrue(pool.requests[1].path == PATH, "the recorded request names its path")
  Assert.isTrue(pool.leases[1] == lease, "the acquired lease is recorded")

  Assert.isTrue(pool:release(lease), "the first release succeeds")
  Assert.isFalse(pool:release(lease), "a double release reports false instead of succeeding twice")
  Assert.equal(#pool.released, 1, "only the first release is recorded as released")
  Assert.isTrue(pool.released[1] == lease, "the released lease is recorded by identity")

  -- The default size applies to paths that were never registered.
  local other = pool:request("assets/generated/menu/default.g4im", sampler, "demand")
  local defaultLease = pool:acquire(other)
  Assert.equal(defaultLease.width, 256, "unregistered paths default to 256 wide")
  Assert.equal(defaultLease.height, 192, "unregistered paths default to 192 high")
  Assert.isTrue(pool:release(defaultLease))

  local doomed = pool:request("assets/generated/menu/doomed.g4im", sampler, "demand")
  Assert.isTrue(pool:cancel(doomed), "cancelling a staged token succeeds")
  Assert.isFalse(pool:cancel(doomed), "cancelling a consumed token reports false")
  Assert.throws(function()
    pool:poll(doomed)
  end, "polling a cancelled token is rejected")

  pool:failPath("assets/generated/menu/doomed.g4im", "injected double failure")
  local failed = pool:request("assets/generated/menu/doomed.g4im", sampler, "demand")
  local status, message = pool:poll(failed)
  Assert.equal(status, "failed", "a configured failure polls failed")
  Assert.equal(message, "injected double failure", "the configured failure message travels")
  Assert.throws(function()
    pool:acquire(failed)
  end, "a failed token never acquires")
  Assert.isTrue(pool:cancel(failed), "a failed token still cancels cleanly")

  Assert.throws(function()
    pool:request("", sampler, "demand")
  end, "an empty path is rejected")
  Assert.throws(function()
    pool:register(PATH, 0, 32)
  end, "a non-positive registered size is rejected")
  Assert.throws(function()
    pool:release({ image = lease.image, width = 64, height = 32, path = PATH })
  end, "releasing a foreign lease is rejected")
end

function T.tests.font_renderer_measures_prepares_and_records_palette_draws()
  local PreparedMenuText = require("libs.hgss.src.ui.PreparedMenuText")
  local font = Doubles.fontRenderer()
  Assert.equal(font.fontDef.letterSpacing, 0, "the default letter spacing is zero")
  Assert.equal(font.fontDef.glyphs[font.fontDef.charmap.A].advance, 8, "the default glyph advance is eight")
  local tokens = PreparedMenuText.glyphTokens("AB", font.fontDef)
  Assert.equal(font:lineWidth(tokens), 16, "line width sums glyph advances")
  Assert.isTrue(font:prepareLineQuads(tokens), "quad preparation succeeds")
  Assert.equal(#font.preparedLines, 1, "prepared lines are recorded")
  Assert.isTrue(font.preparedLines[1] == tokens, "the prepared line records its tokens")
  local palette = { tag = "palette" }
  Assert.isTrue(font:drawLineWithPalette(tokens, 3, 4, palette), "palette drawing succeeds")
  Assert.equal(#font.drawnLines, 1, "palette draws are recorded")
  Assert.isTrue(font.drawnLines[1].tokens == tokens, "the palette draw records its tokens")
  Assert.deepEqual({ font.drawnLines[1].x, font.drawnLines[1].y }, { 3, 4 }, "the palette draw records its origin")
  Assert.isTrue(font.drawnLines[1].palette == palette, "the palette draw records its palette")

  local custom = Doubles.fontRenderer({ advance = 5 })
  Assert.equal(custom:lineWidth(tokens), 10, "a custom advance changes measurement")
  Assert.throws(function()
    font:lineWidth({ { kind = "glyph", code = 9999 } })
  end, "measuring an unknown glyph is rejected")
end

function T.tests.menu_visual_bundle_prepares_adopts_and_draws_a_region_through_the_doubles()
  local MenuVisualBundle = require("libs.hgss.src.ui.MenuVisualBundle")
  local pool = Doubles.imagePool({ [PATH] = { width = 64, height = 32 } })
  local graphics = Doubles.graphics()
  local scope = MenuVisualBundle.new(pool, graphics)
  local declaration = MenuVisualBundle.image({
    image = PATH,
    width = 16,
    height = 8,
    offsetX = 2,
    offsetY = -1,
    region = { x = 4, y = 2, width = 16, height = 8 },
  })
  Assert.equal(#pool.requests, 0, "declaring a visual makes no pool request")
  local result = scope:prepare({ tile = declaration }, { remaining = 64 })
  Assert.equal(result.kind, "ready", "the region visual prepares over the doubles: " .. tostring(result.error))
  Assert.equal(#pool.requests, 1, "the selected path requests once")
  local retire = scope:adopt(result.candidate)
  Assert.isNil(retire(), "adoption retirement is clean")

  result.assets.tile:draw(graphics, 100, 50)
  Assert.equal(graphics.count("draw"), 1, "the adopted leaf paints exactly once")
  local draw = graphics.calls("draw")[1]
  Assert.isTrue(draw[1] == pool.leases[1].image, "the draw paints the pooled lease image")
  local quad = draw[2]
  local vx, vy, vw, vh = quad:getViewport()
  Assert.deepEqual({ vx, vy, vw, vh }, { 4, 2, 16, 8 }, "the painted quad viewport matches the declared region")
  local tw, th = quad:getTextureDimensions()
  Assert.deepEqual({ tw, th }, { 64, 32 }, "the painted quad texture size matches the lease")
  Assert.deepEqual({ draw[3], draw[4] }, { 102, 49 }, "the declared signed offsets apply once at the anchor")

  Assert.isNil(scope:release(), "scope release is clean")
  Assert.equal(#pool.released, 1, "the lease returns exactly once on release")
  Assert.equal(quad.releaseCount, 1, "the owned quad releases exactly once")
end

function T.tests.menu_visual_bundle_surfaces_a_pool_failure_without_publishing()
  local MenuVisualBundle = require("libs.hgss.src.ui.MenuVisualBundle")
  local pool = Doubles.imagePool({ [PATH] = { width = 64, height = 32 } })
  pool:failPath(PATH, "injected pool failure")
  local scope = MenuVisualBundle.new(pool, Doubles.graphics())
  local result = scope:prepare(
    {
      tile = MenuVisualBundle.image({
        image = PATH,
        width = 16,
        height = 8,
        offsetX = 0,
        offsetY = 0,
        region = { x = 0, y = 0, width = 16, height = 8 },
      }),
    },
    { remaining = 64 }
  )
  Assert.equal(result.kind, "failed", "a failed pool poll never reports ready")
  Assert.isTrue(
    type(result.error) == "string" and result.error:find("injected pool failure", 1, true) ~= nil,
    "the pool failure cause travels: " .. tostring(result.error)
  )
  Assert.equal(#pool.leases, 0, "a failed preparation acquires nothing")
  Assert.isNil(scope:release(), "release after failure is clean")
end

function T.tests.prepared_menu_text_prepares_adopts_and_reads_lines_over_the_double_font()
  local PreparedMenuText = require("libs.hgss.src.ui.PreparedMenuText")
  local font = Doubles.fontRenderer()
  local tokens = PreparedMenuText.glyphTokens("AB", font.fontDef)
  tokens[#tokens + 1] = { kind = "eos" }
  local texts = PreparedMenuText.new()
  local candidate = texts:prepareCandidate({ { bucket = "roles", key = "idle", font = font, width = 152, tokens = tokens } })
  Assert.isNil(texts:get("roles", "idle"), "the candidate is invisible before adoption")
  texts:adopt(candidate)
  local lines = assert(texts:get("roles", "idle"), "the adopted view carries the prepared lines")
  Assert.equal(#lines, 1, "the plain spec lays out one line")
  Assert.equal(lines[1].x, 0, "the first line sits at the print origin x")
  Assert.equal(lines[1].y, 0, "the first line sits at the print origin y")
  local text = ""
  for _, token in ipairs(lines[1].tokens) do
    if token.kind == "glyph" then
      text = text .. (token.text or "?")
    end
  end
  Assert.equal(text, "AB", "the prepared line carries the authored glyphs")
  Assert.equal(#font.preparedLines, 1, "the built line prepares its quads on the double font")
  Assert.isFalse(font.released, "the borrowed double font is never released by the view")
end

function T.tests.application_presentation_resolves_and_inverts_pointer_input_with_a_double_measurement()
  local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
  local render = function(_, _, _) end
  local map = function(event, _, _)
    return event
  end
  local function resolver(_, _)
    return {
      panes = {
        {
          id = "content",
          placement = {
            frame = { x = 0, y = 0, width = 256, height = 192 },
            origin = { x = 0, y = 0 },
            scale = 1,
            logicalWidth = 256,
            logicalHeight = 192,
            clipRect = { x = 0, y = 0, width = 256, height = 192 },
          },
          interactive = true,
        },
      },
      frames = {},
      content = {},
      inputKey = "double-stub",
      render = render,
      mapInput = map,
    }
  end
  local interfaces = { dualDisplay = resolver, nativeLike = resolver, wide = resolver, tall = resolver }
  local session = ApplicationPresentation.new(interfaces)
  local view = {}
  local plan = session:resolve(Doubles.measurement(), view)
  Assert.isTrue(session:plan() == plan, "resolve publishes the prepared plan")
  Assert.equal(#plan.panes, 1, "the trivial plan carries its one pane")

  local down = session:mapInput({ { type = "pointer_down", pointerId = "touch:1", x = 10, y = 10 } }, view)
  Assert.equal(#down, 1, "a press inside the pane reaches the leaf mapper")
  Assert.equal(down[1].paneId, "content", "the press carries its pane identity")
  Assert.deepEqual({ down[1].x, down[1].y }, { 10, 10 }, "the press inverts to the same logical point at scale one")
  local up = session:mapInput({ { type = "pointer_up", pointerId = "touch:1", x = 10, y = 10 } }, view)
  Assert.equal(#up, 1, "the captured release maps back through the pane")

  local wide = Doubles.measurement({ width = 1280, height = 720 })
  Assert.equal(wide.signature, "stub:1280x720", "the default signature follows the overridden size")
  Assert.equal(wide.topology.surfaces[1].rect.width, 1280, "the surface follows the overridden width")

  local bad = Doubles.measurement()
  bad.topology, bad.signature = nil, nil
  Assert.throws(function()
    session:resolve(bad, view)
  end, "a measurement without surfaces fails validation")
  Assert.isTrue(session:plan() == plan, "the failed measurement keeps the published plan")
  Assert.throws(function()
    Doubles.measurement({ bogus = true })
  end, "an unknown measurement override is rejected")
end

return T
