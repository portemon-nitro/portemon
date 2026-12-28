-- Mean Look's eye cells publish character-tile bases, not raw NCER OBJ
-- tile units: the eye NCER counts tiles in 64-byte VRAM-mapping units, so
-- each 64x64 frame starts 64 character tiles after the previous one.
-- Publishing the raw units (0, 32, 64, ...) renders every other frame
-- half a frame adrift in the tile strip, swapping its top and bottom
-- halves against the neighboring frame.
local Assert = require("tests.support.Assert")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local GameVersion = require("romdump.src.source.GameVersion")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local RomImporter = require("romdump.src.source.RomImporter")

local T = {}

function T.mean_look_eye_cells_use_character_tile_bases(context)
  local checked = 0
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      checked = checked + 1
      local cacheFs = GeneratedCacheFixture.reader(versionId)
      local effect = cacheFs:loadLua(BattlePresentationCache.effectPath("MEAN_LOOK"))
      Assert.notNil(effect, versionId .. " produces the MEAN_LOOK effect")
      local cells = nil
      for _, descriptor in pairs(effect.resources) do
        local payload = descriptor.payload:sub(-4) == ".lua" and cacheFs:loadLua(descriptor.payload) or nil
        if type(payload) == "table" and type(payload.cells) == "table" then
          Assert.isNil(cells, "MEAN_LOOK stages exactly one cell payload")
          cells = payload.cells
        end
      end
      Assert.notNil(cells, "MEAN_LOOK stages its eye cell payload")
      local bases = {}
      for index, cell in ipairs(cells) do
        Assert.equal(#cell.objs, 1, "eye cell " .. index .. " carries its single object")
        Assert.equal(cell.objs[1].width, 64, "eye cell " .. index .. " keeps its authored width")
        Assert.equal(cell.objs[1].height, 64, "eye cell " .. index .. " keeps its authored height")
        bases[index] = cell.objs[1].tile
      end
      Assert.deepEqual(bases, { 0, 64, 128, 192, 256 }, "eye frames step one full 64-tile frame apart")
    end
  end
  if checked == 0 then
    context:skip("no ready version with a prepared derived cache")
  end
end

return {
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = { "battle-effect:MEAN_LOOK" },
    tags = { "battle" },
  },
  tests = T,
}
