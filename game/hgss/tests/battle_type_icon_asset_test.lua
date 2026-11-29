-- Battle move icons resolve through the generated shared move-icons family.

local Assert = require("tests.support.Assert")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local FieldBattlePresentation = require("game.hgss.src.field.FieldBattlePresentation")
local RasterEncoder = require("tests.support.RasterEncoder")

local T = {}

function T.battle_move_type_icons_use_the_generated_move_icon_manifest()
  local iconPath = "assets/generated/move-icons/type-normal.g4im"
  local pixels = string.rep(string.char(255, 0, 0, 255), 32 * 16)
  local encoded = RasterEncoder.encode(32, 16, pixels)
  local manifest = {
    schema = MoveIconCache.SCHEMA,
    types = { normal = { image = iconPath, width = 32, height = 16, offset = { x = -1, y = 2 } } },
  }
  local cacheFs = { versionId = "battle-type-icon-probe" }
  function cacheFs:loadLua(path)
    if path == MoveIconCache.manifestPath() then
      return manifest
    end
    return nil
  end
  function cacheFs:read(path)
    if path == iconPath then
      return encoded
    end
    return nil
  end

  local uploadedPixels = nil
  local envelope = FieldBattlePresentation.new({
    cacheFs = cacheFs,
    windows = {},
    text = {},
    measureDisplay = function()
      return {}
    end,
    graphics = {
      newImage = function(data)
        uploadedPixels = data:getString()
        return {
          setFilter = function() end,
          release = function() end,
        }
      end,
    },
  })
  local icon = envelope:_preparationServices().drawable("battle:move-type-icon:normal")
  Assert.notNil(icon, "the type icon gets an owned image from the shared source visual")
  local width, height = icon:getDimensions()
  Assert.equal(width, 32, "the generated icon preserves its width")
  Assert.equal(height, 16, "the generated icon preserves its height")
  Assert.deepEqual(icon.offset, { x = -1, y = 2 }, "the generated sprite keeps its authored offset")
  Assert.notNil(uploadedPixels, "the generated raster realizes as raw ImageData")
  Assert.equal(uploadedPixels, pixels, "the uploaded image preserves the staged pixels")
  envelope:dispose()
end

return { tests = T }
