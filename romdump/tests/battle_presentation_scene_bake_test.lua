-- Persistent scene composition from synthetic members: the terrain bake
-- writes nonzero nibbles through the two differently addressed halves,
-- installs the terrain palette at entries 0x70..0x7f, leaves zero nibbles
-- untouched, and rasters the common screen over the baked tiles. Unknown
-- scene keys and missing members fail precisely without touching the dump.

local Assert = require("tests.support.Assert")
local G2dBankFixture = require("tests.support.G2dBankFixture")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local SplMemberFixture = require("tests.support.SplMemberFixture")

local T = {}

local function u16(v)
  return string.char(v % 256, math.floor(v / 256) % 256)
end

local function u32(v)
  return string.char(v % 256, math.floor(v / 256) % 256, math.floor(v / 65536) % 256, math.floor(v / 16777216) % 256)
end

local function container(magic, blocks, declaredSize, blockCount)
  return magic
    .. string.char(0xFF, 0xFE)
    .. u16(0x0100)
    .. u32(declaredSize)
    .. u16(0x10)
    .. u16(blockCount)
    .. table.concat(blocks)
end

local function block(magic, payload)
  return magic:reverse() .. u32(8 + #payload) .. payload
end

local function charBlock(tileBytes, depth)
  local payload = u16(8)
    .. u16(0x20)
    .. u32(depth)
    .. u16(0)
    .. u16(0)
    .. u32(0)
    .. u32(#tileBytes)
    .. u32(0x18)
    .. tileBytes
  local body = block("CHAR", payload)
  return container("RGCN", { body }, 0x10 + #body, 1)
end

local function paletteBlock(words)
  local parts = {}
  for _, word in ipairs(words) do
    parts[#parts + 1] = u16(word)
  end
  local payload = string.char(3, 0) .. u16(#words) .. u32(0) .. u32(12) .. table.concat(parts)
  local body = block("PLTT", payload)
  return container("NCLR", { body }, 0x10 + #body, 1)
end

local function screenBlock(tile, width, height)
  local count = (width / 8) * (height / 8)
  local entries = {}
  for _ = 1, count do
    entries[#entries + 1] = u16(tile)
  end
  local payload = u16(width) .. u16(height) .. u32(0) .. u32(count * 2) .. table.concat(entries)
  local body = block("SCRN", payload)
  return container("RCSN", { body }, 0x10 + #body, 1)
end

-- Base characters: every byte selects palette index 1, so untouched
-- destination bytes rasterize to the base color and every written nibble
-- stands out through the terrain palette.
local function baseChars()
  return charBlock(string.rep("\1", 65536), 4)
end

---@param word integer RGB555 word filling every palette entry
local function paletteWith(word, count)
  local words = {}
  for _ = 1, count do
    words[#words + 1] = word
  end
  return paletteBlock(words)
end

local function setByte(bytes, position, value)
  return bytes:sub(1, position - 1) .. string.char(value) .. bytes:sub(position + 1)
end

---@param overrides table<integer, integer> 0-based byte position to byte value
local function terrainCells(overrides)
  local bytes = string.rep("\0", 4096)
  for position, value in pairs(overrides) do
    bytes = setByte(bytes, position + 1, value)
  end
  return charBlock(bytes, 3)
end

local function romFsWith(members)
  local fs = {}
  function fs:openNarc(alias)
    local archive = {}
    function archive:readMember(memberId)
      local key = alias .. ":" .. memberId
      return members[key]
    end
    return archive
  end
  function fs:version()
    return "soulsilver"
  end
  function fs:metadata()
    return { sha1 = "synthetic-rom-sha" }
  end
  return fs
end

local terrainSpriteCells = G2dBankFixture.cellBank({ { { x = 0, y = 0, tile = 0, pal = 0 } } })
local terrainSpriteAnimation = G2dBankFixture.animBank({ 0 })

---@param screenTile integer baked tile every screen entry addresses
---@param type0overrides table<integer, integer>
---@param type1overrides table<integer, integer>
local function sceneRomFs(screenTile, type0overrides, type1overrides, spriteCharacters, spriteCells, extraMembers)
  local cells = spriteCells or terrainSpriteCells
  local members = {
    ["NARC_a_0_0_7:2"] = screenBlock(screenTile, 512, 256),
    ["NARC_a_0_0_7:3"] = baseChars(),
    ["NARC_a_0_0_7:176"] = paletteWith(31, 256),
    ["NARC_a_0_0_7:177"] = paletteWith(31 * 32, 256),
    ["NARC_a_0_0_7:178"] = paletteWith(31 * 1024, 256),
    ["NARC_a_0_0_7:246"] = paletteWith(0, 256),
    ["NARC_a_0_0_7:247"] = paletteWith(0, 16),
    ["NARC_a_0_0_8:1"] = paletteWith(31 * 32, 16),
    ["NARC_a_0_0_8:2"] = paletteWith(31 * 32, 16),
    ["NARC_a_0_0_8:3"] = paletteWith(31 * 32, 16),
    ["NARC_a_0_0_8:71"] = paletteWith(0, 16),
    ["NARC_a_0_0_8:81"] = paletteWith(0, 16),
    ["NARC_a_0_0_8:72"] = paletteWith(0, 112),
    ["NARC_a_0_0_8:80"] = paletteWith(0, 16),
    ["NARC_a_0_0_8:127"] = spriteCharacters or terrainCells(type0overrides or {}),
    ["NARC_a_0_0_8:130"] = terrainCells(type1overrides or {}),
    ["NARC_a_0_0_8:128"] = cells,
    ["NARC_a_0_0_8:129"] = terrainSpriteAnimation,
    ["NARC_a_0_0_8:131"] = cells,
    ["NARC_a_0_0_8:132"] = terrainSpriteAnimation,
    ["NARC_a_0_2_9:5"] = SplMemberFixture.member(5, 1),
    ["NARC_a_0_2_9:6"] = SplMemberFixture.member(11, 2),
  }
  for key, value in pairs(extraMembers or {}) do
    members[key] = value
  end
  return romFsWith(members)
end

local function compile(romFs, key)
  local Compiler = require("romdump.src.digest.battle.BattlePresentationCompiler")
  return Compiler.compileScene(romFs, { versionId = "soulsilver" }, key or "general/grass/day")
end

function T.terrain_source_indices_preserve_duplicate_colors_alpha_and_oam_flip()
  local scene = assert(
    compile(
      sceneRomFs(
        656,
        {},
        {},
        terrainCells({ [0] = 0x21 }),
        G2dBankFixture.cellBank({ { { x = 4, y = 3, tile = 0, pal = 0, flipH = true } } })
      )
    )
  )
  local sprite = scene.terrainSprites.player
  local indices = assert(scene.terrainSpriteSourceIndexPixels.player, "the compiler retains the source-index raster")
  local descriptor = assert(sprite.sourceIndices, "the scene record publishes the source-index companion")
  local art = scene.terrainSpritePixels.player
  Assert.equal(#indices, #art, "the index raster matches the RGBA art extent")
  Assert.equal(descriptor.format, "source-index-rgba8", "the source-index companion keeps its raw RGBA format")
  Assert.equal(descriptor.plane, "mainObj", "the terrain companion names its native OBJ plane")
  Assert.isTrue(type(descriptor.path) == "string", "the source-index companion has a staged path")
  Assert.equal(sprite.width, descriptor.width, "the source-index descriptor keeps the artwork width")
  Assert.equal(sprite.height, descriptor.height, "the source-index descriptor keeps the artwork height")
  Assert.deepEqual(sprite.origin, { x = 4, y = 3 }, "the companion keeps the source artwork origin")
  local seen = {}
  local rows = {}
  for offset = 1, #art, 4 do
    local alpha = string.byte(art, offset + 3)
    Assert.equal(string.byte(indices, offset + 3), alpha, "the source index retains the G2D alpha mask")
    Assert.equal(string.byte(indices, offset + 1), 0, "the source-index green channel is zero")
    Assert.equal(string.byte(indices, offset + 2), 0, "the source-index blue channel is zero")
    if alpha == 255 then
      local slot = string.byte(indices, offset)
      seen[slot] = true
      local pixel = math.floor((offset - 1) / 4)
      local y = math.floor(pixel / sprite.width)
      local x = pixel % sprite.width
      rows[y] = rows[y] or {}
      rows[y][#rows[y] + 1] = { x = x, slot = slot }
    end
  end
  Assert.isTrue(seen[33], "the terrain bank maps to its physical MAIN_OBJ slot")
  Assert.isTrue(seen[34], "the duplicate-color source slot keeps its physical MAIN_OBJ index")
  local firstRow
  for y = 0, sprite.height - 1 do
    if rows[y] ~= nil and #rows[y] == 2 then
      firstRow = rows[y]
      break
    end
  end
  Assert.notNil(firstRow, "the flipped source tile keeps its two visible pixels")
  Assert.equal(firstRow[1].slot, 34, "horizontal OAM flip moves source slot 34 left")
  Assert.equal(firstRow[2].slot, 33, "horizontal OAM flip moves source slot 33 right")
  Assert.isTrue(firstRow[1].x < firstRow[2].x, "the flipped slot order follows the composed raster")
end

---@param pixels string RGBA buffer, 512 wide
---@return integer, integer, integer, integer pixel bytes
local function pixel(pixels, x, y)
  local base = (y * 512 + x) * 4
  return string.byte(pixels, base + 1),
    string.byte(pixels, base + 2),
    string.byte(pixels, base + 3),
    string.byte(pixels, base + 4)
end

local function assertPixel(pixels, x, y, r, g, b, what)
  local pr, pg, pb, pa = pixel(pixels, x, y)
  Assert.equal(pr, r, what .. " red")
  Assert.equal(pg, g, what .. " green")
  Assert.equal(pb, b, what .. " blue")
  Assert.equal(pa, 255, what .. " alpha")
end

-- The unbaked 8bpp intro characters stage alongside the baked payload so
-- the runtime can rasterize palette-accurate encounter fades.
function T.unbaked_intro_characters_stage_alongside_the_baked_payload()
  local scene = assert(compile(sceneRomFs(656, {}, {})))
  Assert.equal(
    scene.layerPayloads[1].baseCharacters,
    string.rep("\1", 65536),
    "the scene stages its unbaked 8bpp intro characters"
  )
end

-- Any nonzero nibble selects a terrain color (installed at 0x70 plus the
-- nibble); nibble 0 leaves the base byte (palette index 1) alone. The
-- palettes above are uniform, so every written pixel reads terrain green
-- and every untouched pixel reads base red.
local BASE = { 255, 0, 0 }
local TERRAIN = { 0, 255, 0 }

function T.type1_left_chunk_writes_nibbles_and_keeps_zero_transparent()
  -- Destination tile (16, 20) is baked tile 20 * 32 + 16 = 656; its source
  -- is the left chunk at objY * 0x100 + objX * 0x20 + i / 2.
  local scene = assert(compile(sceneRomFs(656, {}, { [0] = 0x01 })))
  Assert.equal(scene.canvasWidth, 512, "the scene keeps its 512-wide canvas")
  Assert.equal(scene.canvasHeight, 256, "the scene keeps its 256-high canvas")
  assertPixel(scene.image, 0, 0, TERRAIN[1], TERRAIN[2], TERRAIN[3], "a nonzero low nibble writes palette 0x71")
  assertPixel(scene.image, 1, 0, BASE[1], BASE[2], BASE[3], "a zero high nibble leaves the base byte")
end

function T.type1_right_chunk_uses_the_additional_source_term()
  -- Destination tile (24, 20) is baked tile 664; objX 8 selects the right
  -- chunk at source byte 0x800.
  local scene = assert(compile(sceneRomFs(664, {}, { [0x800] = 0x03, [0x700] = 0x00 })))
  assertPixel(scene.image, 0, 0, TERRAIN[1], TERRAIN[2], TERRAIN[3], "the right chunk starts at source byte 0x800")
end

function T.type0_first_pixels_land_at_the_documented_offset()
  -- The first 0x800 unpacked pixels start at byte 0x9800: baked tile 608.
  local scene = assert(compile(sceneRomFs(608, { [0] = 0x05 }, {})))
  assertPixel(scene.image, 0, 0, TERRAIN[1], TERRAIN[2], TERRAIN[3], "the first type-0 byte writes palette 0x75")
  assertPixel(scene.image, 1, 0, BASE[1], BASE[2], BASE[3], "a zero high nibble leaves the base byte")
end

function T.type0_remainder_groups_address_their_own_blocks()
  -- Destination tile (0, 28) is baked tile 896, reading group 0 at 0x400;
  -- tile (8, 28) is baked tile 904, reading group 1 at 0x800.
  local first = assert(compile(sceneRomFs(896, { [0x400] = 0x07 }, {})))
  assertPixel(first.image, 0, 0, TERRAIN[1], TERRAIN[2], TERRAIN[3], "remainder group zero reads at 0x400")
  local second = assert(compile(sceneRomFs(904, { [0x800] = 0x09 }, {})))
  assertPixel(second.image, 0, 0, TERRAIN[1], TERRAIN[2], TERRAIN[3], "remainder group one reads at 0x800")
end

function T.time_palette_variants_change_decoded_scene_pixels()
  local romFs = sceneRomFs(0, {}, {})
  local day = assert(compile(romFs, "general/grass/day"))
  local evening = assert(compile(romFs, "general/grass/evening"))
  local night = assert(compile(romFs, "general/grass/night"))
  assertPixel(day.image, 0, 0, 255, 0, 0, "day uses the selected source palette")
  assertPixel(evening.image, 0, 0, 0, 255, 0, "evening uses its selected source palette")
  assertPixel(night.image, 0, 0, 0, 0, 255, "night uses its selected source palette")
end

function T.persistent_scene_payload_preserves_8bpp_tile_geometry()
  local scene = assert(compile(sceneRomFs(0, {}, {})))
  Assert.equal(scene.layers[1].characters.format, "indexed8", "the persistent plane declares its byte-indexed pixels")
  Assert.equal(
    #scene.layerPayloads[1].characters,
    65536,
    "the decoded backing characters preserve their 64-byte tile stride"
  )
  Assert.equal(#scene.layerPayloads[1].palette.colors, 256, "the native 8bpp plane keeps one 256-color palette")
end

function T.lower_sub_bg_base_palette_accepts_a_full_thirty_two_color_source_bank()
  local sharedWord = 0x001F
  local baseWord = 0x7C00
  local scene = assert(compile(sceneRomFs(0, {}, {}, nil, nil, {
    ["NARC_a_0_0_7:246"] = paletteWith(sharedWord, 256),
    ["NARC_a_0_0_7:247"] = paletteWith(baseWord, 32),
  })))
  local subBg = scene.paletteSourcePayload.subBgOpaque
  Assert.equal(#subBg, 256, "the staged lower palette keeps its shared 256-color region")
  for index = 1, 16 do
    Assert.equal(subBg[index], baseWord, "the first sixteen entries load the source base bank")
  end
  for index = 17, 256 do
    Assert.equal(subBg[index], sharedWord, "entries past the base bank keep the shared lower palette")
  end
end

function T.unknown_scene_keys_and_missing_members_fail_precisely()
  local scene, err = compile(sceneRomFs(656, {}, {}), "effect/flash/day")
  Assert.isNil(scene, "an effect background never compiles as a scene")
  Assert.notNil(err, "the rejected effect background explains itself")
  local badTime, badTimeErr = compile(sceneRomFs(656, {}, {}), "general/grass/dawn")
  Assert.isNil(badTime, "an unknown time never compiles")
  Assert.notNil(badTimeErr, "the rejected time explains itself")
  local fs = romFsWith({})
  local missing, missingErr = compile(fs)
  Assert.isNil(missing, "a missing source member never compiles")
  Assert.notNil(missingErr, "the missing member explains itself")
end

-- The grass scene stages the two retail encounter members (5 and 6) in start
-- order with their emitter counts, every texture as a PNG under the scene's
-- particle paths, and the scene marker follows the particle art.
function T.grass_scene_stages_both_encounter_particle_sets()
  local Compiler = require("romdump.src.digest.battle.BattlePresentationCompiler")
  local scene = assert(compile(sceneRomFs(0, {}, {})), "the grass scene compiles with its particle members")
  local sets = scene.encounterParticles
  Assert.equal(#sets, 2, "two emitter sets stage")
  Assert.deepEqual({ #sets[1].emitters, #sets[2].emitters }, { 5, 11 }, "each set keeps its retail emitter count")
  Assert.deepEqual({ #sets[1].textures, #sets[2].textures }, { 1, 2 }, "each set stages its member textures")
  Assert.deepEqual({ sets[1].startTick, sets[2].startTick }, { 1, 20 }, "the sets start in retail order")
  local members = scene.buildMetadata.encounterParticles.sets
  Assert.deepEqual({ members[1].member, members[2].member }, { 5, 6 }, "the second set is the member after the first")
  local staged = 0
  for setIndex, set in ipairs(sets) do
    for _, texture in ipairs(set.textures) do
      Assert.notNil(scene.encounterParticleImages[texture.image], "each texture stages a PNG: " .. texture.image)
      Assert.equal(texture.image, BattlePresentationCache.sceneParticleTexturePath(scene.key, setIndex, texture.id))
      staged = staged + 1
    end
  end
  Assert.equal(staged, 3, "only the member textures stage")
  local before = Compiler.sceneMarker("synthetic-rom-sha", scene)
  local path = sets[1].textures[1].image
  scene.encounterParticleImages[path] = scene.encounterParticleImages[path] .. "x"
  Assert.isTrue(
    Compiler.sceneMarker("synthetic-rom-sha", scene) ~= before,
    "a changed particle texture changes the scene completion marker"
  )
end

return { tests = T }
