-- Proves that the production field image adapter realizes canonical generated rasters.

local Assert = require("tests.support.Assert")
local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local MonCache = require("libs.assets.src.MonCache")
local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")

local T = {}

function T.generated_g4im_bytes_are_admitted_as_a_live_graphics_image()
  local bytes = RasterImageFormat.encode(2, 1, string.char(255, 0, 0, 255, 0, 255, 0, 255))
  local image = ImageDerivative.imageFromBytes(bytes, "synthetic-field-frame.g4im", love.graphics)
  Assert.equal(image:getWidth(), 2, "G4IM width reaches the live image")
  Assert.equal(image:getHeight(), 1, "G4IM height reaches the live image")
  image:release()
end

function T.field_cut_in_admits_banner_scroll_portrait_and_fly_g4im_through_production_resources()
  local bytes = RasterImageFormat.encode(2, 2, string.rep(string.char(32, 64, 96, 255), 4))
  local paths = {}
  local record = { path = "trainer.g4im", width = 2, height = 2, offsetX = 0, offsetY = 0 }
  local manifest = {
    banner = "banner",
    assets = { banner = { image = "banner.g4im", width = 2, height = 2 } },
    scrollSprites = { { frames = { { image = "scroll.g4im" } } } },
  }
  local resources = setmetatable({
    cacheFs = {
      read = function(_, path)
        paths[path] = true
        return bytes
      end,
      loadLua = function(_, path)
        Assert.equal(path, MonCache.portraitManifestPath())
        return nil
      end,
    },
    _fieldMoveCutInManifest = manifest,
    _fieldMovePortraitManifest = {
      entries = { synthetic = { pageId = 1, frames = { { x = 0, y = 0, width = 2, height = 2 } } } },
      pages = { [1] = { width = 2, height = 2 } },
    },
    _flyCutInAssets = {
      trainers = {
        male = { sequences = { [1] = { frames = { record } }, [3] = { frames = { record } }, [6] = { frames = { record } } } },
      },
      flyer = record,
    },
    _flyCutInImages = {},
  }, FieldPresentationResources)
  local receipt = resources:prepareFieldMoveCutIn({
    id = 7,
    variant = "fly",
    playerGender = "male",
    trainerSequence = 1,
    showFlySprites = true,
    mon = { portraitSelector = "synthetic" },
  })

  Assert.equal(receipt, 7)
  for _, path in ipairs({ "banner.g4im", "scroll.g4im", "trainer.g4im", MonCache.portraitPagePath(1) }) do
    Assert.isTrue(paths[path], "production cut-in preparation reads " .. path)
  end
  resources._fieldMoveCutInImage:release()
  resources._monPictureImage:release()
  resources._fieldMoveCutInPortraitReceipt.quad:release()
  for _, image in pairs(resources._flyCutInImages) do image:release() end
end

return GraphicsSmoke.suite(T)
