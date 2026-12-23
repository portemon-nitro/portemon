-- Lance departure draw submission through the real graphics boundary. The two
-- cases that submit through love.graphics live here in the graphics layer
-- (with the graphics capability declared) so the unit-layer story-effect
-- suite carries no availability guard. Source-coordinate and
-- sequence-selection assertions stay intact.

local Assert = require("tests.support.Assert")

local T = {}

local MODULES = {
  "libs.hgss.src.presentation.ModelDefinition",
  "libs.hgss.src.presentation.ModelInstance",
  "libs.hgss.src.presentation.SceneDescriptor",
  "libs.hgss.src.presentation.StoryEffectRenderer",
}

---@param overrides { legend: table? }?
local function withRendererMocks(overrides, fn)
  overrides = overrides or {}
  local saved = {}
  for _, name in ipairs(MODULES) do
    saved[name] = package.loaded[name]
  end
  local images = {}
  package.loaded["libs.hgss.src.presentation.ModelDefinition"] = {
    fromNitroDescriptor = function(descriptor)
      return {
        key = descriptor.key,
        meshes = { { id = 0, geometry = descriptor.geometry } },
        materials = {},
        animations = descriptor.animations,
      }
    end,
  }
  package.loaded["libs.hgss.src.presentation.ModelInstance"] = {
    new = function(definition)
      local instance = { transform = nil, definition = definition }
      function instance:play(name, _)
        local handle = { name = name }
        self.playing = handle
        return handle
      end
      function instance:stop(handle)
        if self.playing == handle then
          self.playing = nil
        end
      end
      function instance:updateFixed() end
      function instance:evaluatePose() end
      function instance:drawItems()
        return { { transform = self.transform, clip = self.playing and self.playing.name or nil } }
      end
      return instance
    end,
  }
  package.loaded["libs.hgss.src.presentation.SceneDescriptor"] = {
    wrapByMaterial = function()
      return {}
    end,
  }
  package.loaded["libs.hgss.src.presentation.StoryEffectRenderer"] = nil
  local ok, err = pcall(function()
    local Renderer = require("libs.hgss.src.presentation.StoryEffectRenderer")
    local pool = {
      admit = function(_, fn)
        return fn()
      end,
      build = function(_, build)
        return build()
      end,
      meshFor = function(_, path)
        return { mesh = { path = path }, center = { 0, 0, 0 } }
      end,
      sharedImage = function(_, path)
        images[#images + 1] = path
        return { image = { path = path }, palette = nil, indexed = false }
      end,
    }
    local definitions = { legend = overrides.legend }
    fn({ renderer = Renderer.new(definitions, pool), images = images })
  end)
  for _, name in ipairs(MODULES) do
    package.loaded[name] = saved[name]
  end
  package.loaded["libs.hgss.src.presentation.StoryEffectRenderer"] = nil
  Assert.isTrue(ok, tostring(err))
end

-- The presented draw submits the selected sequence's own image: sequence 3
-- never renders sequence 1's pixels.
T["the Lance departure draws the selected sequence image"] = function()
  local definition = {
    model = {
      key = "field-effect:lance-departure",
      geometry = "lance-mesh",
      materials = {},
      animations = { { id = "lance.departure.joint", name = "lance.departure.joint" } },
    },
    clipIds = { "lance.departure.joint" },
    trainerSequences = {
      [1] = {
        frames = { { path = "trainer-1.png", width = 16, height = 32, offsetX = -8, offsetY = -16, duration = 1 } },
        playMode = "forward_loop",
        loopStartFrameIdx = 0,
      },
      [3] = {
        frames = { { path = "trainer-3.png", width = 16, height = 32, offsetX = -8, offsetY = -16, duration = 3 } },
        playMode = "forward_loop",
        loopStartFrameIdx = 0,
      },
    },
    flyer = { path = "flyer.png", width = 16, height = 16, offsetX = -8, offsetY = -8 },
  }
  withRendererMocks({ legend = { lance_departure = definition } }, function(harness)
    local graphics = assert(love.graphics, "the draw test needs the graphics boundary")
    local savedDraw, savedColor = graphics.draw, graphics.setColor
    local drawnImages = {}
    graphics.draw = function(image, ...)
      drawnImages[#drawnImages + 1] = image
      return nil
    end
    graphics.setColor = function() end
    local ok, err = pcall(function()
      harness.renderer:newLanceDeparture(definition, {
        player = { x = 0, y = 0, z = 0 },
        lance = { x = 0, y = 0, z = 0 },
        dragonite = { x = 0, y = 0, z = 0 },
      })
      harness.renderer:drawLanceDeparture({
        trainer = { visible = true, sequence = 3, frame = 1, x = 128, y = 84, scale = 1, rotation = 0 },
        flyer = nil,
      }, { referenceFrame = { x = 0, y = 0, width = 256, height = 192 } })
      Assert.equal(#drawnImages, 1, "the pickup draws one trainer image")
      Assert.equal(drawnImages[1].image.path, "trainer-3.png", "sequence 3 draws its own pixels")
      harness.renderer:dispose()
    end)
    graphics.draw = savedDraw
    graphics.setColor = savedColor
    Assert.isTrue(ok, tostring(err))
  end)
end

T["the Lance departure maps canonical coordinates into the reference frame"] = function()
  local definition = {
    model = {
      key = "field-effect:lance-departure",
      geometry = "lance-mesh",
      materials = {},
      animations = { { id = "lance.departure.joint", name = "lance.departure.joint" } },
    },
    clipIds = { "lance.departure.joint" },
    trainerSequences = {
      [1] = {
        frames = { { path = "trainer.png", width = 16, height = 32, offsetX = -8, offsetY = -16, duration = 1 } },
        playMode = "forward_loop",
        loopStartFrameIdx = 0,
      },
      [3] = {
        frames = { { path = "trainer-3.png", width = 16, height = 32, offsetX = -8, offsetY = -16, duration = 1 } },
        playMode = "forward_loop",
        loopStartFrameIdx = 0,
      },
    },
    flyer = { path = "flyer.png", width = 16, height = 16, offsetX = -8, offsetY = -8 },
  }
  withRendererMocks({ legend = { lance_departure = definition } }, function(harness)
    local graphics = assert(love.graphics, "the draw test needs the graphics boundary")
    local savedDraw, savedColor = graphics.draw, graphics.setColor
    local savedGetScissor, savedSetScissor = graphics.getScissor, graphics.setScissor
    local draws = {}
    graphics.draw = function(_, x, y, rotation, scaleX, scaleY, originX, originY)
      draws[#draws + 1] =
        { x = x, y = y, rotation = rotation, scaleX = scaleX, scaleY = scaleY, ox = originX, oy = originY }
    end
    graphics.setColor = function() end
    graphics.getScissor = function()
      return 0, 0, 800, 600
    end
    graphics.setScissor = function() end
    local ok, err = pcall(function()
      harness.renderer:newLanceDeparture(definition, {
        player = { x = 0, y = 0, z = 0 },
        lance = { x = 0, y = 0, z = 0 },
        dragonite = { x = 0, y = 0, z = 0 },
      })
      -- A 4:3 reference frame offset inside a wider host: 256x192 maps to
      -- 640x480 at (80, 60), so canonical (128, 84) lands at (400, 300).
      local viewport = { referenceFrame = { x = 80, y = 60, width = 640, height = 480 } }
      harness.renderer:drawLanceDeparture({
        trainer = { visible = true, sequence = 1, frame = 1, x = 128, y = 84, scale = 1, rotation = 0 },
        flyer = nil,
      }, viewport)
      Assert.equal(#draws, 1, "the trainer draws once")
      Assert.near(draws[1].x, 80 + 128 * (640 / 256), 1e-9, "canonical x maps into the reference frame")
      Assert.near(draws[1].y, 60 + 84 * (480 / 192), 1e-9, "canonical y maps into the reference frame")
      Assert.near(draws[1].scaleX, 640 / 256, 1e-9, "the draw scales by the reference frame")
      Assert.near(draws[1].scaleY, 480 / 192, 1e-9, "the draw scales by the reference frame")
      -- The raster offset rotates around the cell origin: the draw anchors at
      -- the sprite origin with a negated origin, not at offset + position.
      Assert.equal(draws[1].ox, 8, "the cell offset anchors through the affine origin")
      Assert.equal(draws[1].oy, 16, "the cell offset anchors through the affine origin")
      harness.renderer:dispose()
    end)
    graphics.draw = savedDraw
    graphics.setColor = savedColor
    graphics.getScissor = savedGetScissor
    graphics.setScissor = savedSetScissor
    Assert.isTrue(ok, tostring(err))
  end)
end

return {
  metadata = { capabilities = { "graphics" } },
  tests = T,
}
