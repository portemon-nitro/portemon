-- Selected-payload scenarios for the hatch presentation compiler: the source
-- art resolves into a strict manifest, the scene's four message lines come from
-- its own bank, the two particle resources compile, and the bundle names every
-- staged image it references. Every fact is decoded from the canonical dump;
-- no commercial payload is committed.

local Assert = require("tests.support.Assert")
local PokemonCareAssetSchema = require("libs.assets.src.PokemonCareAssetSchema")
local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

---@param romFs table
---@return table
local function compiled(romFs)
  local PokemonCareAssetCompiler = require("romdump.src.digest.ui.PokemonCareAssetCompiler")
  local bundle, failure = PokemonCareAssetCompiler.compileHatch(romFs)
  Assert.isNil(failure, "the hatch presentation compiles from the source members: " .. tostring(failure))
  return assert(bundle)
end

function T.hatch_manifest_carries_the_source_scene_surfaces(romFs, _)
  local bundle = compiled(romFs)
  local manifest = bundle.manifest
  Assert.equal(manifest.schema, PokemonCareAssetSchema.HATCH_SCHEMA, "the manifest names its schema")
  Assert.equal(manifest.background.width, 256, "the scene background covers the main screen width")
  -- The source background layer is a 256x256 map; the lower rows stay below
  -- the visible screen and the scene never scrolls them into view.
  Assert.isTrue(manifest.background.height >= 192, "the scene background covers the visible screen height")
  Assert.isTrue(#manifest.egg.frames >= 2, "the egg sprite carries its animation frames")
  Assert.isTrue(#manifest.bars.frames >= 1, "the reveal bars carry their frames")
  for _, group in ipairs({ manifest.egg, manifest.bars }) do
    for _, frame in ipairs(group.frames) do
      Assert.isTrue(frame.width > 0 and frame.height > 0, "every frame has a source extent")
      Assert.isTrue(manifest.sub ~= nil, "the manifest carries its touch screen")
      Assert.isTrue(bundle.assets[frame.image] ~= nil, "every frame has its staged image")
    end
  end
  Assert.equal(manifest.sub.background.width, 256, "the touch background covers the screen width")
  Assert.equal(manifest.sub.overlay.width, 256, "the Yes/No overlay covers the screen width")
  Assert.isTrue(#manifest.sub.cursor.idle.frames >= 1, "the cursor idle clip carries frames")
  Assert.equal(manifest.sub.cursor.press.playback, "once", "the cursor press blink plays once")
  Assert.isTrue(manifest.sub.cursor.press.totalTicks > 0, "the cursor press blink keeps its source duration")
  Assert.isTrue(
    manifest.window.width == 27 * 8 and manifest.window.height == 4 * 8,
    "the message window keeps the source tile geometry"
  )
end

function T.hatch_egg_frames_keep_the_source_cell_vertical_layout(romFs, _)
  local bundle = compiled(romFs)
  local function alphaAt(raster, x, y)
    local pixel = y * raster.width + x
    if raster.representation == "r8" then
      local base = raster.indexData:byte(pixel + 1) * 4 + 1
      return raster.paletteData:byte(base + 3)
    end
    return raster.indexData:byte(pixel * 4 + 4)
  end
  for _, frame in ipairs(bundle.manifest.egg.frames) do
    local raster = RasterImageFormat.read(
      assert(bundle.assets[frame.image], "egg frame staged: " .. frame.image),
      function()
        return ""
      end
    )
    Assert.equal(raster.width, frame.width, "the egg frame keeps its source width")
    Assert.equal(raster.height, frame.height, "the egg frame keeps its source height")
    -- The egg cell bank is 1D_64-mapped: each 32x32 cell starts on its own
    -- tile block. A mapping override reuses the previous frame's tile rows and
    -- wraps the lower half of the egg onto the top row.
    for x = 0, raster.width - 1 do
      Assert.equal(alphaAt(raster, x, 0), 0, frame.image .. " keeps its top row transparent")
    end
  end
end

function T.hatch_texts_come_from_the_scene_message_bank(romFs, _)
  local bundle = compiled(romFs)
  local texts = bundle.manifest.texts
  Assert.equal(texts.hatched.id, 0, "the hatch line is the bank's first message")
  Assert.equal(texts.nicknameQuestion.id, 1, "the nickname question is the bank's second message")
  Assert.equal(texts.yes.id, 2, "the yes answer is the bank's third message")
  Assert.equal(texts.no.id, 3, "the no answer is the bank's fourth message")
  local sawSubstitution = false
  for _, token in ipairs(texts.hatched.tokens) do
    if token.kind == "substitution" then
      sawSubstitution = true
    end
  end
  Assert.isTrue(sawSubstitution, "the hatch line keeps the hatched name substitution token")
  for _, key in ipairs({ "hatched", "nicknameQuestion", "yes", "no" }) do
    Assert.isTrue(#texts[key].tokens > 0, "every scene line carries its message tokens")
  end
  local window = bundle.manifest.textColors.window
  local answer = bundle.manifest.textColors.answer
  Assert.notNil(window.foreground, "the message window text palette publishes its foreground")
  Assert.notNil(answer.background, "the answer text palette publishes its background")
end

function T.hatch_pictures_carry_the_species_metadata(romFs, _)
  local bundle = compiled(romFs)
  local pictures = bundle.manifest.pictures
  local selector = require("libs.assets.src.MonCache").portraitSelector("PICHU", 0, "male", false)
  Assert.isTrue(type(pictures.heights[selector]) == "number", "the species picture height is published")
  local animation = assert(pictures.animations.PICHU, "the species picture animation is published")
  Assert.equal(#animation.steps, 10, "the species front animation keeps its ten source steps")
  local motion = assert(pictures.motion, "the hatch manifest carries its picture motion table")
  local header = assert(motion.species.PICHU, "the species front motion header is published")
  Assert.isTrue(type(header.program) == "number", "the motion header names its program")
  Assert.isTrue(type(header.delay) == "number" and header.delay >= 0, "the motion header carries its delay")
  Assert.isTrue(type(header.totalTicks) == "number", "the motion header carries its hold span")
  local program = assert(motion.programs[header.program], "the selected motion program is baked")
  Assert.isTrue(#program.samples >= 1, "the motion program carries at least one sample")
end

function T.hatch_particles_carry_both_scene_resources(romFs, _)
  local bundle = compiled(romFs)
  for _, variant in ipairs({ "egg", "manaphy" }) do
    local set = assert(bundle.manifest.particles[variant], variant .. " particles resolve")
    Assert.isTrue(#set.emitters >= 1, variant .. " particles carry compiled emitters")
    Assert.isTrue(#set.textures >= 1, variant .. " particles carry textures")
    for _, texture in ipairs(set.textures) do
      Assert.isTrue(bundle.assets[texture.image] ~= nil, "every particle texture has its staged image")
    end
  end
end

function T.hatch_bundle_names_every_referenced_image(romFs, _)
  local bundle = compiled(romFs)
  local paths = PokemonCareCache.referencedHatchPaths(bundle.manifest)
  Assert.isTrue(#paths > 0, "the manifest references staged images")
  for _, path in ipairs(paths) do
    Assert.equal(type(bundle.assets[path]), "string", "referenced image " .. path .. " is staged")
  end
  local valid = PokemonCareAssetSchema.isValidHatchManifest(bundle.manifest)
  Assert.isTrue(valid, "the compiled manifest satisfies its strict schema")
end

local suite = RomSuite.fromFacts(T)
suite.metadata.capabilities = { "rom_dump" }
return suite
