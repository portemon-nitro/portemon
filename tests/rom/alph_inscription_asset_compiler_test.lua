-- The inscription producer follows the retail ROM: the legend
-- screen, its bank-0 palette, and the bank-198 clue messages compile
-- from a/1/7/4 members 15/16/17 into the semantic inscription family,
-- with the window geometry and MAKE_TEXT_COLOR(15,14,9) slots the
-- retail task prints with (script_field_effects.c Task_OpenAlphHiddenRoom).
-- Source: files/demo/legend.mk and files/msgdata/msg/msg_0198.gmm.

local Assert = require("tests.support.Assert")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}
local bundles = {}

local function bundleFor(romFs, versionId)
  if bundles[versionId] == nil then
    local Compiler = require("romdump.src.digest.ui.AlphInscriptionCompiler")
    local bundle, err = Compiler.compile(romFs, versionId)
    Assert.isTrue(bundle ~= nil, "the inscription compiler succeeds: " .. tostring(err))
    bundles[versionId] = bundle
  end
  return bundles[versionId]
end

local function tokenText(tokens)
  local parts = {}
  for _, token in ipairs(assert(tokens, "the clue publishes its tokens")) do
    if token.kind == "glyph" then
      parts[#parts + 1] = assert(token.text, "glyph tokens carry their character")
    end
  end
  return table.concat(parts)
end

function T.compiler_emits_the_legend_screen_window_and_clues(romFs, versionId)
  local bundle = bundleFor(romFs, versionId)
  local manifest = bundle.manifest or bundle
  local screen = assert(manifest.screen, "the manifest carries the legend screen")
  Assert.equal(screen.width, 256, "the legend screen keeps the native width")
  Assert.isTrue(type(screen.height) == "number" and screen.height >= 192, "the legend screen is full height")
  Assert.deepEqual(
    manifest.window,
    { x = 72, y = 80, width = 112, height = 16, foregroundIndex = 15, shadowIndex = 14, backgroundIndex = 9 },
    "the window is tile (9,10) 14x2 with the retail text colors"
  )
  local expected = { [0] = "ESCAPE", [1] = "LIGHT", [2] = "WATER", [3] = "HO OH" }
  for clueId = 0, 3 do
    Assert.equal(
      tokenText(manifest.messages[clueId]),
      expected[clueId],
      "clue " .. clueId .. " publishes its bank-198 text"
    )
  end
end

-- The palette is legend member 15 decoded straight from the ROM
-- archive, independent of the producer's own decode path.
function T.compiler_emits_the_legend_palette_from_the_source_member(romFs, versionId)
  local bundle = bundleFor(romFs, versionId)
  local manifest = bundle.manifest or bundle
  local Narc = require("libs.nds.src.nitro.Narc")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local bytes = assert(romFs:readSourcePath("a/1/7/4"), "the legend archive reads")
  local archive = assert(Narc.open(bytes, "a/1/7/4"))
  local member = assert(archive:readMember(15), "the legend palette member reads")
  local palette = assert(G2dDecoder.decodePalette(member, { label = "test-legend-palette" }))
  Assert.equal(#manifest.palette, 16, "the legend palette publishes bank 0")
  for index = 0, 15 do
    local source = assert(palette.colors[index + 1], "source entry " .. index .. " decodes")
    Assert.deepEqual(
      manifest.palette[index + 1],
      { r = source.r, g = source.g, b = source.b },
      "palette slot " .. index .. " matches the source member"
    )
  end
end

return RomSuite.fromFacts(T)
