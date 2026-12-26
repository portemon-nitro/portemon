-- Mean Look's eye cells publish character-tile bases, not raw NCER OBJ
-- tile units: the eye NCER counts tiles in 64-byte VRAM-mapping units, so
-- each 64x64 frame starts 64 character tiles after the previous one.
-- Publishing the raw units (0, 32, 64, ...) renders every other frame
-- half a frame adrift in the tile strip, swapping its top and bottom
-- halves against the neighboring frame.
local Assert = require("tests.support.Assert")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

function T.mean_look_eye_cells_use_character_tile_bases(romFs, versionId)
  local compiler = require("romdump.src.digest.battle.BattlePresentationCompiler")
  local effect, err = compiler.compileEffect(romFs, { versionId = versionId }, "MEAN_LOOK")
  Assert.isNil(err, "MEAN_LOOK compiles: " .. tostring(err))
  Assert.notNil(effect, "MEAN_LOOK closes through its selected member")
  local cellPayload = nil
  for _, payload in pairs(effect.resourcePayloads) do
    if type(payload) == "table" and type(payload.cells) == "table" then
      Assert.isNil(cellPayload, "MEAN_LOOK stages exactly one cell payload")
      cellPayload = payload
    end
  end
  Assert.notNil(cellPayload, "MEAN_LOOK stages its eye cell payload")
  local bases = {}
  for index, cell in ipairs(cellPayload.cells) do
    Assert.equal(#cell.objs, 1, "eye cell " .. index .. " carries its single object")
    bases[index] = cell.objs[1].tile
    Assert.equal(cell.objs[1].width, 64, "eye cell " .. index .. " keeps its authored width")
    Assert.equal(cell.objs[1].height, 64, "eye cell " .. index .. " keeps its authored height")
  end
  Assert.deepEqual(bases, { 0, 64, 128, 192, 256 }, "eye frames step one full 64-tile frame apart")
end

return RomSuite.fromFacts(T)
