-- The compiled Unown Report bundle retains the retail overlay-113
-- closure: both panes' base and cover/form/research overlays from
-- archive a/2/3/9, the book and arrow sprite clips, bank-1
-- messages, the two DP sound cues, and a distinct static icon for
-- every one of the twenty-eight Unown forms including punctuation.
-- Missing producer modules fail naming the absent family rather
-- than a bare require error.

local Assert = require("tests.support.Assert")
local Drive = require("tests.support.UnownReportDrive")
local PngReader = require("tests.support.PngReader")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local compiled = {}

local function bundleFor(romFs, versionId)
  if compiled[versionId] == nil then
    local Compiler = Drive.requireFeature(
      "romdump.src.digest.ui.UnownReportCompiler",
      "the Unown Report has no asset compiler yet: overlay 113's book graphics cannot be produced"
    )
    compiled[versionId] = Compiler.compile(romFs, versionId)
  end
  return assert(compiled[versionId])
end

local function collectImages(node, out, seen)
  if type(node) ~= "table" or seen[node] then
    return
  end
  seen[node] = true
  for key, value in pairs(node) do
    if (key == "image" or key == "path") and type(value) == "string" and value:sub(-5) == ".g4im" then
      out[#out + 1] = value
    elseif type(value) == "table" then
      collectImages(value, out, seen)
    end
  end
end

local function manifestImages(bundle)
  local out = {}
  collectImages(bundle.manifest, out, {})
  local unique, seen = {}, {}
  for _, path in ipairs(out) do
    if not seen[path] then
      seen[path] = true
      unique[#unique + 1] = path
    end
  end
  return unique, seen
end

local function visiblePixels(bundle, path)
  local width, height, rgba = PngReader.rgba(assert(bundle.assets[path], "image " .. path .. " is compiled"))
  local visible = 0
  for pixel = 4, #rgba, 4 do
    if string.byte(rgba, pixel) ~= 0 then
      visible = visible + 1
    end
  end
  return visible
end

local function flattenNumbers(node, out, seen)
  if type(node) ~= "table" or seen[node] then
    return
  end
  seen[node] = true
  for _, value in pairs(node) do
    if type(value) == "number" then
      out[value] = true
    elseif type(value) == "table" then
      flattenNumbers(value, out, seen)
    end
  end
end

-- Compilation requires the job's version explicitly, like its sibling
-- Alph compilers: a wiring mistake dropping it must fail at the seam
-- instead of silently falling back to the RomFs version.
function T.compilation_requires_the_job_version(romFs)
  local Compiler = Drive.requireFeature(
    "romdump.src.digest.ui.UnownReportCompiler",
    "the Unown Report has no asset compiler yet: overlay 113's book graphics cannot be produced"
  )
  local err = Assert.throws(function()
    Compiler.compile(romFs)
  end)
  Assert.isTrue(
    tostring(err):find("version", 1, true) ~= nil,
    "a versionless compile fails naming the missing version: " .. tostring(err)
  )
end

function T.source_catalog_names_the_retail_archive_and_member_selection()
  local Sources = Drive.requireFeature(
    "romdump.src.config.UnownReportSources",
    "the Unown Report has no producer source catalog yet: overlay 113's members cannot be selected"
  )
  local numbers = {}
  flattenNumbers(Sources, numbers, {})
  -- Retail load selection over a/2/3/9: SUB palette 4, char 6,
  -- screen 8 and overlays 10/12/14; MAIN palette 5, char 7,
  -- screen 9 and overlays 11/13/15.
  for member = 4, 15 do
    Assert.isTrue(numbers[member] == true, "the source catalog selects member " .. member .. " of a/2/3/9")
  end
end

function T.the_compiled_book_retains_the_retail_closure(romFs, versionId)
  local bundle = bundleFor(romFs, versionId)
  Assert.isTrue(type(bundle.manifest) == "table", "the Report bundle publishes a semantic manifest")
  Assert.isTrue(type(bundle.assets) == "table", "the Report bundle carries its compiled images")
  local images, seen = manifestImages(bundle)
  Assert.isTrue(#images >= 34, "the manifest carries both panes, overlays, clips, and icons, got " .. #images)
  local nativePanes = 0
  for _, path in ipairs(images) do
    Assert.isTrue(visiblePixels(bundle, path) > 0, path .. " carries visible source pixels")
    local width = PngReader.rgba(assert(bundle.assets[path]))
    if width == 256 then
      nativePanes = nativePanes + 1
    end
  end
  Assert.isTrue(
    nativePanes >= 6,
    "both panes carry base plus cover/form/research overlays at native width, got " .. nativePanes
  )

  local manifest = bundle.manifest
  local icons = manifest.icons or manifest.formIcons or manifest.unownIcons
  Assert.isTrue(type(icons) == "table", "the manifest publishes one icon role per form")
  local iconByForm = {}
  for form = 0, 27 do
    local entry = icons[form] or icons[form + 1]
    Assert.isTrue(type(entry) == "table", "form " .. form .. " publishes an icon role")
    local image = entry.image or entry.path or entry
    Assert.isTrue(type(image) == "string", "form " .. form .. "'s icon names a compiled image")
    Assert.isTrue(seen[image] == true, "form " .. form .. "'s icon is part of the bundle")
    Assert.isNil(iconByForm[image], "no two forms share one icon image (form " .. form .. " repeats another)")
    iconByForm[image] = form
  end

  local dump = {}
  local function scan(node, depth)
    if type(node) ~= "table" or depth > 8 then
      return
    end
    for key, value in pairs(node) do
      if type(value) == "string" then
        dump[value] = true
      elseif type(value) == "number" then
        dump["num:" .. key] = (dump["num:" .. key] or 0) + 1
      elseif type(value) == "table" then
        scan(value, depth + 1)
      end
    end
  end
  scan(manifest, 0)
  Assert.isTrue(dump["SEQ_SE_DP_SELECT"] == true, "the manifest names the page-turn cue")
  Assert.isTrue(dump["SEQ_SE_DP_DECIDE"] == true, "the manifest names the close cue")

  local messages = manifest.messages or manifest.texts
  Assert.isTrue(type(messages) == "table", "the manifest publishes the bank-1 message roles")
end

-- Every Report window prints in FontPal1 (NARC_graphic_font
-- member 8, loaded on both panes), decoded here straight from
-- the ROM archive: body/inscription (1,2,0), title (7,15,0),
-- footer (15,2,0). The generic field font palette (member 7)
-- never supplies them.
function T.the_compiled_book_publishes_fontpal1_window_text_colors(romFs, versionId)
  local bundle = bundleFor(romFs, versionId)
  local Narc = require("libs.nds.src.nitro.Narc")
  local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
  local bytes = assert(romFs:readSourcePath("a/0/1/6"), "the font graphics archive reads")
  local archive = assert(Narc.open(bytes, "a/0/1/6"))
  local member = assert(archive:readMember(8), "the FontPal1 member reads")
  local palette = assert(G2dDecoder.decodePalette(member, { label = "test-fontpal1" }))
  local function entry(index)
    local color = assert(palette.colors[index + 1], "FontPal1 entry " .. index .. " decodes")
    return { r = color.r, g = color.g, b = color.b }
  end
  local function triple(foreground, shadow, background)
    return { foreground = entry(foreground), shadow = entry(shadow), background = entry(background) }
  end
  local textColors = assert(bundle.manifest.textColors, "the manifest publishes semantic FontPal1 text colors")
  Assert.deepEqual(textColors.body, triple(1, 2, 0), "the body triple is FontPal1 (1,2,0)")
  Assert.deepEqual(textColors.inscription, triple(1, 2, 0), "the inscription triple is FontPal1 (1,2,0)")
  Assert.deepEqual(textColors.title, triple(7, 15, 0), "the title triple is FontPal1 (7,15,0)")
  Assert.deepEqual(textColors.footer, triple(15, 2, 0), "the footer triple is FontPal1 (15,2,0)")
end

return RomSuite.fromFacts(T)
