-- Controller badge atlas producer: a bounded source/CC0 compilation that
-- publishes the native face badges, the fallback controller symbols, and
-- the keyboard key art as one generated field-UI asset. Malformed sources
-- fail with the shared field-UI error code and never publish partial art.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")

local T = { tests = {} }

local SOURCE_PATH = "assets/ui/input/tilemap_white_packed.png"
local LICENSE_PATH = "assets/ui/input/LICENSE.kenney.txt"
local PINNED_SOURCE_SHA256 = "196749d29cd057aadf0c33220ba42f6876ef1d01b4005350ae19faa3d0a89e84"

local function compilerModule()
  local ok, moduleOrError = pcall(require, "romdump.src.digest.ui.InputGlyphCompiler")
  Assert.isTrue(ok, "the field-UI family owns one badge atlas producer: " .. tostring(moduleOrError))
  return moduleOrError
end

local function baseDirectory()
  return love.filesystem.getSourceBaseDirectory()
end

local function readRepoFile(path)
  local handle = io.open(baseDirectory() .. "/" .. path, "rb")
  if handle == nil then
    return nil
  end
  local bytes = handle:read("*a")
  handle:close()
  return bytes
end

function T.tests.producer_publishes_a_compile_entry_under_the_shared_error_code()
  local InputGlyphCompiler = compilerModule()
  Assert.isTrue(
    type(InputGlyphCompiler.compile) == "function",
    "the badge producer publishes a compile entry for the field-UI build"
  )
  local FieldUiCompiler = require("romdump.src.digest.ui.FieldUiCompiler")
  Assert.equal(
    InputGlyphCompiler.ERROR.SOURCE_INVALID,
    FieldUiCompiler.ERROR.SOURCE_INVALID,
    "malformed badge sources reuse the field-UI family error code"
  )
end

function T.tests.missing_rom_source_fails_instead_of_publishing_partial_art()
  local InputGlyphCompiler = compilerModule()
  local ok, err = pcall(InputGlyphCompiler.compile, nil)
  Assert.isFalse(ok, "a missing source reader never produces an atlas")
  Assert.isTrue(Errors.is(err), "the failure carries the structured producer error")
  Assert.equal(err.code, InputGlyphCompiler.ERROR.SOURCE_INVALID, "the failure names the source problem")
end

function T.tests.unreadable_badge_members_fail_with_source_context()
  local InputGlyphCompiler = compilerModule()
  local romFs = {
    openNarc = function()
      return nil
    end,
    resolvedNarc = function()
      return nil
    end,
    metadata = function()
      return { sha1 = "synthetic-rom" }
    end,
    version = function()
      return "heartgold"
    end,
  }
  local ok, err = InputGlyphCompiler.compile(romFs)
  if ok then
    Assert.isTrue(err == nil, "a successful compile returns no error value")
  else
    Assert.isTrue(Errors.is(err), "a failed badge compile carries the structured producer error")
    Assert.equal(err.code, InputGlyphCompiler.ERROR.SOURCE_INVALID, "the failure names the source problem")
  end
  Assert.isFalse(ok, "unreadable native members never produce a badge atlas")
end

function T.tests.cc0_mask_source_is_committed_with_its_pinned_bytes()
  local bytes = readRepoFile(SOURCE_PATH)
  Assert.notNil(bytes, "the mask source ships beside the producer, not fetched at build time")
  local raw = love.data.hash("sha256", assert(bytes))
  local digest = (raw:gsub(".", function(c)
    return string.format("%02x", string.byte(c))
  end))
  Assert.equal(digest, PINNED_SOURCE_SHA256, "the mask source keeps its pinned bytes")
  Assert.isTrue(#assert(bytes) > 64, "the mask source is a real image file, not a placeholder")
end

function T.tests.cc0_mask_source_decodes_to_the_pinned_cell_grid()
  local bytes = readRepoFile(SOURCE_PATH)
  Assert.notNil(bytes, "the mask source ships beside the producer, not fetched at build time")
  Assert.equal(bytes:sub(1, 8), "\137PNG\r\n\26\n", "the mask source stays a PNG file")
  local function u32be(offset)
    local a, b, c, d = bytes:byte(offset, offset + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  Assert.equal(bytes:sub(13, 16), "IHDR", "the PNG header carries its dimensions first")
  Assert.equal(u32be(17), 544, "the mask grid stays 544 pixels wide")
  Assert.equal(u32be(21), 384, "the mask grid stays 384 pixels tall")
  Assert.equal(544 % 16, 0, "the width stays a whole number of 16-pixel cells")
  Assert.equal(384 % 16, 0, "the height stays a whole number of 16-pixel cells")
end

function T.tests.offline_mask_cells_match_the_attributed_source_pixels()
  local bytes = assert(readRepoFile(SOURCE_PATH))
  local maskSource = require("romdump.src.digest.ui.InputGlyphMaskSource")
  local sha1 = love.data.hash("sha1", bytes):gsub(".", function(c)
    return string.format("%02x", string.byte(c))
  end)
  Assert.equal(maskSource.sourceSha1, sha1, "offline crops identify their attributed source")
  local image = love.image.newImageData(love.filesystem.newFileData(bytes, SOURCE_PATH))
  for key, rows in pairs(maskSource.cells) do
    local cellX, cellY = key:match("^(%d+):(%d+)$")
    cellX, cellY = tonumber(cellX), tonumber(cellY)
    Assert.equal(#rows, 16, "offline cell " .. key .. " has sixteen rows")
    for row, line in ipairs(rows) do
      Assert.equal(#line, 16, "offline cell " .. key .. " row stays sixteen pixels wide")
      for column = 1, 16 do
        local _, _, _, alpha = image:getPixel(cellX * 16 + column - 1, cellY * 16 + row - 1)
        Assert.equal(line:sub(column, column) == "#", alpha > 0, "offline crop matches source pixel " .. key)
      end
    end
  end
  image:release()
end

function T.tests.cc0_attribution_ships_beside_the_mask_source()
  local text = readRepoFile(LICENSE_PATH)
  Assert.notNil(text, "the mask license ships beside the producer")
  Assert.notNil((assert(text):lower():find("kenney.nl", 1, true)), "the attribution names the mask author origin")
  Assert.notNil((assert(text):find("CC0", 1, true)), "the attribution states the public-domain dedication")
end

return { tests = T.tests }
