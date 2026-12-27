-- Source-backed battle presentation production: the shared ordinary
-- menu/HUD definitions plus lazily compiled persistent BG3 scenes. Source
-- selection follows the retail ROM's battle background selection; container
-- and animation layouts follow GBATEK's "Nitro Character Tiles / BG Maps
-- Screens / OBJ Animations / OBJ Metatile Cells" pages. Decoding reuses the
-- existing G2D primitives (including the retail-tail producer option for
-- the background CHAR family); this module only selects members, bakes
-- terrain, and stages semantic records with image buffers. Pure module: no
-- LOVE objects, no filesystem writes; callers publish through the
-- battle-presentation cache paths.

local Errors = require("libs.errors.src.Errors")
local BinaryReader = require("libs.codec.src.BinaryReader")
local U32 = require("libs.codec.src.U32")
local Hashing = require("romdump.src.digest.Hashing")
local Lz10 = require("romdump.src.digest.Lz10")
local MonSources = require("romdump.src.config.MonSources")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local G2dRasterizer = require("romdump.src.digest.ui.G2dRasterizer")
local TransitionCellNormalizer = require("romdump.src.digest.battle.TransitionCellNormalizer")
local RasterEncoder = require("romdump.src.digest.RasterEncoder")
local FieldFontCache = require("libs.assets.src.field.FieldFontCache")
local UiMessageBank = require("romdump.src.digest.ui.UiMessageBank")
local FieldMessageTokenizer = require("romdump.src.digest.ui.FieldMessageTokenizer")
local charmap = require("romdump.src.catalog.hgss.charmap")
local BattlePresentationSources = require("romdump.src.config.BattlePresentationSources")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local TrainerCatalogCompiler = require("romdump.src.digest.battle.TrainerCatalogCompiler")
local BattlePresentationSchema = require("libs.assets.src.battle.BattlePresentationSchema")
local SplEmitterCompiler = require("romdump.src.digest.particle.SplEmitterCompiler")
local Rgb555 = require("libs.codec.src.Rgb555")
local PictureMotion = require("romdump.src.digest.ui.SummaryPictureCompiler")
local bit = require("bit")

---@class BattlePresentationCompiler
local BattlePresentationCompiler = {}

---@class BattlePresentationEffectProgram one executable normalized program
---@field entry string entry label
---@field instructions BattleAnimationInstruction[] normalized instructions in order
---@field subprograms table<string, unknown> named subprograms by key
---@field taskKinds string[] required task kinds in order

---@class BattlePresentationEffect one compiled effect artifact record
---@field schema string effect schema identity
---@field key string flat semantic effect key
---@field catalogIdentity string catalog generation identity
---@field program BattlePresentationEffectProgram executable normalized program
---@field dependencies string[] closed dependency keys in order
---@field resources table<string, { kind: string, contentIdentity: string, payload: string }> owned resource descriptors by key
---@field resourcePayloads table<string, table<string, unknown>> decoded payloads keyed by cache-relative path; build-only
---@field provenance table<string, unknown> producer-only physical source selections
---@field requiredContext table<string, string|number|boolean> typed context parameters
---@field displayPolicy table<string, boolean> immutable root display policy

---@class BattlePresentationCompiler.PictureMotionHeader per-species send-out motion header
---@field program integer motion program identity
---@field delay integer motion start delay in ticks
---@field cryDelay integer cry start delay in ticks
---@field totalTicks integer combined hold span including the frame lane
---@class BattlePresentationCompiler.PictureMotionProgram shared baked motion program track
---@field samples SummaryPictureCompiler.BattleMotionSample[] run-length motion deltas in order

local provenanceRoles

BattlePresentationCompiler.CANVAS_WIDTH = 512
BattlePresentationCompiler.CANVAS_HEIGHT = 256

local SUPPORTED_VERSIONS = { heartgold = true, soulsilver = true }

local EVOLUTION_MESSAGE_IDS = {
  4,
  915,
  916,
  917,
  918,
  919,
  1181,
  1182,
  1186,
  1187,
  1193,
  1194,
  1195,
  1197,
  1198,
  1199,
  1200,
  1201,
  1202,
}

local Sources = BattlePresentationSources
local ROLES = Sources.ROLES

---@param charData { depth: integer, tiles: string } decoded lower BG characters
---@param paletteData { colors: table[] } decoded lower BG palette
---@param screenData { width: integer, height: integer, entries: table[] } decoded menu tilemap
---@param patch { left: integer, top: integer, right: integer, bottom: integer, offset: integer, crop?: { left: integer, top: integer, right: integer, bottom: integer } } inclusive source tile rectangle, raw map offset, and optional wider tile crop
---@param sourceIndexPalette { colors: table[] }? identity palette mapping palette slot to red channel
---@return { width: integer, height: integer, pixels: string, sourceIndices: { width: integer, height: integer, pixels: string }? } cropped state art and optional source-index map for the patched source region
function BattlePresentationCompiler.compileMenuFeedbackPatch(
  charData,
  paletteData,
  screenData,
  patch,
  sourceIndexPalette
)
  assert(patch.left >= 0 and patch.top >= 0, "menu feedback bounds begin inside the source tilemap")
  assert(patch.right >= patch.left and patch.bottom >= patch.top, "menu feedback bounds are ordered")
  assert(
    patch.right < screenData.width / 8 and patch.bottom < screenData.height / 8,
    "menu feedback bounds fit the source tilemap"
  )
  assert(patch.offset >= 0 and patch.offset <= 0xffff, "menu feedback uses a source 16-bit map offset")
  local columns = screenData.width / 8
  local entries = {}
  for index, entry in ipairs(screenData.entries) do
    entries[index] = entry
  end
  for tileY = patch.top, patch.bottom do
    for tileX = patch.left, patch.right do
      local index = tileY * columns + tileX + 1
      local entry = screenData.entries[index]
      local raw = entry.tile + (entry.flipH and 1024 or 0) + (entry.flipV and 2048 or 0) + entry.palette * 4096
      local patched = raw + patch.offset
      assert(patched <= 0xffff, "menu feedback map offset fits the source entry")
      entries[index] = {
        tile = patched % 1024,
        flipH = math.floor(patched / 1024) % 2 == 1,
        flipV = math.floor(patched / 2048) % 2 == 1,
        palette = math.floor(patched / 4096),
      }
    end
  end
  local patchedScreen = {
    width = screenData.width,
    height = screenData.height,
    entries = entries,
  }
  local raster = G2dRasterizer.renderScreen(charData, paletteData, patchedScreen)
  -- The staged patch covers the offset tiles unless the caller names a
  -- wider tile crop around them.
  local crop = patch.crop or patch
  local patchWidth = (crop.right - crop.left + 1) * 8
  local patchHeight = (crop.bottom - crop.top + 1) * 8
  local rowBytes = patchWidth * 4
  local function cropPixels(pixels)
    local rows = {}
    for y = crop.top * 8, (crop.bottom + 1) * 8 - 1 do
      local start = (y * screenData.width + crop.left * 8) * 4 + 1
      rows[#rows + 1] = pixels:sub(start, start + rowBytes - 1)
    end
    return table.concat(rows)
  end
  local result = { width = patchWidth, height = patchHeight, pixels = cropPixels(raster.pixels) }
  if sourceIndexPalette ~= nil then
    local indexRaster = G2dRasterizer.renderScreen(charData, sourceIndexPalette, patchedScreen)
    local sourcePixels = cropPixels(indexRaster.pixels)
    local indexed = {}
    for offset = 1, #sourcePixels, 4 do
      local slot = string.byte(sourcePixels, offset)
      local green = string.byte(sourcePixels, offset + 1)
      local blue = string.byte(sourcePixels, offset + 2)
      local alpha = string.byte(sourcePixels, offset + 3)
      local outputAlpha = string.byte(result.pixels, offset + 3)
      assert(
        slot ~= nil and green == 0 and blue == 0 and alpha == outputAlpha,
        "menu patch source map preserves the native slot and transparency"
      )
      indexed[#indexed + 1] = string.char(alpha == 0 and 0 or slot, 0, 0, alpha)
    end
    result.sourceIndices = { width = patchWidth, height = patchHeight, pixels = table.concat(indexed) }
  end
  return result
end

---@generic T
---@param value T?
---@param err unknown?
---@return T
local function must(value, err)
  if value == nil then
    error(err, 0)
  end
  return value
end

---@param romFs RomFs
---@param symbol string NARC symbol or alias
---@param role string diagnostic role
---@return Narc archive
local function openArchive(romFs, symbol, role)
  local archive, openErr = romFs:openNarc(symbol)
  if archive == nil then
    if Errors.is(openErr) then
      error(openErr, 0)
    end
    error(
      Errors.new(
        "BATTLE_ARCHIVE_UNAVAILABLE",
        "battle presentation archive " .. symbol .. " is unavailable (" .. role .. ")",
        {
          symbol = symbol,
          role = role,
        }
      ),
      0
    )
  end
  return archive
end

---@param archive Narc
---@param memberId integer
---@param label string source role for diagnostics
---@return string member bytes, LZ-unwrapped when wrapped
local function decodeMember(archive, memberId, label)
  local member, err = archive:readMember(memberId)
  if member == nil then
    if Errors.is(err) then
      error(err, 0)
    end
    error(
      Errors.new("BATTLE_MEMBER_MISSING", label .. " member " .. memberId .. " is absent", {
        member = memberId,
        label = label,
      }),
      0
    )
  end
  assert(member ~= nil, "the source member carries bytes")
  if string.byte(member, 1) == 0x10 then
    local plain, lzErr = Lz10.decode(member)
    if plain == nil then
      local causeCode
      if Errors.is(lzErr) then
        local decompressionError = lzErr --[[@as Errors.Error]]
        causeCode = decompressionError.code
      end
      error(
        Errors.new("BATTLE_COMPRESSED_MEMBER_INVALID", "could not decompress " .. label, {
          label = label,
          memberId = memberId,
          causeCode = causeCode,
          cause = tostring(lzErr),
        }),
        0
      )
    end
    return plain
  end
  return member
end

-- Native picture animation records are 89 bytes in member 0 of NARC_a_1_8_0:
-- two 43-byte facing records plus three trailing species attributes. Each
-- facing record begins with three attributes followed by ten four-byte
-- PokepicAnimScript entries. The interpreter consumes `next`, duration,
-- and x offset; negative `next` values encode source loop/end control.
local function pictureAnimation(animationBytes, speciesId, facing)
  local facingOffset = facing == 2 and 0 or 43
  local recordOffset = speciesId * Sources.PICTURE_ANIMATION_RECORD_SIZE + facingOffset + 3
  local steps = {}
  for stepIndex = 0, 9 do
    local offset = recordOffset + stepIndex * 4
    local nextFrame = string.byte(animationBytes, offset + 1)
    local duration = string.byte(animationBytes, offset + 2)
    local xOffset = string.byte(animationBytes, offset + 3)
    local auxiliary = string.byte(animationBytes, offset + 4)
    assert(
      nextFrame ~= nil and duration ~= nil and xOffset ~= nil and auxiliary ~= nil,
      "picture animation record is truncated for species "
        .. speciesId
        .. " facing "
        .. facing
        .. " at "
        .. offset
        .. " of "
        .. #animationBytes
    )
    if nextFrame >= 128 then
      nextFrame = nextFrame - 256
    end
    if xOffset >= 128 then
      xOffset = xOffset - 256
    end
    if auxiliary >= 128 then
      auxiliary = auxiliary - 256
    end
    steps[#steps + 1] = { next = nextFrame, duration = duration, xOffset = xOffset, auxiliary = auxiliary }
  end
  return { steps = steps }
end

-- The species record's trailing PokepicSpeciesAnimData fields: the signed
-- shadow height and X offset and the shadow size the opponent Pokepic uses.
local function pictureShadow(animationBytes, speciesId)
  local offset = speciesId * Sources.PICTURE_ANIMATION_RECORD_SIZE + 86
  local height, xOffset, size = string.byte(animationBytes, offset + 1, offset + 3)
  assert(size ~= nil, "picture shadow attributes are truncated for species " .. speciesId)
  if height >= 128 then
    height = height - 256
  end
  if xOffset >= 128 then
    xOffset = xOffset - 256
  end
  return { height = height, xOffset = xOffset, size = size }
end

---@class BattlePresentationCompiler.ScenePayloads
---@field characters string normalized 8bpp color indices in tile order
---@field baseCharacters string unbaked 8bpp intro color indices in tile order
---@field map { width: integer, height: integer, entries: table[] }
---@field palette { colors: { r: integer, g: integer, b: integer }[] }

---@class BattlePresentationCompiler.SceneBuildMetadata
---@field background { archiveSymbol: string, id: integer, charactersMember: integer }
---@field terrain { archiveSymbol: string, paletteMember: integer, type0Member: integer, type1Member: integer }
---@field palette { archiveSymbol: string, member: integer, variant: integer, selection: string }
---@field screen { archiveSymbol: string, member: integer }
---@field encounterParticles { archiveSymbol: string, sets: { member: integer, particleMemberHash: string }[] }

---@class BattlePresentationCompiler.SceneRecord : BattlePresentationCache.SceneRecord
---@field layers BattlePresentationCache.SceneLayer[]
---@field layerPayloads BattlePresentationCompiler.ScenePayloads[]
---@field buildMetadata BattlePresentationCompiler.SceneBuildMetadata
---@field image string RGBA pixels for the static raster optimization
---@field introImage string RGBA pixels for the unbaked BG3 intro layer
---@field terrainSpritePixels table<string, string> RGBA pixels keyed by player/foe
---@field terrainSpriteSourceIndexPixels table<string, string> RGBA8 source slots keyed by player/foe
---@field terrainSpriteSourceIndexSafariPixels table<string, string> RGBA8 source slots at the safari-shifted base keyed by player/foe
---@field paletteSourcePayload table<string, unknown> staged scene palette inputs
---@field encounterParticleImages table<string, string> staged particle texture raster bytes by cache path

-- Compile the source-selected per-species height and facing animation data
-- into semantic keys. Physical member identities remain in the source
-- selector and never enter the manifest.
local function compilePictureAttributes(romFs)
  local heightArchive = openArchive(romFs, Sources.PICTURE_HEIGHT_NARC, "picture heights")
  local otherHeightArchive = openArchive(romFs, Sources.PICTURE_HEIGHT_OTHER_NARC, "special picture heights")
  local animationArchive = openArchive(romFs, Sources.PICTURE_ANIMATION_NARC, "picture animation attributes")
  local portraitArchives = {
    pokemon_graphics = openArchive(romFs, "pokemon_graphics", "picture variant selection"),
    pokemon_graphics_other = openArchive(romFs, "pokemon_graphics_other", "special picture variant selection"),
  }
  local animationBytes =
    decodeMember(animationArchive, Sources.PICTURE_ANIMATION_MEMBER, "picture animation attributes")
  local pictureAttributes = {}
  local pictureSelectors = {}
  for speciesId = 1, MonSources.MAX_SPECIES do
    local speciesKey = MonSources.speciesKeys[speciesId]
    if speciesKey ~= nil then
      for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
        for _, gender in ipairs({ "male", "female" }) do
          for _, facing in ipairs({ 0, 2 }) do
            local portrait = MonSources.portraitIds(speciesId, gender, facing, false, form)
            local portraitArchive = assert(portraitArchives[portrait.narc], "portrait source archive is known")
            local charBytes, charErr = portraitArchive:readMember(portrait.charMemberId)
            if charBytes == nil then
              error(charErr, 0)
            end
            if #charBytes > 0 then
              local heightSymbol, heightMember =
                Sources.pictureHeightSource(speciesId, speciesKey, form, facing, gender)
              local sourceArchive = heightSymbol == Sources.PICTURE_HEIGHT_NARC and heightArchive or otherHeightArchive
              local heightBytes, heightErr = sourceArchive:readMember(heightMember)
              if heightBytes == nil then
                error(heightErr, 0)
              end
              if #heightBytes ~= 1 then
                error(
                  Errors.new("BATTLE_PICTURE_HEIGHT_INVALID", "picture height member must contain one byte", {
                    species = speciesKey,
                    form = form,
                    gender = gender,
                    facing = facing == 2 and "front" or "back",
                    size = #heightBytes,
                  }),
                  0
                )
              end
              local facingKey = facing == 2 and "front" or "back"
              local key = "pokemon/" .. speciesKey .. "/form-" .. form .. "/" .. gender .. "/" .. facingKey
              pictureAttributes[key] = {
                height = string.byte(heightBytes, 1),
                animation = pictureAnimation(animationBytes, speciesId, facing),
                shadow = facing == 2 and pictureShadow(animationBytes, speciesId) or nil,
              }
              pictureSelectors[key] = {
                species = speciesKey,
                form = form,
                gender = gender,
                facing = facingKey,
                attributes = key,
              }
            end
          end
        end
      end
    end
  end
  return pictureAttributes, pictureSelectors
end

-- Reads the motion word streams behind the shared program bake.
---@param archive Narc source motion archive
---@param programId integer motion program identity
---@return integer[] motion program word stream
local function readMotionWords(archive, programId)
  local member = decodeMember(archive, programId, "picture motion program")
  if #member % 4 ~= 0 then
    error(
      Errors.new("BATTLE_PICTURE_MOTION_INVALID", "picture motion program is not a word stream", {
        program = programId,
        size = #member,
      }),
      0
    )
  end
  local words = {}
  for offset = 1, #member, 4 do
    local unsigned = string.byte(member, offset)
      + string.byte(member, offset + 1) * 256
      + string.byte(member, offset + 2) * 65536
      + string.byte(member, offset + 3) * 16777216
    words[#words + 1] = unsigned >= 0x80000000 and unsigned - 0x100000000 or unsigned
  end
  return words
end

-- Stages the per-species motion headers and shared program tracks from
-- their source archives.
---@param romFs RomFs source archive reader
---@return table<string, BattlePresentationCompiler.PictureMotionHeader> species motion headers by "SPECIES/facing"
---@return table<integer, BattlePresentationCompiler.PictureMotionProgram> program tracks by program id
function BattlePresentationCompiler.stagePictureMotions(romFs)
  local animationArchive = openArchive(romFs, Sources.PICTURE_ANIMATION_NARC, "picture animation attributes")
  local animationBytes =
    decodeMember(animationArchive, Sources.PICTURE_ANIMATION_MEMBER, "picture animation attributes")
  local motionArchive = openArchive(romFs, Sources.PICTURE_MOTION_NARC, "picture motion programs")
  local memberCount = motionArchive:memberCount()
  local motionWords = {}
  for programId = 0, memberCount - 1 do
    motionWords[programId] = readMotionWords(motionArchive, programId)
  end
  return BattlePresentationCompiler.compilePictureMotions(animationBytes, motionWords)
end

-- Compile the send-out motion programs into per-species headers and
-- shared program tracks. Headers carry the source-selected program with
-- the motion and cry delays plus the combined hold span; programs bake
-- once without delay or frame lanes. Physical member identities remain
-- in the source selector and never enter the manifest.
---@param animationBytes string 89-byte picture metadata records
---@param motionWords table<integer, integer[]> motion program word streams by program id
---@return table<string, BattlePresentationCompiler.PictureMotionHeader> species motion headers by "SPECIES/facing"
---@return table<integer, BattlePresentationCompiler.PictureMotionProgram> program tracks by program id
function BattlePresentationCompiler.compilePictureMotions(animationBytes, motionWords)
  if type(animationBytes) ~= "string" then
    error(Errors.new("BATTLE_PICTURE_MOTION_INVALID", "picture motion needs its metadata bytes", {}), 0)
  end
  if #animationBytes ~= 494 * Sources.PICTURE_ANIMATION_RECORD_SIZE then
    error(
      Errors.new("BATTLE_PICTURE_MOTION_INVALID", "picture motion metadata has an unexpected size", {
        size = #animationBytes,
      }),
      0
    )
  end
  if type(motionWords) ~= "table" then
    error(Errors.new("BATTLE_PICTURE_MOTION_INVALID", "picture motion needs its program words", {}), 0)
  end
  local programs = {}
  local speciesTracks = {}
  for speciesId = 1, MonSources.MAX_SPECIES do
    local speciesKey = MonSources.speciesKeys[speciesId]
    if speciesKey ~= nil then
      for _, facing in ipairs({ 0, 2 }) do
        local entryIndex = facing == 2 and 0 or 1
        local record = PictureMotion.decodeBattleRecord(animationBytes, speciesId, entryIndex)
        local programId = record.program
        if programId >= Sources.PICTURE_MOTION_FALLBACK_LIMIT then
          programId = 0
        end
        local words = motionWords[programId]
        if type(words) ~= "table" then
          error(
            Errors.new("BATTLE_PICTURE_MOTION_INVALID", "picture motion program is missing", {
              species = speciesKey,
              facing = facing == 2 and "front" or "back",
              program = programId,
            }),
            0
          )
        end
        if programs[programId] == nil then
          programs[programId] = { samples = PictureMotion.simulateBattleMotionSamples(words).samples }
        end
        local baked = PictureMotion.simulateBattleMotion(words, record)
        local facingKey = facing == 2 and "front" or "back"
        speciesTracks[speciesKey .. "/" .. facingKey] = {
          program = programId,
          delay = baked.delay,
          cryDelay = baked.cryDelay,
          totalTicks = baked.endTick,
        }
      end
    end
  end
  return speciesTracks, programs
end

-- Pokepic's shadow NCGR is the same scanned 6,400-byte row surface used by
-- the portrait path. UnscanPokepic_PtHGSS XORs its 3,200 little-endian words
-- with the running 16-bit LCRNG state before PokepicManager_Create copies
-- the first 40 bytes of each row into the 256x256 texture at (160,160).
local function unscanShadowCharacters(characters)
  local shadow = Sources.POKE_SHADOW
  assert(
    #characters == shadow.sourceRowBytes * shadow.sourceRows,
    "Pokepic shadow characters match the native scanned source surface (found " .. #characters .. " bytes)"
  )
  local seed = string.byte(characters, 1) + string.byte(characters, 2) * 256
  local output = {}
  for wordOffset = 0, 3199 do
    local offset = wordOffset * 2
    local word = string.byte(characters, offset + 1) + string.byte(characters, offset + 2) * 256
    local plain = bit.bxor(word, seed % 65536)
    output[#output + 1] = string.char(plain % 256, math.floor(plain / 256))
    seed = U32.add(U32.mul(seed, 1103515245), 24691)
  end
  return table.concat(output)
end

local function shadowTexture(characters)
  local shadow = Sources.POKE_SHADOW
  local source = unscanShadowCharacters(characters)
  local texture = {}
  local fill = string.byte(source, 1)
  for offset = 1, shadow.textureWidth * shadow.textureHeight / 2 do
    texture[offset] = fill
  end
  for row = 0, shadow.sourceRows - 1 do
    local sourceOffset = row * shadow.sourceRowBytes
    local textureOffset = shadow.textureOriginByteOffset + row * shadow.textureRowBytes
    for byteX = 0, shadow.copiedRowBytes - 1 do
      texture[textureOffset + byteX + 1] = string.byte(source, sourceOffset + byteX + 1)
    end
  end
  local chunks = {}
  for first = 1, #texture, 2048 do
    local bytes = {}
    for index = first, math.min(first + 2047, #texture) do
      bytes[#bytes + 1] = string.char(texture[index])
    end
    chunks[#chunks + 1] = table.concat(bytes)
  end
  return table.concat(chunks)
end

-- Compile the native shadow character/palette UV selections into one
-- source-independent image. The logical size selector remains in the
-- manifest as four normalized rectangles stacked in this image.
---@param characterData { depth: integer, tiles: string } decoded NARC 259 NCGR
---@param paletteData { colors: table[] } decoded NARC 260 NCLR
---@return { width: integer, height: integer, pixels: string } staged shadow atlas
function BattlePresentationCompiler.compileShadowImage(characterData, paletteData)
  assert(characterData.depth == Sources.POKE_SHADOW.depth, "native shadow art uses 4bpp characters")
  assert(type(characterData.tiles) == "string", "native shadow art has decoded character bytes")
  assert(type(paletteData.colors) == "table" and #paletteData.colors == 16, "native shadow art has one 4bpp palette")
  local texture = shadowTexture(characterData.tiles)
  local rows = {}
  for _, region in ipairs(Sources.POKE_SHADOW.regions) do
    local rgba = {}
    for y = 0, region.height - 1 do
      for x = 0, region.width - 1 do
        local pixelX, pixelY = region.x + x, region.y + y
        local byteOffset = pixelY * Sources.POKE_SHADOW.textureRowBytes + math.floor(pixelX / 2)
        local packed = string.byte(texture, byteOffset + 1)
        local colorIndex = pixelX % 2 == 0 and packed % 16 or math.floor(packed / 16)
        local color = assert(paletteData.colors[colorIndex + 1], "shadow pixel palette index is in range")
        rgba[#rgba + 1] = string.char(color.r, color.g, color.b, colorIndex == 0 and 0 or 255)
      end
    end
    rows[#rows + 1] = table.concat(rgba)
  end
  return { width = 64, height = 64, pixels = table.concat(rows) }
end

---@generic T
---@param decoded T?
---@param err unknown?
---@param label string
---@param memberId integer
---@return T decoded payload
local function mustDecode(decoded, err, label, memberId)
  if decoded ~= nil then
    return decoded
  end
  local cause = "unknown"
  if type(err) == "table" and type(err.code) == "string" then
    cause = err.code
  end
  error(
    Errors.new("BATTLE_DECODE_FAILED", label .. " failed to decode (" .. cause .. ")", {
      label = label,
      memberId = memberId,
      cause = cause,
    }),
    0
  )
end

---@param archive Narc
---@param memberId integer
---@param label string
---@param charOpts { label: string, allowRetailTail: boolean }? decoder options (the retail-tail producer option for background chars)
---@return { depth: integer, tiles: string }
local function decodeChars(archive, memberId, label, charOpts)
  local bytes = decodeMember(archive, memberId, label)
  local decoded, err = G2dDecoder.decodeChar(bytes, charOpts or { label = label })
  return mustDecode(decoded, err, label, memberId)
end

---@param archive Narc
---@param memberId integer
---@param label string
---@return { width: integer, height: integer, entries: table[] }
local function decodeScreen(archive, memberId, label)
  local bytes = decodeMember(archive, memberId, label)
  local decoded, err = G2dDecoder.decodeScreen(bytes, { label = label })
  return mustDecode(decoded, err, label, memberId)
end

---@param archive Narc
---@param memberId integer
---@param label string
---@return { colors: table[] }
local function decodePalette(archive, memberId, label)
  local bytes = decodeMember(archive, memberId, label)
  local decoded, err = G2dDecoder.decodePalette(bytes, { label = label })
  return mustDecode(decoded, err, label, memberId)
end

---@param archive Narc
---@param memberId integer
---@param label string
---@return { cells: table[] }
local function decodeCells(archive, memberId, label)
  local bytes = decodeMember(archive, memberId, label)
  local decoded, err = G2dDecoder.decodeCell(bytes, { label = label })
  return mustDecode(decoded, err, label, memberId)
end

---@param archive Narc
---@param memberId integer
---@param label string
---@return { anims: table[] }
local function decodeAnimation(archive, memberId, label)
  local bytes = decodeMember(archive, memberId, label)
  local decoded, err = G2dDecoder.decodeAnimation(bytes, { label = label })
  return mustDecode(decoded, err, label, memberId)
end

---@param palette { colors: { r: integer, g: integer, b: integer }[] } decoded native palette
---@return integer[] exact source RGB555 words
local function paletteWords(palette)
  local words = {}
  for index, color in ipairs(palette.colors) do
    local r = math.floor((color.r * 31 + 127) / 255)
    local g = math.floor((color.g * 31 + 127) / 255)
    local b = math.floor((color.b * 31 + 127) / 255)
    local word = Rgb555.encode(r, g, b)
    local decoded = Rgb555.decode(word)
    assert(
      decoded.r == color.r and decoded.g == color.g and decoded.b == color.b,
      "decoded palette preserves its source RGB555 word at " .. index
    )
    words[index] = word
  end
  return words
end

---@param pixels string source-index RGBA8 raster with physical slots starting at sourceBase
---@param sourceBase integer current first MAIN_OBJ slot
---@param targetBase integer selected first MAIN_OBJ slot
---@return string raster with the same pixels mapped to targetBase
local function sourceIndexPixelsAtBase(pixels, sourceBase, targetBase)
  local delta = targetBase - sourceBase
  if delta == 0 then
    return pixels
  end
  local out = {}
  for offset = 1, #pixels, 4 do
    local index = string.byte(pixels, offset)
    local alpha = string.byte(pixels, offset + 3)
    if alpha == 255 then
      index = assert(index, "opaque source-index pixels carry a red slot") + delta
      assert(index >= 0 and index <= 223, "physical source-index variant fits the MAIN_OBJ upload")
      out[#out + 1] = string.char(index)
    else
      out[#out + 1] = string.char((assert(index, "transparent source-index pixels carry a red channel")))
    end
    out[#out + 1] = pixels:sub(offset + 1, offset + 3)
  end
  return table.concat(out)
end

---@param imageName string stable native art identity for sidecar paths
---@param pixels string source-index RGBA8 raster with physical slots starting at sourceBase
---@param sourceBase integer current first MAIN_OBJ slot
---@param firstSlots integer[] supported physical first slots for the source layout
---@param rawFiles table<string, string> staged raw sidecars
---@return table<string, { path: string, firstSlot: integer }> immutable physical-slot maps
local function sourceIndexSlotVariants(imageName, pixels, sourceBase, firstSlots, rawFiles)
  local variants = {}
  for _, firstSlot in ipairs(firstSlots) do
    local selector = "slot:" .. tostring(firstSlot)
    local path = BattlePresentationCache.globalSourceIndexPath(imageName .. "-slot-" .. tostring(firstSlot))
    rawFiles[path] = sourceIndexPixelsAtBase(pixels, sourceBase, firstSlot)
    variants[selector] = { path = path, firstSlot = firstSlot }
  end
  return variants
end

---@param archive Narc trainer resource archive selected by GetTrainerPicFileIds
---@param memberBase integer first of the five source picture members
---@param label string semantic producer diagnostic context
---@param sourcePaletteBase integer physical MAIN_OBJ palette base for the selected trainer role
---@param sourcePaletteBanks integer loaded native OBJ bank count for the selected trainer
---@return { sourceSequence: integer, playMode: string, loopStartFrameIdx: integer, frames: { raster: { width: integer, height: integer, pixels: string, offset: { x: number, y: number } }, sourceIndices: { width: integer, height: integer, pixels: string, offset: { x: number, y: number } }, durationTicks: integer, sourceFrame: integer, userAttr: integer }[] }[] compiled trainer animation sequences
---@return integer[] native source palette words loaded for the selected trainer role
local function compileTrainerPicture(archive, memberBase, label, sourcePaletteBase, sourcePaletteBanks)
  local sources = Sources.TRAINER_PICTURES
  local offsets = sources.memberOffsets
  local charData = decodeChars(archive, memberBase + offsets.character, label .. " characters")
  local sourcePalette = decodePalette(archive, memberBase + offsets.palette, label .. " palette")
  assert(
    type(sourcePalette.colors) == "table" and #sourcePalette.colors >= sourcePaletteBanks * 16,
    label .. " palette contains the native first OBJ bank"
  )
  local paletteData = { colors = {} }
  for index = 1, sourcePaletteBanks * 16 do
    paletteData.colors[index] = sourcePalette.colors[index]
  end
  local cellMember = memberBase + offsets.cell
  local cellBytes = decodeMember(archive, cellMember, label .. " cells")
  local cellData, cellErr = G2dDecoder.decodeCell(cellBytes, { label = label .. " cells" })
  cellData = mustDecode(cellData, cellErr, label .. " cells", cellMember)
  local mapping, mappingErr = G2dDecoder.decodeCellMapping(cellBytes, { label = label .. " cells" })
  mapping = mustDecode(mapping, mappingErr, label .. " cell mapping", cellMember)
  local animationData = decodeAnimation(archive, memberBase + offsets.animation, label .. " animation")
  local sequences = {}
  for sequenceIndex, animation in ipairs(animationData.anims) do
    if #animation.frames == 0 then
      error(
        Errors.new("BATTLE_TRAINER_PICTURE_INVALID", "trainer picture animation has no frames", {
          label = label,
          member = memberBase + offsets.animation,
          sequence = sequenceIndex - 1,
        }),
        0
      )
    end
    local frames = {}
    for sourceFrame, source in ipairs(animation.frames) do
      if type(source.duration) ~= "number" or source.duration % 1 ~= 0 or source.duration < 0 then
        error(
          Errors.new("BATTLE_TRAINER_PICTURE_INVALID", "trainer picture frame has an invalid duration", {
            label = label,
            member = memberBase + offsets.animation,
            sequence = sequenceIndex - 1,
            frame = sourceFrame - 1,
            duration = source.duration,
          }),
          0
        )
      end
      local cell = cellData.cells[source.cell + 1]
      local raster
      local sourceIndices
      if cell ~= nil then
        for _, obj in ipairs(cell.objs) do
          assert(obj.palette < sourcePaletteBanks, label .. " references a loaded native trainer OBJ bank")
        end
      end
      if cell ~= nil and type(cell.objs) == "table" and #cell.objs == 0 then
        -- Retail blanking frames reference an objectless cell. Preserve the
        -- frame duration and sequence position with a transparent drawable.
        raster = { width = 1, height = 1, pixels = string.rep("\0", 4), offset = { x = 0, y = 0 } }
        sourceIndices = { width = 1, height = 1, pixels = string.rep("\0", 4), offset = { x = 0, y = 0 } }
      else
        raster = G2dRasterizer.renderAnimationFrame(charData, paletteData, cellData, animation, sourceFrame, {
          asset = "trainer-pictures",
          member = memberBase + offsets.animation,
          role = label,
        }, nil, mapping)
        local identityPalette = { colors = {} }
        for colorIndex = 1, #paletteData.colors do
          identityPalette.colors[colorIndex] = {
            r = sourcePaletteBase + colorIndex - 1,
            g = 0,
            b = 0,
          }
        end
        sourceIndices =
          G2dRasterizer.renderAnimationFrame(charData, identityPalette, cellData, animation, sourceFrame, {
            asset = "trainer-pictures",
            member = memberBase + offsets.animation,
            role = label .. " source indices",
          }, nil, mapping)
        assert(
          sourceIndices.width == raster.width and sourceIndices.height == raster.height,
          label .. " source-index raster matches its color raster"
        )
      end
      if raster.width > 128 or raster.height > 128 then
        error(
          Errors.new("BATTLE_TRAINER_PICTURE_INVALID", "trainer picture exceeds the supported raster bounds", {
            label = label,
            member = memberBase + offsets.animation,
            sequence = sequenceIndex - 1,
            frame = sourceFrame - 1,
            width = raster.width,
            height = raster.height,
          }),
          0
        )
      end
      frames[#frames + 1] = {
        raster = raster,
        sourceIndices = sourceIndices,
        durationTicks = source.duration,
        sourceFrame = sourceFrame - 1,
        userAttr = source.userAttr or 0,
      }
    end
    sequences[#sequences + 1] = {
      sourceSequence = sequenceIndex - 1,
      playMode = animation.playMode,
      loopStartFrameIdx = animation.loopStartFrameIdx,
      frames = frames,
    }
  end
  assert(sequences[1] ~= nil, "trainer picture has its legacy source sequence")
  return sequences, paletteWords(paletteData)
end

---@param decoded { depth: integer, tiles: string }|{ colors: table[] }|{ width: integer, height: integer, entries: table[] }|{ cells: table[] }|{ anims: table[] }
---@return { depth: integer, tiles: string }
local function requireMenuCharacters(decoded)
  assert(type(decoded.depth) == "number" and type(decoded.tiles) == "string", "menu character resource is decoded")
  ---@cast decoded { depth: integer, tiles: string }
  return decoded
end

---@param decoded { depth: integer, tiles: string }|{ colors: table[] }|{ width: integer, height: integer, entries: table[] }|{ cells: table[] }|{ anims: table[] }
---@return { colors: table[] }
local function requireMenuPalette(decoded)
  assert(type(decoded.colors) == "table", "menu palette resource is decoded")
  ---@cast decoded { colors: table[] }
  return decoded
end

---@param decoded { depth: integer, tiles: string }|{ colors: table[] }|{ width: integer, height: integer, entries: table[] }|{ cells: table[] }|{ anims: table[] }
---@return { width: integer, height: integer, entries: table[] }
local function requireMenuScreen(decoded)
  assert(
    type(decoded.width) == "number" and type(decoded.height) == "number" and type(decoded.entries) == "table",
    "menu screen resource is decoded"
  )
  ---@cast decoded { width: integer, height: integer, entries: table[] }
  return decoded
end

---@param versionId string
local function checkVersion(versionId)
  if SUPPORTED_VERSIONS[versionId] ~= true then
    error(
      Errors.new(
        "BATTLE_VERSION_UNSUPPORTED",
        "battle presentation has no source contract for " .. tostring(versionId),
        { versionId = versionId }
      ),
      0
    )
  end
end

---@param record { colors: { r: integer, g: integer, b: integer }[] } decoded G2D record
---@param expected integer
---@param label string
local function checkColorCount(record, expected, label)
  if #record.colors ~= expected then
    error(
      Errors.new(
        "BATTLE_SOURCE_UNEXPECTED",
        label .. " carries " .. #record.colors .. " colors, expected " .. expected,
        {
          label = label,
          available = #record.colors,
          expected = expected,
        }
      ),
      0
    )
  end
end

---@param record { colors: { r: integer, g: integer, b: integer }[] } decoded G2D record
---@param minimum integer
---@param label string
local function checkMinimumColorCount(record, minimum, label)
  if #record.colors < minimum then
    error(
      Errors.new(
        "BATTLE_SOURCE_UNEXPECTED",
        label .. " carries " .. #record.colors .. " colors, expected at least " .. minimum,
        {
          label = label,
          available = #record.colors,
          expected = minimum,
        }
      ),
      0
    )
  end
end

---@param record { width: integer, height: integer }
---@param width integer
---@param height integer
---@param label string
local function checkScreenSize(record, width, height, label)
  if record.width ~= width or record.height ~= height then
    error(
      Errors.new(
        "BATTLE_SOURCE_UNEXPECTED",
        label .. " is " .. record.width .. "x" .. record.height .. ", expected " .. width .. "x" .. height,
        { label = label, width = record.width, height = record.height }
      ),
      0
    )
  end
end

-- One sprite triple (animation, cells, characters) through the shared
-- decoders with its palette association kept alongside the geometry.
---@param archive Narc
---@param role { nanr: integer, ncer: integer, ncgr: integer }
---@param palette { colors: table[] }
---@param label string
---@param normalizeObjTiles? boolean normalize cell tile bases for the staged tile strip
---@return { anims: table[], cells: table[], chars: { depth: integer, tiles: string }, palette: { colors: table[] } }
local function decodeTriple(archive, role, palette, label, normalizeObjTiles)
  local animation = decodeAnimation(archive, role.nanr, label .. " animation")
  local cellBytes = decodeMember(archive, role.ncer, label .. " cells")
  local decodedCells, cellErr = G2dDecoder.decodeCell(cellBytes, { label = label .. " cells" })
  local cells = mustDecode(decodedCells, cellErr, label .. " cells", role.ncer)
  if normalizeObjTiles then
    local decodedMapping, mappingErr = G2dDecoder.decodeCellMapping(cellBytes, { label = label .. " cells" })
    local mapping = mustDecode(decodedMapping, mappingErr, label .. " cell mapping", role.ncer)
    local scale = 2 ^ mapping --[[@as integer]]
    for _, cell in ipairs(cells.cells) do
      for _, obj in ipairs(cell.objs) do
        obj.tile = obj.tile * scale
      end
    end
  end
  local chars = decodeChars(archive, role.ncgr, label .. " characters")
  if chars.depth ~= 3 then
    error(
      Errors.new(
        "BATTLE_SOURCE_UNEXPECTED",
        label .. " characters are not 4bpp",
        { label = label, depth = chars.depth }
      ),
      0
    )
  end
  return { anims = animation.anims, cells = cells.cells, chars = chars, palette = palette }
end

---@param anim { frames: { cell: integer, duration: integer, translateX: integer, translateY: integer }[], playMode: string, loopStartFrameIdx: integer } decoded animation
---@return { playMode: string, loopStartFrameIdx: integer, frames: table[] }
local function summarizeAnimation(anim)
  local frames = {}
  for _, frame in ipairs(anim.frames) do
    frames[#frames + 1] = { cell = frame.cell, duration = frame.duration, x = frame.translateX, y = frame.translateY }
  end
  return { playMode = anim.playMode, loopStartFrameIdx = anim.loopStartFrameIdx, frames = frames }
end

---@param triple { anims: table[] }
---@param animIndex integer|nil 1-based animation selection (defaults to the only animation)
---@return { playMode: string, loopStartFrameIdx: integer, frames: table[] }
local function selectAnimation(triple, animIndex)
  if animIndex == nil then
    if #triple.anims ~= 1 then
      error(
        Errors.new(
          "BATTLE_SOURCE_UNEXPECTED",
          "sprite keeps " .. #triple.anims .. " animations, expected exactly one",
          { animations = #triple.anims }
        ),
        0
      )
    end
    animIndex = 1
  end
  return summarizeAnimation(must(triple.anims[animIndex], "sprite animation is missing"))
end

-- The evidenced player arrow: six cells with durations 0, 4, 4, 4, 16, 6.
-- The authored zero opening frame is preserved, never rewritten.
local ARROW_DURATIONS = { 0, 4, 4, 4, 16, 6 }

---@param triple { anims: table[], cells: table[], chars: { depth: integer, tiles: string }, palette: { colors: table[] } }
local function checkArrow(triple)
  if #triple.anims ~= 1 then
    error(
      Errors.new("BATTLE_SOURCE_UNEXPECTED", "arrow keeps " .. #triple.anims .. " animations, expected one", {
        animations = #triple.anims,
      }),
      0
    )
  end
  local frames = triple.anims[1].frames
  if #frames ~= #ARROW_DURATIONS then
    error(
      Errors.new("BATTLE_SOURCE_UNEXPECTED", "arrow keeps " .. #frames .. " cells, expected six", {
        frames = #frames,
      }),
      0
    )
  end
  for index, frame in ipairs(frames) do
    if frame.cell ~= index - 1 or frame.duration ~= ARROW_DURATIONS[index] then
      error(
        Errors.new(
          "BATTLE_SOURCE_UNEXPECTED",
          "arrow frame "
            .. (index - 1)
            .. " is cell "
            .. frame.cell
            .. "/"
            .. frame.duration
            .. " ticks, expected cell "
            .. (index - 1)
            .. "/"
            .. ARROW_DURATIONS[index]
            .. " ticks",
          { cell = frame.cell, duration = frame.duration }
        ),
        0
      )
    end
  end
end

local function concatChars(chars)
  -- string.char/unpack are limited by the Lua stack; build in row chunks.
  local out = {}
  for i = 1, #chars, 4096 do
    out[#out + 1] = string.char(unpack(chars, i, math.min(i + 4095, #chars)))
  end
  return table.concat(out)
end

---@param pixels string RGBA image buffer
---@param width integer image width in pixels
---@param height integer image height in pixels
---@param name string slice name for diagnostics
---@return string staged raster bytes
local function encodeImage(pixels, width, height, name)
  if #pixels ~= width * height * 4 then
    error(
      Errors.new(
        "BATTLE_IMAGE_INVALID",
        name .. " carries " .. #pixels .. " bytes, expected " .. (width * height * 4),
        {
          name = name,
          bytes = #pixels,
        }
      ),
      0
    )
  end
  return RasterEncoder.encode(width, height, pixels)
end

---@param palette { colors: table[] }
---@return table[] color records
---@return integer[] exact source RGB555 words
local function paletteRecords(palette)
  local colors = {}
  for _, color in ipairs(palette.colors) do
    colors[#colors + 1] = { r = color.r, g = color.g, b = color.b }
  end
  return colors, paletteWords(palette)
end

-- Producer provenance beside the staged global manifest: every selected
-- role with its archive symbol and member. Native identities live here
-- and in the producer configuration only, never in the runtime manifest.
function provenanceRoles()
  local roles = {
    lowerChars = { narc = Sources.LOWER_NARC, member = ROLES.lowerChars },
    lowerPalette = { narc = Sources.LOWER_NARC, member = ROLES.lowerPalette },
    hudPalette = { narc = Sources.SCENE_NARC, member = ROLES.hudPalette },
    safariHudPalette = { narc = Sources.SCENE_NARC, member = ROLES.safariHudPalette },
    lowerObjPalette = { narc = Sources.SCENE_NARC, member = ROLES.lowerObjPalette },
    backdropScreen = { narc = Sources.LOWER_NARC, member = ROLES.backdropScreen },
    terrainCells0 = { narc = Sources.SCENE_NARC, member = ROLES.terrainCells0 },
    terrainAnim0 = { narc = Sources.SCENE_NARC, member = ROLES.terrainAnim0 },
    terrainCells1 = { narc = Sources.SCENE_NARC, member = ROLES.terrainCells1 },
    terrainAnim1 = { narc = Sources.SCENE_NARC, member = ROLES.terrainAnim1 },
    battleFont = { narc = "font", member = Sources.BATTLE_FONT_ID },
  }
  local function screenRoles(field, members, narc)
    local list = {}
    for _, memberId in ipairs(members) do
      list[#list + 1] = { narc = narc, member = memberId }
    end
    roles[field] = list
  end
  screenRoles("commandScreens", ROLES.commandScreens, Sources.LOWER_NARC)
  screenRoles("fightScreens", ROLES.fightScreens, Sources.LOWER_NARC)
  screenRoles("targetScreens", ROLES.targetScreens, Sources.LOWER_NARC)
  screenRoles("twoOptionScreens", ROLES.twoOptionScreens, Sources.LOWER_NARC)
  local function tripleRoles(field, role)
    roles[field] = {
      nanr = { narc = Sources.SCENE_NARC, member = role.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = role.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = role.ncgr },
    }
  end
  tripleRoles("playerHud", ROLES.playerHud)
  tripleRoles("safariHud", ROLES.safariHud)
  tripleRoles("enemyHud", ROLES.enemyHud)
  roles.doublesHud = {
    playerLeft = {
      nanr = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleLeft.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleLeft.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleLeft.ncgr },
    },
    playerRight = {
      nanr = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleRight.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleRight.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = ROLES.playerHudDoubleRight.ncgr },
    },
    enemyLeft = {
      nanr = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleLeft.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleLeft.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleLeft.ncgr },
    },
    enemyRight = {
      nanr = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleRight.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleRight.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = ROLES.enemyHudDoubleRight.ncgr },
    },
  }
  tripleRoles("arrow", ROLES.arrow)
  tripleRoles("cursor", ROLES.cursor)
  roles.gauges = {}
  for _, family in ipairs(ROLES.gauges) do
    roles.gauges[#roles.gauges + 1] = {
      nanr = { narc = Sources.SCENE_NARC, member = family.nanr },
      ncer = { narc = Sources.SCENE_NARC, member = family.ncer },
      ncgr = { narc = Sources.SCENE_NARC, member = family.ncgr },
    }
  end
  roles.baseChars = {}
  roles.basePalettes = {}
  for backgroundId = 0, 17 do
    roles.baseChars[#roles.baseChars + 1] = { narc = Sources.LOWER_NARC, member = Sources.baseCharMember(backgroundId) }
    local variants = backgroundId < Sources.OUTDOOR_BACKGROUNDS and 2 or 0
    for variant = 0, variants do
      roles.basePalettes[#roles.basePalettes + 1] =
        { narc = Sources.LOWER_NARC, member = Sources.basePaletteMember(backgroundId, variant) }
    end
  end
  return roles
end

local function copyStrings(values)
  local copied = {}
  for index, value in ipairs(values) do
    copied[index] = value
  end
  return copied
end

---@generic K
---@param values table<K, unknown> set or map whose keys are listed
---@return K[] sorted keys
local function sortedSetValues(values)
  local result = {}
  for value in pairs(values) do
    result[#result + 1] = value
  end
  table.sort(result)
  return result
end

local function introSequenceKey(sequenceSymbol)
  return "audio/sequence/" .. sequenceSymbol
end

-- Pure semantic music selection lowering: route keys, source row
-- correspondence, and selection rules from the source inventory alone.
-- Selected bank audio stays authoritative in the audio class; the shared
-- core never compiles banks or stages sample closures.
local function compileIntroMusic()
  local source = Sources.INTRO_MUSIC
  local routes = {}
  local routeKeys = {}
  local sourceRoutes = {}
  local function addRoute(sequenceSymbol, role)
    local routeKey = "battle/music/" .. role
    local sequenceKey = introSequenceKey(sequenceSymbol)
    if routeKeys[routeKey] == nil then
      local context = source.routeContexts[role]
      assert(context ~= nil, "every intro music role has a source context")
      routeKeys[routeKey] = true
      routes[#routes + 1] = {
        key = routeKey,
        sequenceKey = sequenceKey,
        context = copyStrings(context),
      }
    end
    return routeKey, sequenceKey
  end

  for rowIndex, sequenceSymbol in ipairs(source.rows) do
    local role = assert(source.roles[sequenceSymbol], "every source music row has a semantic role")
    local routeKey, sequenceKey = addRoute(sequenceSymbol, role)
    sourceRoutes[rowIndex] = {
      sequenceSymbol = sequenceSymbol,
      routeKey = routeKey,
      sequenceKey = sequenceKey,
      transitionFallback = source.transitionFallbackCategories[rowIndex - 1] == true,
    }
  end

  local kantoTrainerSymbol = Sources.AUDIO_ROLES.kantoTrainer
  local kantoTrainerRole = assert(source.roles[kantoTrainerSymbol], "Kanto trainer sequence has a semantic role")
  addRoute(kantoTrainerSymbol, kantoTrainerRole)

  local selection = source.selectionSound
  local selectionSequenceKey = introSequenceKey(selection.sequenceSymbol)
  return {
    inputs = copyStrings(source.inputs),
    inputTypes = source.inputTypes,
    routes = routes,
    sourceRoutes = sourceRoutes,
    kantoOverrides = copyStrings(source.kantoOverrides),
    kantoSelection = source.selectionRules.kantoOverride,
    selectionRules = {
      trainer = source.selectionRules.trainer,
      wild = source.selectionRules.wild,
    },
    transitionFallbackIndependent = source.transitionFallbackIndependent,
    selectionSound = {
      key = "battle/music/menu-selection",
      eventInput = selection.eventInput,
      sequenceKey = selectionSequenceKey,
    },
  }
end

-- Discovers overlay_06.c's sMoveTypePalettes: the one run of word pointers
-- into the overlay image, each naming a sixteen-color BGR555 palette.
---@param romFs RomFs
---@return table<string, { colors: { r: integer, g: integer, b: integer }[] }> palettes by type key
local function compileMoveTypePalettes(romFs)
  local source = Sources.MOVE_BUTTONS.typePalettes
  local bytes, info = romFs:readOverlay(source.cpu, source.overlayId)
  if bytes == nil then
    error(info, 0)
  end
  assert(info ~= nil, "overlay reads describe their image")
  local base = info.ramAddress --[[@as integer]]
  local function word(offset)
    local b0, b1, b2, b3 = string.byte(bytes, offset + 1, offset + 4)
    return b0 + b1 * 0x100 + b2 * 0x10000 + b3 * 0x1000000
  end
  local tableOffset = nil
  for offset = 0, #bytes - source.count * 4, 4 do
    local inside = true
    for index = 0, source.count - 1 do
      local pointer = word(offset + index * 4)
      if pointer < base or pointer + 32 > base + #bytes then
        inside = false
        break
      end
    end
    if inside then
      if tableOffset ~= nil then
        error(Errors.new("BATTLE_SOURCE_UNEXPECTED", "move type palette table is ambiguous", {}), 0)
      end
      tableOffset = offset
    end
  end
  if tableOffset == nil then
    error(Errors.new("BATTLE_SOURCE_UNEXPECTED", "move type palette table is absent from its overlay", {}), 0)
  end
  local palettes = {}
  for typeId = 0, source.count - 1 do
    local start = word(tableOffset + typeId * 4) - base
    local colors = {}
    for index = 0, 15 do
      local low, high = string.byte(bytes, start + index * 2 + 1, start + index * 2 + 2)
      colors[index + 1] = Rgb555.decode(low + high * 0x100)
    end
    palettes[assert(MonSources.typeKeys[typeId], "move types have semantic keys")] = { colors = colors }
  end
  return palettes
end

-- Returns a caught structured failure as a value; anything else is a
-- programming error and propagates unchanged.
---@param err unknown failure caught by pcall
---@return Errors.Error structured failure
local function structuredFailure(err)
  if Errors.is(err) then
    return err --[[@as Errors.Error]]
  end
  error(err, 0)
end

-- Optional source message route fields and their normalized names.
local MESSAGE_SOURCE_ROUTE_FIELDS = {
  programContext = "programContext",
  placeholderPlan = "placeholderPlan",
  mailExpansion = "expansion",
  mailCase = "selectionCase",
  placeholders = "placeholderInputs",
  buffers = "bufferPlan",
  selection = "selection",
  recordSelection = "recordSelection",
  resources = "resources",
  routes = "routes",
  reachable = "reachableCases",
  unresolved = "unresolvedCases",
}

-- Copies a source menu context without its producer-only selector facts.
---@param value unknown source context value
---@return unknown copy
local function copyMenuContext(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for key, nested in pairs(value) do
    if key ~= "sourceSelector" and key ~= "predicate" then
      copy[key] = copyMenuContext(nested)
    end
  end
  return copy
end

-- Message entries, routes, and fonts each menu text set draws.
---@return table<string, { entries: string[], routes: string[], fonts: string[] }> text sets by key
local function compileMenuTextSets()
  local textSets = {
    none = { entries = {}, routes = {}, fonts = {} },
    main = { entries = { "label/cancel", "label/run" }, routes = {}, fonts = { "menu" } },
    ["pal-park"] = { entries = {}, routes = {}, fonts = { "menu" } },
    fight = {
      entries = { "label/pp", "label/pp-max", "label/move-cancel" },
      routes = { "menu/give-up-move" },
      fonts = { "menu" },
    },
    target = {
      entries = {
        "label/target-cancel",
        "label/target-gender-male",
        "label/target-gender-female",
        "label/target-gender-unknown",
      },
      routes = {},
      fonts = { "menu" },
    },
    ["yes-no"] = { entries = { "label/yes", "label/no" }, routes = {}, fonts = { "menu" } },
    ["keep-forget"] = { entries = { "label/keep-move", "label/forget-move" }, routes = {}, fonts = { "menu" } },
    ["give-up"] = { entries = {}, routes = { "menu/give-up-move" }, fonts = { "menu" } },
    ["switch-or-flee"] = {
      entries = { "label/switch", "label/use-next-mon", "label/flee" },
      routes = {},
      fonts = { "menu" },
    },
    ["switch-or-keep"] = {
      entries = { "label/switch", "label/keep-battling-switch" },
      routes = {},
      fonts = { "menu" },
    },
    ["vs-recorder"] = {
      entries = { "label/recorder-stop" },
      routes = { "menu/vs-recorder-feedback" },
      fonts = { "menu", "recorderFeedback" },
    },
  }
  for _, rule in pairs(Sources.MENU_MODE_RULES) do
    for _, key in pairs(rule.labels) do
      textSets.main.entries[#textSets.main.entries + 1] = key
    end
  end
  for _, key in pairs(Sources.MENU_MODE_RULES["pal-park"].labels) do
    textSets["pal-park"].entries[#textSets["pal-park"].entries + 1] = key
  end
  return textSets
end

-- One source menu route normalized with its text set, required context,
-- asset roles, and the staged layout resources it reaches.
---@param route table<string, unknown> source menu route
---@param textSet { entries: string[], routes: string[], fonts: string[] }
---@param menuLayouts table<string, table<string, unknown>> staged menu layouts
---@param resourceCatalog table<string, unknown> staged catalog
---@return table<string, unknown> normalized menu route
local function normalizeMenuRoute(route, textSet, menuLayouts, resourceCatalog)
  local normalized = {
    screenGroup = route.screenGroup,
    textSet = route.textSet,
    mode = route.mode,
    phase = route.phase,
    messageEntries = copyStrings(textSet.entries),
    messageRoutes = copyStrings(textSet.routes),
    fontRoles = copyStrings(textSet.fonts),
    assetRoles = {},
    assetBindings = {},
    requiredContext = {},
    resources = {},
  }
  local function addLayoutResources(layout)
    for _, resource in pairs(layout) do
      if type(resource) == "string" and resourceCatalog[resource] ~= nil then
        normalized.resources[#normalized.resources + 1] = resource
      end
    end
  end
  if route.screenGroup == "command" then
    normalized.requiredContext[#normalized.requiredContext + 1] = "main"
    normalized.requiredContext[#normalized.requiredContext + 1] = "frontier"
    addLayoutResources(menuLayouts.frontier)
    normalized.assetRoles[#normalized.assetRoles + 1] = "frontierMenuLayout"
  elseif route.screenGroup == "fight" then
    normalized.requiredContext[#normalized.requiredContext + 1] = "moveSelection"
    normalized.assetRoles[#normalized.assetRoles + 1] = "moveTypeIcon"
  elseif route.screenGroup == "target" then
    normalized.requiredContext[#normalized.requiredContext + 1] = "targetSelection"
    normalized.assetRoles[#normalized.assetRoles + 1] = "pokemonIcon"
    normalized.assetBindings.pokemonIcon = {
      catalog = "mon-icons",
      selector = "species-form",
      context = { "targetSelection.candidate.species", "targetSelection.candidate.form" },
      when = "candidate-enabled-and-hit",
    }
    normalized.assetRoles[#normalized.assetRoles + 1] = "battleCondition"
  elseif route.screenGroup == "vs-recorder" then
    normalized.requiredContext[#normalized.requiredContext + 1] = "vsRecorder"
    normalized.resources[#normalized.resources + 1] = menuLayouts.vsRecorder.tilemap
  end
  if route.mode == "bug-contest" then
    normalized.requiredContext[#normalized.requiredContext + 1] = "bugContest"
    normalized.assetRoles[#normalized.assetRoles + 1] = "pokemonIcon"
    normalized.assetBindings.pokemonIcon = {
      catalog = "mon-icons",
      selector = "species-form",
      context = { "bugContest.caughtPokemon.species", "bugContest.caughtPokemon.form" },
      when = "caught-mon-present",
    }
    normalized.fontRoles[#normalized.fontRoles + 1] = "bugContest"
    for _, messageRouteKey in ipairs({
      "menu/bug-contest-caught-gender",
      "menu/bug-contest-level",
      "menu/bug-contest-remaining-balls",
    }) do
      normalized.messageRoutes[#normalized.messageRoutes + 1] = messageRouteKey
    end
    addLayoutResources(menuLayouts.bugContest)
  end
  table.sort(normalized.messageEntries)
  table.sort(normalized.messageRoutes)
  table.sort(normalized.fontRoles)
  table.sort(normalized.assetRoles)
  table.sort(normalized.requiredContext)
  table.sort(normalized.resources)
  for index = #normalized.resources, 2, -1 do
    if normalized.resources[index] == normalized.resources[index - 1] then
      table.remove(normalized.resources, index)
    end
  end
  return normalized
end

-- Tokenizes the battle menu labels and every source message record into
-- semantic message entries.
---@param decodedMessageBanks table<string, table<string, unknown>> decoded message banks by role
---@return table<string, { tokens: table[] }> entries by semantic key
---@return table<string, unknown> provenance source message ids by semantic key
---@return table<string, unknown> producer-only EvolutionScene message selections
local function tokenizeMessageEntries(decodedMessageBanks)
  local messageEntries = {}
  local messageProvenance = {}
  for _, key in ipairs(sortedSetValues(Sources.MENU_MESSAGES)) do
    local messageId = Sources.MENU_MESSAGES[key]
    local tokens, tokenFailure = UiMessageBank.tokens(decodedMessageBanks.scriptController, 197, messageId, charmap)
    if tokens == nil then
      error(
        Errors.new("BATTLE_MENU_MESSAGE_INVALID", "battle menu text selector is absent or malformed", {
          message = key,
          messageId = messageId,
          cause = tokenFailure and tokenFailure.message or "unknown tokenizer failure",
        }),
        0
      )
    end
    messageEntries[key] = { tokens = tokens }
    messageProvenance[key] = messageId
  end
  for _, key in ipairs(sortedSetValues(Sources.MESSAGE_RECORDS)) do
    local source = Sources.MESSAGE_RECORDS[key]
    local memberId = Sources.MESSAGE_BANKS[source.bank]
    local tokens, tokenFailure =
      UiMessageBank.tokens(decodedMessageBanks[source.bank], memberId, source.messageId, charmap)
    if tokens == nil then
      error(
        Errors.new("BATTLE_MENU_MESSAGE_INVALID", "source battle message record is absent or malformed", {
          message = key,
          role = source.bank,
          memberId = memberId,
          messageId = source.messageId,
          cause = tokenFailure and tokenFailure.message or "unknown tokenizer failure",
        }),
        0
      )
    end
    messageEntries[key] = { tokens = tokens }
    messageProvenance[key] = { bankRole = source.bank, messageId = source.messageId }
  end
  local evolutionEntries, evolutionProvenance =
    BattlePresentationCompiler.compileEvolutionMessageEntries(decodedMessageBanks.scriptController)
  for key, entry in pairs(evolutionEntries) do
    messageEntries[key] = entry
    messageProvenance[key] = evolutionProvenance[key]
  end
  return messageEntries, messageProvenance, evolutionProvenance
end

-- Normalizes the exact messages used by EvolutionScene_Run, keyed by
-- source-independent semantic names. Physical bank/member identity stays
-- in producer provenance.
---@param bank UiMessageBank.Bank decoded evolution message bank
---@return table<string, { tokens: table[] }> semantic entries by evolution message id
---@return table<string, { bankRole: string, memberId: integer, messageId: integer }> producer-only source selection by key
function BattlePresentationCompiler.compileEvolutionMessageEntries(bank)
  local entries = {}
  local provenance = {}
  for _, messageId in ipairs(EVOLUTION_MESSAGE_IDS) do
    local key = "evolution/" .. tostring(messageId)
    local tokens, failure = UiMessageBank.tokens(bank, Sources.MESSAGE_BANKS.scriptController, messageId, charmap)
    if tokens == nil then
      error(
        Errors.new("BATTLE_EVOLUTION_MESSAGE_INVALID", "EvolutionScene text record is absent or malformed", {
          messageId = messageId,
          cause = failure and failure.message or "unknown tokenizer failure",
        }),
        0
      )
    end
    entries[key] = { tokens = tokens }
    provenance[key] = {
      bankRole = "scriptController",
      memberId = Sources.MESSAGE_BANKS.scriptController,
      messageId = messageId,
    }
  end
  return entries, provenance
end

-- A source route's bank references as staged catalog keys: staged keys
-- pass through, bank roles resolve to their staged bank.
---@param sourceRoute table<string, unknown> source message route
---@param messageBanks table<string, string> staged bank key by role
---@param resourceCatalog table<string, unknown> staged catalog
---@param bankRoleByResourceKey table<string, string> bank role by semantic resource key
---@return string[] references
local function semanticBankReferences(sourceRoute, messageBanks, resourceCatalog, bankRoleByResourceKey)
  local references = {}
  local function addReference(reference)
    if bankRoleByResourceKey[reference] ~= nil or resourceCatalog[reference] ~= nil then
      references[#references + 1] = reference
      return
    end
    local resourceKey = messageBanks[reference]
    if resourceKey == nil then
      error(
        Errors.new("BATTLE_MESSAGE_ROUTE_INVALID", "source message route references an unstaged bank key", {
          bank = reference,
        }),
        0
      )
    end
    references[#references + 1] = resourceKey
  end
  if sourceRoute.bankRole ~= nil then
    addReference(sourceRoute.bankRole)
  elseif sourceRoute.banks ~= nil then
    for _, bank in ipairs(sourceRoute.banks) do
      addReference(bank)
    end
  end
  return references
end

-- Normalizes every source message route under its semantic key.
---@param messageBanks table<string, string> staged bank key by role
---@param resourceCatalog table<string, unknown> staged catalog
---@return table<string, table<string, unknown>> routes by semantic key
local function compileMessageSourceRoutes(messageBanks, resourceCatalog)
  local bankRoleByResourceKey = {}
  for role, resourceKey in pairs(Sources.MESSAGE_BANK_RESOURCE_KEYS) do
    bankRoleByResourceKey[resourceKey] = role
  end
  local sourceMessageRoutes = Sources.MESSAGE_ROUTES
  local routes = {}
  for sourceName, sourceRoute in pairs(Sources.MESSAGE_SOURCE_ROUTES) do
    local key = assert(sourceRoute.key, "message source route has a semantic key")
    local inputs = sourceRoute.inputs or sourceRoute.operands
    if inputs == nil and sourceRoute.input ~= nil then
      inputs = { sourceRoute.input }
    end
    local route = {
      banks = semanticBankReferences(sourceRoute, messageBanks, resourceCatalog, bankRoleByResourceKey),
      inputs = inputs or {},
    }
    for sourceField, field in pairs(MESSAGE_SOURCE_ROUTE_FIELDS) do
      route[field] = sourceRoute[sourceField]
    end
    if sourceName == "frontierTrainerSpeech" then
      route.recordFormula = sourceMessageRoutes.frontierTrainerSpeech.recordFormula
      route.profilePredicate = sourceMessageRoutes.frontierTrainerSpeech.profilePredicate
    elseif sourceName == "trainerPairSpeech" then
      route.recordSelection = sourceMessageRoutes.trainerPairSpeech.recordSelection
    elseif sourceName == "recorderFeedback" then
      route.routes = { "menu/vs-recorder-feedback" }
    end
    routes[key] = route
  end
  return routes
end

-- Global catalog staging: one semantic key per decoded payload. `staging`
-- pairs the manifest resource catalog with the payloads staged beside it.
---@class BattleTrainerPictureFrame
---@field drawableKey string semantic key for this source animation frame
---@field image string staged frame image path
---@field rasterOffset { x: number, y: number } source raster origin
---@field durationTicks integer source frame duration
---@field sourceFrame integer zero-based source frame index
---@field userAttr integer source animation-frame user attribute

---@class BattleTrainerPictureEntry
---@field drawableKey string semantic trainer portrait key
---@field image string legacy first-frame image path
---@field width integer first-frame raster width
---@field height integer first-frame raster height
---@field rasterOffset { x: number, y: number } first-frame source raster origin
---@field animation { sourceSequence: integer, playMode: string, loopStartFrameIdx: integer, frames: BattleTrainerPictureFrame[], sequences: { sourceSequence: integer, playMode: string, loopStartFrameIdx: integer, frames: BattleTrainerPictureFrame[] }[] } source animation sequences and legacy sequence-zero frames
---@field throwOffsets { x: integer, y: integer }[]? source throw attachment points for back portraits

---@class BattleGlobalStaging
---@field catalog table<string, { kind: string, contentIdentity: string, format: string, geometry: table<string, unknown>, path: string }>
---@field payloads table<string, unknown>

---@param staging BattleGlobalStaging
---@param resourceKey string semantic catalog key
---@param descriptor { kind: string, contentIdentity: string, format: string, geometry: table<string, unknown> } catalog entry without its path
---@param payload unknown decoded payload staged at the key's path
local function stageCatalogResource(staging, resourceKey, descriptor, payload)
  local path = BattlePresentationCache.globalResourcePath(resourceKey)
  staging.catalog[resourceKey] = {
    kind = descriptor.kind,
    contentIdentity = descriptor.contentIdentity,
    format = descriptor.format,
    geometry = descriptor.geometry,
    path = path,
  }
  staging.payloads[path] = payload
end

-- Stages the trainer message offset and pair index tables after checking
-- their record widths and that every offset stays inside the pair table.
---@param romFs RomFs
---@param staging BattleGlobalStaging
---@return table<string, table<string, unknown>> provenance offsets/pairs source coordinates and identities
---@return integer[] trainerOffsets
---@return { trainerIndex: integer, messageKind: integer }[] trainerPairs
local function stageTrainerMessageTables(romFs, staging)
  local trainerTables = Sources.TRAINER_MESSAGE_TABLES
  local offsetArchive = openArchive(romFs, trainerTables.offsetsArchive, "trainer message offsets")
  local pairArchive = openArchive(romFs, trainerTables.pairsArchive, "trainer message pairs")
  local offsetBytes = must(offsetArchive:readMember(trainerTables.memberId), "trainer message offset table is absent")
  local pairBytes = must(pairArchive:readMember(trainerTables.memberId), "trainer message pair table is absent")
  if #offsetBytes % 2 ~= 0 or #pairBytes % 4 ~= 0 then
    error(
      Errors.new("BATTLE_TRAINER_MESSAGE_INDEX_INVALID", "trainer message tables have invalid record widths", {
        offsetBytes = #offsetBytes,
        pairBytes = #pairBytes,
      }),
      0
    )
  end
  local offsetsReader = BinaryReader.new(offsetBytes, "trainer-message-offsets")
  local pairsReader = BinaryReader.new(pairBytes, "trainer-message-pairs")
  local trainerOffsets = {}
  for offset = 0, #offsetBytes - 2, 2 do
    trainerOffsets[#trainerOffsets + 1] = offsetsReader:u16le(offset)
  end
  local trainerPairs = {}
  for offset = 0, #pairBytes - 4, 4 do
    trainerPairs[offset / 4 + 1] =
      { trainerIndex = pairsReader:u16le(offset), messageKind = pairsReader:u16le(offset + 2) }
  end
  for index, offset in ipairs(trainerOffsets) do
    if offset % 4 ~= 0 or offset > #pairBytes then
      error(
        Errors.new("BATTLE_TRAINER_MESSAGE_INDEX_INVALID", "trainer offset escapes its pair table", {
          trainerIndex = index - 1,
          offset = offset,
          pairBytes = #pairBytes,
        }),
        0
      )
    end
  end
  stageCatalogResource(staging, "trainer-message-index/offsets", {
    kind = "message",
    contentIdentity = Hashing.sha1hex(offsetBytes),
    format = "hgss-trainer-message-offsets-v1",
    geometry = { recordCount = #trainerOffsets },
  }, { format = "HGSS_TRAINER_MESSAGE_OFFSETS", offsets = trainerOffsets })
  stageCatalogResource(staging, "trainer-message-index/pairs", {
    kind = "message",
    contentIdentity = Hashing.sha1hex(pairBytes),
    format = "hgss-trainer-message-pairs-v1",
    geometry = { recordCount = #trainerPairs },
  }, { format = "HGSS_TRAINER_MESSAGE_PAIRS", records = trainerPairs })
  return {
    offsets = {
      archive = trainerTables.offsetsArchive,
      memberId = trainerTables.memberId,
      contentIdentity = Hashing.sha1hex(offsetBytes),
      recordCount = #trainerOffsets,
    },
    pairs = {
      archive = trainerTables.pairsArchive,
      memberId = trainerTables.memberId,
      contentIdentity = Hashing.sha1hex(pairBytes),
      recordCount = #trainerPairs,
    },
  },
    trainerOffsets,
    trainerPairs
end

---@param decoded { cells: { objs: { x: integer, y: integer, width: integer, height: integer }[] }[] }
---@return { cellCount: integer, bounds: table[] } per-cell OBJ bounding boxes
local function cellBoundsGeometry(decoded)
  local bounds = {}
  for cellIndex, cell in ipairs(decoded.cells) do
    local minX, minY, maxX, maxY
    for _, obj in ipairs(cell.objs) do
      minX = minX == nil and obj.x or math.min(minX, obj.x)
      minY = minY == nil and obj.y or math.min(minY, obj.y)
      maxX = math.max(maxX or (obj.x + obj.width), obj.x + obj.width)
      maxY = math.max(maxY or (obj.y + obj.height), obj.y + obj.height)
    end
    bounds[cellIndex] = minX == nil and { x = 0, y = 0, width = 0, height = 0 }
      or { x = minX, y = minY, width = maxX - minX, height = maxY - minY }
  end
  return { cellCount = #decoded.cells, bounds = bounds }
end

---@param decoded { colors: table[] }
---@return string format, table<string, unknown> geometry
local function describePalette(decoded)
  return "nitro-palette-rgb888-v1", { colorCount = #decoded.colors }
end

---@param decoded { depth: integer, tiles: string }
---@return string format, table<string, unknown> geometry
local function describeCharacters(decoded)
  return decoded.depth == 3 and "nitro-char-4bpp-v1" or "nitro-char-8bpp-v1",
    { depth = decoded.depth, tileCount = #decoded.tiles / (decoded.depth == 3 and 32 or 64) }
end

---@param decoded { width: integer, height: integer, entries: table[] }
---@return string format, table<string, unknown> geometry
local function describeScreen(decoded)
  return "nitro-bg-map-v1", { width = decoded.width, height = decoded.height, entryCount = #decoded.entries }
end

---@param decoded { cells: table[] }
---@return string format, table<string, unknown> geometry
local function describeCells(decoded)
  return "nitro-obj-cells-v1", cellBoundsGeometry(decoded)
end

---@param decoded { anims: { frames: table[] }[] }
---@return string format, table<string, unknown> geometry
local function describeAnimation(decoded)
  local frameCount = 0
  for _, animation in ipairs(decoded.anims) do
    frameCount = frameCount + #animation.frames
  end
  return "nitro-obj-animation-v1",
    { animationCount = #decoded.anims, frameCount = frameCount, durationUnit = "native-frame" }
end

-- Catalog resource kinds: each decodes one archive member and names its
-- staged format and geometry.
local CATALOG_RESOURCE_CODECS = {
  palette = { decode = decodePalette, describe = describePalette },
  texture = { decode = decodeChars, describe = describeCharacters },
  map = { decode = decodeScreen, describe = describeScreen },
  cell = { decode = decodeCells, describe = describeCells },
  animation = { decode = decodeAnimation, describe = describeAnimation },
}

-- Decodes one catalog resource member of a kind with a codec, letting
-- `prepare` normalize the decoded payload before its geometry is measured.
---@param archive Narc
---@param memberId integer
---@param kind string catalog resource kind
---@param label string diagnostic label
---@param prepare? fun(decoded: table<string, unknown>) in-place normalization
---@return table<string, unknown> decoded payload
---@return string format
---@return table<string, unknown> geometry
local function decodeCatalogResource(archive, memberId, kind, label, prepare)
  local codec = assert(CATALOG_RESOURCE_CODECS[kind], "catalog resource kinds are checked before decoding")
  local decoded = codec.decode(archive, memberId, label)
  if prepare ~= nil then
    prepare(decoded)
  end
  local format, geometry = codec.describe(decoded)
  return decoded, format, geometry
end

-- Transition resource sets never stage BG maps.
local TRANSITION_SET_KINDS = { palette = true, texture = true, cell = true, animation = true }

-- Stages the fixed transition resource sets under `<set>/<resource>` keys.
---@param staging BattleGlobalStaging
---@param transitionArchive Narc
---@return table<string, table<string, string>> resourceSets catalog keys by set and resource key
---@return table<string, { archive: string, memberId: integer }> provenance by catalog key
local function stageTransitionResourceSets(staging, transitionArchive)
  local resourceSets = {}
  local provenance = {}
  for _, set in ipairs(Sources.TRANSITION_RESOURCE_SETS) do
    local resourceKeys = {}
    for _, resource in ipairs(set.resources) do
      local bytes = must(transitionArchive:readMember(resource.member))
      local resourceKey = set.key .. "/" .. resource.key
      local label = "transition " .. resourceKey
      -- Route cells normalize against the depth of the set's characters,
      -- which the source lists before them.
      local function normalizeCells(decoded)
        local sourceMapping, mappingErr = G2dDecoder.decodeCellMapping(bytes, { label = label })
        local mapping = mustDecode(sourceMapping, mappingErr, label .. " mapping", resource.member)
        local characterKey = assert(resourceKeys.characters, "the route cell follows its character resource")
        local characterResource =
          assert(staging.catalog[characterKey], "the route character is cataloged before its cell")
        TransitionCellNormalizer.normalize(decoded, mapping, characterResource.geometry.depth)
      end
      if not TRANSITION_SET_KINDS[resource.kind] then
        error(
          Errors.new("BATTLE_RESOURCE_KIND_UNKNOWN", "transition resource has no decoder", {
            resource = resourceKey,
            kind = resource.kind,
          }),
          0
        )
      end
      local decoded, format, geometry = decodeCatalogResource(
        transitionArchive,
        resource.member,
        resource.kind,
        label,
        resource.kind == "cell" and normalizeCells or nil
      )
      stageCatalogResource(staging, resourceKey, {
        kind = resource.kind,
        contentIdentity = Hashing.sha1hex(bytes),
        format = format,
        geometry = geometry,
      }, decoded)
      resourceKeys[resource.key] = resourceKey
      provenance[resourceKey] = {
        archive = Sources.TRANSITION_ARCHIVE,
        memberId = resource.member,
      }
    end
    resourceSets[set.key] = resourceKeys
  end
  return resourceSets, provenance
end

---@class BattleTransitionStaging
---@field resourceSets table<string, table<string, string>>
---@field provenance table<string, { archive: string, memberId: integer }>
---@field sourceResources table<string, string> catalog key by `<kind>:<memberId>` source identity
---@field resourceMembers table<string, { archive: string, members: table<integer, { selectors: table<unknown, true> }> }>
---@field keySet table<string, true> content-addressed transition catalog keys
---@field particleMembers table<string, { archive: string, memberId: integer }>

-- Stages each typed transition member once under its content-addressed
-- key, recording which source selectors reach it.
---@param staging BattleGlobalStaging
---@param transitionArchive Narc
---@param transition BattleTransitionStaging
local function stageTransitionTypedResources(staging, transitionArchive, transition)
  for _, source in ipairs(Sources.TRANSITION_TYPED_RESOURCES) do
    local provenanceKey = source.kind .. ":" .. source.memberId
    if transition.sourceResources[provenanceKey] == nil then
      local bytes = must(transitionArchive:readMember(source.memberId))
      local contentIdentity = Hashing.sha1hex(bytes)
      local resourceKey = "transition/content/" .. source.kind .. "/" .. contentIdentity
      local label = "transition member " .. source.memberId .. " payload " .. resourceKey
      if CATALOG_RESOURCE_CODECS[source.kind] == nil then
        error(
          Errors.new("BATTLE_RESOURCE_KIND_UNKNOWN", "transition source resource has no decoder", {
            memberId = source.memberId,
            kind = source.kind,
          }),
          0
        )
      end
      local decoded, format, geometry = decodeCatalogResource(transitionArchive, source.memberId, source.kind, label)
      stageCatalogResource(staging, resourceKey, {
        kind = source.kind,
        contentIdentity = contentIdentity,
        format = format,
        geometry = geometry,
      }, decoded)
      transition.keySet[resourceKey] = true
      if transition.resourceMembers[resourceKey] == nil then
        transition.resourceMembers[resourceKey] = {
          archive = Sources.TRANSITION_ARCHIVE,
          members = {},
        }
      end
      transition.sourceResources[provenanceKey] = resourceKey
    end
    local memberProvenance = transition.resourceMembers[transition.sourceResources[provenanceKey]]
    for _, sourceSelector in ipairs(source.selectors) do
      local sourceProvenance = memberProvenance.members[source.memberId]
      if sourceProvenance == nil then
        sourceProvenance = { selectors = {} }
        memberProvenance.members[source.memberId] = sourceProvenance
      end
      sourceProvenance.selectors[sourceSelector] = true
    end
  end
end

-- Stages every transition SPL member as normalized emitter records with
-- their textures decoded to RGBA pixels, so the runtime replays them
-- without any Nitro particle format.
---@param staging BattleGlobalStaging
---@param transitionArchive Narc
---@param transition BattleTransitionStaging
local function stageTransitionParticles(staging, transitionArchive, transition)
  for _, memberId in ipairs(Sources.TRANSITION_PARTICLE_MEMBERS) do
    local bytes = must(transitionArchive:readMember(memberId))
    local compiled, compileErr = SplEmitterCompiler.compile(bytes, { embedPixels = true })
    if compiled == nil then
      error(
        Errors.new("BATTLE_PARTICLE_RESOURCE_INVALID", "transition particle member failed to compile", {
          memberId = memberId,
          cause = tostring(compileErr),
        }),
        0
      )
    end
    local particles = compiled.particles
    local contentIdentity = Hashing.sha1hex(bytes)
    local resourceKey = "transition/content/particle/" .. contentIdentity
    stageCatalogResource(staging, resourceKey, {
      kind = "particle",
      contentIdentity = contentIdentity,
      format = "spl-emitter-set-v1",
      geometry = { emitterCount = #particles.emitters, textureCount = #particles.textures },
    }, particles)
    transition.keySet[resourceKey] = true
    transition.sourceResources["particle:" .. memberId] = resourceKey
    transition.particleMembers[resourceKey] = { archive = Sources.TRANSITION_ARCHIVE, memberId = memberId }
  end
end

---@param romFs RomFs
---@param staging BattleGlobalStaging
---@return BattleTransitionStaging transition staged transition resources and their provenance
local function compileTransitionResources(romFs, staging)
  local transitionArchive = openArchive(romFs, Sources.TRANSITION_ARCHIVE, "battle transitions")
  local resourceSets, provenance = stageTransitionResourceSets(staging, transitionArchive)
  ---@type BattleTransitionStaging
  local transition = {
    resourceSets = resourceSets,
    provenance = provenance,
    sourceResources = {},
    resourceMembers = {},
    keySet = {},
    particleMembers = {},
  }
  stageTransitionTypedResources(staging, transitionArchive, transition)
  local orders = Sources.WILD_CELL_GRID_ORDERS
  local contentIdentity = Hashing.sha1hex(Hashing.hashLua(orders))
  local orderKey = "transition/data/wild-cell-grid-orders/" .. contentIdentity
  stageCatalogResource(staging, orderKey, {
    kind = "transition-data",
    contentIdentity = contentIdentity,
    format = "hgss-wild-cell-grid-orders-v1",
    geometry = { gridWidth = 8, gridHeight = 6, orderCount = 24 },
  }, orders)
  transition.sourceResources["wild-cell-orders"] = orderKey
  transition.keySet[orderKey] = true
  stageTransitionParticles(staging, transitionArchive, transition)
  return transition
end

-- Catalog keys of every typed transition member any listed selector reaches.
---@param sourceResources table<string, string> catalog key by source identity
---@param selectors unknown[] source selectors
---@return string[] sorted catalog keys
local function transitionResourcesForSelectors(sourceResources, selectors)
  local wanted = {}
  for _, selector in ipairs(selectors) do
    wanted[selector] = true
  end
  local selected = {}
  for _, source in ipairs(Sources.TRANSITION_TYPED_RESOURCES) do
    for _, sourceSelector in ipairs(source.selectors) do
      if wanted[sourceSelector] then
        selected[sourceResources[source.kind .. ":" .. source.memberId]] = true
        break
      end
    end
  end
  return sortedSetValues(selected)
end

---@param messageKey string transition name message entry
---@param sourceResources table<string, string> catalog key by source identity
---@return table<string, { message: string, inputs: string[], resources: string[] }> routes by name
local function compileTransitionMessageRoutes(messageKey, sourceResources)
  local routes = {}
  for routeName, sourceRoute in pairs(Sources.TRANSITION_MESSAGE_SOURCE_ROUTES) do
    local input = routeName == "trainerName" and "trainerName" or "rivalName"
    routes[routeName] = {
      message = messageKey,
      inputs = { input },
      resources = transitionResourcesForSelectors(sourceResources, sourceRoute.selectors),
    }
  end
  return routes
end

local TRANSITION_INTERNAL_KINDS = { palette = "palette", character = "texture", cell = "cell", animation = "animation" }

---@param sourceResources table<string, string> catalog key by source identity
---@return table<string, table<string, string>> catalog keys by route and role
local function compileTransitionInternalResources(sourceResources)
  local internalResources = {}
  for routeName, sourceRoleMembers in pairs(Sources.TRANSITION_INTERNAL_RESOURCES) do
    local resourceKeys = {}
    for role, memberId in pairs(sourceRoleMembers) do
      local resourceKey = sourceResources[TRANSITION_INTERNAL_KINDS[role] .. ":" .. memberId]
      if resourceKey == nil then
        error(
          Errors.new("BATTLE_TRANSITION_RESOURCE_UNRESOLVED", "internal transition resource has no staged member", {
            route = routeName,
            role = role,
          }),
          0
        )
      end
      resourceKeys[role] = resourceKey
    end
    internalResources[routeName] = resourceKeys
  end
  return internalResources
end

local TRANSITION_KIND_BY_ROLE = {
  palette = "palette",
  character = "texture",
  characters = "texture",
  cell = "cell",
  animation = "animation",
  map = "map",
  maps = "map",
}

---@param sourceResources table<string, string> catalog key by source identity
---@param role string asset group role
---@param memberId number transition member
---@param routeKey string route under normalization
---@return string resourceKey
local function transitionResourceForRole(sourceResources, role, memberId, routeKey)
  local kind = TRANSITION_KIND_BY_ROLE[role]
  if kind == nil then
    error(
      Errors.new("BATTLE_TRANSITION_RESOURCE_UNRESOLVED", "transition route has an unknown resource role", {
        role = role,
      }),
      0
    )
  end
  local resourceKey = sourceResources[kind .. ":" .. memberId]
  if resourceKey == nil then
    error(
      Errors.new(
        "BATTLE_TRANSITION_RESOURCE_UNRESOLVED",
        "transition route " .. routeKey .. " references unstaged " .. role .. " member " .. memberId,
        { role = role, memberId = memberId, route = routeKey }
      ),
      0
    )
  end
  return resourceKey
end

-- Replaces every source member in a route asset group with its catalog key.
---@param sourceResources table<string, string> catalog key by source identity
---@param group unknown source asset group or staged semantic resource key
---@param routeKey string route under normalization
---@return unknown normalized group
local function normalizeTransitionResourceGroup(sourceResources, group, routeKey)
  if type(group) == "string" then
    return assert(sourceResources[group], "transition route names a staged semantic resource")
  end
  assert(type(group) == "table", "transition route asset group is a table or semantic resource key")
  local normalized = {}
  for role, value in pairs(group) do
    if type(value) == "number" then
      normalized[role] = transitionResourceForRole(sourceResources, role, value, routeKey)
    elseif type(value) == "string" then
      normalized[role] = assert(sourceResources[value], "transition route names a staged semantic resource")
    elseif type(value) == "table" then
      local entries = {}
      for index, entry in ipairs(value) do
        entries[index] = type(entry) == "number" and transitionResourceForRole(sourceResources, role, entry, routeKey)
          or normalizeTransitionResourceGroup(sourceResources, entry, routeKey)
      end
      normalized[role] = #entries > 0 and entries or normalizeTransitionResourceGroup(sourceResources, value, routeKey)
    else
      error(
        Errors.new("BATTLE_TRANSITION_RESOURCE_UNRESOLVED", "transition route resource group is malformed", {
          role = role,
        }),
        0
      )
    end
  end
  return normalized
end

local TRANSITION_ROUTE_GROUPS = {
  "sprite",
  "record",
  "fixedSprite",
  "extraSprite",
  "opponent",
  "nameplate",
  "spriteVariants",
  "background",
  "nameWindow",
  "sceneAssets",
  "wildCellOrders",
}

-- Context inputs by semantic route family, matched by key prefix.
local TRANSITION_FAMILY_CONTEXT = {
  { prefix = "^fallback/", inputs = { "battleType", "terrain", "timeOfDay" } },
  { prefix = "^wild/", inputs = { "wildSpecies", "battleType" } },
  { prefix = "^trainer/", inputs = { "trainerClass", "battleType" } },
}

---@param sourceRoute table<string, unknown> source selector route
---@return table<string, true> context inputs the route reads
local function transitionRouteContext(sourceRoute)
  local context = {}
  for _, family in ipairs(TRANSITION_FAMILY_CONTEXT) do
    if sourceRoute.key:match(family.prefix) then
      for _, input in ipairs(family.inputs) do
        context[input] = true
      end
      break
    end
  end
  if sourceRoute.context ~= nil and sourceRoute.context.playerGender == true then
    context.playerGender = true
  end
  if sourceRoute.trainer ~= nil then
    context.transitionTrainer = true
  end
  if sourceRoute.messageRoute ~= nil and sourceRoute.trainerId == nil then
    context[sourceRoute.messageRoute == "transition/rival-name" and "rivalName" or "trainerName"] = true
  end
  return context
end

-- The overlay-115 leader intros and the task-less Rocket executive
-- routes print launch name text through their name windows (the
-- executives substitute the launch trainer name into the shared
-- template); generic task-less trainer routes carry no message route.
---@param sourceRoute table<string, unknown> configured source selector route
---@return boolean true when the selected route prints launch name text
local function transitionRouteConsumesNameMessage(sourceRoute)
  local task = sourceRoute.task
  if type(task) == "table" and (task.kind == "overlay115-gym-rival-intro" or task.kind == "overlay115-elite-intro") then
    return true
  end
  return task == nil and sourceRoute.role == "trainer-transition" and sourceRoute.messageRoute ~= nil
end

---@param value unknown nested asset group value
---@param set table<string, true> collected strings
local function collectStrings(value, set)
  if type(value) == "string" then
    set[value] = true
  elseif type(value) == "table" then
    for _, nested in pairs(value) do
      collectStrings(nested, set)
    end
  end
end

-- Normalizes one selector's source route into its semantic route record.
---@param sourceRoute table<string, unknown> source selector route
---@param selector unknown source selector
---@param sourceResources table<string, string> catalog key by source identity
---@return table<string, unknown> route semantic route record
---@return table<string, true> resourceSet every catalog key the route reaches
---@return table<string, true> contextSet every context input the route reads
local function normalizeTransitionRoute(sourceRoute, selector, sourceResources)
  local resourceSet = {}
  for _, resourceKey in ipairs(transitionResourcesForSelectors(sourceResources, { selector })) do
    resourceSet[resourceKey] = true
  end
  local groups = {}
  for _, groupName in ipairs(TRANSITION_ROUTE_GROUPS) do
    local sourceGroup = sourceRoute[groupName]
    if sourceGroup ~= nil then
      groups[groupName] = normalizeTransitionResourceGroup(sourceResources, sourceGroup, sourceRoute.key)
    end
  end
  if sourceRoute.particles ~= nil then
    local particles = {}
    for role, memberId in pairs(sourceRoute.particles) do
      local resourceKey = sourceResources["particle:" .. memberId]
      if resourceKey == nil then
        error(
          Errors.new("BATTLE_TRANSITION_RESOURCE_UNRESOLVED", "transition route particle payload is not staged", {
            memberId = memberId,
            route = sourceRoute.key,
          }),
          0
        )
      end
      particles[role] = resourceKey
    end
    groups.particles = particles
  end
  collectStrings(groups, resourceSet)
  local contextSet = transitionRouteContext(sourceRoute)
  local route = {
    role = sourceRoute.role,
    requiredContext = sortedSetValues(contextSet),
    resources = sortedSetValues(resourceSet),
    assetGroups = groups,
    trainer = sourceRoute.trainer ~= nil and { key = sourceRoute.trainer.key } or nil,
    task = sourceRoute.task,
    messages = transitionRouteConsumesNameMessage(sourceRoute) and sourceRoute.trainerId ~= nil and {
      sourceRoute.messageRoute .. "/" .. sourceRoute.trainerId,
    } or transitionRouteConsumesNameMessage(sourceRoute) and sourceRoute.messageRoute ~= nil and {
      sourceRoute.messageRoute,
    } or nil,
  }
  return route, resourceSet, contextSet
end

-- Several selectors may share one semantic key: their roles must agree,
-- at most one carries a task, and resources and context unite.
---@param routeKey string semantic route key
---@param prior table<string, unknown> route already normalized under the key
---@param route table<string, unknown> route under merging
---@param resourceSet table<string, true> the route's catalog keys
---@param contextSet table<string, true> the route's context inputs
local function mergeTransitionRoute(routeKey, prior, route, resourceSet, contextSet)
  if prior.role ~= route.role then
    error(
      Errors.new("BATTLE_TRANSITION_ROUTE_CONFLICT", "semantic transition key has conflicting source roles", {
        route = routeKey,
      }),
      0
    )
  end
  if prior.task ~= nil and route.task ~= nil then
    error(
      Errors.new("BATTLE_TRANSITION_ROUTE_CONFLICT", "semantic transition key has conflicting source tasks", {
        route = routeKey,
      }),
      0
    )
  end
  route.task = route.task or prior.task
  for _, resourceKey in ipairs(prior.resources) do
    resourceSet[resourceKey] = true
  end
  route.resources = sortedSetValues(resourceSet)
  for _, input in ipairs(prior.requiredContext) do
    contextSet[input] = true
  end
  route.requiredContext = sortedSetValues(contextSet)
  if route.messages == nil then
    route.messages = prior.messages
  end
end

---@param sourceResources table<string, string> catalog key by source identity
---@return table<string, table<string, unknown>> semantic transition routes by key
local function compileTransitionRoutes(sourceResources)
  local routes = {}
  for selector, sourceRoute in pairs(Sources.TRANSITION_SELECTOR_ROUTES) do
    local route, resourceSet, contextSet = normalizeTransitionRoute(sourceRoute, selector, sourceResources)
    local prior = routes[sourceRoute.key]
    if prior ~= nil then
      mergeTransitionRoute(sourceRoute.key, prior, route, resourceSet, contextSet)
    end
    routes[sourceRoute.key] = route
  end
  return routes
end

---@param category integer source transition category
---@return string semantic route key
local function semanticCategoryRoute(category)
  local route = Sources.TRANSITION_PRESELECTION.categoryRoutes[category]
  if type(route) == "table" and route.fallback == true then
    return "setup-fallback"
  end
  if type(route) ~= "string" then
    error(
      Errors.new("BATTLE_TRANSITION_ROUTE_UNRESOLVED", "source category has no semantic transition route", {
        category = category,
      }),
      0
    )
  end
  return route
end

---@param category integer source transition category
---@return string semantic intro music role
local function musicRoleForCategory(category)
  local sequenceSymbol = Sources.INTRO_MUSIC.rows[category + 1]
  assert(sequenceSymbol ~= nil, "every source category selects an intro sequence")
  local role = Sources.INTRO_MUSIC.roles[sequenceSymbol]
  if role == nil and sequenceSymbol == Sources.AUDIO_ROLES.kantoTrainer then
    role = "kanto-trainer"
  end
  assert(type(role) == "string", "every selected intro sequence has a semantic role")
  return role
end

---@param sourceRoutes table<unknown, string> source route key by input
---@param categories table<string, integer> source category by route key
---@return table<unknown, string> semantic route by input
local function normalizeInputRoutes(sourceRoutes, categories)
  local routes = {}
  for inputKey, routeKey in pairs(sourceRoutes) do
    local category = categories[routeKey]
    if category == nil then
      error(
        Errors.new("BATTLE_TRANSITION_ROUTE_UNRESOLVED", "source input has no semantic category route", {
          input = inputKey,
        }),
        0
      )
    end
    routes[inputKey] = semanticCategoryRoute(category)
  end
  return routes
end

---@param sourceRoutes table<unknown, string> source route key by input
---@param categories table<string, integer> source category by route key
---@return table<unknown, string> intro music role by input
local function normalizeInputMusicRoles(sourceRoutes, categories)
  local roles = {}
  for inputKey, routeKey in pairs(sourceRoutes) do
    local category = assert(categories[routeKey], "every source trainer or species route has a category")
    roles[inputKey] = musicRoleForCategory(category)
  end
  return roles
end

---@param categories integer[] source transition categories
---@return string[] semantic route keys in category order
local function categoryRoutesForList(categories)
  local routes = {}
  for _, category in ipairs(categories) do
    routes[#routes + 1] = semanticCategoryRoute(category)
  end
  return routes
end

-- The semantic transition preselection: input routes, music roles, and
-- the trainer/wild/setup-fallback selection rules.
---@return table<string, unknown> transition selection
local function compileTransitionSelection()
  local sourcePreselection = Sources.TRANSITION_PRESELECTION
  local trainerClassRoutes =
    normalizeInputRoutes(sourcePreselection.trainerClasses, sourcePreselection.trainerCategoryByKey)
  local wildSpeciesRoutes = normalizeInputRoutes(sourcePreselection.wildSpecies, sourcePreselection.wildCategoryByKey)
  local trainerClassMusicRoles =
    normalizeInputMusicRoles(sourcePreselection.trainerClasses, sourcePreselection.trainerCategoryByKey)
  local wildSpeciesMusicRoles =
    normalizeInputMusicRoles(sourcePreselection.wildSpecies, sourcePreselection.wildCategoryByKey)
  local sourceRules = sourcePreselection.selectionRules
  local specialBattle = sourceRules.trainer.specialBattle
  local selection = {
    trainerClassRoutes = trainerClassRoutes,
    wildSpeciesRoutes = wildSpeciesRoutes,
    trainerClassMusicRoles = trainerClassMusicRoles,
    wildSpeciesMusicRoles = wildSpeciesMusicRoles,
    trainerRules = {
      inputs = { "trainerClass", "battleType" },
      specialBattle = {
        preserveRoute = semanticCategoryRoute(specialBattle.preserveCategory),
        preserveMusicRole = musicRoleForCategory(specialBattle.preserveCategory),
        defaultRoute = semanticCategoryRoute(specialBattle.defaultCategory),
        defaultMusicRole = musicRoleForCategory(specialBattle.defaultCategory),
        doublesRoute = semanticCategoryRoute(specialBattle.doublesCategory),
        doublesMusicRole = musicRoleForCategory(specialBattle.doublesCategory),
      },
      preserveRoutes = categoryRoutesForList(sourceRules.trainer.preserveCategories),
      doublesRoute = semanticCategoryRoute(sourceRules.trainer.doublesCategory),
      alternateTransitionRoute = semanticCategoryRoute(sourceRules.trainer.alternateCategory),
      unknownRoute = semanticCategoryRoute(41),
      unknownMusicRole = musicRoleForCategory(41),
      doublesMusicRole = musicRoleForCategory(sourceRules.trainer.doublesCategory),
      alternateMusicRole = musicRoleForCategory(sourceRules.trainer.alternateCategory),
    },
    wildRules = {
      inputs = { "wildSpecies", "battleType", "transitionMode" },
      specialMode = "wild-transition-special-case",
      fallbackRoute = semanticCategoryRoute(sourceRules.wild.fallbackCategory),
      fallbackMusicRole = musicRoleForCategory(sourceRules.wild.fallbackCategory),
      doublesRoute = semanticCategoryRoute(sourceRules.wild.doublesCategoryWhenCategoryAtLeast.category),
      doublesMusicRole = musicRoleForCategory(sourceRules.wild.doublesCategoryWhenCategoryAtLeast.category),
    },
    fallbackRoutes = {},
  }
  for selector = 0, 11 do
    local sourceRoute = Sources.TRANSITION_SELECTOR_ROUTES[selector]
    local context = assert(sourceRoute.context)
    selection.fallbackRoutes[selector + 1] = {
      route = sourceRoute.key,
      terrain = context.terrain,
      timeOfDay = context.timeOfDay,
      battleKind = context.isTrainer and "trainer" or "wild",
    }
  end
  return selection
end

-- Closure coverage for every transition route: its context, staged
-- resource identities, and message entries.
---@param routes table<string, table<string, unknown>> semantic transition routes
---@param resourceCatalog table<string, { contentIdentity: string }>
---@param messageEntries table<string, unknown>
---@return table<string, table<string, unknown>> coverage by `transition/<route>` key
local function transitionRouteCoverage(routes, resourceCatalog, messageEntries)
  local coverage = {}
  for routeKey, route in pairs(routes) do
    local identityParts = { "transition-route", routeKey, route.role }
    for _, input in ipairs(route.requiredContext) do
      identityParts[#identityParts + 1] = "context=" .. input
    end
    for _, resourceKey in ipairs(route.resources) do
      local descriptor = assert(resourceCatalog[resourceKey], "transition route resource is staged")
      identityParts[#identityParts + 1] = resourceKey .. "=" .. descriptor.contentIdentity
    end
    for _, messageKey in ipairs(route.messages or {}) do
      identityParts[#identityParts + 1] = messageKey .. "=" .. Hashing.hashLua(messageEntries[messageKey])
    end
    coverage["transition/" .. routeKey] = {
      kind = "transition-route",
      route = routeKey,
      closureIdentity = Hashing.sha1hex(table.concat(identityParts, "\n")),
      resources = route.resources,
      operations = { route.role },
    }
  end
  return coverage
end

-- Normalized catalog sections a semantic root closes over.
---@class BattleSemanticClosureSources
---@field resourceCatalog table<string, { contentIdentity: string }>
---@field messageEntries table<string, unknown>
---@field messageRoutes table<string, table<string, unknown>>
---@field dynamicMessageRoutes table<string, table<string, unknown>>
---@field normalizedMessageSourceRoutes table<string, table<string, unknown>>
---@field sourceMessageRouteKeys table<string, string> semantic key by source message route name
---@field menuRoutes table<string, table<string, unknown>>
---@field transitionMessageRoutes table<string, table<string, unknown>>
---@field transitionRoutes table<string, table<string, unknown>>

---@class BattleSemanticClosure
---@field resources table<string, true>
---@field messages table<string, true>
---@field routes table<string, true>

---@param sources BattleSemanticClosureSources
---@param closure BattleSemanticClosure
---@param value unknown route value under walking
local function collectSemanticResources(sources, closure, value)
  if type(value) == "string" then
    if sources.resourceCatalog[value] ~= nil then
      closure.resources[value] = true
    end
  elseif type(value) == "table" then
    for _, nested in pairs(value) do
      collectSemanticResources(sources, closure, nested)
    end
  end
end

-- Walks a message route value, collecting the resources, message
-- entries, and message routes it transitively reaches.
---@param sources BattleSemanticClosureSources
---@param closure BattleSemanticClosure
---@param value unknown route value under walking
---@param visited table<string, true> route keys already walked
local function collectMessageClosure(sources, closure, value, visited)
  if type(value) == "string" then
    if sources.resourceCatalog[value] ~= nil then
      closure.resources[value] = true
      return
    end
    if sources.messageEntries[value] ~= nil then
      closure.messages[value] = true
      return
    end
    local routeKey = sources.sourceMessageRouteKeys[value] or value
    local route = sources.normalizedMessageSourceRoutes[routeKey]
      or sources.messageRoutes[routeKey]
      or sources.dynamicMessageRoutes[value]
    if route ~= nil then
      closure.routes[routeKey] = true
      if not visited[routeKey] then
        visited[routeKey] = true
        collectMessageClosure(sources, closure, route, visited)
        return
      end
    end
    local dynamic = sources.dynamicMessageRoutes[value]
    if dynamic ~= nil and not visited[value] then
      visited[value] = true
      closure.routes[value] = true
      collectMessageClosure(sources, closure, dynamic, visited)
    end
  elseif type(value) == "table" then
    local firstRecord = value.firstRecord
    local recordCount = value.recordCount
    if type(firstRecord) == "string" and type(recordCount) == "number" then
      local prefix, firstIndex = firstRecord:match("^(.*)/(%d+)$")
      if prefix ~= nil then
        for offset = 0, recordCount - 1 do
          collectMessageClosure(sources, closure, prefix .. "/" .. (tonumber(firstIndex) + offset), visited)
        end
      end
    end
    for key, nested in pairs(value) do
      if key == "placeholderPlan" and nested == "battleMessageTags" then
        collectMessageClosure(sources, closure, "battle/message-template", visited)
      else
        collectMessageClosure(sources, closure, nested, visited)
      end
    end
  end
end

-- The normalized route a semantic root names and the closure it reaches.
---@param sources BattleSemanticClosureSources
---@param root { kind: string, key: string, sourceRouteKey: string }
---@return table<string, unknown>|nil routeValue, BattleSemanticClosure closure
local function semanticRootClosure(sources, root)
  ---@type BattleSemanticClosure
  local closure = { resources = {}, messages = {}, routes = {} }
  local routeValue
  if root.kind == "menu-route" then
    routeValue = sources.menuRoutes[root.sourceRouteKey]
    if routeValue ~= nil then
      collectSemanticResources(sources, closure, routeValue.resources)
      collectMessageClosure(sources, closure, routeValue.messageEntries, {})
      collectMessageClosure(sources, closure, routeValue.messageRoutes, {})
    end
  elseif root.kind == "message-route" then
    routeValue = sources.normalizedMessageSourceRoutes[root.key]
      or sources.messageRoutes[root.sourceRouteKey]
      or sources.transitionMessageRoutes[root.sourceRouteKey]
    if routeValue ~= nil then
      collectMessageClosure(sources, closure, routeValue, { [root.key] = true })
    end
  elseif root.kind == "transition-route" then
    routeValue = sources.transitionRoutes[root.sourceRouteKey]
    if routeValue ~= nil then
      collectSemanticResources(sources, closure, routeValue.resources)
      collectMessageClosure(sources, closure, routeValue.messages, {})
    end
  end
  return routeValue, closure
end

local MENU_FONT_IDS = {
  bugContest = Sources.BUG_CONTEST_FONT_ID,
  recorderFeedback = Sources.RECORDER_FEEDBACK_FONT_ID,
}

-- One semantic root's coverage record and closure identity.
---@param sources BattleSemanticClosureSources
---@param root { kind: string, key: string }
---@param routeValue table<string, unknown> normalized root route
---@param closure BattleSemanticClosure
---@return table<string, unknown> coverage record
local function semanticRootCoverage(sources, root, routeValue, closure)
  local resourceKeys = sortedSetValues(closure.resources)
  local identityParts = { root.kind, root.key, Hashing.hashLua(routeValue) }
  for _, resourceKey in ipairs(resourceKeys) do
    identityParts[#identityParts + 1] = resourceKey .. "=" .. sources.resourceCatalog[resourceKey].contentIdentity
  end
  for messageKey in pairs(closure.messages) do
    if sources.messageEntries[messageKey] ~= nil then
      identityParts[#identityParts + 1] = messageKey .. "=" .. Hashing.hashLua(sources.messageEntries[messageKey])
    end
  end
  for routeKey in pairs(closure.routes) do
    local closureRoute = sources.normalizedMessageSourceRoutes[routeKey]
      or sources.messageRoutes[routeKey]
      or sources.dynamicMessageRoutes[routeKey]
    if closureRoute ~= nil then
      identityParts[#identityParts + 1] = routeKey .. "=" .. Hashing.hashLua(closureRoute)
    end
  end
  local isMenu = root.kind == "menu-route"
  if isMenu then
    for _, fontRole in ipairs(routeValue.fontRoles) do
      identityParts[#identityParts + 1] = fontRole
        .. "="
        .. FieldFontCache.defPath(MENU_FONT_IDS[fontRole] or Sources.MENU_TEXT_FONT_ID)
    end
  end
  table.sort(identityParts)
  return {
    kind = root.kind,
    route = root.key,
    closureIdentity = Hashing.sha1hex(table.concat(identityParts, "\n")),
    resources = resourceKeys,
    operations = { root.kind },
    messageEntries = sortedSetValues(closure.messages),
    messageRoutes = sortedSetValues(closure.routes),
    fontRoles = isMenu and routeValue.fontRoles or {},
    assetRoles = isMenu and routeValue.assetRoles or {},
    assetBindings = isMenu and routeValue.assetBindings or {},
    requiredContext = isMenu and routeValue.requiredContext or {},
    programContext = root.kind == "message-route" and routeValue.programContext or nil,
  }
end

-- Closes every semantic root not yet covered into `coverage`.
---@param sources BattleSemanticClosureSources
---@param semanticRoots { kind: string, key: string, sourceRouteKey: string }[]
---@param coverage table<string, table<string, unknown>> coverage by root key, extended in place
---@return string[] failures roots whose source route is not normalized
local function closeSemanticRoots(sources, semanticRoots, coverage)
  local failures = {}
  for _, root in ipairs(semanticRoots) do
    if coverage[root.key] == nil then
      local routeValue, closure = semanticRootClosure(sources, root)
      if routeValue == nil then
        failures[#failures + 1] = root.key .. ": source semantic route is not normalized"
      else
        coverage[root.key] = semanticRootCoverage(sources, root, routeValue, closure)
      end
    end
  end
  return failures
end

---@param rootFailures string[] roots whose source route is not normalized
---@param semanticRoots { key: string }[]
---@param coverage table<string, table<string, unknown>> coverage by root key
---@return string[] blockers
local function coverageBlockers(rootFailures, semanticRoots, coverage)
  local blockers = {}
  if #rootFailures > 0 then
    blockers[#blockers + 1] = "roots: " .. #rootFailures .. " source semantic roots did not close"
    for _, failure in ipairs(rootFailures) do
      blockers[#blockers + 1] = "roots: " .. failure
    end
  end
  local uncoveredRoots = 0
  for _, root in ipairs(semanticRoots) do
    if coverage[root.key] == nil then
      uncoveredRoots = uncoveredRoots + 1
    end
  end
  if uncoveredRoots > 0 then
    blockers[#blockers + 1] = "coverage: " .. uncoveredRoots .. " semantic roots have no closure identity"
  end
  return blockers
end

---@return table[] battlefield slot geometry rows
local function battlefieldSlots()
  local slots = {}
  for index, row in ipairs(Sources.SLOT_GEOMETRY) do
    slots[index] = {
      sideType = row.sideType,
      settledX = row.settledX,
      settledY = row.settledY,
      entryX = row.entryX,
      entryY = row.entryY,
      depth = row.depth,
      hudX = row.hudX,
      hudY = row.hudY,
      hudPriority = row.hudPriority,
      hudBgPriority = row.hudBgPriority,
    }
  end
  return slots
end

---@return { key: string, x: integer, y: integer }[] layers menu layout layers in order
---@return table<string, integer> indices source layer index by key
local function menuLayoutLayers()
  local layers = {}
  local indices = {}
  for _, layer in ipairs(Sources.MENU_LAYOUT.layers) do
    layers[#layers + 1] = { key = layer.key, x = layer.x, y = layer.y }
    indices[layer.key] = layer.index
  end
  return layers, indices
end

-- Background-dependent lower palettes: backgrounds 0..16 read base
-- 247+b with touch 271+b; background 17 reads base 288, touch 289.
-- BattleInput_NewInit loads the base member's first sixteen colors over
-- lower palette 0, so screens drawing palette 0 vary per background.
-- Variant palettes carry what the source carries (sixteen or thirty-two
-- colors depending on the background); the manifest records the
-- association without normalizing the counts.
---@param lower Narc lower-screen archive
---@param lowerPalette { colors: table[] } shared base lower palette
---@return table<string, table<string, unknown>> lowerVariants source base/touch colors by background
---@return { background: string, palette: table<string, unknown>, touchPalette: table<string, unknown> }[] palettes effective lower palettes in background order
local function compileBackgroundLowerPalettes(lower, lowerPalette)
  local lowerVariants = {}
  local palettes = {}
  for backgroundId = 0, 17 do
    local background = Sources.BACKGROUNDS[backgroundId + 1]
    local base = decodePalette(lower, Sources.lowerBasePaletteMember(backgroundId), background .. " lower palette")
    local touch = decodePalette(lower, Sources.lowerTouchPaletteMember(backgroundId), background .. " touch palette")
    lowerVariants[background] = { base = { colors = paletteRecords(base) }, touch = { colors = paletteRecords(touch) } }
    local colors = {}
    local touchColors = {}
    for index, color in ipairs(lowerPalette.colors) do
      colors[index] = index <= 16 and base.colors[index] or color
      touchColors[index] = colors[index]
      if index >= 9 and index <= 16 then
        touchColors[index] = assert(touch.colors[index], background .. " touch palette carries color " .. index)
      end
    end
    palettes[backgroundId + 1] =
      { background = background, palette = { colors = colors }, touchPalette = { colors = touchColors } }
  end
  return lowerVariants, palettes
end

---@return string native health-box component tile bytes
local function hudComponentBytes()
  local componentByteParts = {}
  local componentHex = Sources.HUD_COMPONENTS.hex
  for index = 1, #componentHex, 2 do
    componentByteParts[#componentByteParts + 1] = string.char(tonumber(componentHex:sub(index, index + 1), 16))
  end
  local componentBytes = table.concat(componentByteParts)
  assert(
    #componentBytes == Sources.HUD_COMPONENTS.tileCount * 32,
    "native HUD component bytes match their published tile count"
  )
  return componentBytes
end

-- Ten recolored printer digits plus the printer's fill tile, appended
-- after the native components on every health-box strip.
---@param romFs RomFs
---@return string digit tile bytes
local function hudDigitBytes(romFs)
  local digitSource = Sources.HUD_DIGITS
  local digitChars =
    decodeChars(openArchive(romFs, digitSource.narc, "health-box digits"), digitSource.member, "health-box digits")
  assert(digitChars.depth == 3 and #digitChars.tiles >= 10 * 32, "health-box digits are ten 8bpp tiles")
  local slotOf = { [0] = digitSource.background, digitSource.foreground, digitSource.shadow }
  local digitByteParts = {}
  for index = 1, 10 * 32 do
    local byte = string.byte(digitChars.tiles, index)
    local low = assert(slotOf[byte % 16], "health-box digit pixels use printer values 0..2")
    local high = assert(slotOf[math.floor(byte / 16)], "health-box digit pixels use printer values 0..2")
    digitByteParts[index] = string.char(high * 16 + low)
  end
  local fillByte = string.char(digitSource.background * 17)
  return table.concat(digitByteParts) .. string.rep(fillByte, 32)
end

---@param romFs RomFs
---@return table<string, { colors: table[] }> text palettes by role, truncated to their source banks
local function compileTextPalettes(romFs)
  local textPalettes = {}
  for role, source in pairs(Sources.TEXT_PALETTES) do
    -- A banked role mirrors the hardware palette file exactly (see
    -- TEXT_PALETTES.party): the screen member supplies all sixteen
    -- SUB_BG banks while one bank is overwritten with the font member
    -- the loader places there, so each window template palette resolves
    -- its ink through its own bank.
    local baseSource = source.base --[[@as table<string, unknown>?]]
    local bankNarc = source.narc
    local bankMember = source.member
    if type(baseSource) == "table" then
      bankNarc = assert(baseSource.narc, role .. " text palette base names its archive")
      bankMember = assert(baseSource.member, role .. " text palette base names its member")
    end
    local archive = openArchive(romFs, bankNarc, role .. " text palette")
    local decoded = decodePalette(archive, bankMember, role .. " text palette")
    local colors = {}
    for index = 1, source.banks * 16 do
      local color = decoded.colors[index]
      assert(color ~= nil, role .. " text palette carries its source banks")
      colors[index] = { r = color.r, g = color.g, b = color.b }
    end
    -- A font-bank role transcribes the loader's bank overwrite exactly
    -- (see TEXT_PALETTES.party): the named bank is replaced with the
    -- font member before the patch below lands the loader's slot edit.
    local fontBank = source.fontBank --[[@as table<string, unknown>?]]
    if type(fontBank) == "table" then
      local bank = assert(fontBank.bank, role .. " text palette font bank names its bank")
      assert(
        type(bank) == "number" and bank % 1 == 0 and bank >= 0 and bank < source.banks,
        role .. " text palette font bank stays inside its staged banks"
      )
      local fontArchive = openArchive(
        romFs,
        assert(fontBank.narc, role .. " text palette font bank names its archive"),
        role .. " text palette font bank"
      )
      local fontMember = assert(fontBank.member, role .. " text palette font bank names its member")
      local fontDecoded = decodePalette(fontArchive, fontMember, role .. " text palette font bank")
      for slot = 0, 15 do
        local color = assert(fontDecoded.colors[slot + 1], role .. " text palette font bank carries its sixteen colors")
        colors[bank * 16 + slot + 1] = { r = color.r, g = color.g, b = color.b }
      end
    end
    -- A patched role transcribes the loader's bank edit exactly (see
    -- TEXT_PALETTES.party): the named source slots replace the base
    -- font slots, keeping the staged bank pixel-identical to runtime.
    -- A font-bank role patches inside its overwritten bank; other roles
    -- patch the staged base directly.
    if type(source.patch) == "table" then
      local patchSource = source.patch --[[@as table<string, unknown>]]
      local patchArchive = openArchive(
        romFs,
        assert(patchSource.archive, role .. " text palette patch names its archive"),
        role .. " text palette patch"
      )
      local patchMember = assert(patchSource.member, role .. " text palette patch names its member")
      local patched = decodePalette(patchArchive, patchMember, role .. " text palette patch")
      local slots = assert(patchSource.slots, role .. " text palette patch names its slots")
      local patchBank = 0
      if type(source.fontBank) == "table" then
        patchBank = assert(source.fontBank.bank, role .. " text palette patch lands in its font bank") --[[@as integer]]
      end
      for slot, sourceIndex in pairs(slots) do
        assert(
          type(slot) == "number" and slot % 1 == 0 and slot >= 0 and slot < 16,
          role .. " text palette patch stays inside its sixteen-color bank"
        )
        local replacement =
          assert(patched.colors[sourceIndex + 1], role .. " text palette patch carries its source color")
        colors[patchBank * 16 + slot + 1] = { r = replacement.r, g = replacement.g, b = replacement.b }
      end
    end
    textPalettes[role] = { colors = colors }
  end
  return textPalettes
end

-- Decodes one source battle message bank, tokenizes every record, and
-- stages it under its semantic bank key.
---@param staging BattleGlobalStaging
---@param archive Narc battle message archive
---@param role string message bank role
---@param dependencies table<string, unknown> message-bank decode dependencies, extended in place
---@return table<string, unknown> bank decoded bank
---@return string resourceKey staged bank key
---@return { archive: string, memberId: integer, contentIdentity: string } provenance
local function stageMessageBank(staging, archive, role, dependencies)
  local memberId = Sources.MESSAGE_BANKS[role]
  local sourceBytes = must(archive:readMember(memberId), "battle message source bank is absent")
  local bank, failure =
    UiMessageBank.read(archive, memberId, "battle message role " .. role, dependencies, "battle-message-" .. role)
  if bank == nil then
    error(
      Errors.new("BATTLE_MESSAGE_BANK_INVALID", "source battle message bank does not decode", {
        role = role,
        memberId = memberId,
        route = role,
        cause = failure and failure.message or "unknown message-bank failure",
      }),
      0
    )
  end
  local records = {}
  local tokenCount = 0
  for messageId = 0, bank.messageCount - 1 do
    local tokens, tokenFailure = UiMessageBank.tokens(bank, memberId, messageId, charmap)
    if tokens == nil then
      error(
        Errors.new("BATTLE_MESSAGE_BANK_INVALID", "source message record cannot be normalized", {
          role = role,
          memberId = memberId,
          messageId = messageId,
          cause = tokenFailure and tokenFailure.message or "unknown tokenization failure",
        }),
        0
      )
    end
    records[messageId + 1] = { tokens = tokens }
    tokenCount = tokenCount + #tokens
  end
  local identity = Hashing.sha1hex(sourceBytes)
  local resourceKey = assert(Sources.MESSAGE_BANK_RESOURCE_KEYS[role], "message role has a semantic resource key")
  stageCatalogResource(staging, resourceKey, {
    kind = "message",
    contentIdentity = identity,
    format = "hgss-message-bank-tokens-v1",
    geometry = { recordCount = bank.messageCount, tokenCount = tokenCount },
  }, { format = "HGSS_MSG_BANK", records = records })
  return bank, resourceKey, { archive = Sources.MENU_MESSAGE_BANK, memberId = memberId, contentIdentity = identity }
end

-- The battle message phase: staged message banks and trainer message
-- index tables, tokenized message entries, and every normalized message
-- route, placeholder, tag, and template input.
---@param romFs RomFs
---@param staging BattleGlobalStaging
---@return table<string, unknown> messages normalized message sections plus their provenance
local function compileBattleMessages(romFs, staging)
  local menuMessageArchive = openArchive(romFs, Sources.MENU_MESSAGE_BANK, "battle menu messages")
  local messageDependencies = {}
  local messageBanks = {}
  local decodedMessageBanks = {}
  local messageBankProvenance = {}
  for _, role in ipairs(sortedSetValues(Sources.MESSAGE_BANKS)) do
    decodedMessageBanks[role], messageBanks[role], messageBankProvenance[role] =
      stageMessageBank(staging, menuMessageArchive, role, messageDependencies)
  end
  local trainerTables = Sources.TRAINER_MESSAGE_TABLES
  local trainerTableProvenance, _, trainerPairs = stageTrainerMessageTables(romFs, staging)
  local messageEntries, messageProvenance, evolutionMessageProvenance = tokenizeMessageEntries(decodedMessageBanks)
  -- The trainer speeches a battle prints: the single and double lose
  -- speeches (subscript_0004_BattleWin), the four CheckTrainerMessage
  -- kinds (subscript_0041_TrainerMessage), and the win speech
  -- (subscript_0005_BattleLose), each keyed by its TRMSG kind under the
  -- trainer's speech selector.
  local battleSpeechKinds = {
    [1] = true,
    [4] = true,
    [8] = true,
    [13] = true,
    [14] = true,
    [15] = true,
    [16] = true,
    [20] = true,
  }
  for pairIndex, pair in ipairs(trainerPairs) do
    local key = nil ---@type string?
    if battleSpeechKinds[pair.messageKind] then
      key = "battle/trainer-speech/"
        .. TrainerCatalogCompiler.speechSelector(pair.trainerIndex)
        .. "/"
        .. tostring(pair.messageKind)
    end
    if key ~= nil and messageEntries[key] == nil then
      local messageId = pairIndex - 1
      local tokens, tokenFailure = UiMessageBank.tokens(
        decodedMessageBanks.trainerPairLookup,
        Sources.MESSAGE_BANKS.trainerPairLookup,
        messageId,
        charmap
      )
      if tokens == nil then
        error(
          Errors.new("BATTLE_MENU_MESSAGE_INVALID", "trainer battle speech record is absent or malformed", {
            trainerIndex = pair.trainerIndex,
            messageKind = pair.messageKind,
            messageId = messageId,
            cause = tokenFailure and tokenFailure.message or "unknown tokenizer failure",
          }),
          0
        )
      end
      messageEntries[key] = { tokens = tokens }
      messageProvenance[key] = { bankRole = "trainerPairLookup", messageId = messageId }
    end
  end

  local messageRoutes = {}
  for routeKey, route in pairs(Sources.MENU_MESSAGE_ROUTES) do
    messageRoutes[routeKey] = {
      inputs = route.inputs,
      template = route.template,
      templates = route.templates,
      variants = route.variants,
      branches = route.branches,
    }
  end
  local sourceMessageRoutes = Sources.MESSAGE_ROUTES
  local dynamicMessageRoutes = {
    captureShake = {
      bank = messageBanks[sourceMessageRoutes.captureShake.bank],
      input = sourceMessageRoutes.captureShake.input,
      firstRecord = sourceMessageRoutes.captureShake.firstRecord,
      minimum = sourceMessageRoutes.captureShake.minimum,
      maximum = sourceMessageRoutes.captureShake.maximum,
      recordCount = sourceMessageRoutes.captureShake.recordCount,
    },
    metBillPCTransfer = {
      banks = { messageBanks.scriptController },
      inputs = sourceMessageRoutes.metBillPCTransfer.inputs,
      cases = sourceMessageRoutes.metBillPCTransfer.cases,
    },
    frontierTrainerSpeech = {
      banks = {
        messageBanks.frontierTrainerProfileZero,
        messageBanks.frontierTrainerProfileFallback,
      },
      inputs = sourceMessageRoutes.frontierTrainerSpeech.inputs,
      profilePredicate = sourceMessageRoutes.frontierTrainerSpeech.profilePredicate,
      recordFormula = sourceMessageRoutes.frontierTrainerSpeech.recordFormula,
    },
    trainerPairSpeech = {
      bank = messageBanks.trainerPairLookup,
      inputs = sourceMessageRoutes.trainerPairSpeech.inputs,
      selection = {
        lookup = sourceMessageRoutes.trainerPairSpeech.selection.lookup,
        offsetsResource = trainerTables.offsetsResource,
        pairsResource = trainerTables.pairsResource,
        offsetSelection = trainerTables.offsetSelection,
        pairSelection = trainerTables.pairSelection,
      },
    },
    tutorialAuthor = {
      bank = messageBanks.tutorialAuthor,
      input = sourceMessageRoutes.tutorialAuthor.input,
      variants = sourceMessageRoutes.tutorialAuthor.variants,
    },
  }
  local normalizedMessageSourceRoutes = compileMessageSourceRoutes(messageBanks, staging.catalog)
  local placeholderBanks = {}
  for placeholderRole, bankRole in pairs(Sources.MESSAGE_PLACEHOLDER_BANKS) do
    placeholderBanks[placeholderRole] = messageBanks[bankRole]
  end
  local placeholderSchemas = {}
  for role, sourceSchema in pairs(Sources.MESSAGE_PLACEHOLDER_SCHEMAS) do
    placeholderSchemas[role] = {
      bank = messageBanks[sourceSchema.bankRole],
      input = sourceSchema.input,
    }
  end
  local messageTagSchemas = {}
  for sourceTag, slots in pairs(Sources.MESSAGE_TAG_SCHEMAS) do
    local key = sourceTag:gsub("^TAG_", ""):lower():gsub("_", "-")
    messageTagSchemas[key] = slots
  end
  local messageTagInputs = {}
  for role, resolver in pairs(Sources.MESSAGE_TAG_CONTEXT_RESOLVERS) do
    messageTagInputs[role] = { input = resolver.input, output = resolver.result, selection = resolver.selectors }
  end
  local messageTemplateInputs = {}
  for role, sourceInput in pairs(Sources.MESSAGE_TEMPLATE_INPUTS) do
    messageTemplateInputs[role] = {
      input = sourceInput.input,
      dependency = sourceInput.dependency,
      supported = sourceInput.supported,
      reason = sourceInput.reason,
    }
  end
  local transitionNameBank = decodedMessageBanks.transitionName
  local transitionNameKey = "transition/trainer-name"
  local transitionNameTokens, transitionNameTokenFailure =
    UiMessageBank.tokens(transitionNameBank, Sources.TRANSITION_MESSAGE_MEMBER, Sources.TRANSITION_MESSAGE_ID, charmap)
  if transitionNameTokens == nil then
    error(
      Errors.new("BATTLE_TRANSITION_MESSAGE_INVALID", "transition name text is absent or malformed", {
        memberId = Sources.TRANSITION_MESSAGE_MEMBER,
        messageId = Sources.TRANSITION_MESSAGE_ID,
        cause = transitionNameTokenFailure and transitionNameTokenFailure.message or "unknown tokenizer failure",
      }),
      0
    )
  end
  messageEntries[transitionNameKey] = { tokens = transitionNameTokens }
  -- LeadersEffect_GetTrainerNameString: routes with a fixed trainer print
  -- the template with that trainer's name buffered, so the expansion is
  -- staged whole.
  for _, sourceRoute in pairs(Sources.TRANSITION_SELECTOR_ROUTES) do
    local trainerId = sourceRoute.trainerId
    if trainerId ~= nil then
      local nameTokens, nameFailure = UiMessageBank.tokens(
        decodedMessageBanks.trainerNamePlaceholder,
        Sources.MESSAGE_BANKS.trainerNamePlaceholder,
        trainerId,
        charmap
      )
      if nameTokens == nil then
        error(
          Errors.new("BATTLE_TRANSITION_MESSAGE_INVALID", "transition trainer name is absent or malformed", {
            trainerId = trainerId,
            cause = nameFailure and nameFailure.message or "unknown tokenizer failure",
          }),
          0
        )
      end
      -- Trainer names normalize through the shared producer helper, so a
      -- transition name and the catalog display name share one validity
      -- rule: glyphs print, anything else fails the compile.
      local nameGlyphs, glyphFailure = FieldMessageTokenizer.trainerNameGlyphArray(nameTokens, charmap)
      if nameGlyphs == nil then
        local failure = assert(glyphFailure)
        error(
          Errors.new("BATTLE_TRANSITION_MESSAGE_INVALID", "transition trainer name is not a glyph sequence", {
            trainerId = trainerId,
            kind = failure.code,
            cause = failure.message,
          }),
          0
        )
      end
      local expanded = {}
      for _, token in ipairs(transitionNameTokens) do
        if token.kind == "substitution" then
          for _, glyph in ipairs(nameGlyphs) do
            expanded[#expanded + 1] = glyph
          end
        else
          expanded[#expanded + 1] = token
        end
      end
      messageEntries[transitionNameKey .. "/" .. trainerId] = { tokens = expanded }
    end
  end
  messageRoutes[transitionNameKey] = { template = transitionNameKey, inputs = { "trainerName" } }
  messageRoutes["transition/rival-name"] = { template = transitionNameKey, inputs = { "rivalName" } }
  return {
    dependencies = messageDependencies,
    banks = messageBanks,
    bankProvenance = messageBankProvenance,
    trainerTableProvenance = trainerTableProvenance,
    entries = messageEntries,
    provenance = messageProvenance,
    evolutionProvenance = evolutionMessageProvenance,
    routes = messageRoutes,
    dynamicRoutes = dynamicMessageRoutes,
    sourceRoutes = normalizedMessageSourceRoutes,
    placeholderBanks = placeholderBanks,
    placeholderSchemas = placeholderSchemas,
    tagSchemas = messageTagSchemas,
    tagInputs = messageTagInputs,
    templateInputs = messageTemplateInputs,
    transitionNameKey = transitionNameKey,
    transitionMessageProvenance = {
      archive = Sources.MENU_MESSAGE_BANK,
      memberId = Sources.TRANSITION_MESSAGE_MEMBER,
      messageId = Sources.TRANSITION_MESSAGE_ID,
    },
  }
end

-- Resolves one semantic trainer picture selector to its single source
-- archive and member base. Front selectors address a trainer class id;
-- back selectors address the player backpic id. Unknown selectors fail
-- before any archive is opened.
---@param selector string `front:CLASS` or `back:CLASS`
---@return { archiveSymbol: string, memberBase: integer, backpicId: integer?, label: string }
local function trainerSourceFor(selector)
  local source = Sources.TRAINER_PICTURES
  local frontClass = type(selector) == "string" and selector:match("^front:([A-Z][A-Z0-9_]*)$")
  if frontClass ~= nil then
    for classId, classKey in pairs(source.frontClasses) do
      if classKey == frontClass then
        return {
          archiveSymbol = source.frontArchive,
          memberBase = classId * source.membersPerClass,
          label = "trainer front " .. classKey,
        }
      end
    end
  end
  local backClass = type(selector) == "string" and selector:match("^back:([A-Z][A-Z0-9_]*)$")
  if backClass ~= nil then
    local backpicId = source.backClasses[backClass]
    if backpicId ~= nil then
      return {
        archiveSymbol = source.backArchive,
        memberBase = backpicId * source.membersPerClass,
        backpicId = backpicId,
        label = "player trainer back " .. backClass,
      }
    end
  end
  error(
    Errors.new("BATTLE_TRAINER_PICTURE_UNKNOWN", "unknown trainer picture selector: " .. tostring(selector), {
      selector = selector,
    }),
    0
  )
end

-- Compiles exactly one trainer picture selector: its entry plus the
-- selector-owned image rasters. Within-selector identical rasters share
-- one staged image; no sibling class archive is opened for this job.
---@param romFs RomFs
---@param opts { versionId: string }? compiler options
---@param selector string `front:CLASS` or `back:CLASS`
---@return { selector: string, entry: table<string, unknown>, images: table<string, { width: integer, height: integer, pixels: string }>, rawFiles: table<string, string>, provenance: table<string, unknown>, catalogIdentity: string }
function BattlePresentationCompiler.compileTrainerPictureForSelector(romFs, opts, selector)
  opts = opts or {}
  local versionId = opts.versionId or romFs:version()
  checkVersion(versionId)
  local source = Sources.TRAINER_PICTURES
  local resolved = trainerSourceFor(selector)
  local archive = openArchive(romFs, resolved.archiveSymbol, "trainer portraits")
  local paletteBanks = resolved.backpicId == nil and (source.frontPaletteBanks[selector:sub(7)] or 1) or 1
  local sourceSequences, palette = compileTrainerPicture(
    archive,
    resolved.memberBase,
    resolved.label,
    Sources.MAIN_OBJ_PALETTE_BASE.trainerSourceIndex,
    paletteBanks
  )
  local drawableKey = source.outputPrefix .. selector
  local imageBase = "trainer-pictures/" .. selector:gsub(":", "-")
  local imageByRaster = {}
  local images = {}
  local rawFiles = {}
  local publishedSequences = {}
  for _, sequence in ipairs(sourceSequences) do
    local publishedFrames = {}
    for frameIndex, frame in ipairs(sequence.frames) do
      local raster = frame.raster
      local contentKey = raster.width .. "x" .. raster.height .. ":" .. raster.pixels
      local stagedImageName = imageByRaster[contentKey]
      local imagePath
      if stagedImageName == nil then
        if sequence.sourceSequence == 0 and frameIndex == 1 then
          stagedImageName = imageBase
        elseif sequence.sourceSequence == 0 then
          stagedImageName = imageBase .. "-frame-" .. tostring(frame.sourceFrame)
        else
          stagedImageName = imageBase
            .. "-sequence-"
            .. tostring(sequence.sourceSequence)
            .. "-frame-"
            .. tostring(frame.sourceFrame)
        end
        imageByRaster[contentKey] = stagedImageName
        imagePath = BattlePresentationCache.assetDir() .. "/" .. stagedImageName .. ".g4im"
        images[imagePath] = raster
      else
        imagePath = BattlePresentationCache.assetDir() .. "/" .. stagedImageName .. ".g4im"
      end
      local frameDrawableKey
      if sequence.sourceSequence == 0 then
        frameDrawableKey = frameIndex == 1 and drawableKey or (drawableKey .. ":frame:" .. tostring(frame.sourceFrame))
      else
        frameDrawableKey = drawableKey
          .. ":sequence:"
          .. tostring(sequence.sourceSequence)
          .. ":frame:"
          .. tostring(frame.sourceFrame)
      end
      local sourceIndexName = "trainer-"
        .. selector:gsub(":", "-")
        .. "-source-sequence-"
        .. tostring(sequence.sourceSequence)
        .. "-frame-"
        .. tostring(frame.sourceFrame)
      local firstSlots = resolved.backpicId ~= nil and { 48, 64, 80, 96, 112 } or { 80, 96, 112, 128, 144, 160, 176 }
      local variants = sourceIndexSlotVariants(
        sourceIndexName,
        frame.sourceIndices.pixels,
        Sources.MAIN_OBJ_PALETTE_BASE.trainerSourceIndex,
        firstSlots,
        rawFiles
      )
      publishedFrames[#publishedFrames + 1] = {
        drawableKey = frameDrawableKey,
        image = imagePath,
        rasterOffset = raster.offset,
        durationTicks = frame.durationTicks,
        sourceFrame = frame.sourceFrame,
        userAttr = frame.userAttr,
        sourceIndices = {
          format = "source-index-rgba8",
          plane = "mainObj",
          width = frame.sourceIndices.width,
          height = frame.sourceIndices.height,
          variants = variants,
        },
      }
    end
    publishedSequences[#publishedSequences + 1] = {
      sourceSequence = sequence.sourceSequence,
      playMode = sequence.playMode,
      loopStartFrameIdx = sequence.loopStartFrameIdx,
      frames = publishedFrames,
    }
  end
  local publishedFrames = assert(publishedSequences[1]).frames
  local firstRaster = sourceSequences[1].frames[1].raster
  local entry = {
    drawableKey = drawableKey,
    image = publishedFrames[1].image,
    width = firstRaster.width,
    height = firstRaster.height,
    rasterOffset = firstRaster.offset,
    animation = {
      sourceSequence = 0,
      playMode = publishedSequences[1].playMode,
      loopStartFrameIdx = publishedSequences[1].loopStartFrameIdx,
      frames = publishedFrames,
      sequences = publishedSequences,
    },
    paletteSource = { words = palette },
  }
  if resolved.backpicId ~= nil then
    local sourceThrowOffsets =
      assert(source.throwOffsets[resolved.backpicId], "trainer backpic has source throw offsets")
    local throwOffsets = {}
    for _, offset in ipairs(sourceThrowOffsets) do
      throwOffsets[#throwOffsets + 1] = { x = offset.x, y = offset.y }
    end
    entry.throwOffsets = throwOffsets
  end
  local metadata = romFs:metadata()
  return {
    selector = selector,
    entry = entry,
    images = images,
    rawFiles = rawFiles,
    provenance = {
      archiveSymbol = resolved.archiveSymbol,
      memberBase = resolved.memberBase,
    },
    catalogIdentity = versionId .. ":" .. metadata.sha1,
  }
end

-- Stages one compiled trainer picture leaf through a worker artifact: the
-- schema-valid record, exactly its owned frame images, and the completion
-- marker. Returns the marker.
---@param artifact PreparedArtifact
---@param leaf { selector: string, entry: table<string, unknown>, images: table<string, { width: integer, height: integer, pixels: string }>, rawFiles: table<string, string>, catalogIdentity: string } compiled trainer picture leaf
---@param marker string completion marker
---@return string marker
function BattlePresentationCompiler.stageTrainerPicture(artifact, leaf, marker)
  assert(type(marker) == "string" and marker ~= "", "trainer picture staging requires its marker")
  assert(type(leaf) == "table" and type(leaf.selector) == "string", "trainer picture staging requires its leaf")
  local stage = artifact
  artifact:addOwnedRoot(BattlePresentationCache.trainerPicturePath(leaf.selector))
  artifact:addOwnedRoot(BattlePresentationCache.trainerPictureMarkerPath(leaf.selector))
  stage:writeLua(BattlePresentationCache.trainerPicturePath(leaf.selector), {
    schema = BattlePresentationSchema.TRAINER_PICTURE_SCHEMA,
    selector = leaf.selector,
    catalogIdentity = leaf.catalogIdentity,
    entry = leaf.entry,
  })
  local paths = {}
  for path in pairs(leaf.images) do
    paths[#paths + 1] = path
  end
  table.sort(paths)
  for _, path in ipairs(paths) do
    local raster = leaf.images[path]
    artifact:addOwnedRoot(path)
    stage:write(path, encodeImage(raster.pixels, raster.width, raster.height, path))
  end
  for path, bytes in pairs(leaf.rawFiles) do
    artifact:addOwnedRoot(path)
    stage:write(path, bytes)
  end
  stage:write(BattlePresentationCache.trainerPictureMarkerPath(leaf.selector), marker)
  return marker
end

-- The content identity behind one trainer picture completion marker.
---@param romSha1 string
---@param leaf { selector: string, entry: table<string, unknown>, images: table<string, { width: integer, height: integer, pixels: string }>, rawFiles: table<string, string> } compiled trainer picture leaf
---@return string marker
function BattlePresentationCompiler.trainerPictureMarker(romSha1, leaf)
  local imageHashes = {}
  for path, raster in pairs(leaf.images) do
    imageHashes[path] = Hashing.sha1hex(raster.pixels)
  end
  local sourceIndexHashes = {}
  for path, bytes in pairs(leaf.rawFiles) do
    sourceIndexHashes[path] = Hashing.sha1hex(bytes)
  end
  return BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      selector = leaf.selector,
      entry = leaf.entry,
      images = imageHashes,
      sourceIndices = sourceIndexHashes,
    })
  )
end

-- Reads sBallColors from the overlay image: one BGR555 word per ball id.
---@param romFs RomFs
---@param source { cpu: string, overlayId: integer, address: integer, count: integer } table location
---@return integer[] colors by ball id, zero-based ids stored at index id
local function readBallFadeColors(romFs, source)
  local bytes, info = romFs:readOverlay(source.cpu, source.overlayId)
  if bytes == nil then
    error(info, 0)
  end
  assert(info ~= nil, "overlay reads describe their image")
  local offset = source.address - info.ramAddress --[[@as integer]]
  if offset < 0 or offset + source.count * 2 > #bytes then
    error(Errors.new("BATTLE_SOURCE_UNEXPECTED", "ball fade color table lies outside its overlay", {}), 0)
  end
  local colors = {}
  for ballId = 0, source.count - 1 do
    local low, high = string.byte(bytes, offset + ballId * 2 + 1, offset + ballId * 2 + 2)
    local color = low + high * 0x100
    if color >= 0x8000 then
      error(Errors.new("BATTLE_SOURCE_UNEXPECTED", "ball fade color is not BGR555", { ballId = ballId }), 0)
    end
    colors[ballId] = color
  end
  return colors
end

-- Compile one ball particle member into its emitter records and stage its
-- textures as rasters keyed by cache path.
---@param archive Narc particle archive
---@param memberId integer SPL member
---@param emitterCount integer required retail emitter count
---@param itemKey string semantic ball key
---@param kind "seal"|"burst"|"genericBurst"
---@param rasters table<string, string> receives the staged texture raster bytes by cache path
---@return BattlePresentationCache.BallParticleSet set
local function compileBallParticleSet(archive, memberId, emitterCount, itemKey, kind, rasters)
  local label = "ball " .. itemKey .. " " .. kind .. " particles"
  local bytes = decodeMember(archive, memberId, label)
  local function texturePath(textureId)
    return BattlePresentationCache.ballParticleTexturePath(itemKey, kind, textureId)
  end
  local compiled, compileErr = SplEmitterCompiler.compile(bytes, {
    emitterCount = emitterCount,
    texturePath = texturePath,
  })
  if compiled == nil then
    error(
      Errors.new("BATTLE_PARTICLES_INVALID", label .. " failed to compile", {
        label = label,
        memberId = memberId,
        cause = tostring(compileErr),
      }),
      0
    )
  end
  local textures = {}
  for _, texture in ipairs(compiled.particles.textures) do
    textures[#textures + 1] = {
      id = texture.id,
      format = texture.format,
      width = texture.width,
      height = texture.height,
      image = texture.image,
      sampler = texture.sampler,
      alphaUsage = texture.alphaUsage,
    }
  end
  for path, raster in pairs(compiled.files) do
    rasters[path] = raster
  end
  return { emitters = compiled.particles.emitters, textures = textures }
end

-- Compiles one non-item safari projectile record from its source rows:
-- the flight cells the projectile spins through and the landed cells
-- RunThrowArc selects on landing, each as a staged color raster only.
-- Projectiles draw those cells directly and never enroll in the
-- encounter palette, so no source-index maps, slot variants, or
-- palette bank stage beside them. No fade color or capture particle
-- closure rides these roles either.
---@param archive Narc scene archive carrying the projectile members
---@param source { animationMember: integer, cellMember: integer, characterMember: integer, paletteMember: integer } source sprite row
---@param projectileKey "bait"|"mud" semantic projectile identity
---@param stageSlice fun(name: string, pixels: string, width: integer, height: integer) staged slice registrar
---@return BattlePresentationCache.SafariProjectileRecord compiled projectile record
function BattlePresentationCompiler.compileSafariProjectileRecord(archive, source, projectileKey, stageSlice)
  local label = "safari projectile " .. projectileKey
  local charData = decodeChars(archive, source.characterMember, label .. " characters")
  local paletteData = decodePalette(archive, source.paletteMember, label .. " palette")
  checkColorCount(paletteData, 16, label .. " palette")
  local cellBytes = decodeMember(archive, source.cellMember, label .. " cells")
  local cellData, cellErr = G2dDecoder.decodeCell(cellBytes, { label = label .. " cells" })
  cellData = mustDecode(cellData, cellErr, label .. " cells", source.cellMember)
  local mapping, mappingErr = G2dDecoder.decodeCellMapping(cellBytes, { label = label .. " cells" })
  mapping = mustDecode(mapping, mappingErr, label .. " cell mapping", source.cellMember)
  local animationData = decodeAnimation(archive, source.animationMember, label .. " animation")
  ---@param animation table<string, unknown> source NANR sequence under rasterization
  ---@param clipName string semantic clip identity
  ---@return BattlePresentationCache.SafariProjectileClip compiled clip
  local function compileProjectileClip(animation, clipName)
    local animFrames = animation.frames --[[@as table<integer, table<string, unknown>>]]
    assert(#animFrames > 0, label .. " " .. clipName .. " exposes cells")
    local frames = {}
    for sourceFrameIndex = 1, #animFrames do
      local raster = G2dRasterizer.renderAnimationFrame(charData, paletteData, cellData, animation, sourceFrameIndex, {
        asset = "battle-safari-projectiles",
        member = source.animationMember,
        role = label .. " " .. clipName,
        frame = sourceFrameIndex - 1,
      }, nil, mapping)
      local frameIndex = sourceFrameIndex - 1
      local imageName = "safari-projectile-" .. projectileKey .. "-" .. clipName .. "-" .. frameIndex
      stageSlice(imageName, raster.pixels, raster.width, raster.height)
      frames[#frames + 1] = {
        drawableKey = "safari-projectile:" .. projectileKey .. ":" .. clipName .. ":" .. frameIndex,
        image = BattlePresentationCache.globalImagePath(imageName),
        width = raster.width,
        height = raster.height,
        durationTicks = animFrames[sourceFrameIndex].duration,
      }
    end
    return {
      playMode = animation.playMode,
      loopStartFrameIdx = animation.loopStartFrameIdx,
      frames = frames,
    }
  end
  return {
    flight = compileProjectileClip(assert(animationData.anims[1], label .. " has its flight animation"), "flight"),
    landed = compileProjectileClip(assert(animationData.anims[2], label .. " has its landed animation"), "landed"),
  }
end

-- Compiles exactly one ball selector: its frame rasters plus the
-- optional seal/burst particle sets. Only the selected sprite and particle
-- source members are decoded; the shared fade-color table is read through
-- the existing overlay helper.
---@param romFs RomFs
---@param opts { versionId: string }? compiler options
---@param selector string `ball:ITEM` semantic ball selector
---@return { selector: string, entry: table<string, unknown>, images: table<string, { width: integer, height: integer, pixels: string }>, rawFiles: table<string, string>, rasterImages: table<string, string>, provenance: table<string, unknown>, catalogIdentity: string }
function BattlePresentationCompiler.compileBallForSelector(romFs, opts, selector)
  opts = opts or {}
  local versionId = opts.versionId or romFs:version()
  checkVersion(versionId)
  local source = Sources.BALL_PICTURES
  local itemKey = type(selector) == "string" and selector:match("^ball:([A-Z][A-Z0-9_]*)$")
  local resource = itemKey ~= nil and source.entries[itemKey] or nil
  if resource == nil then
    error(
      Errors.new("BATTLE_BALL_UNKNOWN", "unknown battle ball selector: " .. tostring(selector), {
        selector = selector,
      }),
      0
    )
  end
  local archive = openArchive(romFs, source.archive, "ball sprites")
  local particleSources = Sources.BALL_PARTICLES
  local particleArchive = openArchive(romFs, particleSources.archive, "ball particles")
  local fadeColors = readBallFadeColors(romFs, source.fadeColors)
  local ballId = resource.ballId
  local label = "battle ball " .. itemKey
  local charData = decodeChars(archive, resource.characterMember, label .. " characters")
  local paletteData = decodePalette(archive, resource.paletteMember, label .. " palette")
  checkColorCount(paletteData, 16, label .. " palette")
  local sourceIndexPalette = { colors = {} }
  for colorIndex = 1, #paletteData.colors do
    sourceIndexPalette.colors[colorIndex] = {
      r = Sources.MAIN_OBJ_PALETTE_BASE.contextualBall + colorIndex - 1,
      g = 0,
      b = 0,
    }
  end
  local cellBytes = decodeMember(archive, resource.cellMember, label .. " cells")
  local cellData, cellErr = G2dDecoder.decodeCell(cellBytes, { label = label .. " cells" })
  cellData = mustDecode(cellData, cellErr, label .. " cells", resource.cellMember)
  local mapping, mappingErr = G2dDecoder.decodeCellMapping(cellBytes, { label = label .. " cells" })
  mapping = mustDecode(mapping, mappingErr, label .. " cell mapping", resource.cellMember)
  local animationData = decodeAnimation(archive, resource.animationMember, label .. " animation")
  local animation = assert(animationData.anims[1], label .. " has its source animation")
  local images = {}
  local rawFiles = {}
  local frames = {}
  for sourceFrameIndex = 1, #animation.frames do
    local raster = G2dRasterizer.renderAnimationFrame(
      charData,
      paletteData,
      cellData,
      animation,
      sourceFrameIndex,
      { asset = "battle-balls", member = resource.animationMember, role = label, frame = sourceFrameIndex - 1 },
      nil,
      mapping
    )
    local sourceIndexRaster =
      G2dRasterizer.renderAnimationFrame(charData, sourceIndexPalette, cellData, animation, sourceFrameIndex, {
        asset = "battle-balls",
        member = resource.animationMember,
        role = label .. " source indices",
        frame = sourceFrameIndex - 1,
      }, nil, mapping)
    assert(
      sourceIndexRaster.width == raster.width and sourceIndexRaster.height == raster.height,
      label .. " source-index raster matches its color raster"
    )
    local frameIndex = sourceFrameIndex - 1
    local imagePath = BattlePresentationCache.assetDir() .. "/balls/" .. itemKey .. "-" .. frameIndex .. ".g4im"
    local drawableKey = "battle-ball:" .. itemKey .. ":" .. frameIndex
    local variants = sourceIndexSlotVariants(
      "battle-ball-" .. itemKey .. "-" .. frameIndex,
      sourceIndexRaster.pixels,
      Sources.MAIN_OBJ_PALETTE_BASE.contextualBall,
      { 48, 64, 80, 96 },
      rawFiles
    )
    images[imagePath] = raster
    frames[#frames + 1] = {
      drawableKey = drawableKey,
      image = imagePath,
      width = raster.width,
      height = raster.height,
      durationTicks = animation.frames[sourceFrameIndex].duration,
      sourceIndices = {
        format = "source-index-rgba8",
        plane = "mainObj",
        width = sourceIndexRaster.width,
        height = sourceIndexRaster.height,
        variants = variants,
      },
    }
  end
  assert(#frames > 0, "ball animation exposes at least one rendered frame for ball " .. tostring(ballId))
  -- The source opening animation (NANR sequence 1) plays when the ball
  -- lands: BallThrow_RunThrowArc switches the sprite to it, then ticks its
  -- cells by their source durations while the white flash and the seal
  -- run. Stage every cell with its duration so the runtime advances the
  -- open beat from source data.
  local sourceOpening = assert(animationData.anims[2], label .. " has its opening animation")
  assert(#sourceOpening.frames > 0, label .. " opening animation exposes its cells")
  local openingFrames = {}
  for sourceFrameIndex = 1, #sourceOpening.frames do
    local raster =
      G2dRasterizer.renderAnimationFrame(charData, paletteData, cellData, sourceOpening, sourceFrameIndex, {
        asset = "battle-balls",
        member = resource.animationMember,
        role = label .. " opening",
        frame = sourceFrameIndex - 1,
      }, nil, mapping)
    local sourceIndexRaster =
      G2dRasterizer.renderAnimationFrame(charData, sourceIndexPalette, cellData, sourceOpening, sourceFrameIndex, {
        asset = "battle-balls",
        member = resource.animationMember,
        role = label .. " opening source indices",
        frame = sourceFrameIndex - 1,
      }, nil, mapping)
    assert(
      sourceIndexRaster.width == raster.width and sourceIndexRaster.height == raster.height,
      label .. " opening source-index raster matches its color raster"
    )
    local frameIndex = sourceFrameIndex - 1
    local imagePath = BattlePresentationCache.assetDir() .. "/balls/" .. itemKey .. "-open-" .. frameIndex .. ".g4im"
    local variants = sourceIndexSlotVariants(
      "battle-ball-open-" .. itemKey .. "-" .. frameIndex,
      sourceIndexRaster.pixels,
      Sources.MAIN_OBJ_PALETTE_BASE.contextualBall,
      { 48, 64, 80, 96 },
      rawFiles
    )
    images[imagePath] = raster
    openingFrames[#openingFrames + 1] = {
      drawableKey = "battle-ball-open:" .. itemKey .. ":" .. frameIndex,
      image = imagePath,
      width = raster.width,
      height = raster.height,
      durationTicks = sourceOpening.frames[sourceFrameIndex].duration,
      sourceIndices = {
        format = "source-index-rgba8",
        plane = "mainObj",
        width = sourceIndexRaster.width,
        height = sourceIndexRaster.height,
        variants = variants,
      },
    }
  end
  local entry = {
    frames = frames,
    opening = {
      playMode = sourceOpening.playMode,
      loopStartFrameIdx = sourceOpening.loopStartFrameIdx,
      frames = openingFrames,
    },
    fadeColor = fadeColors[ballId],
    paletteSource = { words = paletteWords(paletteData) },
  }
  local particlePngs = {}
  local particleSource = assert(particleSources.entries[itemKey], "every ball sprite has its particle sources")
  if particleSources.unrepresented[itemKey] == nil then
    -- BallThrow_CaptureStateOpen starts the burst once the opening
    -- animation (sequence 1) reaches its third frame, one task step after
    -- the first two frames' durations elapsed.
    assert(#sourceOpening.frames >= 3, label .. " opening animation reaches its third frame")
    entry.particles = {
      seal = compileBallParticleSet(
        particleArchive,
        particleSource.sealMember,
        particleSource.sealEmitterCount,
        itemKey,
        "seal",
        particlePngs
      ),
      burst = compileBallParticleSet(
        particleArchive,
        particleSource.burstMember,
        particleSource.burstEmitterCount,
        itemKey,
        "burst",
        particlePngs
      ),
      genericBurst = compileBallParticleSet(
        particleArchive,
        particleSources.generic.member,
        particleSources.generic.emitterCount,
        itemKey,
        "genericBurst",
        particlePngs
      ),
      clickEmitter = particleSource.burstClickEmitter,
      burstStartTick = sourceOpening.frames[1].duration + sourceOpening.frames[2].duration + 1,
    }
  end
  local metadata = romFs:metadata()
  return {
    selector = selector,
    entry = entry,
    images = images,
    rawFiles = rawFiles,
    rasterImages = particlePngs,
    provenance = {
      spriteMembers = {
        animation = resource.animationMember,
        cell = resource.cellMember,
        character = resource.characterMember,
        palette = resource.paletteMember,
      },
      particleMembers = {
        seal = particleSource.sealMember,
        burst = particleSource.burstMember,
        genericBurst = particleSources.generic.member,
      },
    },
    catalogIdentity = versionId .. ":" .. metadata.sha1,
  }
end

-- Reads one overlay table of fixed-size records (battle_menu_data.s
-- transcription): window templates are 8 bytes (bgId, left, top, width,
-- height, palette, baseTile u16 LE); hitbox rects are 4 bytes (top,
-- bottom, left, right); entry ids are u32 LE.
---@param romFs RomFs
---@param source { cpu: string, overlayId: integer, address: integer, count: integer } table location
---@param structBytes integer record size under reading
---@param label string diagnostic label
---@return string raw table bytes
local function readOverlayTable(romFs, source, structBytes, label)
  local bytes, info = romFs:readOverlay(source.cpu, source.overlayId)
  if bytes == nil then
    error(info, 0)
  end
  assert(info ~= nil, "overlay reads describe their image")
  local offset = source.address - info.ramAddress --[[@as integer]]
  if offset < 0 or offset + source.count * structBytes > #bytes then
    error(Errors.new("BATTLE_SOURCE_UNEXPECTED", label .. " lies outside its overlay", {}), 0)
  end
  return string.sub(bytes, offset + 1, offset + source.count * structBytes)
end

---@param bytes string raw window template table under decoding
---@param count integer template count under decoding
---@return table<integer, table<string, integer>> window templates in source order
local function decodeWindowTemplates(bytes, count)
  local out = {}
  for index = 0, count - 1 do
    local base = index * 8
    local bgId, left, top, width, height, palette = string.byte(bytes, base + 1, base + 6)
    local low, high = string.byte(bytes, base + 7, base + 8)
    out[index + 1] = {
      bgId = bgId,
      left = left,
      top = top,
      width = width,
      height = height,
      palette = palette,
      baseTile = low + high * 0x100,
    }
  end
  return out
end

---@param bytes string raw hitbox table under decoding
---@param count integer hitbox count under decoding
---@return table<integer, table<string, integer>> hitbox rects in Handle input order
local function decodeHitboxes(bytes, count)
  local out = {}
  for index = 0, count - 1 do
    local base = index * 4
    local top, bottom, left, right = string.byte(bytes, base + 1, base + 4)
    out[index + 1] = { top = top, bottom = bottom, left = left, right = right }
  end
  return out
end

---@param bytes string raw u32 table under decoding
---@param count integer entry count under decoding
---@return table<integer, integer> message ids in source order
local function decodeU32Table(bytes, count)
  local out = {}
  for index = 0, count - 1 do
    local base = index * 4
    local b1, b2, b3, b4 = string.byte(bytes, base + 1, base + 4)
    out[index + 1] = b1 + b2 * 0x100 + b3 * 0x10000 + b4 * 0x1000000
  end
  return out
end

-- Compiles the retail battle-bag screen (battle_bag_menu.c
-- BattleBagMenu_LoadBgGraphics): the NARC_a_0_7_7 character, screen,
-- button-tilemap screen, and palette members plus the overlay-8 window
-- templates, touchscreen hitboxes, and item entry message ids. Returns
-- decoded records with the rasterized screen; staging into the global
-- manifest rides the menu slice pattern when the renderer consumes it.
---@param romFs RomFs
---@param opts { versionId: string }? compile options
---@return table<string, unknown> compiled battle-bag screen records
function BattlePresentationCompiler.compileBagScreen(romFs, opts)
  opts = opts or {}
  local versionId = opts.versionId or romFs:version()
  checkVersion(versionId)
  local source = Sources.BAG_SCREEN
  local archive = openArchive(romFs, source.archive, "battle bag screen")
  local label = "battle bag screen"
  local charData = decodeChars(archive, source.character, label .. " characters")
  local screenData = decodeScreen(archive, source.screen, label .. " screen")
  -- The screen file tiles all three pages (page 0 at (0,0), page 1 at
  -- (0x100,0), page 2 at (0,0x100) per SetPageBgOffset).
  checkScreenSize(screenData, 512, 512, "Battle bag screen")
  local buttonBytes = decodeMember(archive, source.buttonScreen, label .. " button tilemap")
  local paletteData = decodePalette(archive, source.palette, label .. " palette")
  local raster = G2dRasterizer.renderScreen(charData, paletteData, screenData, {
    asset = source.archive,
    role = "Battle bag screen",
  })
  local windows = {}
  for key, entry in pairs(Sources.BAG_WINDOWS) do
    if type(entry) == "table" and type(entry.address) == "number" then
      local raw = readOverlayTable(romFs, {
        cpu = Sources.BAG_WINDOWS.cpu,
        overlayId = Sources.BAG_WINDOWS.overlayId,
        address = entry.address,
        count = entry.count,
      }, Sources.BAG_WINDOWS.structBytes, "battle bag window " .. tostring(key))
      windows[key] = decodeWindowTemplates(raw, entry.count)
    end
  end
  local hitboxes = {}
  for key, entry in pairs(Sources.BAG_HITBOXES) do
    if type(entry) == "table" and type(entry.address) == "number" then
      local raw = readOverlayTable(romFs, {
        cpu = Sources.BAG_HITBOXES.cpu,
        overlayId = Sources.BAG_HITBOXES.overlayId,
        address = entry.address,
        count = entry.count,
      }, Sources.BAG_HITBOXES.structBytes, "battle bag hitbox " .. tostring(key))
      hitboxes[key] = decodeHitboxes(raw, entry.count)
    end
  end
  local entryIds = {}
  for key, entry in pairs(Sources.BAG_ITEM_ENTRY_IDS) do
    if type(entry) == "table" and type(entry.address) == "number" then
      local raw = readOverlayTable(romFs, {
        cpu = Sources.BAG_ITEM_ENTRY_IDS.cpu,
        overlayId = Sources.BAG_ITEM_ENTRY_IDS.overlayId,
        address = entry.address,
        count = entry.count,
      }, Sources.BAG_ITEM_ENTRY_IDS.structBytes, "battle bag entry ids " .. tostring(key))
      entryIds[key] = decodeU32Table(raw, entry.count)
    end
  end
  return {
    characterMember = source.character,
    screenMember = source.screen,
    buttonScreenMember = source.buttonScreen,
    paletteMember = source.palette,
    buttonTilemapBytes = buttonBytes,
    rasterWidth = raster.width,
    rasterHeight = raster.height,
    rasterPixels = raster.pixels,
    windows = windows,
    hitboxes = hitboxes,
    entryIds = entryIds,
    provenance = {
      archive = source.archive,
      overlayId = Sources.BAG_WINDOWS.overlayId,
    },
  }
end

-- Compiles the retail battle-bag screen for the global bundle (shared
-- with compileBagScreen's leaf path): the NARC_a_0_7_7 character, screen,
-- and palette members plus the overlay-8 window templates, touchscreen
-- hitboxes, and item entry message ids. Pages ride the BG position (page
-- 0 at (0,0), page 1 at (0x100,0), page 2 at (0,0x100) per
-- SetPageBgOffset); each staged page crops its 256x192 sub-screen view
-- from the 512x512 raster for the renderer to composite. Returns the
-- manifest section plus its archive provenance entry.
---@param romFs RomFs
---@param stageSlice fun(name: string, pixels: string, width: integer, height: integer)
---@return table<string, unknown> bagScreens manifest section
---@return table<string, unknown> bagProvenance archive provenance entry
function BattlePresentationCompiler.compileBagScreens(romFs, stageSlice)
  local bagSource = Sources.BAG_SCREEN
  local bagArchive = openArchive(romFs, bagSource.archive, "battle bag screen")
  local bagChars = decodeChars(bagArchive, bagSource.character, "battle bag screen characters")
  local bagScreenData = decodeScreen(bagArchive, bagSource.screen, "battle bag screen")
  checkScreenSize(bagScreenData, 512, 512, "Battle bag screen")
  local bagPalette = decodePalette(bagArchive, bagSource.palette, "battle bag screen palette")
  local bagRaster = G2dRasterizer.renderScreen(bagChars, bagPalette, bagScreenData, {
    asset = bagSource.archive,
    role = "Battle bag screen",
  })
  local bagWindows = {}
  for key, entry in pairs(Sources.BAG_WINDOWS) do
    if type(entry) == "table" and type(entry.address) == "number" then
      local raw = readOverlayTable(romFs, {
        cpu = Sources.BAG_WINDOWS.cpu,
        overlayId = Sources.BAG_WINDOWS.overlayId,
        address = entry.address,
        count = entry.count,
      }, Sources.BAG_WINDOWS.structBytes, "battle bag window " .. tostring(key))
      bagWindows[key] = decodeWindowTemplates(raw, entry.count)
    end
  end
  local bagHitboxes = {}
  for key, entry in pairs(Sources.BAG_HITBOXES) do
    if type(entry) == "table" and type(entry.address) == "number" then
      local raw = readOverlayTable(romFs, {
        cpu = Sources.BAG_HITBOXES.cpu,
        overlayId = Sources.BAG_HITBOXES.overlayId,
        address = entry.address,
        count = entry.count,
      }, Sources.BAG_HITBOXES.structBytes, "battle bag hitbox " .. tostring(key))
      bagHitboxes[key] = decodeHitboxes(raw, entry.count)
    end
  end
  local bagEntryIds = {}
  for key, entry in pairs(Sources.BAG_ITEM_ENTRY_IDS) do
    if type(entry) == "table" and type(entry.address) == "number" then
      local raw = readOverlayTable(romFs, {
        cpu = Sources.BAG_ITEM_ENTRY_IDS.cpu,
        overlayId = Sources.BAG_ITEM_ENTRY_IDS.overlayId,
        address = entry.address,
        count = entry.count,
      }, Sources.BAG_ITEM_ENTRY_IDS.structBytes, "battle bag entry ids " .. tostring(key))
      bagEntryIds[key] = decodeU32Table(raw, entry.count)
    end
  end
  local bagPageOrigins = { { x = 0, y = 0 }, { x = 256, y = 0 }, { x = 0, y = 256 } }
  local bagPages = {}
  for index, origin in ipairs(bagPageOrigins) do
    local name = "bag-page-" .. index
    local rows = {}
    for row = 0, 191 do
      local start = ((origin.y + row) * bagRaster.width + origin.x) * 4 + 1
      rows[#rows + 1] = string.sub(bagRaster.pixels, start, start + 256 * 4 - 1)
    end
    stageSlice(name, table.concat(rows), 256, 192)
    bagPages[index] = {
      image = BattlePresentationCache.globalImagePath(name),
      x = origin.x,
      y = origin.y,
      width = 256,
      height = 192,
    }
  end
  -- Center-anchored item icon spots (sBattleBagItemListIconPos, s32 LE
  -- pairs) with the fixed last-used and use-item sprite spots. Sprites
  -- center on these spots per the ManagedSprite positioning convention.
  local bagIconSource = Sources.BAG_ICON_POSITIONS
  local iconRaw = readOverlayTable(romFs, {
    cpu = bagIconSource.cpu,
    overlayId = bagIconSource.overlayId,
    address = bagIconSource.list.address,
    count = bagIconSource.list.count,
  }, bagIconSource.structBytes, "battle bag icon positions")
  local function toCoordinate(low, midLow, midHigh, high)
    local unsigned = low + midLow * 0x100 + midHigh * 0x10000 + high * 0x1000000
    if unsigned >= 0x80000000 then
      return unsigned - 0x100000000
    end
    return unsigned
  end
  local iconList = {}
  for iconIndex = 0, bagIconSource.list.count - 1 do
    local base = iconIndex * bagIconSource.structBytes
    local x1, x2, x3, x4 = string.byte(iconRaw, base + 1, base + 4)
    local y1, y2, y3, y4 = string.byte(iconRaw, base + 5, base + 8)
    iconList[iconIndex + 1] = {
      x = toCoordinate(x1, x2, x3, x4),
      y = toCoordinate(y1, y2, y3, y4),
    }
  end
  local bagIcons = {
    list = iconList,
    lastUsed = { x = bagIconSource.lastUsed.x, y = bagIconSource.lastUsed.y },
    useItem = { x = bagIconSource.useItem.x, y = bagIconSource.useItem.y },
  }
  -- Catching-tutorial finger spots (sBattleBagTutorialFingerPos pairs):
  -- one center-anchored spot per browser page for the auto-play finger.
  local fingerSource = Sources.BAG_TUTORIAL_FINGER
  local fingerRaw = readOverlayTable(romFs, {
    cpu = fingerSource.cpu,
    overlayId = fingerSource.overlayId,
    address = fingerSource.fingers.address,
    count = fingerSource.fingers.count,
  }, fingerSource.structBytes, "battle bag tutorial finger positions")
  local tutorialFinger = {}
  for fingerIndex = 0, fingerSource.fingers.count - 1 do
    local base = fingerIndex * fingerSource.structBytes
    local x1, x2, x3, x4 = string.byte(fingerRaw, base + 1, base + 4)
    local y1, y2, y3, y4 = string.byte(fingerRaw, base + 5, base + 8)
    tutorialFinger[fingerIndex + 1] = {
      x = toCoordinate(x1, x2, x3, x4),
      y = toCoordinate(y1, y2, y3, y4),
    }
  end
  -- Catching-tutorial finger art (BattleFinger_LoadResources from
  -- NARC_a_1_6_4 members 0/1/2/3): the first idle frame centers on its
  -- per-page spot while the tutorial auto-plays. Decoded through the
  -- shared G2D path; the renderer draws it like the item spots.
  local fingerArt = Sources.BATTLE_FINGER
  local fingerArchive = openArchive(romFs, fingerArt.archive, "battle finger")
  local fingerChars = decodeChars(fingerArchive, fingerArt.character, "battle finger characters")
  local fingerPalette = decodePalette(fingerArchive, fingerArt.palette, "battle finger palette")
  local fingerCells = decodeCells(fingerArchive, fingerArt.cell, "battle finger cells")
  local fingerAnims = decodeAnimation(fingerArchive, fingerArt.animation, "battle finger animation")
  local fingerAnim = assert(fingerAnims.anims[1], "the battle finger stages its idle sequence")
  local fingerRaster = G2dRasterizer.renderAnimationFrame(
    fingerChars,
    fingerPalette,
    fingerCells,
    fingerAnim,
    1,
    { asset = fingerArt.archive, role = "Battle finger" }
  )
  stageSlice("battle-finger", fingerRaster.pixels, fingerRaster.width, fingerRaster.height)
  local finger = {
    image = BattlePresentationCache.globalImagePath("battle-finger"),
    width = fingerRaster.width,
    height = fingerRaster.height,
  }
  -- Battle d-pad cursor corners (battle_cursor.c
  -- BattleCursor_LoadResources from NARC_a_0_0_8): character member
  -- 250, palette member 80, cell member 251, animation member 252.
  -- Animations 0-3 drive the top-left, top-right, bottom-left, and
  -- bottom-right corner sprites framing the focused cursor box; retail
  -- ticks every sprite each task (BattleCursor_Update) through a
  -- per-frame translate pulse, so the base raster stages once and each
  -- frame stages its duration with its x/y offset for the renderer to
  -- apply by tick.
  -- Decoded through the shared G2D path; the renderer centers each
  -- corner on its box corner like the item spots.
  local cursorArt = Sources.BATTLE_CURSOR
  local cursorArchive = openArchive(romFs, cursorArt.archive, "battle cursor")
  local cursorChars = decodeChars(cursorArchive, cursorArt.character, "battle cursor characters")
  local cursorPalette = decodePalette(cursorArchive, cursorArt.palette, "battle cursor palette")
  local cursorCells = decodeCells(cursorArchive, cursorArt.cell, "battle cursor cells")
  local cursorAnims = decodeAnimation(cursorArchive, cursorArt.animation, "battle cursor animation")
  local cursorNames = { "tl", "tr", "bl", "br" }
  local cursorCorners = {}
  for corner = 1, 4 do
    local cornerAnim = assert(cursorAnims.anims[corner], "the battle cursor stages its corner sequences")
    assert(#cornerAnim.frames >= 1, "the battle cursor stages at least one corner frame")
    local cornerRaster = G2dRasterizer.renderAnimationFrame(
      cursorChars,
      cursorPalette,
      cursorCells,
      cornerAnim,
      1,
      { asset = cursorArt.archive, role = "Battle cursor" }
    )
    local cornerName = "battle-cursor-" .. cursorNames[corner]
    stageSlice(cornerName, cornerRaster.pixels, cornerRaster.width, cornerRaster.height)
    local stagedFrames = {}
    for frameIndex, frame in ipairs(cornerAnim.frames) do
      stagedFrames[frameIndex] = {
        duration = tonumber(frame.duration) or 0,
        x = tonumber(frame.translateX) or 0,
        y = tonumber(frame.translateY) or 0,
      }
    end
    cursorCorners[cursorNames[corner]] = {
      image = BattlePresentationCache.globalImagePath(cornerName),
      width = cornerRaster.width,
      height = cornerRaster.height,
      frames = stagedFrames,
    }
  end
  -- Battle-bag button faces (BattleBagMenu_StoreButtonTilemaps cutting
  -- the member-1 tilemap atlas, GetButtonTilemap, GetButtonPalette,
  -- CopyPocketIconTiles): each staged patch re-renders one atlas rect
  -- through its retail palette bank with the pocket icon composited
  -- for pocket buttons, positioned at runtime through the transcribed
  -- button tile rects. Rest frames ride the staged page raster; only
  -- press frames 1-2 and disabled frame 3 stage here.
  local faceSource = Sources.BAG_BUTTON_FACES
  local atlasScreen = decodeScreen(bagArchive, faceSource.atlasScreen, "battle bag button atlas")
  local atlasColumns = atlasScreen.width / 8
  assert(atlasColumns == 32, "the button atlas spans the 32-tile tilemap stride")
  local function atlasEntry(sx, sy)
    return assert(atlasScreen.entries[sy * atlasColumns + sx + 1], "button atlas rects stay inside the tilemap")
  end
  local function faceFamily(button)
    for _, family in pairs(faceSource.families) do
      for _, member in ipairs(family.buttons) do
        if member == button then
          return family
        end
      end
    end
    return assert(nil, "every staged button belongs to a tilemap family")
  end
  local bagFaces = {}
  for _, staged in ipairs(faceSource.staged) do
    local family = faceFamily(staged.button)
    for _, frame in ipairs(staged.frames) do
      local sx = family.source.x + (family.strideX or 0) * frame
      local sy = family.source.y + (family.strideY or 0) * frame
      for _, bank in ipairs(staged.banks) do
        local entries = {}
        for ty = 0, family.h - 1 do
          for tx = 0, family.w - 1 do
            local source = atlasEntry(sx + tx, sy + ty)
            entries[#entries + 1] = {
              tile = source.tile,
              flipH = source.flipH,
              flipV = source.flipV,
              palette = bank,
            }
          end
        end
        if family.icons == true then
          local iconSource = faceSource.icons
          local iconSx = iconSource.source.x + iconSource.strideX * frame
          local iconSy = iconSource.source.y + iconSource.strideY * staged.button
          for ty = 0, iconSource.h - 1 do
            for tx = 0, iconSource.w - 1 do
              local source = atlasEntry(iconSx + tx, iconSy + ty)
              local at = (iconSource.atY + ty) * family.w + (iconSource.atX + tx) + 1
              entries[at] = {
                tile = source.tile,
                flipH = source.flipH,
                flipV = source.flipV,
                palette = bank,
              }
            end
          end
        end
        local faceRaster = G2dRasterizer.renderScreen(bagChars, bagPalette, {
          width = family.w * 8,
          height = family.h * 8,
          entries = entries,
        }, {
          asset = faceSource.archive,
          role = "Battle bag button face",
        })
        local faceName = "bag-button-" .. staged.button .. "-" .. frame .. "-" .. bank
        stageSlice(faceName, faceRaster.pixels, faceRaster.width, faceRaster.height)
        bagFaces[#bagFaces + 1] = {
          button = staged.button,
          frame = frame,
          bank = bank,
          image = BattlePresentationCache.globalImagePath(faceName),
        }
      end
    end
  end
  return {
    pages = bagPages,
    windows = bagWindows,
    hitboxes = bagHitboxes,
    entryIds = bagEntryIds,
    icons = bagIcons,
    tutorialFinger = tutorialFinger,
    finger = finger,
    cursor = cursorCorners,
    buttons = bagFaces,
  }, {
    archive = bagSource.archive,
    character = bagSource.character,
    screen = bagSource.screen,
    palette = bagSource.palette,
    overlayId = Sources.BAG_WINDOWS.overlayId,
    windows = Sources.BAG_WINDOWS,
    hitboxes = Sources.BAG_HITBOXES,
    entryIds = Sources.BAG_ITEM_ENTRY_IDS,
    iconPositions = Sources.BAG_ICON_POSITIONS,
    tutorialFinger = Sources.BAG_TUTORIAL_FINGER,
    finger = Sources.BATTLE_FINGER,
    cursor = Sources.BATTLE_CURSOR,
    buttonFaces = Sources.BAG_BUTTON_FACES,
  }
end

-- Crops one decoded party screen to its visible 256x192 sub-screen view.
-- LoadPageTilemaps loads each page pair to the SUB_BG layers whose
-- visible region is the top-left 32x24 tiles.
---@param screenData { width: integer, height: integer, entries: table[] } decoded party screen
---@param label string diagnostic label
---@return { width: integer, height: integer, entries: table[] } visible view
local function cropPartyLayer(screenData, label)
  local columns = screenData.width / 8
  assert(columns == 32, label .. " keeps the 32-tile tilemap stride")
  assert(screenData.height / 8 >= 24, label .. " keeps its 24 visible tile rows")
  local entries = {}
  for row = 0, 23 do
    for col = 0, 31 do
      entries[#entries + 1] = assert(screenData.entries[row * columns + col + 1], label .. " keeps its visible entries")
    end
  end
  return { width = 256, height = 192, entries = entries }
end

---@param button integer BattlePartyButton order
---@return table<string, unknown> button face family owning the button
local function partyFaceFamily(button)
  for _, family in pairs(Sources.PARTY_BUTTON_FACES.families) do
    for _, member in ipairs(family.buttons) do
      if member == button then
        return family
      end
    end
  end
  return assert(nil, "every staged party button belongs to a face family")
end

-- Renders one party button face: the atlas rect cut of one frame (the
-- partner variant for mon buttons) through the staged screen palette.
-- The egg/fainted/partner/new-move palette overrides in
-- BuildButtonTilemap stay runtime-applied.
---@param charData { depth: integer, tiles: string } decoded shared characters
---@param paletteData { colors: table[] } decoded shared screen palette
---@param atlases { small: { width: integer, height: integer, entries: table[] }, large: { width: integer, height: integer, entries: table[] } } decoded button atlases by family atlas
---@param family table<string, unknown> face family owning the button
---@param frame integer zero-based staged frame
---@param variant string "self" or "partner"
---@return { width: integer, height: integer, pixels: string } face raster
local function renderPartyFace(charData, paletteData, atlases, family, frame, variant)
  local atlasName = assert(family.atlas, "party face families name their atlas")
  local atlasScreen = assert(atlases[atlasName], "party face atlases cover every family")
  local columns = atlasScreen.width / 8
  assert(columns == 32, "the party button atlas spans the 32-tile tilemap stride")
  local origin
  if variant == "partner" and family.partnerFrames ~= nil then
    origin = assert(family.partnerFrames[frame + 1], "the mon family carries its partner frame")
  else
    assert(variant == "self", "only mon buttons carry a partner variant")
    origin = assert(family.frames[frame + 1], "party face families carry their frame")
  end
  local width = assert(family.w, "party face families carry their width")
  local height = assert(family.h, "party face families carry their height")
  local entries = {}
  for tileY = 0, height - 1 do
    for tileX = 0, width - 1 do
      local source = assert(
        atlasScreen.entries[(origin.y + tileY) * columns + (origin.x + tileX) + 1],
        "party button atlas rects stay inside the tilemap"
      )
      entries[#entries + 1] = {
        tile = source.tile,
        flipH = source.flipH,
        flipV = source.flipV,
        palette = source.palette,
      }
    end
  end
  return G2dRasterizer.renderScreen(charData, paletteData, {
    width = width * 8,
    height = height * 8,
    entries = entries,
  }, {
    asset = Sources.PARTY_SCREEN.archive,
    role = "Battle party button face",
  })
end

---@param key string semantic party page key
---@return string page slug after "party:page/"
local function partyPageSlug(key)
  local slug = string.match(key, "^party:page/(.+)$")
  return assert(slug, "party pages stage under party:page/ keys: " .. tostring(key))
end

-- Compiles the retail battle-party screen (battle_party_menu.c
-- BattlePartyMenu_LoadBgGraphics): the NARC_a_0_7_1 character, page
-- screen, button-tilemap screen, and palette members plus the transcribed
-- window templates, touchscreen hitboxes, button rects, and cursor boxes.
-- Returns decoded records with the rasterized page layers; staging into
-- the global manifest rides the page slice pattern when the renderer
-- consumes it.
---@param romFs RomFs
---@param opts { versionId: string }? compile options
---@return table<string, unknown> compiled battle-party screen records
function BattlePresentationCompiler.compilePartyScreen(romFs, opts)
  opts = opts or {}
  local versionId = opts.versionId or romFs:version()
  checkVersion(versionId)
  local source = Sources.PARTY_SCREEN
  local archive = openArchive(romFs, source.archive, "battle party screen")
  local label = "battle party screen"
  local charData = decodeChars(archive, source.character, label .. " characters")
  local paletteData = decodePalette(archive, source.palette, label .. " screen palette")
  checkColorCount(paletteData, 256, "Battle party screen palette")
  local smallAtlas = decodeScreen(archive, source.buttonSmallScreen, label .. " small button atlas")
  local largeAtlas = decodeScreen(archive, source.buttonLargeScreen, label .. " large button atlas")
  local pages = {}
  for _, page in ipairs(source.pages) do
    local members = {}
    local layers = {}
    for _, member in ipairs(page.screens) do
      local screenData = decodeScreen(archive, member, label .. " " .. page.key)
      local view = cropPartyLayer(screenData, "Battle party " .. page.key)
      local raster = G2dRasterizer.renderScreen(charData, paletteData, view, {
        asset = source.archive,
        role = "Battle party page",
      })
      members[#members + 1] = member
      layers[#layers + 1] = {
        member = member,
        width = raster.width,
        height = raster.height,
        pixels = raster.pixels,
      }
    end
    pages[#pages + 1] = { key = page.key, screens = members, layers = layers }
  end
  return {
    characterMember = source.character,
    paletteMember = source.palette,
    buttonSmallMember = source.buttonSmallScreen,
    buttonLargeMember = source.buttonLargeScreen,
    smallAtlasWidth = smallAtlas.width,
    smallAtlasHeight = smallAtlas.height,
    largeAtlasWidth = largeAtlas.width,
    largeAtlasHeight = largeAtlas.height,
    pages = pages,
    windows = Sources.PARTY_WINDOWS,
    hitboxes = Sources.PARTY_HITBOXES,
    buttonRects = Sources.PARTY_BUTTON_RECTS,
    cursorBoxes = Sources.PARTY_CURSOR_BOXES,
    spritePositions = Sources.PARTY_SPRITE_POSITIONS,
    provenance = {
      archive = source.archive,
    },
  }
end

-- Compiles the retail battle-party screen for the global bundle (shared
-- with compilePartyScreen's leaf path): the NARC_a_0_7_1 character,
-- page screen, button-tilemap screen, and palette members plus the
-- transcribed window templates, touchscreen hitboxes, button rects,
-- cursor boxes, and sprite icon positions. Each page pair loads to SUB_BG layers 6 and 7 per
-- LoadPageTilemaps; each staged layer crops its visible 256x192
-- sub-screen view from the decoded screen for the renderer to composite.
-- Returns the manifest section plus its archive provenance entry.
---@param romFs RomFs
---@param stageSlice fun(name: string, pixels: string, width: integer, height: integer)
---@return table<string, unknown> partyScreens manifest section
---@return table<string, unknown> partyProvenance archive provenance entry
function BattlePresentationCompiler.compilePartyScreens(romFs, stageSlice)
  local partySource = Sources.PARTY_SCREEN
  local partyArchive = openArchive(romFs, partySource.archive, "battle party screen")
  local partyChars = decodeChars(partyArchive, partySource.character, "battle party screen characters")
  local partyPalette = decodePalette(partyArchive, partySource.palette, "battle party screen palette")
  checkColorCount(partyPalette, 256, "Battle party screen palette")
  local atlases = {
    small = decodeScreen(partyArchive, partySource.buttonSmallScreen, "battle party small button atlas"),
    large = decodeScreen(partyArchive, partySource.buttonLargeScreen, "battle party large button atlas"),
  }
  local partyPages = {}
  for _, page in ipairs(partySource.pages) do
    local slug = partyPageSlug(page.key)
    local layers = {}
    for layerIndex, member in ipairs(page.screens) do
      local screenData = decodeScreen(partyArchive, member, "battle party screen " .. page.key)
      local view = cropPartyLayer(screenData, "Battle party " .. page.key)
      local raster = G2dRasterizer.renderScreen(partyChars, partyPalette, view, {
        asset = partySource.archive,
        role = "Battle party page",
      })
      local name = "party-page-" .. slug .. "-" .. layerIndex
      stageSlice(name, raster.pixels, raster.width, raster.height)
      layers[layerIndex] = {
        image = BattlePresentationCache.globalImagePath(name),
        x = 0,
        y = 0,
        width = raster.width,
        height = raster.height,
      }
    end
    partyPages[#partyPages + 1] = { key = page.key, layers = layers }
  end
  -- Battle-party experience-bar tiles (battle_party_menu.c
  -- DrawExpBar/SetExpBarTile): the eight track cells at tiles (10..17,
  -- 8) repaint through tiles 0x16-0x1E of the shared characters, keeping
  -- the track cells' palette bank. Level p (0-7) is tile 0x16 + p, the
  -- full cell is tile 0x1E; each staged 8x8 image reproduces its tile
  -- exactly (grey borders, blue fill, cream remainder).
  local partyExpTiles = {}
  for level = 0, 8 do
    local tile = level >= 8 and 0x1E or 0x16 + level
    local expRaster = G2dRasterizer.renderScreen(partyChars, partyPalette, {
      width = 8,
      height = 8,
      entries = { { tile = tile, palette = 5 } },
    }, {
      asset = partySource.archive,
      role = "Battle party exp tile",
    })
    local expName = "party-exp-" .. tostring(level)
    stageSlice(expName, expRaster.pixels, expRaster.width, expRaster.height)
    partyExpTiles[#partyExpTiles + 1] = {
      level = level,
      image = BattlePresentationCache.globalImagePath(expName),
    }
  end
  -- Battle-party button faces (StoreButtonTilemaps/StoreLargeButtonTilemaps
  -- atlas rects through the staged screen palette): press frames repaint
  -- the pressed button, disabled frames repaint empty controls. Rest
  -- frames ride the staged page raster; only the staged inventory below
  -- repaints. Partner mon buttons render their x + 16 atlas variant.
  local faceSource = Sources.PARTY_BUTTON_FACES
  local partyFaces = {}
  for _, staged in ipairs(faceSource.staged) do
    local family = partyFaceFamily(staged.button)
    for _, frame in ipairs(staged.frames) do
      for _, variant in ipairs(staged.variants) do
        local faceRaster = renderPartyFace(partyChars, partyPalette, atlases, family, frame, variant)
        local suffix = variant == "partner" and "p" or ""
        local faceName = "party-button-" .. staged.button .. "-" .. frame .. suffix
        stageSlice(faceName, faceRaster.pixels, faceRaster.width, faceRaster.height)
        partyFaces[#partyFaces + 1] = {
          button = staged.button,
          frame = frame,
          variant = variant,
          image = BattlePresentationCache.globalImagePath(faceName),
        }
      end
    end
  end
  return {
    pages = partyPages,
    windows = Sources.PARTY_WINDOWS,
    hitboxes = Sources.PARTY_HITBOXES,
    buttonRects = Sources.PARTY_BUTTON_RECTS,
    cursorBoxes = Sources.PARTY_CURSOR_BOXES,
    spritePositions = Sources.PARTY_SPRITE_POSITIONS,
    buttons = partyFaces,
    expTiles = partyExpTiles,
  }, {
    archive = partySource.archive,
    character = partySource.character,
    palette = partySource.palette,
    buttonSmallScreen = partySource.buttonSmallScreen,
    buttonLargeScreen = partySource.buttonLargeScreen,
    pages = partySource.pages,
    buttonFaces = Sources.PARTY_BUTTON_FACES,
  }
end

-- Stages one compiled ball leaf through a worker artifact: the
-- schema-valid record, exactly its owned frame and particle images, and
-- the completion marker. Returns the marker.
---@param artifact PreparedArtifact
---@param leaf { selector: string, entry: table<string, unknown>, images: table<string, { width: integer, height: integer, pixels: string }>, rawFiles: table<string, string>, rasterImages: table<string, string>, catalogIdentity: string } compiled ball leaf
---@param marker string completion marker
---@return string marker
function BattlePresentationCompiler.stageBall(artifact, leaf, marker)
  assert(type(marker) == "string" and marker ~= "", "ball staging requires its marker")
  assert(type(leaf) == "table" and type(leaf.selector) == "string", "ball staging requires its leaf")
  local stage = artifact
  artifact:addOwnedRoot(BattlePresentationCache.ballPath(leaf.selector))
  artifact:addOwnedRoot(BattlePresentationCache.ballMarkerPath(leaf.selector))
  stage:writeLua(BattlePresentationCache.ballPath(leaf.selector), {
    schema = BattlePresentationSchema.BALL_SCHEMA,
    selector = leaf.selector,
    catalogIdentity = leaf.catalogIdentity,
    entry = leaf.entry,
  })
  local paths = {}
  for path in pairs(leaf.images) do
    paths[#paths + 1] = path
  end
  table.sort(paths)
  for _, path in ipairs(paths) do
    local raster = leaf.images[path]
    artifact:addOwnedRoot(path)
    stage:write(path, encodeImage(raster.pixels, raster.width, raster.height, path))
  end
  for path, bytes in pairs(leaf.rawFiles) do
    artifact:addOwnedRoot(path)
    stage:write(path, bytes)
  end
  local rasterPaths = {}
  for path in pairs(leaf.rasterImages) do
    rasterPaths[#rasterPaths + 1] = path
  end
  table.sort(rasterPaths)
  for _, path in ipairs(rasterPaths) do
    artifact:addOwnedRoot(path)
    stage:write(path, leaf.rasterImages[path])
  end
  stage:write(BattlePresentationCache.ballMarkerPath(leaf.selector), marker)
  return marker
end

-- The content identity behind one ball completion marker.
---@param romSha1 string
---@param leaf { selector: string, entry: table<string, unknown>, images: table<string, { width: integer, height: integer, pixels: string }>, rawFiles: table<string, string>, rasterImages: table<string, string> } compiled ball leaf
---@return string marker
function BattlePresentationCompiler.ballMarker(romSha1, leaf)
  local imageHashes = {}
  for path, raster in pairs(leaf.images) do
    imageHashes[path] = Hashing.sha1hex(raster.pixels)
  end
  local rasterHashes = {}
  for path, raster in pairs(leaf.rasterImages) do
    rasterHashes[path] = Hashing.sha1hex(raster)
  end
  local sourceIndexHashes = {}
  for path, bytes in pairs(leaf.rawFiles) do
    sourceIndexHashes[path] = Hashing.sha1hex(bytes)
  end
  return BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      selector = leaf.selector,
      entry = leaf.entry,
      images = imageHashes,
      rasterImages = rasterHashes,
      sourceIndices = sourceIndexHashes,
    })
  )
end

-- Compile the single EvolutionScene SPL resource and stage every texture
-- as a raster. The persisted payload contains normalized emitter records;
-- archive/member identity and source hash remain producer provenance.
---@param romFs RomFs
---@return BattlePresentationCache.EvolutionParticleSet particles
---@return table<string, string> texture raster bytes by cache path
---@return { archiveSymbol: string, memberId: integer, particleMemberHash: string } provenance
function BattlePresentationCompiler.compileEvolutionParticles(romFs)
  local source = Sources.EVOLUTION_PARTICLES
  local archive = openArchive(romFs, source.archiveSymbol, "evolution particles")
  local bytes = decodeMember(archive, source.memberId, "evolution particles")
  local compiled, compileErr = SplEmitterCompiler.compile(bytes, {
    emitterCount = source.emitterCount,
    texturePath = BattlePresentationCache.evolutionParticleTexturePath,
  })
  if compiled == nil then
    error(
      Errors.new("BATTLE_PARTICLES_INVALID", "EvolutionScene SPL member failed to compile", {
        memberId = source.memberId,
        cause = tostring(compileErr),
      }),
      0
    )
  end
  for index, emitter in ipairs(compiled.particles.emitters) do
    if emitter.id ~= index - 1 then
      error(
        Errors.new("BATTLE_PARTICLES_INVALID", "EvolutionScene SPL emitter IDs are not the retail sequence", {
          memberId = source.memberId,
          index = index,
          emitterId = emitter.id,
        }),
        0
      )
    end
  end
  local textures = {}
  for _, texture in ipairs(compiled.particles.textures) do
    textures[#textures + 1] = {
      id = texture.id,
      format = texture.format,
      width = texture.width,
      height = texture.height,
      image = texture.image,
      sampler = texture.sampler,
      alphaUsage = texture.alphaUsage,
    }
  end
  return {
    emitters = compiled.particles.emitters,
    textures = textures,
  },
    compiled.files,
    {
      archiveSymbol = source.archiveSymbol,
      memberId = source.memberId,
      particleMemberHash = compiled.dependencies.particleMemberHash,
    }
end

-- Reconstruct the visible 256×192 windows from EvolutionScene's Nitro BG
-- character, map and palette members. The DS maps may be 256 pixels tall;
-- hardware displays only their first 192 rows. BG tile zero resolves through
-- palette entry zero, matching the source display backdrop.
---@param romFs RomFs
---@return { records: BattlePresentationCache.EvolutionGraphics, images: table<string, { width: integer, height: integer, pixels: string }>, provenance: table<string, unknown> }
function BattlePresentationCompiler.compileEvolutionGraphics(romFs)
  local roles = Sources.EVOLUTION_GRAPHICS
  local records = {}
  local images = {}
  local provenance = {}
  for _, layerName in ipairs({ "main", "sub", "menu" }) do
    local role = roles[layerName]
    local archive = openArchive(romFs, role.archiveSymbol, "evolution " .. layerName .. " BG")
    local paletteArchive = role.paletteArchiveSymbol == role.archiveSymbol and archive
      or openArchive(romFs, role.paletteArchiveSymbol, "evolution " .. layerName .. " palette")
    local chars = decodeChars(archive, role.characters, "evolution " .. layerName .. " characters")
    local screen = decodeScreen(archive, role.screen, "evolution " .. layerName .. " screen")
    local palette = decodePalette(paletteArchive, role.palette, "evolution " .. layerName .. " palette")
    if screen.width ~= 256 or screen.height < 192 then
      error(
        Errors.new("BATTLE_SOURCE_UNEXPECTED", "EvolutionScene BG map does not cover a 256×192 display", {
          layer = layerName,
          width = screen.width,
          height = screen.height,
        }),
        0
      )
    end
    local full = G2dRasterizer.renderScreen(chars, palette, screen, {
      asset = role.archiveSymbol,
      member = role.screen,
      role = "evolution " .. layerName,
    }, { backdrop = true })
    local rows = {}
    local rowBytes = full.width * 4
    for y = 0, 191 do
      local start = y * rowBytes + 1
      rows[#rows + 1] = full.pixels:sub(start, start + rowBytes - 1)
    end
    local raster = { width = 256, height = 192, pixels = table.concat(rows) }
    local imagePath = BattlePresentationCache.evolutionGraphicsPath(layerName)
    records[layerName] = { image = imagePath, width = raster.width, height = raster.height }
    images[layerName] = raster
    provenance[layerName] = {
      archiveSymbol = role.archiveSymbol,
      members = { characters = role.characters, screen = role.screen },
      paletteArchiveSymbol = role.paletteArchiveSymbol,
      paletteMember = role.palette,
      characterMemberHash = Hashing.sha1hex(
        decodeMember(archive, role.characters, "evolution " .. layerName .. " characters")
      ),
      screenMemberHash = Hashing.sha1hex(decodeMember(archive, role.screen, "evolution " .. layerName .. " screen")),
      paletteMemberHash = Hashing.sha1hex(
        decodeMember(paletteArchive, role.palette, "evolution " .. layerName .. " palette")
      ),
    }
  end
  local cursorSource = roles.cursor
  local cursorArchive = openArchive(romFs, cursorSource.archiveSymbol, "evolution cursor")
  local cursorCharacters = decodeChars(cursorArchive, cursorSource.characters, "evolution cursor characters")
  assert(cursorCharacters.depth == 3, "EvolutionScene cursor characters use 8bpp tiles")
  local cursorPalette = decodePalette(cursorArchive, cursorSource.palette, "evolution cursor palette")
  local cursorCellBytes = decodeMember(cursorArchive, cursorSource.cell, "evolution cursor cells")
  local cursorCells, cursorCellErr = G2dDecoder.decodeCell(cursorCellBytes, { label = "evolution cursor cells" })
  cursorCells = mustDecode(cursorCells, cursorCellErr, "evolution cursor cells", cursorSource.cell)
  local cursorMapping, cursorMappingErr =
    G2dDecoder.decodeCellMapping(cursorCellBytes, { label = "evolution cursor cells" })
  cursorMapping = mustDecode(cursorMapping, cursorMappingErr, "evolution cursor cell mapping", cursorSource.cell)
  local cursorAnimationData = decodeAnimation(cursorArchive, cursorSource.animation, "evolution cursor animation")
  local cursorAnimations = {}
  local selectedSequences = {}
  for _, animationRole in ipairs({ "idle", "select" }) do
    local sequence = cursorSource.sequences[animationRole]
    local cursorAnimation = assert(
      cursorAnimationData.anims[sequence + 1],
      "EvolutionScene cursor has its source " .. animationRole .. " animation"
    )
    assert(#cursorAnimation.frames > 0, "EvolutionScene cursor " .. animationRole .. " animation has source frames")
    local cursorFrames = {}
    for sourceFrameIndex, sourceFrame in ipairs(cursorAnimation.frames) do
      local cell = cursorCells.cells[sourceFrame.cell + 1]
      local raster
      if cell ~= nil and type(cell.objs) == "table" and #cell.objs == 0 then
        raster = { width = 1, height = 1, pixels = string.rep("\0", 4), offset = { x = 0, y = 0 } }
      else
        raster = G2dRasterizer.renderAnimationFrame(
          cursorCharacters,
          cursorPalette,
          cursorCells,
          cursorAnimation,
          sourceFrameIndex,
          {
            asset = cursorSource.archiveSymbol,
            member = cursorSource.animation,
            role = "evolution cursor " .. animationRole,
            frame = sourceFrameIndex - 1,
          },
          nil,
          cursorMapping
        )
      end
      assert(
        raster.width <= 256 and raster.height <= 192,
        "EvolutionScene cursor's composed OBJ cell fits the 256×192 display area"
      )
      local frameIndex = sourceFrameIndex - 1
      local imagePath = BattlePresentationCache.evolutionCursorFramePath(animationRole, frameIndex)
      images["cursor-" .. animationRole .. "-" .. frameIndex] = raster
      cursorFrames[#cursorFrames + 1] = {
        drawableKey = "battle:evolution-cursor:" .. animationRole .. ":" .. frameIndex,
        image = imagePath,
        width = raster.width,
        height = raster.height,
        rasterOffset = raster.offset,
        durationTicks = sourceFrame.duration,
        sourceFrame = frameIndex,
        userAttr = sourceFrame.userAttr or 0,
      }
    end
    cursorAnimations[animationRole] = {
      playMode = cursorAnimation.playMode,
      loopStartFrameIdx = cursorAnimation.loopStartFrameIdx,
      frames = cursorFrames,
    }
    selectedSequences[animationRole] = sequence
  end
  records.cursor = { animations = cursorAnimations }
  provenance.cursor = {
    archiveSymbol = cursorSource.archiveSymbol,
    members = {
      palette = cursorSource.palette,
      characters = cursorSource.characters,
      cell = cursorSource.cell,
      animation = cursorSource.animation,
    },
    sequences = selectedSequences,
    memberHashes = {
      palette = Hashing.sha1hex(decodeMember(cursorArchive, cursorSource.palette, "evolution cursor palette")),
      characters = Hashing.sha1hex(decodeMember(cursorArchive, cursorSource.characters, "evolution cursor characters")),
      cell = Hashing.sha1hex(cursorCellBytes),
      animation = Hashing.sha1hex(decodeMember(cursorArchive, cursorSource.animation, "evolution cursor animation")),
    },
  }
  local textPaletteSource = Sources.EVOLUTION_MENU_TEXT_PALETTE
  local textPaletteArchive = openArchive(romFs, textPaletteSource.archiveSymbol, "evolution menu text palette")
  local decodedTextPalette =
    decodePalette(textPaletteArchive, textPaletteSource.memberId, "evolution menu text palette")
  assert(
    #decodedTextPalette.colors >= textPaletteSource.colorCount,
    "EvolutionScene menu font palette contains its loaded 16-color bank"
  )
  local textPaletteColors = {}
  for colorIndex = 1, textPaletteSource.colorCount do
    local color = assert(decodedTextPalette.colors[colorIndex], "EvolutionScene menu text palette entry exists")
    textPaletteColors[colorIndex] = { r = color.r, g = color.g, b = color.b }
  end
  records.menuTextPalette = { colors = textPaletteColors }
  provenance.menuTextPalette = {
    archiveSymbol = textPaletteSource.archiveSymbol,
    memberId = textPaletteSource.memberId,
    destinationBank = textPaletteSource.destinationBank,
    colorCount = textPaletteSource.colorCount,
    paletteMemberHash = Hashing.sha1hex(
      decodeMember(textPaletteArchive, textPaletteSource.memberId, "evolution menu text palette")
    ),
  }
  return { records = records, images = images, provenance = provenance }
end

-- Compiles the single evolution bundle: the EvolutionScene particle set
-- with the main, sub, and menu screen rasters plus the animated cursor.
-- Requested only after an evolution need is known, never as ordinary
-- battle preparation.
---@param romFs RomFs
---@param opts { versionId: string }? compiler options
---@return { kind: string, particles: BattlePresentationCache.EvolutionParticleSet, graphics: BattlePresentationCache.EvolutionGraphics, images: table<string, { width: integer, height: integer, pixels: string }>, rasterImages: table<string, string>, provenance: table<string, unknown>, catalogIdentity: string }
function BattlePresentationCompiler.compileEvolution(romFs, opts)
  opts = opts or {}
  local versionId = opts.versionId or romFs:version()
  checkVersion(versionId)
  local particles, particlePngs, particleProvenance = BattlePresentationCompiler.compileEvolutionParticles(romFs)
  local compiled = BattlePresentationCompiler.compileEvolutionGraphics(romFs)
  local graphics = compiled.records
  local images = {}
  for _, layerName in ipairs({ "main", "sub", "menu" }) do
    images[graphics[layerName].image] =
      assert(compiled.images[layerName], "evolution graphics carry the staged " .. layerName .. " raster")
  end
  for _, animationRole in ipairs({ "idle", "select" }) do
    for _, frame in ipairs(graphics.cursor.animations[animationRole].frames) do
      local key = "cursor-" .. animationRole .. "-" .. frame.sourceFrame
      images[frame.image] = assert(compiled.images[key], "evolution graphics carry the staged cursor frame " .. key)
    end
  end
  local metadata = romFs:metadata()
  return {
    kind = "evolution",
    particles = particles,
    graphics = graphics,
    images = images,
    rasterImages = particlePngs,
    provenance = { particles = particleProvenance, graphics = compiled.provenance },
    catalogIdentity = versionId .. ":" .. metadata.sha1,
  }
end

-- Stages the compiled evolution bundle through a worker artifact: the
-- schema-valid record, exactly its owned screens, cursor frames, and
-- particle textures, and the completion marker. Returns the marker.
---@param artifact PreparedArtifact
---@param evolution { kind: string, particles: BattlePresentationCache.EvolutionParticleSet, graphics: BattlePresentationCache.EvolutionGraphics, images: table<string, { width: integer, height: integer, pixels: string }>, rasterImages: table<string, string>, catalogIdentity: string } compiled evolution bundle
---@param marker string completion marker
---@return string marker
function BattlePresentationCompiler.stageEvolution(artifact, evolution, marker)
  assert(type(marker) == "string" and marker ~= "", "evolution staging requires its marker")
  assert(type(evolution) == "table" and evolution.kind == "evolution", "evolution staging requires its bundle")
  local stage = artifact
  artifact:addOwnedRoot(BattlePresentationCache.evolutionPath())
  artifact:addOwnedRoot(BattlePresentationCache.evolutionMarkerPath())
  stage:writeLua(BattlePresentationCache.evolutionPath(), {
    schema = BattlePresentationSchema.EVOLUTION_SCHEMA,
    kind = "evolution",
    catalogIdentity = evolution.catalogIdentity,
    particles = evolution.particles,
    graphics = evolution.graphics,
  })
  local paths = {}
  for path in pairs(evolution.images) do
    paths[#paths + 1] = path
  end
  table.sort(paths)
  for _, path in ipairs(paths) do
    local raster = evolution.images[path]
    artifact:addOwnedRoot(path)
    stage:write(path, encodeImage(raster.pixels, raster.width, raster.height, path))
  end
  local rasterPaths = {}
  for path in pairs(evolution.rasterImages) do
    rasterPaths[#rasterPaths + 1] = path
  end
  table.sort(rasterPaths)
  for _, path in ipairs(rasterPaths) do
    artifact:addOwnedRoot(path)
    stage:write(path, evolution.rasterImages[path])
  end
  stage:write(BattlePresentationCache.evolutionMarkerPath(), marker)
  return marker
end

-- The content identity behind the evolution completion marker.
---@param romSha1 string
---@param evolution { particles: BattlePresentationCache.EvolutionParticleSet, graphics: BattlePresentationCache.EvolutionGraphics, images: table<string, { width: integer, height: integer, pixels: string }>, rasterImages: table<string, string> } compiled evolution bundle
---@return string marker
function BattlePresentationCompiler.evolutionMarker(romSha1, evolution)
  local imageHashes = {}
  for path, raster in pairs(evolution.images) do
    imageHashes[path] = Hashing.sha1hex(raster.pixels)
  end
  local rasterHashes = {}
  for path, raster in pairs(evolution.rasterImages) do
    rasterHashes[path] = Hashing.sha1hex(raster)
  end
  return BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      kind = "evolution",
      particles = evolution.particles,
      graphics = evolution.graphics,
      images = imageHashes,
      rasterImages = rasterHashes,
    })
  )
end

-- Compile the shared ordinary battle UI: menu compositions, health-box
-- and arrow sprites with their animations, party gauges, terrain bake
-- inputs, lower palettes per background, font/audio references, and the
-- supported scene inventory. Returns the verified manifest, the staged
-- image buffers by slice name, and the producer provenance beside it.
function BattlePresentationCompiler.compileGlobal(romFs, opts)
  opts = opts or {}
  local versionId = opts.versionId or romFs:version()
  checkVersion(versionId)
  local ok, bundle = pcall(function()
    local lower = openArchive(romFs, Sources.LOWER_NARC, "lower screen")
    local sceneArchive = openArchive(romFs, Sources.SCENE_NARC, "battle scene")
    local lowerChars = decodeChars(lower, ROLES.lowerChars, "shared lower characters")
    if lowerChars.depth ~= 3 or #lowerChars.tiles ~= 32768 then
      error(
        Errors.new("BATTLE_SOURCE_UNEXPECTED", "shared lower characters carry an unexpected tile region", {
          depth = lowerChars.depth,
          bytes = #lowerChars.tiles,
        }),
        0
      )
    end
    local lowerPalette = decodePalette(lower, ROLES.lowerPalette, "base lower palette")
    checkColorCount(lowerPalette, 256, "base lower palette")
    local lowerIdentityPalette = { colors = {} }
    for paletteIndex = 1, #lowerPalette.colors do
      lowerIdentityPalette.colors[paletteIndex] = { r = paletteIndex - 1, g = 0, b = 0 }
    end
    local hudPalette = decodePalette(sceneArchive, ROLES.hudPalette, "ordinary HUD palette")
    checkColorCount(hudPalette, 16, "ordinary HUD palette")
    local componentBytes = hudComponentBytes()
    local digitBytes = hudDigitBytes(romFs)
    local lowerObjPalette = decodePalette(sceneArchive, ROLES.lowerObjPalette, "lower OBJ palette")
    checkColorCount(lowerObjPalette, 112, "lower OBJ palette")
    local images = {}
    local rawFiles = {}
    local resourcePayloads = {}
    local resourceCatalog = {}
    ---@type BattleGlobalStaging
    local staging = { catalog = resourceCatalog, payloads = resourcePayloads }
    local menuTilemapProvenance = {}
    local function stageSlice(name, pixels, width, height)
      images[name] = { width = width, height = height, pixels = pixels }
    end
    -- Trainer pictures, ball art, and evolution presentation compile
    -- through their own selector-scoped leaf jobs; the shared core stages
    -- only genuinely shared art below.
    local shadowArchive = openArchive(romFs, Sources.POKE_SHADOW.archive, "Pokepic shadow art")
    local shadowCharacterBytes =
      decodeMember(shadowArchive, Sources.POKE_SHADOW.characterMember, "Pokepic shadow characters")
    local shadowPaletteBytes = decodeMember(shadowArchive, Sources.POKE_SHADOW.paletteMember, "Pokepic shadow palette")
    local shadowCharacters = mustDecode(
      G2dDecoder.decodeChar(shadowCharacterBytes, { label = "Pokepic shadow characters" }),
      nil,
      "Pokepic shadow characters",
      Sources.POKE_SHADOW.characterMember
    )
    local shadowPalette = mustDecode(
      G2dDecoder.decodePalette(shadowPaletteBytes, { label = "Pokepic shadow palette" }),
      nil,
      "Pokepic shadow palette",
      Sources.POKE_SHADOW.paletteMember
    )
    local shadowRaster = BattlePresentationCompiler.compileShadowImage(shadowCharacters, shadowPalette)
    stageSlice("pokepic-shadow", shadowRaster.pixels, shadowRaster.width, shadowRaster.height)
    local shadowRegions = {}
    for index, sourceRegion in ipairs(Sources.POKE_SHADOW.regions) do
      shadowRegions[index] = {
        size = sourceRegion.size,
        x = 0,
        y = (index - 1) * sourceRegion.height,
        width = sourceRegion.width,
        height = sourceRegion.height,
      }
    end
    local lowerStrip = G2dRasterizer.renderTileStrip(lowerChars, lowerPalette, 0, Sources.LOWER_USED_TILES, 0, {
      asset = Sources.LOWER_NARC,
      role = "shared lower characters",
    })
    stageSlice("lower-chars", lowerStrip.pixels, lowerStrip.width, lowerStrip.height)
    local lowerVariants, backgroundLowerPalettes = compileBackgroundLowerPalettes(lower, lowerPalette)
    -- Background variants share one staged image per distinct raster, so
    -- the backdrop every menu composes is staged once per background.
    local stagedVariants = {}
    local pulsePalette = { colors = {} }
    for index = 1, #lowerPalette.colors do
      pulsePalette.colors[index] = index == 2 and { r = 255, g = 255, b = 255 } or { r = 0, g = 0, b = 0 }
    end
    local pulseScreen = decodeScreen(lower, Sources.MENU_PULSE_SCREEN, "battle menu pulse mask")
    local pulseMaskRaster = G2dRasterizer.renderScreen(lowerChars, pulsePalette, pulseScreen, {
      asset = Sources.LOWER_NARC,
      role = "battle menu palette-entry pulse mask",
    })
    local pulseMaskRows = {}
    for offset = 1, #pulseMaskRaster.pixels, 4 do
      local red, green, blue = string.byte(pulseMaskRaster.pixels, offset, offset + 2)
      pulseMaskRows[#pulseMaskRows + 1] = red == 255 and green == 255 and blue == 255 and "\255\255\255\255"
        or "\0\0\0\0"
    end
    stageSlice("menu-pulse-mask", table.concat(pulseMaskRows), pulseMaskRaster.width, pulseMaskRaster.height)
    local pulseMaskPath = BattlePresentationCache.globalImagePath("menu-pulse-mask")
    ---@param name string staged base slice name
    ---@param screen { width: integer, height: integer, entries: table[] } decoded lower screen
    ---@param label string diagnostic role label
    ---@param baseRaster { pixels: string } raster under the shared base palette
    ---@return table<string, string>? background-keyed base image paths, nil when no background changes the raster
    ---@return table<string, string>? background-keyed touch image paths, nil when touch colors change no pixels
    local function backgroundVariants(name, screen, label, baseRaster)
      local backgrounds = nil
      local touchBackgrounds = nil
      for _, variant in ipairs(backgroundLowerPalettes) do
        local raster = G2dRasterizer.renderScreen(lowerChars, variant.palette, screen, {
          asset = Sources.LOWER_NARC,
          role = label .. " " .. variant.background .. " variant",
        })
        if raster.pixels ~= baseRaster.pixels then
          local path = stagedVariants[raster.pixels]
          if path == nil then
            local variantName = name .. "-" .. variant.background:gsub("_", "-")
            stageSlice(variantName, raster.pixels, raster.width, raster.height)
            path = BattlePresentationCache.globalImagePath(variantName)
            stagedVariants[raster.pixels] = path
          end
          backgrounds = backgrounds or {}
          backgrounds[variant.background] = path
        end
        local touchRaster = G2dRasterizer.renderScreen(lowerChars, variant.touchPalette, screen, {
          asset = Sources.LOWER_NARC,
          role = label .. " " .. variant.background .. " touch variant",
        })
        if touchRaster.pixels ~= baseRaster.pixels then
          local touchPath = stagedVariants[touchRaster.pixels]
          if touchPath == nil then
            local variantName = name .. "-touch-" .. variant.background:gsub("_", "-")
            stageSlice(variantName, touchRaster.pixels, touchRaster.width, touchRaster.height)
            touchPath = BattlePresentationCache.globalImagePath(variantName)
            stagedVariants[touchRaster.pixels] = touchPath
          end
          touchBackgrounds = touchBackgrounds or {}
          touchBackgrounds[variant.background] = touchPath
        end
      end
      return backgrounds, touchBackgrounds
    end
    local function menuPatchSourceIndices(name, patch)
      local source = assert(patch.sourceIndices, "menu patch carries its source-index raster")
      local path = BattlePresentationCache.globalSourceIndexPath(name)
      rawFiles[path] = source.pixels
      return {
        path = path,
        format = "source-index-rgba8",
        plane = "subBg",
        width = source.width,
        height = source.height,
      }
    end
    -- One menu descriptor per lower composition: the staged screen slices
    -- with the source template/priority facts where the source pins them.
    -- A cleared screen stages with its inclusive tile rectangles filled by
    -- the clear tile under palette 0, as the source's menu setup leaves it;
    -- its tilemap resource stays the source member.
    ---@param roleMembers integer[] lower-NARC screen member ids in role order
    ---@param names string[] staged image base names by screen
    ---@param label string semantic menu label for validation and metadata
    ---@param templates integer[] source template ids by screen
    ---@param priorities integer[] source priority values by screen
    ---@param planes integer[] physical BG planes by screen
    ---@param feedbackKey string key of the source menu feedback table
    ---@param cleared { screenIndex: integer, tile: integer, rects: { left: integer, top: integer, right: integer, bottom: integer }[] }?
    ---@return { image: string, screens: table<string, unknown>[] } staged menu section descriptor
    local function compileMenu(roleMembers, names, label, templates, priorities, planes, feedbackKey, cleared)
      local feedback = Sources.MENU_FEEDBACK[feedbackKey]
      local screens = {}
      for index, memberId in ipairs(roleMembers) do
        local sourceScreen = decodeScreen(lower, memberId, label .. " screen " .. index)
        checkScreenSize(sourceScreen, 256, 256, label .. " screen " .. index)
        local screen = sourceScreen
        if cleared ~= nil and cleared.screenIndex == index then
          local entries = {}
          for entryIndex, entry in ipairs(sourceScreen.entries) do
            entries[entryIndex] = entry
          end
          local columns = sourceScreen.width / 8
          for _, rect in ipairs(cleared.rects) do
            for tileY = rect.top, rect.bottom do
              for tileX = rect.left, rect.right do
                entries[tileY * columns + tileX + 1] =
                  { tile = cleared.tile, palette = 0, flipH = false, flipV = false }
              end
            end
          end
          screen = { width = sourceScreen.width, height = sourceScreen.height, entries = entries }
        end
        local raster = G2dRasterizer.renderScreen(lowerChars, lowerPalette, screen, {
          asset = Sources.LOWER_NARC,
          role = label .. " screen " .. index,
        })
        local sourceIndexRaster = G2dRasterizer.renderScreen(lowerChars, lowerIdentityPalette, screen, {
          asset = Sources.LOWER_NARC,
          role = label .. " screen " .. index .. " source indices",
        })
        assert(
          sourceIndexRaster.width == raster.width and sourceIndexRaster.height == raster.height,
          label .. " source-index map preserves its screen dimensions"
        )
        local sourceIndexPixels = {}
        for offset = 1, #raster.pixels, 4 do
          local sourceIndex = string.byte(sourceIndexRaster.pixels, offset)
          local green = string.byte(sourceIndexRaster.pixels, offset + 1)
          local blue = string.byte(sourceIndexRaster.pixels, offset + 2)
          local alpha = string.byte(sourceIndexRaster.pixels, offset + 3)
          local rasterAlpha = string.byte(raster.pixels, offset + 3)
          assert(
            sourceIndex ~= nil and green == 0 and blue == 0 and alpha == rasterAlpha,
            label .. " source-index map preserves source pixel coverage"
          )
          sourceIndexPixels[#sourceIndexPixels + 1] = string.char(alpha == 0 and 0 or sourceIndex, 0, 0, alpha)
        end
        local name = names[index]
        stageSlice(name, raster.pixels, raster.width, raster.height)
        local sourceIndexPath = BattlePresentationCache.globalSourceIndexPath(name)
        rawFiles[sourceIndexPath] = table.concat(sourceIndexPixels)
        local tilemapKey = "menu/tilemap/" .. name:sub(#"menu-" + 1):gsub("-", "/")
        local tilemapBytes = must(lower:readMember(memberId), "menu tilemap source member is absent")
        local format, geometry = describeScreen(sourceScreen)
        stageCatalogResource(staging, tilemapKey, {
          kind = "map",
          contentIdentity = Hashing.sha1hex(tilemapBytes),
          format = format,
          geometry = geometry,
        }, sourceScreen)
        menuTilemapProvenance[tilemapKey] = { archive = Sources.LOWER_NARC, memberId = memberId }
        local backgrounds, touchBackgrounds = backgroundVariants(name, screen, label .. " screen " .. index, raster)
        local entry = {
          image = BattlePresentationCache.globalImagePath(name),
          sourceIndices = {
            path = sourceIndexPath,
            format = "source-index-rgba8",
            plane = "subBg",
            width = raster.width,
            height = raster.height,
          },
          width = raster.width,
          height = raster.height,
          tilemapKey = tilemapKey,
          plane = planes[index],
          template = templates[index],
          priority = priorities[index],
          backgrounds = backgrounds,
          touchBackgrounds = touchBackgrounds,
          pulse = memberId == Sources.MENU_PULSE_SCREEN,
        }
        if feedback ~= nil and index == feedback.screenIndex then
          entry.feedback = {}
          for _, button in ipairs(feedback.buttons) do
            local states = {}
            for state, offset in pairs(feedback.states) do
              local patch = BattlePresentationCompiler.compileMenuFeedbackPatch(lowerChars, lowerPalette, screen, {
                left = button.left,
                top = button.top,
                right = button.right,
                bottom = button.bottom,
                offset = offset,
              }, lowerIdentityPalette)
              local variantName = name .. "-" .. button.id:gsub("[^%w]+", "-"):gsub("%-+$", "") .. "-" .. state
              stageSlice(variantName, patch.pixels, patch.width, patch.height)
              states[state] = {
                image = BattlePresentationCache.globalImagePath(variantName),
                x = button.left * 8,
                y = button.top * 8,
                width = patch.width,
                height = patch.height,
                sourceIndices = menuPatchSourceIndices(variantName, patch),
              }
            end
            entry.feedback[button.id] = states
          end
        end
        screens[#screens + 1] = entry
      end
      return { image = screens[1].image, screens = screens }
    end
    -- Each composition pins its sBattleMenuTemplates screen buffer ids and
    -- per-plane priorities; the fourth plane stays unused.
    local command = compileMenu(ROLES.commandScreens, {
      "menu-command-1",
      "menu-command-2",
      "menu-command-3",
    }, "command", { 1, 2, 0 }, { 2, 3, 3 }, Sources.MENU_PLANES.command, "command")
    local moves = compileMenu(
      ROLES.fightScreens,
      { "menu-fight-1", "menu-fight-2" },
      "fight",
      { 3, 0 },
      { 2, 3 },
      Sources.MENU_PLANES.moves,
      "moves"
    )
    -- Move buttons by slot: the occupied button re-rendered with each type
    -- palette in its bank (normal and pressed tilemaps), and the blank
    -- button an empty slot shows.
    do
      local buttonSource = Sources.MOVE_BUTTONS
      local typePalettes = compileMoveTypePalettes(romFs)
      local screen = decodeScreen(lower, ROLES.fightScreens[1], "fight screen 1")
      local feedback = Sources.MENU_FEEDBACK.moves
      local typeButtons = {}
      local function paletteWithBank(bank, colors)
        local merged = {}
        for index, color in ipairs(lowerPalette.colors) do
          merged[index] = color
        end
        for index = 1, 16 do
          merged[bank * 16 + index] = colors[index]
        end
        return { colors = merged }
      end
      for slot = 0, 3 do
        local button = feedback.buttons[slot + 1]
        assert(button.id == "move:" .. slot, "fight feedback lists the move buttons in slot order")
        local bank = buttonSource.firstBank + slot
        local types = {}
        local typeSourceIndices = {}
        for typeKey, palette in pairs(typePalettes) do
          local states = {}
          local indexStates = {}
          for state, offset in pairs({ normal = 0, pressed = feedback.states.pressed }) do
            local patch = BattlePresentationCompiler.compileMenuFeedbackPatch(
              lowerChars,
              paletteWithBank(bank, palette.colors),
              screen,
              { left = button.left, top = button.top, right = button.right, bottom = button.bottom, offset = offset },
              lowerIdentityPalette
            )
            local name = "menu-fight-move-" .. slot .. "-" .. typeKey .. "-" .. state
            stageSlice(name, patch.pixels, patch.width, patch.height)
            states[state] = BattlePresentationCache.globalImagePath(name)
            indexStates[state] = menuPatchSourceIndices(name, patch)
          end
          types[typeKey] = states
          typeSourceIndices[typeKey] = indexStates
        end
        local empty = buttonSource.empty[slot + 1]
        local blankBank = {}
        for index = 1, 16 do
          blankBank[index] = lowerPalette.colors[buttonSource.emptyBank * 16 + index]
        end
        local blank =
          BattlePresentationCompiler.compileMenuFeedbackPatch(lowerChars, paletteWithBank(bank, blankBank), screen, {
            left = empty.left,
            top = empty.top,
            right = empty.right,
            bottom = empty.bottom,
            offset = empty.offset,
            crop = button,
          }, lowerIdentityPalette)
        local emptyName = "menu-fight-move-" .. slot .. "-empty"
        stageSlice(emptyName, blank.pixels, blank.width, blank.height)
        typeButtons[slot + 1] = {
          x = button.left * 8,
          y = button.top * 8,
          width = blank.width,
          height = blank.height,
          types = types,
          empty = BattlePresentationCache.globalImagePath(emptyName),
          sourceIndices = {
            empty = menuPatchSourceIndices(emptyName, blank),
            types = typeSourceIndices,
          },
        }
      end
      moves.screens[1].moveButtons = typeButtons
    end
    -- The frame screen stages cleared over every target button; each hit
    -- button draws its own frame back over the cleared rectangle.
    local target = compileMenu(
      ROLES.targetScreens,
      {
        "menu-target-1",
        "menu-target-2",
        "menu-target-3",
      },
      "target",
      { 4, 5, 0 },
      { 2, 1, 3 },
      Sources.MENU_PLANES.target,
      "target",
      {
        screenIndex = Sources.TARGET_BUTTONS.frameScreenIndex,
        tile = Sources.TARGET_BUTTONS.clearTile,
        rects = Sources.TARGET_BUTTONS.empty,
      }
    )
    -- Target buttons a range leaves unhit ride the button screen; the
    -- frames of hit buttons and the link tiles between them ride the frame
    -- screen.
    do
      local buttonSource = Sources.TARGET_BUTTONS
      local buttonScreen = decodeScreen(lower, ROLES.targetScreens[buttonSource.buttonScreenIndex], "target screen 1")
      local frameScreen = decodeScreen(lower, ROLES.targetScreens[buttonSource.frameScreenIndex], "target screen 2")
      local blankBank = {}
      for index = 1, 16 do
        blankBank[index] = lowerPalette.colors[buttonSource.emptyBank * 16 + index]
      end
      local function placed(name, patch, rect)
        stageSlice(name, patch.pixels, patch.width, patch.height)
        return {
          image = BattlePresentationCache.globalImagePath(name),
          x = rect.left * 8,
          y = rect.top * 8,
          width = patch.width,
          height = patch.height,
          sourceIndices = menuPatchSourceIndices(name, patch),
        }
      end
      local empty = {}
      for _, button in ipairs(buttonSource.empty) do
        local merged = {}
        for index, color in ipairs(lowerPalette.colors) do
          merged[index] = color
        end
        for index = 1, 16 do
          merged[button.bank * 16 + index] = blankBank[index]
        end
        local patch = BattlePresentationCompiler.compileMenuFeedbackPatch(
          lowerChars,
          { colors = merged },
          buttonScreen,
          {
            left = button.left,
            top = button.top,
            right = button.right,
            bottom = button.bottom,
            offset = button.offset,
          },
          lowerIdentityPalette
        )
        empty[button.id] = placed("menu-target-empty-" .. button.id:gsub("[^%w]+", "-"), patch, button)
      end
      -- Frame patches restore the source frame screen over each button;
      -- like every menu patch they sample the scene palette through their
      -- source-index maps.
      local frames = {}
      for _, button in ipairs(buttonSource.empty) do
        local patch = BattlePresentationCompiler.compileMenuFeedbackPatch(lowerChars, lowerPalette, frameScreen, {
          left = button.left,
          top = button.top,
          right = button.right,
          bottom = button.bottom,
          offset = 0,
        }, lowerIdentityPalette)
        frames[button.id] = placed("menu-target-frame-" .. button.id:gsub("[^%w]+", "-"), patch, button)
      end
      local links = {}
      for _, link in ipairs(buttonSource.links) do
        for tileY = link.top, link.bottom do
          for tileX = link.left, link.right do
            local entry = frameScreen.entries[tileY * frameScreen.width / 8 + tileX + 1]
            assert(
              entry.tile == 0 and entry.palette == 0 and not entry.flipH and not entry.flipV,
              "target link tiles replace blank frame entries"
            )
          end
        end
        local patch = BattlePresentationCompiler.compileMenuFeedbackPatch(lowerChars, lowerPalette, frameScreen, {
          left = link.left,
          top = link.top,
          right = link.right,
          bottom = link.bottom,
          offset = buttonSource.linkTile,
        }, lowerIdentityPalette)
        links[link.id] = placed("menu-target-link-" .. link.id:gsub("[^%w]+", "-"), patch, link)
      end
      target.screens[buttonSource.buttonScreenIndex].targetButtons = { empty = empty }
      target.screens[buttonSource.frameScreenIndex].targetButtons = { frames = frames, links = links }
    end
    local twoOption = compileMenu(ROLES.twoOptionScreens, {
      "menu-two-option-1",
      "menu-two-option-2",
    }, "two-option", { 6, 0 }, { 2, 3 }, Sources.MENU_PLANES.twoOption, "twoOption")
    -- Single-battle sprites: HUD boxes through the HUD palette, the arrow
    -- and party gauges through the lower OBJ palette. Associations are
    -- never swapped.
    local subObjLowerPaletteBase = 3 * 16
    local subObjCursorPaletteBase = subObjLowerPaletteBase + #lowerObjPalette.colors
    local function compileSprite(triple, name, label, animIndex, includeHudComponents, sourcePaletteBase, sourcePlane)
      local charTiles = triple.chars.tiles
      local componentBase = nil
      local digitBase = nil
      if includeHudComponents then
        assert(triple.chars.depth == 3, "native health-box components use 4bpp characters")
        componentBase = #charTiles / 32
        digitBase = componentBase + Sources.HUD_COMPONENTS.tileCount
        charTiles = charTiles .. componentBytes .. digitBytes
      end
      local strip = G2dRasterizer.renderTileStrip(
        { depth = triple.chars.depth, tiles = charTiles },
        triple.palette,
        0,
        math.floor(#charTiles / 32),
        0,
        { asset = Sources.SCENE_NARC, role = label }
      )
      stageSlice(name, strip.pixels, strip.width, strip.height)
      local paletteColorRecords, paletteSourceWords = paletteRecords(triple.palette)
      local section = {
        image = BattlePresentationCache.globalImagePath(name),
        cells = triple.cells,
        animation = selectAnimation(triple, animIndex),
        palette = { colors = paletteColorRecords },
        componentBase = componentBase,
        componentCount = includeHudComponents and Sources.HUD_COMPONENTS.tileCount or nil,
        digitBase = digitBase,
      }
      if sourcePlane == "mainObj" then
        section.paletteSource = {
          firstSlot = sourcePaletteBase,
          words = paletteSourceWords,
        }
      end
      if sourcePaletteBase ~= nil then
        local identityPalette = { colors = {} }
        for colorIndex = 1, #triple.palette.colors do
          identityPalette.colors[colorIndex] = { r = sourcePaletteBase + colorIndex - 1, g = 0, b = 0 }
        end
        local tileBanks = {}
        for _, cell in ipairs(triple.cells) do
          for _, obj in ipairs(cell.objs) do
            if not obj.disabled then
              local tilesWide, tilesHigh = obj.width / 8, obj.height / 8
              assert(tilesWide % 1 == 0 and tilesHigh % 1 == 0, label .. " OAM sprites use complete tiles")
              for tileIndex = obj.tile, obj.tile + tilesWide * tilesHigh - 1 do
                local previousBank = tileBanks[tileIndex]
                if previousBank ~= nil and previousBank ~= obj.palette then
                  error(
                    Errors.new("BATTLE_SOURCE_UNEXPECTED", label .. " reuses a source tile across OBJ palette banks", {
                      tile = tileIndex,
                      firstPalette = previousBank,
                      nextPalette = obj.palette,
                    }),
                    0
                  )
                end
                tileBanks[tileIndex] = obj.palette
              end
            end
          end
        end
        local indexTiles = {}
        local indexCharacters = { depth = triple.chars.depth, tiles = charTiles }
        local tileCount = math.floor(#indexCharacters.tiles / 32)
        for tileIndex = 0, tileCount - 1 do
          local tile = G2dRasterizer.renderTileStrip(
            indexCharacters,
            identityPalette,
            tileIndex,
            1,
            tileBanks[tileIndex] or 0,
            { asset = Sources.SCENE_NARC, role = label .. " source indices" }
          )
          indexTiles[#indexTiles + 1] = tile.pixels
        end
        local sourceIndexPixels = table.concat(indexTiles)
        assert(
          #sourceIndexPixels == #strip.pixels and strip.width == tileCount * 8 and strip.height == 8,
          label .. " source-index atlas preserves the source image extent"
        )
        local sourceIndexPath = BattlePresentationCache.globalSourceIndexPath(name)
        rawFiles[sourceIndexPath] = sourceIndexPixels
        section.sourceIndices = {
          path = sourceIndexPath,
          format = "source-index-rgba8",
          plane = sourcePlane or "subObj",
          width = strip.width,
          height = strip.height,
        }
      end
      return section
    end
    local playerTriple = decodeTriple(sceneArchive, ROLES.playerHud, hudPalette, "player HUD", true)
    local enemyTriple = decodeTriple(sceneArchive, ROLES.enemyHud, hudPalette, "enemy HUD", true)
    local playerDoubleLeftTriple =
      decodeTriple(sceneArchive, ROLES.playerHudDoubleLeft, hudPalette, "player left doubled HUD", true)
    local playerDoubleRightTriple =
      decodeTriple(sceneArchive, ROLES.playerHudDoubleRight, hudPalette, "player right doubled HUD", true)
    local enemyDoubleLeftTriple =
      decodeTriple(sceneArchive, ROLES.enemyHudDoubleLeft, hudPalette, "enemy left doubled HUD", true)
    local enemyDoubleRightTriple =
      decodeTriple(sceneArchive, ROLES.enemyHudDoubleRight, hudPalette, "enemy right doubled HUD", true)
    local arrowTriple = decodeTriple(sceneArchive, ROLES.arrow, lowerObjPalette, "player arrow", true)
    checkArrow(arrowTriple)
    -- The safari ball-counter bar rides its own palette bank: retail
    -- loads member81 for the type-6 bar sprite (tag 20008) beside the
    -- two ordinary member71 loads.
    local safariHudPalette = decodePalette(sceneArchive, ROLES.safariHudPalette, "safari HUD palette")
    checkColorCount(safariHudPalette, 16, "safari HUD palette")
    local safariTriple = decodeTriple(sceneArchive, ROLES.safariHud, safariHudPalette, "safari HUD", true)
    local safariHud = compileSprite(
      safariTriple,
      "hud-safari-chars",
      "safari HUD",
      nil,
      false,
      Sources.MAIN_OBJ_PALETTE_BASE.safariHud,
      "mainObj"
    )
    -- The thrown bait and mud sprites stage beside the ball-counter bar
    -- as non-item global records through the shared projectile compiler.
    local safariProjectiles = {}
    for _, projectileKey in ipairs({ "bait", "mud" }) do
      safariProjectiles[projectileKey] = BattlePresentationCompiler.compileSafariProjectileRecord(
        sceneArchive,
        Sources.SAFARI_PROJECTILES[projectileKey],
        projectileKey,
        stageSlice
      )
    end
    local playerHud = compileSprite(
      playerTriple,
      "hud-player-chars",
      "player HUD",
      nil,
      true,
      Sources.MAIN_OBJ_PALETTE_BASE.hud,
      "mainObj"
    )
    local enemyHud = compileSprite(
      enemyTriple,
      "hud-enemy-chars",
      "enemy HUD",
      nil,
      true,
      Sources.MAIN_OBJ_PALETTE_BASE.hud,
      "mainObj"
    )
    -- Doubled health boxes ride the same HUD palette association as the
    -- single-battle boxes, never the lower OBJ palette. Each family
    -- keeps its staged strip, source cells, animation, and palette
    -- behind one semantic slot key.
    local doublesHud = {
      playerLeft = compileSprite(
        playerDoubleLeftTriple,
        "hud-doubles-player-left-chars",
        "player left doubled HUD",
        nil,
        true,
        Sources.MAIN_OBJ_PALETTE_BASE.hud,
        "mainObj"
      ),
      playerRight = compileSprite(
        playerDoubleRightTriple,
        "hud-doubles-player-right-chars",
        "player right doubled HUD",
        nil,
        true,
        Sources.MAIN_OBJ_PALETTE_BASE.hud,
        "mainObj"
      ),
      enemyLeft = compileSprite(
        enemyDoubleLeftTriple,
        "hud-doubles-enemy-left-chars",
        "enemy left doubled HUD",
        nil,
        true,
        Sources.MAIN_OBJ_PALETTE_BASE.hud,
        "mainObj"
      ),
      enemyRight = compileSprite(
        enemyDoubleRightTriple,
        "hud-doubles-enemy-right-chars",
        "enemy right doubled HUD",
        nil,
        true,
        Sources.MAIN_OBJ_PALETTE_BASE.hud,
        "mainObj"
      ),
    }
    local arrow = compileSprite(arrowTriple, "arrow-chars", "player arrow")
    local cursorPalette = decodePalette(sceneArchive, ROLES.cursorPalette, "keypad cursor palette")
    checkColorCount(cursorPalette, 16, "keypad cursor palette")
    local cursorTriple = decodeTriple(sceneArchive, ROLES.cursor, cursorPalette, "keypad cursor")
    if #cursorTriple.anims < 4 then
      error(
        Errors.new("BATTLE_SOURCE_UNEXPECTED", "keypad cursor has fewer than four corner animations", {
          animations = #cursorTriple.anims,
        }),
        0
      )
    end
    local cursor = compileSprite(cursorTriple, "cursor-chars", "keypad cursor", 1, nil, subObjCursorPaletteBase)
    cursor.animations = {}
    for index, animation in ipairs(cursorTriple.anims) do
      cursor.animations[index] = summarizeAnimation(animation)
    end
    local partyGauges = {}
    for familyIndex, family in ipairs(ROLES.gauges) do
      local triple = decodeTriple(sceneArchive, family, lowerObjPalette, "party gauges " .. familyIndex)
      local section = compileSprite(
        triple,
        "gauges-" .. (familyIndex - 1) .. "-chars",
        "party gauges " .. familyIndex,
        1,
        nil,
        subObjLowerPaletteBase
      )
      local animations = {}
      for _, anim in ipairs(triple.anims) do
        animations[#animations + 1] = summarizeAnimation(anim)
      end
      section.animations = animations
      partyGauges[#partyGauges + 1] = section
    end
    local type0Cells = decodeCells(sceneArchive, ROLES.terrainCells0, "terrain type-0 cells")
    local type0Anim = decodeAnimation(sceneArchive, ROLES.terrainAnim0, "terrain type-0 animation")
    local type1Cells = decodeCells(sceneArchive, ROLES.terrainCells1, "terrain type-1 cells")
    local type1Anim = decodeAnimation(sceneArchive, ROLES.terrainAnim1, "terrain type-1 animation")
    -- Keep narration bound to its own decoded FontID resource. The field-font
    -- producer stages every text-printer font role used by battle separately.
    local narrationFont = FieldFontCache.defPath(Sources.BATTLE_FONT_ID)
    local textPalettes = compileTextPalettes(romFs)
    local messages = compileBattleMessages(romFs, staging)
    local messageEntries = messages.entries
    local messageRoutes = messages.routes
    local dynamicMessageRoutes = messages.dynamicRoutes
    local normalizedMessageSourceRoutes = messages.sourceRoutes

    local menuModeRules = {}
    for mode, rule in pairs(Sources.MENU_MODE_RULES) do
      local labels = {}
      for slot, key in pairs(rule.labels) do
        labels[slot] = key
      end
      menuModeRules[mode] = { labels = labels, dynamicFields = copyStrings(rule.dynamicFields) }
    end

    local menuLayouts = {}
    local menuLayoutProvenance = {}
    local function compileMenuLayoutResource(layoutKey, slot, source, archive)
      local bytes = must(archive:readMember(source.memberId), "menu layout source member is absent")
      local pathSlot = slot:gsub("%u", function(letter)
        return "-" .. letter:lower()
      end)
      local resourceKey = "menu/layout/" .. layoutKey .. "/" .. pathSlot
      local label = "menu layout " .. layoutKey .. " " .. slot
      if CATALOG_RESOURCE_CODECS[source.kind] == nil then
        error(
          Errors.new("BATTLE_RESOURCE_KIND_UNKNOWN", "menu layout resource has no decoder", {
            resource = resourceKey,
            kind = source.kind,
          }),
          0
        )
      end
      local decoded, format, geometry = decodeCatalogResource(archive, source.memberId, source.kind, label)
      stageCatalogResource(staging, resourceKey, {
        kind = source.kind,
        contentIdentity = Hashing.sha1hex(bytes),
        format = format,
        geometry = geometry,
      }, decoded)
      menuLayoutProvenance[resourceKey] = {
        archive = source.archive,
        memberId = source.memberId,
      }
      return resourceKey, decoded
    end

    local frontierSources = Sources.MENU_LAYOUT_RESOURCES.frontier
    local frontierCharacterKey, frontierCharacterSource =
      compileMenuLayoutResource("frontier", "character", frontierSources.character, lower)
    local frontierCharacter = requireMenuCharacters(frontierCharacterSource)
    local frontierPaletteKey, frontierPaletteSource =
      compileMenuLayoutResource("frontier", "palette", frontierSources.palette, lower)
    local frontierPalette = requireMenuPalette(frontierPaletteSource)
    local frontierTilemapKey, frontierTilemapSource =
      compileMenuLayoutResource("frontier", "tilemap", frontierSources.tilemap, lower)
    local frontierTilemap = requireMenuScreen(frontierTilemapSource)
    checkScreenSize(frontierTilemap, 256, 256, "Frontier lower-screen menu")
    local frontierRaster = G2dRasterizer.renderScreen(frontierCharacter, frontierPalette, frontierTilemap, {
      asset = Sources.LOWER_NARC,
      role = "Frontier lower-screen menu",
    })
    stageSlice("menu-frontier-layout", frontierRaster.pixels, frontierRaster.width, frontierRaster.height)
    menuLayouts.frontier = {
      image = BattlePresentationCache.globalImagePath("menu-frontier-layout"),
      character = frontierCharacterKey,
      palette = frontierPaletteKey,
      tilemap = frontierTilemapKey,
    }
    menuLayouts.frontier.touchPalette =
      compileMenuLayoutResource("frontier", "touchPalette", frontierSources.touchPalette, lower)

    local vsRecorderSource = Sources.MENU_LAYOUT_RESOURCES.vsRecorder.tilemap
    local vsRecorderTilemapKey, vsRecorderTilemapSource =
      compileMenuLayoutResource("vs-recorder", "tilemap", vsRecorderSource, lower)
    local vsRecorderTilemap = requireMenuScreen(vsRecorderTilemapSource)
    checkScreenSize(vsRecorderTilemap, 256, 256, "VS Recorder lower-screen menu")
    local vsRecorderRaster = G2dRasterizer.renderScreen(lowerChars, lowerPalette, vsRecorderTilemap, {
      asset = Sources.LOWER_NARC,
      role = "VS Recorder lower-screen menu",
    })
    stageSlice("menu-vs-recorder-layout", vsRecorderRaster.pixels, vsRecorderRaster.width, vsRecorderRaster.height)
    menuLayouts.vsRecorder = {
      image = BattlePresentationCache.globalImagePath("menu-vs-recorder-layout"),
      tilemap = vsRecorderTilemapKey,
    }

    local bugContestResources = {}
    local bugContestSceneArchive = openArchive(romFs, Sources.SCENE_NARC, "battle scene")
    for slot, source in pairs(Sources.MENU_LAYOUT_RESOURCES.bugContest) do
      local archive = source.archive == Sources.SCENE_NARC and bugContestSceneArchive or lower
      bugContestResources[slot] = compileMenuLayoutResource("bug-contest", slot, source, archive)
    end
    -- Bug-contest net/sport-ball sprites (BattleInput_CreateBugContestGraphics
    -- from NARC_a_0_0_8 members 343/72/344/345): each source sequence is a
    -- single cell frame, so the producer stages that frame's raster beside
    -- the decoded catalog records and the renderer paints it at the sprite
    -- anchor plus the cell offset.
    local bugContestSources = Sources.MENU_LAYOUT_RESOURCES.bugContest
    local bugContestChars =
      decodeChars(bugContestSceneArchive, bugContestSources.character.memberId, "bug contest characters")
    local bugContestPalette =
      decodePalette(bugContestSceneArchive, bugContestSources.palette.memberId, "bug contest palette")
    local bugContestCells = decodeCells(bugContestSceneArchive, bugContestSources.cell.memberId, "bug contest cells")
    local bugContestCellBytes =
      decodeMember(bugContestSceneArchive, bugContestSources.cell.memberId, "bug contest cells")
    local bugContestMapping, bugContestMappingErr =
      G2dDecoder.decodeCellMapping(bugContestCellBytes, { label = "bug contest cells" })
    bugContestMapping =
      mustDecode(bugContestMapping, bugContestMappingErr, "bug contest cells", bugContestSources.cell.memberId)
    local bugContestAnims =
      decodeAnimation(bugContestSceneArchive, bugContestSources.animation.memberId, "bug contest animation")
    local bugContestSpriteSlices = { bugNet = "menu-bug-contest-bug-net", sportBall = "menu-bug-contest-sport-ball" }
    local bugContestSprites = {}
    for role, sliceName in pairs(bugContestSpriteSlices) do
      local spriteSource = Sources.BUG_CONTEST_SPRITES[role]
      local spriteAnim = assert(
        bugContestAnims.anims[spriteSource.animation + 1],
        "bug contest " .. role .. " stages its source sequence"
      )
      assert(#spriteAnim.frames == 1, "bug contest " .. role .. " sequence carries its single source frame")
      local raster = G2dRasterizer.renderAnimationFrame(
        bugContestChars,
        bugContestPalette,
        bugContestCells,
        spriteAnim,
        1,
        { asset = Sources.SCENE_NARC, role = "bug contest " .. role },
        nil,
        bugContestMapping
      )
      stageSlice(sliceName, raster.pixels, raster.width, raster.height)
      bugContestSprites[role] = {
        x = spriteSource.x,
        y = spriteSource.y,
        palette = spriteSource.palette,
        animation = spriteSource.animation,
        image = BattlePresentationCache.globalImagePath(sliceName),
        width = raster.width,
        height = raster.height,
        offset = { x = raster.offset.x, y = raster.offset.y },
      }
    end
    menuLayouts.bugContest = {
      character = bugContestResources.character,
      palette = bugContestResources.palette,
      cell = bugContestResources.cell,
      animation = bugContestResources.animation,
      sprites = bugContestSprites,
    }

    -- Retail battle-bag screen (battle_bag_menu.c
    -- BattleBagMenu_LoadBgGraphics): staged page slices plus the
    -- transcribed overlay-8 tables for the renderer to composite.
    local bagScreens, bagProvenanceEntry = BattlePresentationCompiler.compileBagScreens(romFs, stageSlice)

    -- Retail battle-party screen (battle_party_menu.c
    -- BattlePartyMenu_LoadBgGraphics): staged page slices plus the
    -- transcribed window/hitbox/button-rect/cursor-box tables and the
    -- button face inventory for the renderer to composite.
    local partyScreens, partyProvenanceEntry = BattlePresentationCompiler.compilePartyScreens(romFs, stageSlice)

    local pictureAttributes, pictureSelectors = compilePictureAttributes(romFs)
    local pictureMotionSpecies, pictureMotionPrograms = BattlePresentationCompiler.stagePictureMotions(romFs)

    local menuSelectors = {}
    local menuSelectorProvenance = {}
    for routeKey, route in pairs(Sources.MENU_ROUTES) do
      menuSelectors[routeKey] =
        { screenGroup = route.screenGroup, textSet = route.textSet, mode = route.mode, phase = route.phase }
      menuSelectorProvenance[routeKey] = route.sourceSelector
    end
    local menuRuntimeContexts = {}
    for contextKey, route in pairs(Sources.MENU_RUNTIME_CONTEXTS) do
      menuRuntimeContexts[contextKey] =
        { inputs = copyStrings(route.inputs), assetRoles = copyStrings(route.assetRoles) }
    end
    local menuContexts = {}
    for key, sourceContext in pairs(Sources.MENU_CONTEXTS) do
      menuContexts[key] = copyMenuContext(sourceContext)
    end
    menuContexts.frontier.input = "frontierBattle"
    local menuTextSets = compileMenuTextSets()
    local menuRoutes = {}
    for routeKey, route in pairs(Sources.MENU_ROUTES) do
      local textSet = assert(menuTextSets[route.textSet], "menu text set is source-defined")
      menuRoutes[routeKey] = normalizeMenuRoute(route, textSet, menuLayouts, resourceCatalog)
    end

    local transition = compileTransitionResources(romFs, staging)
    local transitionMessageRoutes =
      compileTransitionMessageRoutes(messages.transitionNameKey, transition.sourceResources)
    local transitionInternalResources = compileTransitionInternalResources(transition.sourceResources)
    local transitionRoutes = compileTransitionRoutes(transition.sourceResources)
    local transitionSelection = compileTransitionSelection()
    local transitionCatalogKeys = sortedSetValues(transition.keySet)
    local transitionCoverage = transitionRouteCoverage(transitionRoutes, resourceCatalog, messageEntries)

    local introMusic = compileIntroMusic()

    local sourceMessageRouteKeys = {}
    for sourceName, sourceRoute in pairs(Sources.MESSAGE_SOURCE_ROUTES) do
      sourceMessageRouteKeys[sourceName] = sourceRoute.key
    end
    local semanticRoots = Sources.listSemanticRoots()
    local rootFailures = closeSemanticRoots({
      resourceCatalog = resourceCatalog,
      messageEntries = messageEntries,
      messageRoutes = messageRoutes,
      dynamicMessageRoutes = dynamicMessageRoutes,
      normalizedMessageSourceRoutes = normalizedMessageSourceRoutes,
      sourceMessageRouteKeys = sourceMessageRouteKeys,
      menuRoutes = menuRoutes,
      transitionMessageRoutes = transitionMessageRoutes,
      transitionRoutes = transitionRoutes,
    }, semanticRoots, transitionCoverage)

    local transitionSelectorFamilies = {}
    for selector, family in pairs(Sources.TRANSITION_SELECTOR_FAMILIES) do
      transitionSelectorFamilies[selector] = family
    end

    local imageManifest = {}
    for name, image in pairs(images) do
      imageManifest[BattlePresentationCache.globalImagePath(name)] = { width = image.width, height = image.height }
    end
    local menuLayers, menuLayerIndices = menuLayoutLayers()
    local partialManifest = {
      schema = BattlePresentationSchema.MANIFEST_SCHEMA,
      version = { id = versionId, language = assert(MonSources.versionLanguages[versionId]) },
      catalogIdentity = versionId .. ":" .. romFs:metadata().sha1,
      -- Only a fully compiled bundle proves its dump-backed roles: the
      -- incomplete-job gate below never stages a partial manifest, so a
      -- staged manifest always carries its verification.
      verified = true,
      scenes = BattlePresentationCache.sceneInventory(),
      battlefield = { slots = battlefieldSlots() },
      layouts = {
        menu = {
          width = Sources.MENU_LAYOUT.width,
          height = Sources.MENU_LAYOUT.height,
          tilemapWidth = Sources.MENU_LAYOUT.tilemapWidth,
          tilemapHeight = Sources.MENU_LAYOUT.tilemapHeight,
          layers = menuLayers,
        },
      },
      safariProjectiles = safariProjectiles,
      hud = {
        player = playerHud,
        safari = safariHud,
        enemy = enemyHud,
        doubles = doublesHud,
        arrow = arrow,
        cursor = cursor,
        partyGauges = partyGauges,
        patchSpans = Sources.HUD_PATCH_SPANS,
        terrain = {
          type0 = { cells = type0Cells.cells, animation = selectAnimation({ anims = type0Anim.anims }) },
          type1 = { cells = type1Cells.cells, animation = selectAnimation({ anims = type1Anim.anims }) },
        },
        roles = {
          player = "hud/player",
          safari = "hud/safari",
          enemy = "hud/enemy",
          playerLeft = "hud/doubles/player-left",
          playerRight = "hud/doubles/player-right",
          enemyLeft = "hud/doubles/enemy-left",
          enemyRight = "hud/doubles/enemy-right",
          arrow = "hud/arrow",
          cursor = "hud/cursor",
          gauges = { "hud/gauge/health", "hud/gauge/experience" },
        },
        selectors = {
          single = { player = "player", opponent = "enemy" },
          double = {
            playerLeft = "playerLeft",
            playerRight = "playerRight",
            enemyLeft = "enemyLeft",
            enemyRight = "enemyRight",
          },
        },
      },
      pictures = {
        attributes = pictureAttributes,
        selectors = pictureSelectors,
        motion = { species = pictureMotionSpecies, programs = pictureMotionPrograms },
        shadow = {
          image = BattlePresentationCache.globalImagePath("pokepic-shadow"),
          width = shadowRaster.width,
          height = shadowRaster.height,
          regions = shadowRegions,
        },
      },
      menus = {
        images = imageManifest,
        layouts = menuLayouts,
        routes = menuRoutes,
        command = command,
        moves = moves,
        target = target,
        twoOption = twoOption,
        lower = {
          image = BattlePresentationCache.globalImagePath("lower-chars"),
          pulseMask = pulseMaskPath,
          palette = { colors = paletteRecords(lowerPalette) },
          variants = lowerVariants,
        },
        roles = {
          command = "menu/command",
          moves = "menu/moves",
          target = "menu/target",
          twoOption = "menu/two-option",
        },
        selectors = menuSelectors,
        modeRules = menuModeRules,
        runLabelSelector = { cancel = "label/cancel", ordinary = "label/run" },
        runtimeContexts = menuRuntimeContexts,
        contexts = menuContexts,
      },
      bag = bagScreens,
      party = partyScreens,
      messages = {
        roles = {
          narration = { font = narrationFont, palette = textPalettes.narration },
          trainerNarration = { font = narrationFont, palette = textPalettes.narration },
          hud = { font = FieldFontCache.defPath(Sources.HUD_MESSAGE_FONT_ID), palette = textPalettes.hud },
          menu = { font = FieldFontCache.defPath(Sources.MENU_TEXT_FONT_ID), palette = textPalettes.menu },
          -- Bag window text draws through the menu and hud font roles
          -- while its colors ride this window palette. Party wrapper
          -- rows use the same two font roles while their colors ride the
          -- transcribed party window bank.
          bag = { font = FieldFontCache.defPath(Sources.MENU_TEXT_FONT_ID), palette = textPalettes.bag },
          party = { font = FieldFontCache.defPath(Sources.MENU_TEXT_FONT_ID), palette = textPalettes.party },
          bugContest = { font = FieldFontCache.defPath(Sources.BUG_CONTEST_FONT_ID) },
          recorderFeedback = { font = FieldFontCache.defPath(Sources.RECORDER_FEEDBACK_FONT_ID) },
        },
        entries = messageEntries,
        routes = messageRoutes,
        banks = messages.banks,
        dynamicRoutes = dynamicMessageRoutes,
        placeholderBanks = messages.placeholderBanks,
        sourceRoutes = normalizedMessageSourceRoutes,
        placeholders = messages.placeholderSchemas,
        tagSchemas = messages.tagSchemas,
        tagInputs = messages.tagInputs,
        templateInputs = messages.templateInputs,
        templateExpansion = { input = Sources.MESSAGE_TEMPLATE_EXPANSION.input },
      },
      transitions = {
        selectors = {
          trainerEncounter = { inputs = { "trainerClass", "battleType" }, resolved = false },
          wildEncounter = { inputs = { "wildSpecies", "battleType" }, resolved = false },
          setupFallback = {
            inputs = { "battleType", "terrain", "timeOfDay" },
            terrainOffset = Sources.TRANSITION_FALLBACK.terrainOffset,
            offsetTimes = Sources.TRANSITION_FALLBACK.offsetTimes,
            trainerOffset = Sources.TRANSITION_FALLBACK.trainerOffset,
            resolved = false,
          },
        },
        resourceSets = transition.resourceSets,
        resources = transitionCatalogKeys,
        messageRoutes = transitionMessageRoutes,
        internalResources = transitionInternalResources,
        routes = transitionRoutes,
        selection = transitionSelection,
      },
      audioRoles = {
        wild = Sources.AUDIO_ROLES.wild,
        trainer = Sources.AUDIO_ROLES.trainer,
        rival = Sources.AUDIO_ROLES.rival,
        select = Sources.AUDIO_ROLES.select,
        gymLeader = Sources.AUDIO_ROLES.gymLeader,
        rocket = Sources.AUDIO_ROLES.rocket,
        suicune = Sources.AUDIO_ROLES.suicune,
        entei = Sources.AUDIO_ROLES.entei,
        raikou = Sources.AUDIO_ROLES.raikou,
        champion = Sources.AUDIO_ROLES.champion,
        kantoWild = Sources.AUDIO_ROLES.kantoWild,
        kantoTrainer = Sources.AUDIO_ROLES.kantoTrainer,
        kantoGymLeader = Sources.AUDIO_ROLES.kantoGymLeader,
        cries = "species",
        introMusic = introMusic,
      },
      resources = resourceCatalog,
      coverage = transitionCoverage,
    }
    local blockers = coverageBlockers(rootFailures, semanticRoots, transitionCoverage)
    local provenance = {
      source = Sources.provenance,
      rom = { version = versionId, sha1 = romFs:metadata().sha1 },
      roles = provenanceRoles(),
      menuSelectors = menuSelectorProvenance,
      menuMessageIds = messages.provenance,
      messageBanks = messages.bankProvenance,
      messageSourceResources = Sources.MESSAGE_SOURCE_ROUTES,
      trainerMessageTables = messages.trainerTableProvenance,
      recorderFeedbackFlags = Sources.RECORDER_FEEDBACK_SOURCE_FLAGS,
      recorderFeedbackUnreachableFlags = Sources.RECORDER_FEEDBACK_UNREACHABLE_FLAGS,
      frontierTrainerMessageRoute = Sources.FRONTIER_TRAINER_MESSAGE_ROUTE,
      transitionMessage = messages.transitionMessageProvenance,
      evolutionMessages = messages.evolutionProvenance,
      transitionMessageRoutes = Sources.TRANSITION_MESSAGE_SOURCE_ROUTES,
      messageDependencies = messages.dependencies,
      transitionResources = transition.provenance,
      wildCellGridOrders = {
        file = "asm/encounter_effect_wild_data.s",
        symbols = {
          rows = "gWildEffectCellGridRows",
          rowsReverse = "gWildEffectCellGridRowsReverse",
          diagonalsA = "gWildEffectCellGridDiagonalsA",
          diagonalsB = "gWildEffectCellGridDiagonalsB",
        },
      },
      transitionSelectorFamilies = transitionSelectorFamilies,
      transitionSelectorRoutes = Sources.TRANSITION_SELECTOR_ROUTES,
      transitionPreselection = Sources.TRANSITION_PRESELECTION,
      transitionSourceResources = transition.sourceResources,
      transitionResourceMembers = transition.resourceMembers,
      transitionParticleMembers = transition.particleMembers,
      menuTilemaps = menuTilemapProvenance,
      menuLayouts = menuLayoutProvenance,
      menuLayerIndices = menuLayerIndices,
      bag = bagProvenanceEntry,
      party = partyProvenanceEntry,
      hudComponents = {
        source = Sources.HUD_COMPONENTS.source,
        contentIdentity = Hashing.sha1hex(componentBytes),
      },
      pokepicShadow = {
        source = {
          archive = Sources.POKE_SHADOW.archive,
          characterMember = Sources.POKE_SHADOW.characterMember,
          paletteMember = Sources.POKE_SHADOW.paletteMember,
          file = "src/pokepic.c",
          symbol = "PokepicManager_Create / PokepicManager_BufferPlttData / sPokepicShadowUVParams",
        },
        characterIdentity = Hashing.sha1hex(shadowCharacterBytes),
        paletteIdentity = Hashing.sha1hex(shadowPaletteBytes),
      },
      introMusicSources = Sources.INTRO_MUSIC,
    }
    return {
      manifest = partialManifest,
      images = images,
      rawFiles = rawFiles,
      rasterImages = {},
      resourcePayloads = resourcePayloads,
      provenance = provenance,
      blockers = blockers,
    }
  end)
  if not ok then
    return nil, structuredFailure(bundle)
  end
  if #bundle.blockers > 0 then
    return nil,
      Errors.new(
        "BATTLE_MANIFEST_INCOMPLETE",
        "source-backed battle presentation sections are available, but semantic root coverage closure remains unresolved",
        {
          version = versionId,
          blockers = bundle.blockers,
          partialCatalog = bundle.manifest,
          images = bundle.images,
          resourcePayloads = bundle.resourcePayloads,
          provenance = bundle.provenance,
        }
      )
  end
  return bundle
end

---@param bytes string
---@return integer[] 1-based byte array
local function byteArray(bytes)
  local values = {}
  for start = 1, #bytes, 4096 do
    local stop = math.min(start + 4095, #bytes)
    local chunk = { string.byte(bytes, start, stop) }
    for _, value in ipairs(chunk) do
      values[#values + 1] = value
    end
  end
  return values
end

---@param cells string 0x1000 terrain 4bpp bytes
---@param position integer 0-based byte position
---@return integer byte value
local function cellByte(cells, position)
  local value = string.byte(cells, position + 1)
  return must(value, "terrain cells end before their documented extent")
end

-- Bake terrain type-1 over destination tiles x=16..31, y=20..27. The left
-- 64-pixel chunk reads objY * 0x100 + objX * 0x20 + i / 2; the right chunk
-- adds 0x700 and keeps objX in 8..15. A zero nibble leaves the destination
-- unchanged; any other nibble writes nibble + 0x70.
---@param dest integer[] destination 8bpp bytes
---@param cells string terrain 4bpp bytes
local function bakeType1(dest, cells)
  for bgY = 20, 27 do
    for bgX = 16, 31 do
      local objX, objY = bgX - 16, bgY - 20
      local base = 0
      if objX >= 8 then
        base = 0x700
      end
      for i = 0, 63 do
        local byte = cellByte(cells, base + objY * 0x100 + objX * 0x20 + math.floor(i / 2))
        local nibble = byte % 16
        if i % 2 == 1 then
          nibble = math.floor(byte / 16)
        end
        if nibble ~= 0 then
          dest[bgY * 0x800 + bgX * 0x40 + i + 1] = nibble + 0x70
        end
      end
    end
  end
end

-- Bake terrain type-0: the first 0x800 unpacked pixels at byte offset
-- 0x9800, then the remainder over tiles x=0..23, y=28..31 reading
-- 0x400 + floor(objX / 8) * 0x400 + (objX % 8) * 0x20 + objY * 0x100 + i / 2.
---@param dest integer[] destination 8bpp bytes
---@param cells string terrain 4bpp bytes
local function bakeType0(dest, cells)
  for k = 0, 0x7FF do
    local byte = cellByte(cells, math.floor(k / 2))
    local nibble = byte % 16
    if k % 2 == 1 then
      nibble = math.floor(byte / 16)
    end
    if nibble ~= 0 then
      dest[0x9800 + k + 1] = nibble + 0x70
    end
  end
  for bgY = 28, 31 do
    for bgX = 0, 23 do
      local objX, objY = bgX, bgY - 28
      local base = 0x400 + math.floor(objX / 8) * 0x400
      for i = 0, 63 do
        local byte = cellByte(cells, base + (objX % 8) * 0x20 + objY * 0x100 + math.floor(i / 2))
        local nibble = byte % 16
        if i % 2 == 1 then
          nibble = math.floor(byte / 16)
        end
        if nibble ~= 0 then
          dest[bgY * 0x800 + bgX * 0x40 + i + 1] = nibble + 0x70
        end
      end
    end
  end
end

-- Compile the two terrain particle sets the retail encounter animation
-- plays for one scene terrain: the emitter records, plus every texture as a
-- staged raster keyed by its cache path. The member emitter counts are the
-- retail per-member counts the encounter task creates.
---@param romFs RomFs
---@param sceneKey string semantic scene key
---@param terrain string scene terrain key
---@return BattlePresentationCache.EncounterParticleSet[] sets
---@return table<string, string> images raster bytes by cache path
---@return { archiveSymbol: string, sets: { member: integer, particleMemberHash: string }[] } provenance
local function compileEncounterParticles(romFs, sceneKey, terrain)
  local archiveSymbol = Sources.ENCOUNTER_PARTICLES.archiveSymbol
  local archive = openArchive(romFs, archiveSymbol, "encounter particles")
  local sets, images, provenanceSets = {}, {}, {}
  for setIndex, source in ipairs(Sources.encounterParticleSets(terrain)) do
    local label = terrain .. " encounter particles " .. setIndex
    local bytes = decodeMember(archive, source.member, label)
    local function texturePath(textureId)
      return BattlePresentationCache.sceneParticleTexturePath(sceneKey, setIndex, textureId)
    end
    local compiled, compileErr = SplEmitterCompiler.compile(bytes, {
      emitterCount = source.emitterCount,
      texturePath = texturePath,
    })
    if compiled == nil then
      error(
        Errors.new("BATTLE_PARTICLES_INVALID", label .. " failed to compile", {
          label = label,
          memberId = source.member,
          cause = tostring(compileErr),
        }),
        0
      )
    end
    local textures = {}
    for _, texture in ipairs(compiled.particles.textures) do
      textures[#textures + 1] = {
        id = texture.id,
        format = texture.format,
        width = texture.width,
        height = texture.height,
        image = texture.image,
        sampler = texture.sampler,
        alphaUsage = texture.alphaUsage,
      }
    end
    sets[setIndex] = {
      startTick = BattlePresentationSchema.ENCOUNTER_START_TICKS[setIndex],
      emitters = compiled.particles.emitters,
      textures = textures,
    }
    for path, raster in pairs(compiled.files) do
      images[path] = raster
    end
    provenanceSets[setIndex] = {
      member = source.member,
      particleMemberHash = compiled.dependencies.particleMemberHash,
    }
  end
  return sets, images, { archiveSymbol = archiveSymbol, sets = provenanceSets }
end

-- Compile the exact requested persistent scene: the background base with
-- its time-variant palette, the terrain bake, and the common screen
-- rasterized over the result. Returns the source-canvas record with its
-- composed RGBA image; callers stage the record with its raster.
---@param romFs RomFs
---@param opts? { versionId?: string }
---@param sceneKey string semantic scene key
---@return BattlePresentationCompiler.SceneRecord|nil scene
---@return unknown|nil reason
function BattlePresentationCompiler.compileScene(romFs, opts, sceneKey)
  opts = opts or {}
  local versionId = opts.versionId or romFs:version()
  checkVersion(versionId)
  local parsed = Sources.parseSceneKey(sceneKey)
  if parsed == nil then
    return nil,
      Errors.new("BATTLE_SCENE_UNKNOWN", "unknown battle scene key: " .. tostring(sceneKey), {
        sceneKey = sceneKey,
      })
  end
  local ok, scene = pcall(function()
    local backgroundId = must(Sources.backgroundId(parsed.background), "scene background has no identity")
    local terrain = must(Sources.TERRAIN[parsed.terrain], "scene terrain has no recipe")
    local variant = must(Sources.paletteVariant(parsed.background, parsed.time), "scene time has no variant")
    local lower = openArchive(romFs, Sources.LOWER_NARC, "persistent backdrop")
    local sceneArchive = openArchive(romFs, Sources.SCENE_NARC, "persistent terrain")
    local baseChars =
      decodeChars(lower, Sources.baseCharMember(backgroundId), parsed.background .. " base characters", {
        label = parsed.background .. " base characters",
        allowRetailTail = true,
      })
    if baseChars.depth ~= 4 or #baseChars.tiles ~= 65536 then
      error(
        Errors.new("BATTLE_SOURCE_UNEXPECTED", parsed.background .. " base carries an unexpected tile region", {
          depth = baseChars.depth,
          bytes = #baseChars.tiles,
        }),
        0
      )
    end
    local basePalette =
      decodePalette(lower, Sources.basePaletteMember(backgroundId, variant), parsed.background .. " base palette")
    checkColorCount(basePalette, 256, parsed.background .. " base palette")
    local subBgPalette = decodePalette(lower, ROLES.lowerPalette, "base lower SUB_BG palette")
    checkColorCount(subBgPalette, 256, "base lower SUB_BG palette")
    local subBgBase =
      decodePalette(lower, Sources.lowerBasePaletteMember(backgroundId), parsed.background .. " lower SUB_BG base bank")
    -- A source base bank carries sixteen or thirty-two colors; only the
    -- first sixteen load over the shared lower SUB_BG palette.
    checkMinimumColorCount(subBgBase, 16, parsed.background .. " lower SUB_BG base bank")
    for index = 1, 16 do
      subBgPalette.colors[index] = subBgBase.colors[index]
    end
    -- Indoor and special backgrounds keep palette variant zero: the day
    -- terrain member regardless of the requested time.
    local terrainMember = must(terrain[parsed.time], "scene time has no terrain member")
    if not Sources.isOutdoor(parsed.background) then
      terrainMember = terrain.day
    end
    local terrainPalette = decodePalette(sceneArchive, terrainMember, parsed.terrain .. " terrain palette")
    checkColorCount(terrainPalette, 16, parsed.terrain .. " terrain palette")
    local lowerObjPalette = decodePalette(sceneArchive, ROLES.lowerObjPalette, "lower SUB_OBJ palette")
    checkColorCount(lowerObjPalette, 112, "lower SUB_OBJ palette")
    local cursorPalette = decodePalette(sceneArchive, ROLES.cursorPalette, "keypad cursor SUB_OBJ palette")
    checkColorCount(cursorPalette, 16, "keypad cursor SUB_OBJ palette")
    local hudPalette = decodePalette(sceneArchive, ROLES.hudPalette, "MAIN_OBJ HUD palette")
    checkColorCount(hudPalette, 16, "MAIN_OBJ HUD palette")
    local safariPaletteForScene = decodePalette(sceneArchive, ROLES.safariHudPalette, "MAIN_OBJ safari HUD palette")
    checkColorCount(safariPaletteForScene, 16, "MAIN_OBJ safari HUD palette")
    local lowerObjBase = 3 * 16
    local cursorBase = lowerObjBase + #lowerObjPalette.colors
    local subObjOpaque = {}
    local initialDisplayedSubObj = {}
    for index, word in ipairs(paletteWords(lowerObjPalette)) do
      local slot = lowerObjBase + index - 1
      subObjOpaque[slot + 1] = word
      initialDisplayedSubObj[slot + 1] = word
    end
    for index, word in ipairs(paletteWords(cursorPalette)) do
      local slot = cursorBase + index - 1
      subObjOpaque[slot + 1] = word
      initialDisplayedSubObj[slot + 1] = word
    end
    local type0 = decodeChars(sceneArchive, terrain.type0, parsed.terrain .. " type-0 cells")
    local type1 = decodeChars(sceneArchive, terrain.type1, parsed.terrain .. " type-1 cells")
    for _, sized in ipairs({ { type0, "type-0" }, { type1, "type-1" } }) do
      if sized[1].depth ~= 3 or #sized[1].tiles ~= 4096 then
        error(
          Errors.new(
            "BATTLE_SOURCE_UNEXPECTED",
            parsed.terrain .. " " .. sized[2] .. " cells carry an unexpected region",
            {
              depth = sized[1].depth,
              bytes = #sized[1].tiles,
            }
          ),
          0
        )
      end
    end
    local screen = decodeScreen(lower, ROLES.backdropScreen, "persistent backdrop screen")
    checkScreenSize(
      screen,
      BattlePresentationCompiler.CANVAS_WIDTH,
      BattlePresentationCompiler.CANVAS_HEIGHT,
      "persistent backdrop screen"
    )
    local dest = byteArray(baseChars.tiles)
    bakeType1(dest, type1.tiles)
    bakeType0(dest, type0.tiles)
    local combined = {}
    for _, color in ipairs(basePalette.colors) do
      combined[#combined + 1] = { r = color.r, g = color.g, b = color.b }
    end
    for index, color in ipairs(terrainPalette.colors) do
      combined[0x70 + index] = { r = color.r, g = color.g, b = color.b }
    end
    local introRaster = G2dRasterizer.renderScreen(
      { depth = 4, tiles = baseChars.tiles },
      { colors = combined },
      screen,
      { asset = Sources.LOWER_NARC, role = "battle intro BG3 " .. sceneKey },
      { transparentZero = false }
    )
    local terrainSprites = {}
    local terrainSpritePixels = {}
    local terrainSpriteSourceIndexPixels = {}
    local terrainSpriteSourceIndexSafariPixels = {}
    ---@type ("player"|"foe")[]
    local terrainSides = { "player", "foe" }
    for _, side in ipairs(terrainSides) do
      local characterMember = assert(
        side == "player" and terrain.playerChar or terrain.foeChar,
        "scene terrain sprite has a source character member"
      )
      local cellMember = side == "player" and ROLES.terrainCells0 or ROLES.terrainCells1
      local animationMember = side == "player" and ROLES.terrainAnim0 or ROLES.terrainAnim1
      local label = parsed.terrain .. " " .. side .. " terrain OBJ"
      local charData = decodeChars(sceneArchive, characterMember, label .. " characters")
      local cellBytes = decodeMember(sceneArchive, cellMember, label .. " cells")
      local cellData, cellErr = G2dDecoder.decodeCell(cellBytes, { label = label .. " cells" })
      cellData = mustDecode(cellData, cellErr, label .. " cells", cellMember)
      local mapping, mappingErr = G2dDecoder.decodeCellMapping(cellBytes, { label = label .. " cells" })
      mapping = mustDecode(mapping, mappingErr, label .. " cell mapping", cellMember)
      local animationData = decodeAnimation(sceneArchive, animationMember, label .. " animation")
      local animation = assert(animationData.anims[1], label .. " has its source animation")
      local spriteRaster = G2dRasterizer.renderAnimationFrame(
        charData,
        { colors = terrainPalette.colors },
        cellData,
        animation,
        1,
        { asset = Sources.SCENE_NARC, member = animationMember, role = label },
        nil,
        mapping
      )
      local identityPalette = { colors = {} }
      for paletteIndex = 1, #terrainPalette.colors do
        identityPalette.colors[paletteIndex] = {
          r = Sources.MAIN_OBJ_PALETTE_BASE.terrain + paletteIndex - 1,
          g = 0,
          b = 0,
        }
      end
      local sourceIndexRaster = G2dRasterizer.renderAnimationFrame(
        charData,
        identityPalette,
        cellData,
        animation,
        1,
        { asset = Sources.SCENE_NARC, member = animationMember, role = label .. " source indices" },
        nil,
        mapping
      )
      assert(
        sourceIndexRaster.width == spriteRaster.width and sourceIndexRaster.height == spriteRaster.height,
        "source-index terrain raster matches its RGBA composition"
      )
      local sourceIndexPixels = {}
      for offset = 1, #sourceIndexRaster.pixels, 4 do
        local red = string.byte(sourceIndexRaster.pixels, offset)
        local green = string.byte(sourceIndexRaster.pixels, offset + 1)
        local blue = string.byte(sourceIndexRaster.pixels, offset + 2)
        local alpha = string.byte(sourceIndexRaster.pixels, offset + 3)
        assert(red ~= nil and green == 0 and blue == 0 and alpha ~= nil, "identity raster emits source indices")
        local sourceIndex = alpha == 0 and 0 or red
        sourceIndexPixels[#sourceIndexPixels + 1] = string.char(sourceIndex, 0, 0, alpha)
      end
      local sourceIndexPath = BattlePresentationCache.sceneTerrainSourceIndexPath(sceneKey, side)
      local spriteImagePath = BattlePresentationCache.sceneTerrainSpritePath(sceneKey, side)
      terrainSpritePixels[side] = spriteRaster.pixels
      terrainSpriteSourceIndexPixels[side] = table.concat(sourceIndexPixels)
      -- A safari launch loads the member81 bank before the terrain
      -- palette, so the terrain indices start one bank later there;
      -- stage that physical variant beside the ordinary map.
      local safariTerrainSlot = Sources.MAIN_OBJ_PALETTE_BASE.safariHud + 16
      local safariVariantPath =
        BattlePresentationCache.sceneTerrainSourceIndexVariantPath(sceneKey, side, safariTerrainSlot)
      terrainSpriteSourceIndexSafariPixels[side] = sourceIndexPixelsAtBase(
        terrainSpriteSourceIndexPixels[side],
        Sources.MAIN_OBJ_PALETTE_BASE.terrain,
        safariTerrainSlot
      )
      terrainSprites[side] = {
        image = spriteImagePath,
        width = spriteRaster.width,
        height = spriteRaster.height,
        origin = spriteRaster.offset,
        sourceIndices = {
          path = sourceIndexPath,
          format = "source-index-rgba8",
          plane = "mainObj",
          width = spriteRaster.width,
          height = spriteRaster.height,
          variants = {
            ["slot:" .. tostring(safariTerrainSlot)] = { path = safariVariantPath, firstSlot = safariTerrainSlot },
          },
        },
      }
    end
    local encounterParticles, encounterParticleImages, encounterProvenance =
      compileEncounterParticles(romFs, sceneKey, parsed.terrain)
    local raster = G2dRasterizer.renderScreen({ depth = 4, tiles = concatChars(dest) }, { colors = combined }, screen, {
      asset = Sources.LOWER_NARC,
      role = "persistent scene " .. sceneKey,
    }, { transparentZero = false })
    local sceneStem = sceneKey:gsub("/", "-")
    local paletteSelection = Sources.isOutdoor(parsed.background) and parsed.time or "fixed-day"
    local layer = {
      key = "background",
      backing = { width = 512, height = 256, mapWidth = 64, mapHeight = 32 },
      viewport = { x = 0, y = 0, width = 256, height = 192 },
      scroll = { x = 0, y = 0 },
      characters = {
        key = "battle-scene/" .. sceneStem .. "/background/characters",
        path = BattlePresentationCache.sceneCharactersPath(sceneKey),
        format = "indexed8",
      },
      baseCharacters = {
        key = "battle-scene/" .. sceneStem .. "/intro/characters",
        path = BattlePresentationCache.sceneIntroCharactersPath(sceneKey),
        format = "indexed8",
      },
      map = {
        key = "battle-scene/" .. sceneStem .. "/background/map",
        path = BattlePresentationCache.sceneMapPath(sceneKey),
        format = "tilemap",
      },
      palette = {
        key = "battle-scene/" .. sceneStem .. "/background/palette",
        path = BattlePresentationCache.scenePalettePath(sceneKey),
        format = "rgb888",
      },
    }
    local record = {
      schema = BattlePresentationSchema.SCENE_SCHEMA,
      key = sceneKey,
      background = parsed.background,
      terrain = parsed.terrain,
      time = parsed.time,
      canvasWidth = raster.width,
      canvasHeight = raster.height,
      viewport = { x = 0, y = 0, width = 256, height = 192 },
      layers = { layer },
      introLayer = {
        image = BattlePresentationCache.sceneIntroImagePath(sceneKey),
        width = introRaster.width,
        height = introRaster.height,
      },
      terrainSprites = terrainSprites,
      paletteSource = {
        key = "battle-scene/" .. sceneStem .. "/native-palettes",
        path = BattlePresentationCache.scenePaletteSourcePath(sceneKey),
        format = "native-encounter-palettes-v1",
      },
      encounterParticles = encounterParticles,
      layerPayloads = {
        {
          characters = concatChars(dest),
          baseCharacters = baseChars.tiles,
          map = { width = screen.width, height = screen.height, entries = screen.entries },
          palette = { colors = combined },
        },
      },
      buildMetadata = {
        background = {
          archiveSymbol = Sources.LOWER_NARC,
          id = backgroundId,
          charactersMember = Sources.baseCharMember(backgroundId),
        },
        terrain = {
          archiveSymbol = Sources.SCENE_NARC,
          paletteMember = terrainMember,
          type0Member = terrain.type0,
          type1Member = terrain.type1,
          playerCharacterMember = terrain.playerChar,
          foeCharacterMember = terrain.foeChar,
          playerCellMember = ROLES.terrainCells0,
          playerAnimationMember = ROLES.terrainAnim0,
          foeCellMember = ROLES.terrainCells1,
          foeAnimationMember = ROLES.terrainAnim1,
        },
        palette = {
          archiveSymbol = Sources.LOWER_NARC,
          member = Sources.basePaletteMember(backgroundId, variant),
          variant = variant,
          selection = paletteSelection,
        },
        screen = { archiveSymbol = Sources.LOWER_NARC, member = ROLES.backdropScreen },
        encounterParticles = encounterProvenance,
      },
      image = raster.pixels,
      introImage = introRaster.pixels,
      terrainSpritePixels = terrainSpritePixels,
      terrainSpriteSourceIndexPixels = terrainSpriteSourceIndexPixels,
      terrainSpriteSourceIndexSafariPixels = terrainSpriteSourceIndexSafariPixels,
      paletteSourcePayload = {
        mainBg = paletteWords({ colors = combined }),
        mainObjSources = {
          hud = { firstSlot = Sources.MAIN_OBJ_PALETTE_BASE.hud, words = paletteWords(hudPalette) },
          hudAuxiliary = {
            firstSlot = Sources.MAIN_OBJ_PALETTE_BASE.hudAuxiliary,
            words = paletteWords(hudPalette),
          },
          -- The safari bank candidate: safari launches upload it at
          -- its slot in place of the ordinary terrain run, shifting
          -- the terrain words one bank later (see the variant above).
          safariHud = {
            firstSlot = Sources.MAIN_OBJ_PALETTE_BASE.safariHud,
            words = paletteWords(safariPaletteForScene),
          },
          terrain = { firstSlot = Sources.MAIN_OBJ_PALETTE_BASE.terrain, words = paletteWords(terrainPalette) },
        },
        subBgOpaque = paletteWords(subBgPalette),
        subObjOpaque = subObjOpaque,
        initialDisplayed = {
          subBg = paletteWords(subBgPalette),
          subObj = initialDisplayedSubObj,
        },
        terrainObj = paletteRecords(terrainPalette),
      },
      encounterParticleImages = encounterParticleImages,
      imagePath = BattlePresentationCache.sceneImagePath(sceneKey),
    }
    local sceneOk, sceneErr = pcall(BattlePresentationSchema.assertScene, {
      schema = record.schema,
      key = record.key,
      background = record.background,
      terrain = record.terrain,
      time = record.time,
      canvasWidth = record.canvasWidth,
      canvasHeight = record.canvasHeight,
      viewport = record.viewport,
      layers = record.layers,
      imagePath = record.imagePath,
      introLayer = record.introLayer,
      terrainSprites = record.terrainSprites,
      paletteSource = record.paletteSource,
      encounterParticles = record.encounterParticles,
    })
    if not sceneOk then
      error(
        Errors.new("BATTLE_SCENE_INVALID", "composed battle scene failed its own schema", {
          cause = tostring(sceneErr),
        }),
        0
      )
    end
    return record
  end)
  if not ok then
    if Errors.is(scene) then
      return nil, scene
    end
    error(scene, 0)
  end
  return scene
end

-- Stage one compiled global bundle through a worker artifact: the verified
-- manifest, the producer provenance, every staged slice raster, and the
-- completion marker. Returns the marker.
---@param artifact PreparedArtifact
---@param bundle { manifest: table<string, unknown>, images: table<string, { width: integer, height: integer, pixels: string }>, rawFiles: table<string, string>, rasterImages: table<string, string>, resourcePayloads: table<string, table<string, unknown>>, provenance: table<string, unknown> } compileGlobal bundle
---@param marker string completion marker
---@return string marker
function BattlePresentationCompiler.stageGlobal(artifact, bundle, marker)
  assert(type(marker) == "string" and marker ~= "", "global staging requires its marker")
  local stage = artifact
  artifact:addOwnedRoot(BattlePresentationCache.manifestPath())
  artifact:addOwnedRoot(BattlePresentationCache.provenancePath())
  artifact:addOwnedRoot(BattlePresentationCache.markerPath())
  stage:writeLua(BattlePresentationCache.manifestPath(), bundle.manifest)
  stage:writeLua(BattlePresentationCache.provenancePath(), bundle.provenance)
  local names = {}
  for name in pairs(bundle.images) do
    names[#names + 1] = name
  end
  table.sort(names)
  for _, name in ipairs(names) do
    local image = bundle.images[name]
    local path = BattlePresentationCache.globalImagePath(name)
    artifact:addOwnedRoot(path)
    stage:write(path, encodeImage(image.pixels, image.width, image.height, name))
  end
  local rasterPaths = {}
  for path in pairs(bundle.rasterImages) do
    rasterPaths[#rasterPaths + 1] = path
  end
  table.sort(rasterPaths)
  for _, path in ipairs(rasterPaths) do
    artifact:addOwnedRoot(path)
    stage:write(path, bundle.rasterImages[path])
  end
  local rawPaths = {}
  for path in pairs(bundle.rawFiles) do
    rawPaths[#rawPaths + 1] = path
  end
  table.sort(rawPaths)
  for _, path in ipairs(rawPaths) do
    artifact:addOwnedRoot(path)
    stage:write(path, bundle.rawFiles[path])
  end
  local resourcePaths = {}
  for path in pairs(bundle.resourcePayloads) do
    resourcePaths[#resourcePaths + 1] = path
  end
  table.sort(resourcePaths)
  for _, path in ipairs(resourcePaths) do
    artifact:addOwnedRoot(path)
    stage:writeLua(path, bundle.resourcePayloads[path])
  end
  stage:write(BattlePresentationCache.markerPath(), marker)
  return marker
end

-- The content identity behind the global completion marker: the verified
-- manifest plus every staged image, raw map, and decoded resource payload.
---@param romSha1 string
---@param bundle { manifest: table<string, unknown>, images: table<string, { width: integer, height: integer, pixels: string }>, rawFiles: table<string, string>, rasterImages: table<string, string>, resourcePayloads: table<string, table<string, unknown>>, provenance: table<string, unknown> } compileGlobal bundle
---@return string marker
function BattlePresentationCompiler.globalMarker(romSha1, bundle)
  local imageHashes = {}
  for name, image in pairs(bundle.images) do
    imageHashes[name] = Hashing.sha1hex(image.pixels)
  end
  local rasterHashes = {}
  for path, raster in pairs(bundle.rasterImages) do
    rasterHashes[path] = Hashing.sha1hex(raster)
  end
  local rawHashes = {}
  for path, bytes in pairs(bundle.rawFiles) do
    rawHashes[path] = Hashing.sha1hex(bytes)
  end
  local resourceHashes = {}
  for path, payload in pairs(bundle.resourcePayloads) do
    resourceHashes[path] = Hashing.hashLua(payload)
  end
  return BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      manifest = bundle.manifest,
      images = imageHashes,
      rasterImages = rasterHashes,
      rawFiles = rawHashes,
      resources = resourceHashes,
    })
  )
end

-- Stage one composed scene through a worker artifact: the schema-valid
-- record without its pixels, the staged scene raster, and the completion
-- marker. Returns the marker.
---@param artifact PreparedArtifact
---@param scene BattlePresentationCompiler.SceneRecord compileScene record
---@param marker string completion marker
---@return string marker
function BattlePresentationCompiler.stageScene(artifact, scene, marker)
  assert(type(marker) == "string" and marker ~= "", "scene staging requires its marker")
  local stage = artifact
  artifact:addOwnedRoot(BattlePresentationCache.scenePath(scene.key))
  artifact:addOwnedRoot(BattlePresentationCache.sceneImagePath(scene.key))
  artifact:addOwnedRoot(scene.introLayer.image)
  for _, sprite in pairs(scene.terrainSprites) do
    artifact:addOwnedRoot(sprite.image)
    artifact:addOwnedRoot(sprite.sourceIndices.path)
    local variants = sprite.sourceIndices.variants
    if type(variants) == "table" then
      for _, variant in pairs(variants) do
        artifact:addOwnedRoot(variant.path)
      end
    end
  end
  artifact:addOwnedRoot(scene.paletteSource.path)
  local particlePaths = {}
  for path in pairs(scene.encounterParticleImages) do
    particlePaths[#particlePaths + 1] = path
  end
  table.sort(particlePaths)
  for _, path in ipairs(particlePaths) do
    artifact:addOwnedRoot(path)
  end
  artifact:addOwnedRoot(scene.layers[1].characters.path)
  artifact:addOwnedRoot(scene.layers[1].baseCharacters.path)
  artifact:addOwnedRoot(scene.layers[1].map.path)
  artifact:addOwnedRoot(scene.layers[1].palette.path)
  artifact:addOwnedRoot(BattlePresentationCache.sceneProvenancePath(scene.key))
  artifact:addOwnedRoot(BattlePresentationCache.sceneMarkerPath(scene.key))
  stage:writeLua(BattlePresentationCache.scenePath(scene.key), {
    schema = scene.schema,
    key = scene.key,
    background = scene.background,
    terrain = scene.terrain,
    time = scene.time,
    canvasWidth = scene.canvasWidth,
    canvasHeight = scene.canvasHeight,
    viewport = scene.viewport,
    layers = scene.layers,
    imagePath = scene.imagePath,
    introLayer = scene.introLayer,
    terrainSprites = scene.terrainSprites,
    paletteSource = scene.paletteSource,
    encounterParticles = scene.encounterParticles,
  })
  local payload = assert(scene.layerPayloads[1], "the scene carries its BG3 payload")
  stage:write(scene.layers[1].characters.path, payload.characters)
  stage:write(
    scene.layers[1].baseCharacters.path,
    assert(payload.baseCharacters, "the scene carries its unbaked intro characters")
  )
  stage:writeLua(scene.layers[1].map.path, payload.map)
  stage:writeLua(scene.layers[1].palette.path, payload.palette)
  stage:writeLua(scene.paletteSource.path, scene.paletteSourcePayload)
  stage:writeLua(BattlePresentationCache.sceneProvenancePath(scene.key), scene.buildMetadata)
  stage:write(
    BattlePresentationCache.sceneImagePath(scene.key),
    encodeImage(scene.image, scene.canvasWidth, scene.canvasHeight, scene.key)
  )
  stage:write(
    scene.introLayer.image,
    encodeImage(scene.introImage, scene.introLayer.width, scene.introLayer.height, scene.key .. " intro")
  )
  for side, sprite in pairs(scene.terrainSprites) do
    stage:write(
      sprite.image,
      encodeImage(scene.terrainSpritePixels[side], sprite.width, sprite.height, scene.key .. " terrain " .. side)
    )
    local indexPixels = assert(
      scene.terrainSpriteSourceIndexPixels[side],
      scene.key .. " terrain " .. side .. " source-index raster exists"
    )
    if #indexPixels ~= sprite.width * sprite.height * 4 then
      error(
        Errors.new("BATTLE_IMAGE_INVALID", scene.key .. " terrain source-index raster has an invalid extent", {
          sceneKey = scene.key,
          path = sprite.sourceIndices.path,
          bytes = #indexPixels,
          expected = sprite.width * sprite.height * 4,
        }),
        0
      )
    end
    stage:write(sprite.sourceIndices.path, indexPixels)
    local safariPixels = scene.terrainSpriteSourceIndexSafariPixels
    local variants = sprite.sourceIndices.variants
    if type(safariPixels) == "table" and type(variants) == "table" then
      local safariBytes = safariPixels[side]
      if safariBytes ~= nil then
        if #safariBytes ~= sprite.width * sprite.height * 4 then
          error(
            Errors.new(
              "BATTLE_IMAGE_INVALID",
              scene.key .. " terrain safari source-index raster has an invalid extent",
              {
                sceneKey = scene.key,
                expected = sprite.width * sprite.height * 4,
              }
            ),
            0
          )
        end
        for _, variant in pairs(variants) do
          stage:write(variant.path, safariBytes)
        end
      end
    end
  end
  for _, path in ipairs(particlePaths) do
    stage:write(path, scene.encounterParticleImages[path])
  end
  stage:write(BattlePresentationCache.sceneMarkerPath(scene.key), marker)
  return marker
end

-- The content identity behind one scene completion marker.
---@param romSha1 string
---@param scene BattlePresentationCompiler.SceneRecord compileScene record
---@return string marker
function BattlePresentationCompiler.sceneMarker(romSha1, scene)
  local particleImageHashes = {}
  for path, raster in pairs(scene.encounterParticleImages) do
    particleImageHashes[path] = Hashing.sha1hex(raster)
  end
  return BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      key = scene.key,
      canvasWidth = scene.canvasWidth,
      canvasHeight = scene.canvasHeight,
      viewport = scene.viewport,
      layers = scene.layers,
      introLayer = scene.introLayer,
      terrainSprites = scene.terrainSprites,
      paletteSource = scene.paletteSource,
      encounterParticles = scene.encounterParticles,
      encounterParticleImages = particleImageHashes,
      image = Hashing.sha1hex(scene.image),
      introImage = Hashing.sha1hex(scene.introImage),
      terrainSpritePixels = {
        player = Hashing.sha1hex(scene.terrainSpritePixels.player),
        foe = Hashing.sha1hex(scene.terrainSpritePixels.foe),
      },
      terrainSpriteSourceIndexPixels = {
        player = Hashing.sha1hex(scene.terrainSpriteSourceIndexPixels.player),
        foe = Hashing.sha1hex(scene.terrainSpriteSourceIndexPixels.foe),
      },
      terrainSpriteSourceIndexSafariPixels = {
        player = scene.terrainSpriteSourceIndexSafariPixels ~= nil
            and scene.terrainSpriteSourceIndexSafariPixels.player ~= nil
            and Hashing.sha1hex(scene.terrainSpriteSourceIndexSafariPixels.player)
          or nil,
        foe = scene.terrainSpriteSourceIndexSafariPixels ~= nil
            and scene.terrainSpriteSourceIndexSafariPixels.foe ~= nil
            and Hashing.sha1hex(scene.terrainSpriteSourceIndexSafariPixels.foe)
          or nil,
      },
      paletteSourcePayload = scene.paletteSourcePayload,
      layerPayloads = {
        {
          characters = Hashing.sha1hex(scene.layerPayloads[1].characters),
          baseCharacters = Hashing.sha1hex(scene.layerPayloads[1].baseCharacters),
          map = scene.layerPayloads[1].map,
          palette = scene.layerPayloads[1].palette,
        },
      },
      buildMetadata = scene.buildMetadata,
    })
  )
end

-- Mutable staging owned by one compileEffect call: the resolved semantic
-- resources and their payloads, the recorded source inputs, opened
-- archives, managed-sprite bookkeeping, and decoded particle archives.
---@class BattleEffectStaging
---@field romFs RomFs
---@field effectKey string
---@field sources table<string, unknown> BattleAnimationSources
---@field resolvedResources table<string, { kind: string, contentIdentity: string, payload: string }>
---@field resourcePayloads table<string, unknown>
---@field sourceInputs table[]
---@field resolvedSourceInputs table[]
---@field archives table<string, Narc>
---@field managedSpriteResources table<integer, table<string, table<integer, string>>>
---@field managedSpriteCapacities table<integer, { multiCell: boolean, multiAnimation: boolean }>
---@field pendingCharacterRasters table<string, table<string, unknown>>
---@field particleByBattler table<integer, string>
---@field decodedParticleResources table<string, { bytes: string, compiled: table<string, unknown>, source: table<string, unknown> }>

---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] source operands
---@param message string failure message
---@return Errors.Error unresolved source-input failure
local function sourceInputError(state, role, operands, message)
  return Errors.new("BATTLE_EFFECT_SOURCE_UNRESOLVED", message, {
    effectKey = state.effectKey,
    provenance = { role = role, operands = operands },
  })
end

---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] source operands
---@param selections table<string, table<string, unknown>> physical source selections by slot
---@param normalized table<string, unknown> semantic resolution record
local function recordSourceInput(state, role, operands, selections, normalized)
  state.sourceInputs[#state.sourceInputs + 1] = { role = role, operands = operands, selections = selections }
  state.resolvedSourceInputs[#state.resolvedSourceInputs + 1] = normalized
end

---@param state BattleEffectStaging
---@param archiveSymbol string
---@param label string diagnostic role
---@return Narc archive opened once per effect
local function effectArchive(state, archiveSymbol, label)
  local archive = state.archives[archiveSymbol]
  if archive == nil then
    archive = openArchive(state.romFs, archiveSymbol, label)
    state.archives[archiveSymbol] = archive
  end
  return archive
end

-- Stages one content-addressed effect resource. Re-staging the same key
-- must carry the same kind, identity, and payload.
---@param state BattleEffectStaging
---@param resourceKey string semantic resource key
---@param kind string resource kind
---@param contentIdentity string SHA-1 content identity
---@param payload unknown decoded payload
local function addEffectResource(state, resourceKey, kind, contentIdentity, payload)
  assert(type(resourceKey) == "string" and resourceKey ~= "", "effect resources use semantic keys")
  assert(type(contentIdentity) == "string" and #contentIdentity == 40, "effect resources use SHA-1 identities")
  local payloadPath = BattlePresentationCache.globalResourcePath("effect/content/" .. contentIdentity)
  local previous = state.resolvedResources[resourceKey]
  if previous ~= nil then
    assert(
      previous.kind == kind and previous.contentIdentity == contentIdentity,
      "semantic resource identity is stable"
    )
    assert(
      Hashing.hashLua(state.resourcePayloads[previous.payload]) == Hashing.hashLua(payload),
      "equal resources share payloads"
    )
    return
  end
  state.resolvedResources[resourceKey] = { kind = kind, contentIdentity = contentIdentity, payload = payloadPath }
  state.resourcePayloads[payloadPath] = payload
end

---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] manager index, unused, then six capacities
---@return table<string, unknown> empty resolution
local function resolveManagerCapacities(state, role, operands)
  if #operands ~= 8 then
    error(sourceInputError(state, role, operands, "sprite manager capacity frame is invalid"), 0)
  end
  local managerIndex = operands[1]
  local capacities = {}
  for index = 3, 8 do
    local capacity = operands[index]
    if type(capacity) ~= "number" or capacity < 0 or capacity > 0x7fffffff or capacity % 1 ~= 0 then
      error(
        Errors.new("BATTLE_EFFECT_SOURCE_UNRESOLVED", "sprite manager capacity is invalid", {
          effectKey = state.effectKey,
          provenance = { role = role, operands = operands, capacityIndex = index },
        }),
        0
      )
    end
    capacities[index - 2] = capacity
  end
  if state.managedSpriteCapacities[managerIndex] ~= nil then
    error(sourceInputError(state, role, operands, "sprite manager slot is initialized more than once"), 0)
  end
  local hasMultiResourceManagers = capacities[5] > 0 and capacities[6] > 0
  state.managedSpriteCapacities[managerIndex] = {
    multiCell = hasMultiResourceManagers,
    multiAnimation = hasMultiResourceManagers,
  }
  recordSourceInput(state, role, operands, {}, {
    role = role,
    managerIndex = managerIndex,
    multiCellEnabled = hasMultiResourceManagers,
    multiAnimationEnabled = hasMultiResourceManagers,
  })
  return {}
end

---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] manager index
---@return table<string, unknown> empty resolution
local function resolveManagerDisposal(state, role, operands)
  if #operands ~= 1 then
    error(sourceInputError(state, role, operands, "sprite manager disposal frame is invalid"), 0)
  end
  state.managedSpriteCapacities[operands[1]] = nil
  state.managedSpriteResources[operands[1]] = nil
  recordSourceInput(state, role, operands, {}, { role = role, managerIndex = operands[1], disposed = true })
  return {}
end

-- Compiles one particle member into emitter records plus its textures staged
-- as raw RGBA keyed by their semantic texture resource key. Source-undefined
-- vocabulary fails at compile with source context through the existing
-- malformed-boundary errors: the corpus gate proves no valid reviewed
-- feature needs a staged marker, so none is produced.
---@param state BattleEffectStaging
---@param bytes string raw SPL member bytes
---@param source { archiveSymbol: string, memberId: integer } selected particle source
---@return table<string, unknown> compiled particle set
local function compileParticleMember(state, bytes, source)
  local compiled, compileErr = SplEmitterCompiler.compile(bytes, { embedPixels = true })
  if compiled == nil then
    error(
      Errors.new("BATTLE_EFFECT_SOURCE_UNRESOLVED", "particle member uses vocabulary the replay does not reproduce", {
        effectKey = state.effectKey,
        provenance = { archiveSymbol = source.archiveSymbol, memberId = source.memberId },
        cause = tostring(compileErr),
      }),
      0
    )
  end
  return compiled
end

-- Reads the emitter placement table the battle emitter callbacks index:
-- every emitter kind's world position of each battler position under each
-- particle perspective type. Kind 0 is the first vector of each
-- perspective pair; higher kinds follow at twice the kind index.
---@param state BattleEffectStaging
---@return table<string, table<string, number>[]> placements by battler position, perspective 0 first
local function readEmitterPlacements(state)
  local source = state.sources.EMITTER_PLACEMENTS
  local bytes, info = state.romFs:readOverlay(source.cpu, source.overlayId)
  if bytes == nil then
    error(info, 0)
  end
  assert(info ~= nil, "overlay reads describe their image")
  local base = source.address - info.ramAddress --[[@as integer]]
  local rowBytes = source.vectorsPerBattlerType * source.vectorBytes
  if base < 0 or base + source.battlerTypeCount * rowBytes > #bytes then
    error(Errors.new("BATTLE_SOURCE_UNEXPECTED", "emitter placement table lies outside its overlay", {}), 0)
  end
  local function fx32(offset)
    local low1, low2, low3, low4 = string.byte(bytes, offset + 1, offset + 4)
    local value = low1 + low2 * 256 + low3 * 65536 + low4 * 16777216
    if value >= 2147483648 then
      value = value - 4294967296
    end
    return value / source.unit
  end
  local placements = {}
  local kindCount = source.vectorsPerBattlerType / source.perspectiveCount
  assert(kindCount % 1 == 0, "emitter placement rows split evenly across perspective types")
  for battlerType = 0, source.battlerTypeCount - 1 do
    local position = assert(state.sources.resolveBattlerPosition(battlerType), "battler types have positions")
    local kinds = {}
    for kind = 0, kindCount - 1 do
      local perspectives = {}
      for perspective = 0, source.perspectiveCount - 1 do
        local at = base + battlerType * rowBytes + (kind * source.perspectiveCount + perspective) * source.vectorBytes
        perspectives[perspective + 1] = { x = fx32(at), y = fx32(at + 4), z = fx32(at + 8) }
      end
      kinds[kind + 1] = perspectives
    end
    placements[position] = kinds
  end
  return placements
end

-- Reads one configured emitter axis table the battle emitter callbacks
-- index: one fixed-point axis vector per ordered battler-type pair in
-- row-major attacker-major order.
---@param state BattleEffectStaging
---@param source table<string, unknown> overlay table description
---@return table<integer, table<string, number>> axis vectors in row-major battler-type order
local function readEmitterAxisTable(state, source)
  local bytes, info = state.romFs:readOverlay(source.cpu, source.overlayId)
  if bytes == nil then
    error(info, 0)
  end
  assert(info ~= nil, "overlay reads describe their image")
  local base = source.address - info.ramAddress --[[@as integer]]
  local function fx32(offset)
    local low1, low2, low3, low4 = string.byte(bytes, offset + 1, offset + 4)
    local value = low1 + low2 * 256 + low3 * 65536 + low4 * 16777216
    if value >= 2147483648 then
      value = value - 4294967296
    end
    return value / source.unit
  end
  local count = source.entryCount
  assert(type(count) == "number" and count % 1 == 0 and count >= 1, "emitter axis tables declare their entry count")
  if base < 0 or base + count * source.vectorBytes > #bytes then
    error(Errors.new("BATTLE_SOURCE_UNEXPECTED", "emitter axis table lies outside its overlay", {}), 0)
  end
  local axes = {}
  for index = 0, count - 1 do
    local at = base + index * source.vectorBytes
    axes[index + 1] = { x = fx32(at), y = fx32(at + 4), z = fx32(at + 8) }
  end
  return axes
end

-- Reads one overlay table the configured emitter callbacks index. The
-- reader mirrors the native table layout exactly: signed 16-bit pixel
-- steps, signed 32-bit words, signed fx32 XY pairs, and unsigned 16-bit
-- camera angle triples.
---@param state BattleEffectStaging
---@param source table<string, unknown> overlay table description
---@param entryBytes integer entry width in bytes
---@param count integer entry count under reading
---@return integer[] signed table entries in source order
local function readSignedWords(state, source, entryBytes, count)
  local bytes, info = state.romFs:readOverlay(source.cpu, source.overlayId)
  if bytes == nil then
    error(info, 0)
  end
  assert(info ~= nil, "overlay reads describe their image")
  local base = source.address - info.ramAddress --[[@as integer]]
  local size = count * entryBytes
  if base < 0 or base + size > #bytes then
    error(Errors.new("BATTLE_SOURCE_UNEXPECTED", "emitter table lies outside its overlay", {}), 0)
  end
  local entries = {}
  for index = 0, count - 1 do
    local at = base + index * entryBytes
    local value = 0
    local mult = 1
    for byte = 0, entryBytes - 1 do
      value = value + string.byte(bytes, at + byte + 1) * mult
      mult = mult * 256
    end
    if value >= 2 ^ (entryBytes * 8 - 1) then
      value = value - 2 ^ (entryBytes * 8)
    end
    entries[index + 1] = value
  end
  return entries
end

---@param state BattleEffectStaging
---@param source table<string, unknown> overlay table description
---@return table<string, integer>[] unsigned XYZ angle triples in source order
local function readCameraAngles(state, source)
  local bytes, info = state.romFs:readOverlay(source.cpu, source.overlayId)
  if bytes == nil then
    error(info, 0)
  end
  assert(info ~= nil, "overlay reads describe their image")
  local base = source.address - info.ramAddress --[[@as integer]]
  local count = source.tripleCount
  assert(type(count) == "number" and count % 1 == 0 and count >= 1, "camera tables declare their triple count")
  if base < 0 or base + count * 6 > #bytes then
    error(Errors.new("BATTLE_SOURCE_UNEXPECTED", "emitter table lies outside its overlay", {}), 0)
  end
  local triples = {}
  for index = 0, count - 1 do
    local at = base + index * 6
    local low1, low2, low3, low4, low5, low6 = string.byte(bytes, at + 1, at + 6)
    triples[index + 1] = { x = low1 + low2 * 256, y = low3 + low4 * 256, z = low5 + low6 * 256 }
  end
  return triples
end

---@param state BattleEffectStaging
---@param source table<string, unknown> overlay table description
---@return table<string, number>[] signed fx32 XY pairs in source order
local function readEmitterPositionPairs(state, source)
  local words = readSignedWords(state, source, 4, source.pairCount * 2)
  local unit = source.unit
  assert(unit == 4096, "emitter position pairs keep the exact raw/4096 unit contract")
  local pairs = {}
  for index = 0, source.pairCount - 1 do
    pairs[index + 1] = { x = words[index * 2 + 1] / unit, y = words[index * 2 + 2] / unit }
  end
  return pairs
end

---@param words integer[] signed source words in table order
---@param at integer zero-based row index behind the record
---@return table<string, number> signed vector/flag row with its mirror flag
local function axisRowRecord(words, at)
  return {
    x = words[at * 4 + 1] / 4096,
    y = words[at * 4 + 2] / 4096,
    z = words[at * 4 + 3] / 4096,
    mirrorFlag = words[at * 4 + 4],
  }
end

---@param state BattleEffectStaging
---@param source table<string, unknown> overlay table description
---@return table<string, integer>[] signed vector/flag rows in source order
local function readEmitterAxisRows(state, source)
  local words = readSignedWords(state, source, 4, source.rowCount * source.wordCount)
  local rows = {}
  for index = 0, source.rowCount - 1 do
    rows[index + 1] = axisRowRecord(words, index)
  end
  return rows
end

-- Stages the complete configured-emitter source tables behind one
-- particle payload: the axis family per ordered battler-type pair plus
-- the pixel-offset, static-row, XY-position, and camera-angle tables
-- the valid position/axis/camera modes index.
---@param state BattleEffectStaging
---@return table<string, unknown> staged axis tables by configured mode
---@return table<string, unknown> staged emitter tables behind configured callbacks
local function readConfiguredEmitterTables(state)
  local sources = state.sources
  local axisTables = {
    mode1 = readEmitterAxisTable(state, sources.EMITTER_AXIS_MODE1),
    mode8 = readEmitterAxisTable(state, sources.EMITTER_AXIS_MODE8),
    mode10 = readEmitterAxisTable(state, sources.EMITTER_AXIS_MODE10),
    mode12 = readEmitterAxisTable(state, sources.EMITTER_AXIS_MODE12),
    mode14 = readEmitterAxisTable(state, sources.EMITTER_AXIS_MODE14),
    mode16 = readEmitterAxisTable(state, sources.EMITTER_AXIS_MODE16),
    mode18 = readEmitterAxisTable(state, sources.EMITTER_AXIS_MODE18),
    mode20 = readEmitterAxisTable(state, sources.EMITTER_AXIS_MODE20),
  }
  local emitterTables = {
    offsetX = readSignedWords(
      state,
      sources.EMITTER_OFFSET_X,
      sources.EMITTER_OFFSET_X.entryBytes,
      sources.EMITTER_OFFSET_X.entryCount
    ),
    offsetY = readSignedWords(
      state,
      sources.EMITTER_OFFSET_Y,
      sources.EMITTER_OFFSET_Y.entryBytes,
      sources.EMITTER_OFFSET_Y.entryCount
    ),
    axisBase = axisRowRecord(
      readSignedWords(state, sources.EMITTER_AXIS_BASE, 4, sources.EMITTER_AXIS_BASE.wordCount),
      0
    ),
    axisRows = readEmitterAxisRows(state, sources.EMITTER_AXIS_ROWS),
    axisPositions = readEmitterPositionPairs(state, sources.EMITTER_AXIS_POSITIONS),
    position30 = readEmitterPositionPairs(state, sources.EMITTER_POSITIONS_MODE30),
    position31 = readEmitterPositionPairs(state, sources.EMITTER_POSITIONS_MODE31),
    position32 = readEmitterPositionPairs(state, sources.EMITTER_POSITIONS_MODE32),
    cameraAngles = readCameraAngles(state, sources.EMITTER_CAMERA_ANGLES),
  }
  return axisTables, emitterTables
end

---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] source operands
---@param source { archiveSymbol: string, memberId: integer } selected particle source
---@param memberId integer selected member
---@return string bytes
---@return table<string, unknown> compiled
local function decodeBattlerParticle(state, role, operands, source, memberId)
  local particleArchive = effectArchive(state, source.archiveSymbol, "animation battler particle")
  local bytes, readErr = particleArchive:readMember(memberId)
  if bytes == nil then
    error(
      Errors.new("BATTLE_EFFECT_SOURCE_UNAVAILABLE", "selected battler particle member is absent", {
        effectKey = state.effectKey,
        provenance = {
          archiveSymbol = source.archiveSymbol,
          memberId = memberId,
          role = role,
          operands = operands,
        },
        cause = tostring(readErr),
      }),
      0
    )
  end
  local compiled = compileParticleMember(state, bytes, source)
  return bytes, compiled
end

---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] battler then particle member operands
---@return table<string, unknown> resolution carrying the selected particle resource key
local function resolveBattlerParticleResource(state, role, operands)
  local sources = state.sources
  local selection, _ = sources.resolveSourceSelection(role, operands)
  local definition = nil
  for opcode = 1, sources.handlerCount() do
    local candidate = sources.sourceInput(opcode)
    if candidate ~= nil and candidate.role == role then
      definition = candidate
      break
    end
  end
  definition = assert(definition, "particle resource role has producer source metadata")
  if #operands ~= definition.operandCount then
    error(
      Errors.new("BATTLE_EFFECT_SOURCE_UNRESOLVED", "battler particle resource has no typed source", {
        effectKey = state.effectKey,
        reason = "particle resource operand shape is invalid",
        provenance = { role = role, operands = operands },
      }),
      0
    )
  end
  local memberId = operands[definition.memberOperand]
  local source = selection and selection.sourceSelections and selection.sourceSelections.particle
    or {
      archiveSymbol = definition.archiveSymbol,
      memberId = memberId,
      decoder = definition.decoder,
      kind = definition.kind,
    }
  if source == nil or source.decoder ~= "spl" or source.kind ~= "particle" then
    error(sourceInputError(state, role, operands, "battler particle source has no APS decoder"), 0)
  end
  local particleKey = selection and selection.resourceKeys and selection.resourceKeys.particle
    or sources.resolveParticleResource(memberId)
  local particle = particleKey ~= nil and state.decodedParticleResources[particleKey] or nil
  if particle == nil then
    local bytes, compiled = decodeBattlerParticle(state, role, operands, source, memberId)
    particleKey = particleKey or ("battle/particle/content/" .. Hashing.sha1hex(bytes))
    selection = {
      resourceKeys = { particle = particleKey },
      sourceSelections = { particle = source },
    }
    state.decodedParticleResources[particleKey] = { bytes = bytes, compiled = compiled, source = source }
  end
  state.particleByBattler[operands[1]] = selection.resourceKeys.particle
  local selections = {
    particle = { archiveSymbol = source.archiveSymbol, memberId = source.memberId, decoder = source.decoder },
  }
  recordSourceInput(state, role, operands, selections, { role = role, resourceKeys = selection.resourceKeys })
  return { resourceKeys = selection.resourceKeys }
end

-- The staged resource a managed-sprite slot identity selects. Optional
-- MCEL/MANM slots resolve to nil when no bytecode handler loaded them.
---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] source operands; the first selects the manager
---@param slot string managed resource slot
---@param identity integer typed resource identity within the manager
---@param subject string failure subject ("configured sprite" or "managed sprite")
---@return string|nil resourceKey
local function managedSpriteResourceKey(state, role, operands, slot, identity, subject)
  local manager = state.managedSpriteResources[operands[1]]
  local resources = manager and manager[slot]
  local resourceKey = resources and resources[identity]
  local optional = slot == "multiCell" or slot == "multiAnimation"
  if resourceKey == nil and not (optional and resources == nil) then
    error(
      Errors.new(
        "BATTLE_EFFECT_SOURCE_UNRESOLVED",
        subject .. " resource identity has no prior source-selected payload",
        {
          effectKey = state.effectKey,
          reason = "the selected manager has no decoded resource with this typed identity",
          provenance = { role = role, operands = operands, slot = slot },
        }
      ),
      0
    )
  end
  return resourceKey
end

---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] source operands
---@return table<string, unknown> resolution with the configured sprite's resources and task
local function resolveConfiguredSpriteAction(state, role, operands)
  local sources = state.sources
  local selection, selectionErr = sources.resolveSourceSelection(role, operands)
  if selection == nil then
    error(
      Errors.new("BATTLE_EFFECT_SOURCE_UNRESOLVED", "configured sprite action is not source-resolved", {
        effectKey = state.effectKey,
        reason = selectionErr,
        provenance = { role = role, operands = operands },
      }),
      0
    )
  end
  local definition = assert(sources.sourceInput(78), "opcode 78 has source operand metadata")
  local capacities = state.managedSpriteCapacities[operands[1]]
  if capacities == nil then
    error(sourceInputError(state, role, operands, "configured sprite manager has no active capacity record"), 0)
  end
  local resourceKeys = {}
  for _, slot in ipairs(definition.resourceSlots) do
    if capacities[slot] ~= false then
      local operandIndex = assert(definition.resourceOperands[slot], "configured sprite slot has an operand")
      resourceKeys[slot] =
        managedSpriteResourceKey(state, role, operands, slot, operands[operandIndex], "configured sprite")
    end
  end
  recordSourceInput(state, role, operands, {}, {
    role = role,
    resourceKeys = resourceKeys,
    taskKind = selection.taskKind,
    context = selection.context,
    parameters = selection.parameters,
  })
  return {
    resourceKeys = resourceKeys,
    taskKind = selection.taskKind,
    context = selection.context,
    parameters = selection.parameters,
  }
end

local MANAGED_SPRITE_TEMPLATE_SLOTS = { "character", "palette", "cell", "animation", "multiCell", "multiAnimation" }

---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] manager, unused, then six resource identities
---@return table<string, unknown> resolution with the template's resources
local function resolveManagedSpriteTemplate(state, role, operands)
  if #operands ~= 8 then
    error(sourceInputError(state, role, operands, "managed sprite resource reference shape is invalid"), 0)
  end
  local resourceKeys = {}
  for index, slot in ipairs(MANAGED_SPRITE_TEMPLATE_SLOTS) do
    local reference = operands[index + 2]
    -- Nitro's signed -1 resource ID means this sprite has no MCEL/MANM.
    if not (index > 4 and reference == 0xffffffff) then
      resourceKeys[slot] = managedSpriteResourceKey(state, role, operands, slot, reference, "managed sprite")
    end
  end
  recordSourceInput(state, role, operands, {}, { role = role, resourceKeys = resourceKeys })
  return { resourceKeys = resourceKeys }
end

-- Checks one source emitter ordinal against the loaded particle system and
-- returns it; emitter creation only names an emitter of the loaded system.
---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] source operands
---@param particleKey string selected particle archive key
---@param particle { bytes: string, compiled: table<string, unknown>, source: table<string, unknown> } compiled particle archive
---@param emitterOrdinal unknown zero-based emitter ordinal from the source plan
---@param caseKey string selection case behind the emitter
---@return integer ordinal checked emitter ordinal
local function checkActionEmitter(state, role, operands, particleKey, particle, emitterOrdinal, caseKey)
  local emitters = particle.compiled.particles.emitters --[[@as table[] ]]
  if
    type(emitterOrdinal) ~= "number"
    or emitterOrdinal < 0
    or emitterOrdinal % 1 ~= 0
    or emitters[emitterOrdinal + 1] == nil
  then
    error(
      Errors.new("BATTLE_EFFECT_SOURCE_UNRESOLVED", "particle emitter ordinal has no compiled emitter", {
        effectKey = state.effectKey,
        provenance = { role = role, operands = operands, case = caseKey },
        resourceKey = particleKey,
      }),
      0
    )
  end
  return emitterOrdinal
end

---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] battler first
---@param selection table<string, unknown> source selection plan
---@return table<string, unknown> resolution with the action profile and emitter ordinals
local function resolveParticleAction(state, role, operands, selection)
  local normalized = {
    role = role,
    actionProfile = selection.actionProfile,
    callbackCases = selection.callbackCases,
    runtimeSelection = selection.runtimeSelection,
    taskKind = selection.taskKind,
  }
  if type(selection.actionProfile) ~= "string" then
    error(sourceInputError(state, role, operands, "battler particle action has no semantic profile"), 0)
  end
  local emitterSelections = selection.sourceEmitterSelections
  if emitterSelections == nil then
    error(sourceInputError(state, role, operands, "battler particle choice has no emitter selections"), 0)
  end
  local particleKey = state.particleByBattler[operands[1]]
  local particle = particleKey ~= nil and state.decodedParticleResources[particleKey] or nil
  if particle == nil then
    error(sourceInputError(state, role, operands, "particle action has no earlier APS selection for its battler"), 0)
  end
  if emitterSelections.emitter ~= nil then
    normalized.emitter =
      checkActionEmitter(state, role, operands, particleKey, particle, emitterSelections.emitter, "fixed")
  else
    normalized.emitterCases = {}
    for pairKey, emitterOrdinal in pairs(emitterSelections) do
      normalized.emitterCases[pairKey] = emitterOrdinal == "source-assert" and "source-assert"
        or checkActionEmitter(state, role, operands, particleKey, particle, emitterOrdinal, pairKey)
    end
  end
  recordSourceInput(state, role, operands, {}, normalized)
  return {
    actionProfile = selection.actionProfile,
    callbackCases = selection.callbackCases,
    emitter = normalized.emitter,
    emitterCases = normalized.emitterCases,
    runtimeSelection = selection.runtimeSelection,
    taskKind = selection.taskKind,
  }
end

local PALETTE_CALLBACK_OPERATIONS = {
  ["grayscale-main-background-fade-buffer"] = true,
  ["restore-main-background-from-grayscale"] = true,
}

-- Resolves a callback whose source plan is one direct operation instead
-- of a task: a no-op, a picture visibility change, or a palette copy.
---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] source operands
---@param selection table<string, unknown> source selection plan carrying `op`
---@return table<string, unknown> resolution carrying the direct operation
local function resolveCallbackOperation(state, role, operands, selection)
  if selection.op == "noop" then
    recordSourceInput(state, role, operands, {}, { role = role, op = "noop" })
    return { op = "noop" }
  end
  local isPictureOperation = selection.op == "set-pokemon-picture-vanished"
  local isPaletteOperation = PALETTE_CALLBACK_OPERATIONS[selection.op] == true
  if not isPictureOperation and not isPaletteOperation then
    error(sourceInputError(state, role, operands, "animation callback direct operation is invalid"), 0)
  elseif isPictureOperation and (type(selection.pictureSets) ~= "table" or type(selection.vanished) ~= "boolean") then
    error(sourceInputError(state, role, operands, "animation callback direct operation is invalid"), 0)
  elseif isPaletteOperation and (selection.pictureSets ~= nil or selection.vanished ~= nil) then
    error(sourceInputError(state, role, operands, "palette callback operation carries unexpected fields"), 0)
  end
  recordSourceInput(state, role, operands, {}, {
    role = role,
    op = selection.op,
    pictureSets = selection.pictureSets,
    vanished = selection.vanished,
  })
  return {
    op = selection.op,
    pictureSets = selection.pictureSets,
    vanished = selection.vanished,
  }
end

---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] source operands
---@param selection table<string, unknown> source selection plan
local function checkCallbackPlan(state, role, operands, selection)
  if
    type(selection.callback) ~= "string"
    or type(selection.taskKind) ~= "string"
    or type(selection.context) ~= "string"
    or type(selection.parameters) ~= "table"
  then
    error(sourceInputError(state, role, operands, "animation callback plan has no semantic task"), 0)
  end
end

-- Animation source decoders by source-plan decoder name. Each receives
-- the selected archive member and returns its decoded payload.
local function decodeAnimationChars(archive, memberId, _, label)
  return decodeChars(archive, memberId, label .. " characters")
end

local function decodeAnimationPalette(archive, memberId, _, label)
  -- The runtime sprite task consumes its palette lease through the
  -- decoded colors field, so the staged payload keeps the same record
  -- shape as every other palette: colors under their field, never a
  -- bare color list.
  return { colors = paletteRecords(decodePalette(archive, memberId, label .. " palette")) }
end

local function decodeAnimationScreen(archive, memberId, _, label)
  return decodeScreen(archive, memberId, label .. " screen")
end

-- Battle-animation cells publish raw NCER OBJ tile bases, which count in
-- the cell bank's VRAM-mapping units (32 << mapping bytes), not in decoded
-- character tiles. Normalize them to character-tile indices against the
-- paired character depth every shipped cell shares, exactly like the
-- transition resource sets: an unnormalized 64K-mapping cell (Mean Look's
-- eye) otherwise renders each frame half a frame adrift in the tile strip.
local function decodeAnimationCells(archive, memberId, _, label)
  local bytes = decodeMember(archive, memberId, label .. " cells")
  local decoded, err = G2dDecoder.decodeCell(bytes, { label = label .. " cells" })
  local cells = mustDecode(decoded, err, label .. " cells", memberId)
  local mapping, mappingErr = G2dDecoder.decodeCellMapping(bytes, { label = label .. " cells" })
  mapping = mustDecode(mapping, mappingErr, label .. " cell mapping", memberId)
  local depth = nil ---@type integer?
  for _, cell in ipairs(cells.cells) do
    for _, obj in ipairs(cell.objs) do
      local objDepth = obj.colorMode == "256-color" and 4 or 3
      if depth == nil then
        depth = objDepth
      end
      assert(objDepth == depth, label .. " cells share one character depth")
    end
  end
  TransitionCellNormalizer.normalize(cells, mapping, depth or 3)
  return cells
end

local function decodeAnimationSequences(archive, memberId, _, label)
  return decodeAnimation(archive, memberId, label .. " animation")
end

local function decodeAnimationMultiCell(_, _, bytes, _, options)
  local MultiCell = require("libs.nds.src.nitro.g2d.MultiCell")
  return must(MultiCell.decode(bytes, options))
end

local function decodeAnimationMultiCellAnimation(_, _, bytes, _, options)
  local MultiCellAnimation = require("libs.nds.src.nitro.g2d.MultiCellAnimation")
  return must(MultiCellAnimation.decode(bytes, options))
end

local ANIMATION_SOURCE_DECODERS = {
  char = decodeAnimationChars,
  palette = decodeAnimationPalette,
  screen = decodeAnimationScreen,
  cell = decodeAnimationCells,
  animation = decodeAnimationSequences,
  multiCell = decodeAnimationMultiCell,
  multiCellAnimation = decodeAnimationMultiCellAnimation,
}

-- Reads, decodes, and stages every source-selected slot of one input in
-- slot order under its content-addressed animation resource key.
---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] source operands
---@param sourceSelections table<string, table<string, unknown>> selected sources by slot
---@return table<string, string> resourceKeys by slot
---@return table<string, table<string, unknown>> selections physical selections by slot
local function stageSelectedSources(state, role, operands, sourceSelections)
  local resourceKeys = {}
  local selections = {}
  for _, slot in ipairs(sortedSetValues(sourceSelections)) do
    local source = sourceSelections[slot]
    local sourceArchive = effectArchive(state, source.archiveSymbol, "animation " .. role)
    local sourceBytes, sourceErr = sourceArchive:readMember(source.memberId)
    if sourceBytes == nil then
      error(
        Errors.new("BATTLE_EFFECT_SOURCE_UNAVAILABLE", "selected animation resource member is absent", {
          effectKey = state.effectKey,
          role = role,
          provenance = {
            archiveSymbol = source.archiveSymbol,
            memberId = source.memberId,
            operands = operands,
            slot = slot,
          },
          cause = tostring(sourceErr),
        }),
        0
      )
    end
    local decoder = ANIMATION_SOURCE_DECODERS[source.decoder]
    if decoder == nil then
      error(
        Errors.new("BATTLE_EFFECT_SOURCE_UNRESOLVED", "animation source selection has no decoder", {
          effectKey = state.effectKey,
          role = role,
          provenance = { decoder = source.decoder, operands = operands, slot = slot },
        }),
        0
      )
    end
    local decoded = decoder(
      sourceArchive,
      source.memberId,
      sourceBytes,
      "animation " .. role,
      { effectKey = state.effectKey, role = role, slot = slot }
    )
    local contentIdentity = Hashing.sha1hex(sourceBytes)
    local resourceSlot = slot:gsub("(%u)", "-%1"):lower()
    local resourceKey = table.concat({ "battle/animation", role, resourceSlot, contentIdentity }, "/")
    local payloadPath = BattlePresentationCache.globalResourcePath(resourceKey)
    -- Battle effect backdrops install as raw BG3 tile planes, never as
    -- uploaded RGBA textures: the staged character keeps its decoded
    -- tile bytes beside the palette and screen records, and skips the
    -- sprite raster queue. The background load installs through
    -- BattleScene:installBackgroundLayer, the sliding backdrop and the
    -- object-window stripes through BattleScene:installStripeLayer;
    -- only their slot names differ.
    local kind = source.kind
    if role == "battle-background" and slot == "character" then
      kind = "tiles"
    elseif
      role == "battle-animation-callback"
      and (slot == "character" or string.find(slot, "^stripeGraphic%dChar$") ~= nil)
    then
      kind = "tiles"
    end
    local previous = state.resolvedResources[resourceKey]
    if previous ~= nil then
      assert(
        previous.contentIdentity == contentIdentity
          and previous.kind == kind
          and Hashing.hashLua(state.resourcePayloads[previous.payload]) == Hashing.hashLua(decoded),
        "content-addressed battle resource keys identify one decoded format"
      )
    else
      state.resolvedResources[resourceKey] = { kind = kind, contentIdentity = contentIdentity, payload = payloadPath }
      state.resourcePayloads[payloadPath] = decoded
    end
    resourceKeys[slot] = resourceKey
    selections[slot] = { archiveSymbol = source.archiveSymbol, memberId = source.memberId, decoder = source.decoder }
  end
  return resourceKeys, selections
end

local MANAGED_SPRITE_SLOT_BY_ROLE = {
  ["sprite-character"] = "character",
  ["sprite-palette"] = "palette",
  ["sprite-cell"] = "cell",
  ["sprite-animation"] = "animation",
}

-- Records a sprite-loading input's staged resource under its manager and
-- typed identity so later templates and configured actions resolve it.
---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] manager then typed identity
---@param resourceKeys table<string, string> staged resources by slot
local function registerManagedSpriteResource(state, role, operands, resourceKeys)
  local managedSlot = MANAGED_SPRITE_SLOT_BY_ROLE[role]
  if managedSlot == nil then
    return
  end
  local managerSlot = operands[1]
  local manager = state.managedSpriteResources[managerSlot] or {}
  state.managedSpriteResources[managerSlot] = manager
  local byIdentity = manager[managedSlot] or {}
  manager[managedSlot] = byIdentity
  local previous = byIdentity[operands[2]]
  if previous ~= nil and previous ~= resourceKeys[managedSlot] then
    error(
      Errors.new("BATTLE_EFFECT_SOURCE_UNRESOLVED", "managed sprite resource identity is ambiguous", {
        effectKey = state.effectKey,
        provenance = { role = role, operands = operands, slot = managedSlot },
      }),
      0
    )
  end
  byIdentity[operands[2]] = resourceKeys[managedSlot]
end

-- A staged character tile set must become an exact RGBA drawable before
-- publication: the live image upload path admits no other texture shape.
-- Same-call co-selected palettes pair immediately; lone characters keep
-- their decoded tiles until the creating instruction pairs them.
---@param state BattleEffectStaging
---@param role string source input role
---@param resourceKeys table<string, string> staged resources by slot
---@param selections table<string, table<string, unknown>> physical selections by slot
local function queueCharacterRaster(state, role, resourceKeys, selections)
  local characterKey = resourceKeys.character
  if characterKey == nil or selections.character == nil or selections.character.decoder ~= "char" then
    return
  end
  local characterDescriptor = state.resolvedResources[characterKey]
  local stagedCharacters = characterDescriptor ~= nil and state.resourcePayloads[characterDescriptor.payload] or nil
  if
    characterDescriptor ~= nil
    and characterDescriptor.kind == "texture"
    and type(stagedCharacters) == "table"
    and type(stagedCharacters.tiles) == "string"
    and state.pendingCharacterRasters[characterKey] == nil
  then
    state.pendingCharacterRasters[characterKey] = {
      resourceKey = characterKey,
      payloadPath = characterDescriptor.payload,
      chars = stagedCharacters,
      paletteKey = resourceKeys.palette,
      role = role,
    }
  end
end

-- The semantic output of a source-selected input; callback plans also
-- carry their task context and parameters.
---@param resourceKeys table<string, string> staged resources by slot
---@param selection table<string, unknown> source selection plan
---@param isCallbackPlan boolean
---@return table<string, unknown> resolution record
local function selectedSourceOutput(resourceKeys, selection, isCallbackPlan)
  local output = {
    resourceKeys = resourceKeys,
    runtimeSelection = selection.runtimeSelection,
    battlerTarget = selection.battlerTarget,
    taskKind = selection.taskKind,
    callback = selection.callback,
    actionProfile = selection.actionProfile,
    callbackCases = selection.callbackCases,
    args = selection.args,
  }
  if isCallbackPlan then
    output.context = selection.context
    output.parameters = selection.parameters
  end
  return output
end

-- Resolves every input the source plan selects through
-- BattleAnimationSources: particle actions, callbacks, and inputs that
-- stage source members by slot.
---@param state BattleEffectStaging
---@param role string source input role
---@param operands integer[] source operands
---@return table<string, unknown> resolution record handed to the animation compiler
local function resolveSelectedSourceInput(state, role, operands)
  local selection, selectionErr = state.sources.resolveSourceSelection(role, operands)
  if selection == nil then
    error(
      Errors.new("BATTLE_EFFECT_SOURCE_UNRESOLVED", "animation source selection is not established", {
        effectKey = state.effectKey,
        reason = selectionErr,
        provenance = { role = role, operands = operands },
      }),
      0
    )
  end
  if role == "battler-particle-action" then
    return resolveParticleAction(state, role, operands, selection)
  end
  local isCallbackPlan = role == "battle-animation-callback"
  if isCallbackPlan then
    if selection.op ~= nil then
      return resolveCallbackOperation(state, role, operands, selection)
    end
    checkCallbackPlan(state, role, operands, selection)
  end
  local sourceSelections = selection.sourceSelections or {}
  if next(sourceSelections) == nil and selection.battlerTarget == nil and not isCallbackPlan then
    error(
      Errors.new("BATTLE_EFFECT_SOURCE_UNRESOLVED", "animation source plan carries no semantic output", {
        effectKey = state.effectKey,
        role = role,
        provenance = { operands = operands },
      }),
      0
    )
  end
  local resourceKeys, selections = stageSelectedSources(state, role, operands, sourceSelections)
  registerManagedSpriteResource(state, role, operands, resourceKeys)
  queueCharacterRaster(state, role, resourceKeys, selections)
  local normalized = selectedSourceOutput(resourceKeys, selection, isCallbackPlan)
  normalized.role = role
  recordSourceInput(state, role, operands, selections, normalized)
  return selectedSourceOutput(resourceKeys, selection, isCallbackPlan)
end

local SOURCE_INPUT_RESOLVERS = {
  ["managed-sprite-manager-capacities"] = resolveManagerCapacities,
  ["managed-sprite-manager-disposal"] = resolveManagerDisposal,
  ["battler-particle-resource"] = resolveBattlerParticleResource,
  ["battler-particle-resource-ex"] = resolveBattlerParticleResource,
  ["configured-sprite-action"] = resolveConfiguredSpriteAction,
  ["managed-sprite-template"] = resolveManagedSpriteTemplate,
}

local CONTEXT_TYPES = {
  battlerTopology = "battle-animation-battler-topology",
  spriteContextTable = "battle-animation-sprite-context-table",
  movePower = "battle-animation-move-power-u16",
}

-- Typed context each native callback reads beyond its instruction.
local CALLBACK_REQUIRED_CONTEXT = {
  ["pokemon-picture-affine-blend-palette-transition"] = { "spriteContextTable" },
  ["battle-particle-emitter-battler-sine-motion"] = { "battlerTopology" },
  ["battle-particle-emitter-battler-vertical-path"] = { "battlerTopology" },
  ["battle-sprite-stepwise-drop"] = { "battlerTopology", "spriteContextTable" },
  ["battle-background-alpha-scroll-transition"] = { "battlerTopology" },
  ["battle-background-sprite-slide-transition"] = { "battlerTopology" },
  ["pokemon-picture-selected-position-offset-transition"] = { "battlerTopology" },
  ["pokemon-picture-offset-transition"] = { "battlerTopology" },
  ["pokemon-picture-stretch-battler-transition"] = { "battlerTopology" },
  ["pokemon-picture-linear-offscreen-transition"] = { "battlerTopology" },
  ["battle-background-four-picture-move-power-transition"] = { "movePower" },
}

-- Adds the typed context one instruction tree reads to `requiredContext`.
---@param requiredContext table<string, { type: string }>
---@param instruction unknown normalized instruction or nested value
local function collectRequiredContext(requiredContext, instruction)
  if type(instruction) ~= "table" then
    return
  end
  local needs = {}
  local parameters = instruction.parameters
  if instruction.op == "set-pokemon-picture-vanished" then
    needs[#needs + 1] = "battlerTopology"
  end
  if parameters ~= nil and (parameters.spriteContextSlot ~= nil or parameters.oamModeSpriteSlots ~= nil) then
    needs[#needs + 1] = "spriteContextTable"
  end
  if parameters ~= nil and parameters.pictureSets ~= nil then
    needs[#needs + 1] = "battlerTopology"
  end
  for _, name in ipairs(CALLBACK_REQUIRED_CONTEXT[instruction.callback] or {}) do
    needs[#needs + 1] = name
  end
  for _, name in ipairs(needs) do
    requiredContext[name] = { type = CONTEXT_TYPES[name] }
  end
  for _, nested in pairs(instruction) do
    if type(nested) == "table" then
      collectRequiredContext(requiredContext, nested)
    end
  end
end

-- Root display policy behind one feedback member: source
-- MoveAnim_GetDisplayFlags arms for the auxiliary archive members
-- (src/battle/battle_controller_opponent.c). Weather continuations,
-- nightmare, leech seed, wrap, fire spin, clamp, and sand tomb
-- suspend healthbar updates without battler G3 updates; magma storm
-- and whirlpool suspend with G3 updates; every other feedback member
-- (including follower entry/recall) changes neither. Runtime reads
-- only the two named booleans, never member IDs.
local FEEDBACK_DISPLAY_POLICY = {
  [18] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [19] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [20] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [21] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [22] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [31] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [32] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [34] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [35] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [36] = { suspendHealthbarUpdates = true, updateBattlerG3 = true },
  [37] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
  [38] = { suspendHealthbarUpdates = true, updateBattlerG3 = true },
  [39] = { suspendHealthbarUpdates = true, updateBattlerG3 = false },
}

-- Reads the immutable root display policy behind one routed effect:
-- ordinary moves decode their source move-table flags (MOVEATTR_UNK9
-- is the flags byte; bit 0x40 keeps healthbar updates live, bit 0x80
-- arms battler G3 updates), feedback members read the source feedback
-- switch above. The first field suspends source healthbar updates;
-- it never hides the HUD.
---@param romFs RomFs
---@param route table<string, unknown> resolved semantic root
---@return table<string, boolean> detached root display policy
local function rootDisplayPolicy(romFs, route)
  if route.kind == "battle-animation" then
    local memberId = route.animationCategory --[[@as integer]]
    local policy = FEEDBACK_DISPLAY_POLICY[memberId]
    if policy ~= nil then
      return {
        suspendHealthbarUpdates = policy.suspendHealthbarUpdates,
        updateBattlerG3 = policy.updateBattlerG3,
      }
    end
    return { suspendHealthbarUpdates = false, updateBattlerG3 = false }
  end
  assert(route.kind == "move", "display policy resolves its semantic root kind")
  local moveId = route.moveId --[[@as integer]]
  assert(
    type(moveId) == "number" and moveId % 1 == 0 and moveId >= 1 and moveId <= 467,
    "ordinary display policy reads its source move identity"
  )
  local archive = openArchive(romFs, "NARC_poketool_waza_waza_tbl", "move display flags")
  -- Move-table members are raw 16-byte entries, never LZ streams: a
  -- first byte of 0x10 is an ordinary effect low byte, not an LZ10
  -- tag, so the shared compressed-member decoder must not touch them.
  local rawMember, rawErr = archive:readMember(moveId)
  if rawMember == nil then
    if Errors.is(rawErr) then
      error(rawErr, 0)
    end
    error(
      Errors.new("BATTLE_MEMBER_MISSING", "move display flags member " .. moveId .. " is absent", {
        member = moveId,
        label = "move display flags",
      }),
      0
    )
  end
  local member = rawMember --[[@as string]]
  local MonCatalogCompiler = require("romdump.src.digest.mons.MonCatalogCompiler")
  local decoded, decodeErr = MonCatalogCompiler.decodeMove(member, { archive = "moves", memberId = moveId })
  if decoded == nil then
    error(decodeErr, 0)
  end
  local flags = decoded.flags --[[@as integer]]
  return {
    suspendHealthbarUpdates = flags % 128 < 64,
    updateBattlerG3 = flags % 256 >= 128,
  }
end

-- Validates the semantic effect key and reads its routed source stream.
---@param romFs RomFs
---@param sources table<string, unknown> BattleAnimationSources
---@param effectKey unknown requested key
---@return table<string, unknown>|nil route, string|nil stream
---@return Errors.Error|nil failure
local function readEffectSource(romFs, sources, effectKey)
  if type(effectKey) ~= "string" or effectKey == "" or effectKey:find("/", 1, true) ~= nil then
    return nil,
      nil,
      Errors.new("BATTLE_EFFECT_UNKNOWN", "unknown battle effect key: " .. tostring(effectKey), {
        effectKey = tostring(effectKey),
      })
  end
  local route = sources.resolveSemanticRoute(effectKey)
  if route == nil then
    return nil,
      nil,
      Errors.new("BATTLE_EFFECT_UNKNOWN", "unknown battle effect key: " .. effectKey, {
        effectKey = effectKey,
      })
  end
  assert(
    route.kind == "move" or route.kind == "battle-animation",
    "source route resolver returns a supported semantic root kind"
  )
  local archive, archiveErr = romFs:openNarc(route.archiveSymbol)
  if archive == nil then
    return nil,
      nil,
      Errors.new("BATTLE_EFFECT_SOURCE_UNAVAILABLE", "could not open selected effect archive", {
        effectKey = effectKey,
        archiveSymbol = route.archiveSymbol,
        memberId = route.memberId,
        cause = tostring(archiveErr),
      })
  end
  local stream, memberErr = archive:readMember(route.memberId)
  if stream == nil then
    return nil,
      nil,
      Errors.new("BATTLE_EFFECT_SOURCE_UNAVAILABLE", "could not read selected effect member", {
        effectKey = effectKey,
        archiveSymbol = route.archiveSymbol,
        memberId = route.memberId,
        cause = tostring(memberErr),
      })
  end
  return route, stream, nil
end

-- The audio closure: every effect sound's sequence grouped by its bank,
-- each bank one of the source-listed effect sound banks.
---@param state BattleEffectStaging
---@param instructions BattleAnimationInstruction[]
---@return { bankId: integer, sequenceIds: integer[] }[]|nil audio provenance
---@return unknown|nil failure
local function effectAudioProvenance(state, instructions)
  local hasSound = false
  for _, instruction in ipairs(instructions) do
    hasSound = hasSound or instruction.sound ~= nil
  end
  if not hasSound then
    return {}
  end
  local audioCompiler = require("romdump.src.digest.audio.AudioCompiler")
  local audioPlan, audioPlanErr = audioCompiler.planSource(state.romFs)
  if audioPlan == nil then
    return nil, audioPlanErr
  end
  local index = audioPlan.plan.index
  local plannedBanks = {}
  for _, bankSymbol in ipairs(state.sources.EFFECT_SOUND_BANKS) do
    local bankId = index.bankBySymbol[bankSymbol]
    assert(bankId ~= nil, "effect sound bank is source-indexed: " .. bankSymbol)
    plannedBanks[bankId] = true
  end
  local sequencesByBank = {}
  for _, instruction in ipairs(instructions) do
    local sequenceSymbol = instruction.sound
    if sequenceSymbol ~= nil then
      local sequenceId = index.sequenceBySymbol[sequenceSymbol]
      local sequenceRecord = sequenceId ~= nil and index.sequences[sequenceId] or nil
      if sequenceRecord == nil then
        return nil,
          Errors.new("BATTLE_EFFECT_CLOSURE_UNRESOLVED", "effect sound has no source-indexed sequence", {
            effectKey = state.effectKey,
            sequenceSymbol = sequenceSymbol,
          })
      end
      local bankId = sequenceRecord.bankId
      if not plannedBanks[bankId] then
        local bankRecord = index.banks[bankId]
        return nil,
          Errors.new("BATTLE_EFFECT_CLOSURE_UNRESOLVED", "effect sound lives outside the effect sound banks", {
            effectKey = state.effectKey,
            sequenceSymbol = sequenceSymbol,
            bankSymbol = bankRecord ~= nil and bankRecord.symbol or nil,
          })
      end
      sequencesByBank[bankId] = sequencesByBank[bankId] or {}
      sequencesByBank[bankId][sequenceId] = true
    end
  end
  local audioProvenance = {}
  for _, bankId in ipairs(sortedSetValues(sequencesByBank)) do
    audioProvenance[#audioProvenance + 1] = { bankId = bankId, sequenceIds = sortedSetValues(sequencesByBank[bankId]) }
  end
  return audioProvenance
end

-- The compiled particle archive behind one closure particle resource,
-- reusing an archive a battler particle input already compiled.
---@param state BattleEffectStaging
---@param resourceKey string particle resource key
---@return { bytes: string, compiled: table<string, unknown>, source: table<string, unknown> }|nil particle
---@return unknown|nil failure
local function closureParticle(state, resourceKey)
  local particle = state.decodedParticleResources[resourceKey]
  local source = particle and particle.source or state.sources.resolveParticleSource(resourceKey)
  if source == nil or source.decoder ~= "spl" or source.kind ~= "particle" then
    return nil,
      Errors.new("BATTLE_EFFECT_CLOSURE_UNRESOLVED", "particle resource has no typed producer source", {
        effectKey = state.effectKey,
        resourceKey = resourceKey,
      })
  end
  if particle ~= nil then
    return particle
  end
  local particleArchive = state.archives[source.archiveSymbol]
  if particleArchive == nil then
    local openedParticleArchive, particleArchiveError = state.romFs:openNarc(source.archiveSymbol)
    if openedParticleArchive == nil then
      return nil, particleArchiveError
    end
    particleArchive = openedParticleArchive
    state.archives[source.archiveSymbol] = openedParticleArchive
  end
  local bytes, particleReadErr = particleArchive:readMember(source.memberId)
  if bytes == nil then
    return nil, particleReadErr
  end
  local compiled = compileParticleMember(state, bytes, source)
  particle = { bytes = bytes, compiled = compiled, source = source }
  state.decodedParticleResources[resourceKey] = particle
  return particle
end

-- Stages one closure particle archive: every texture as an exact RGBA
-- drawable resource and the emitters, texture list, and battler placement
-- table as the source-independent particle system payload.
---@param state BattleEffectStaging
---@param resourceKey string particle resource key
---@param particle { bytes: string, compiled: table<string, unknown>, source: table<string, unknown> } compiled particle archive
local function stageClosureParticle(state, resourceKey, particle)
  local set = particle.compiled.particles --[[@as table<string, unknown>]]
  local digest = Hashing.sha1hex(particle.bytes)
  local textures = {}
  for _, texture in
    ipairs(set.textures --[[@as table[] ]])
  do
    local textureKey = "battle/particle/texture/" .. digest .. "-" .. texture.id
    addEffectResource(state, textureKey, "texture", texture.sourceHash, {
      width = texture.width,
      height = texture.height,
      rgba8888 = texture.pixels,
      sampler = texture.sampler,
    })
    textures[#textures + 1] = {
      id = texture.id,
      format = texture.format,
      width = texture.width,
      height = texture.height,
      image = textureKey,
      sampler = texture.sampler,
      alphaUsage = texture.alphaUsage,
    }
  end
  local axisTables, emitterTables = readConfiguredEmitterTables(state)
  local payload = {
    emitters = set.emitters,
    textures = textures,
    placements = readEmitterPlacements(state),
    axisTables = axisTables,
    emitterTables = emitterTables,
  }
  BattlePresentationSchema.assertParticleSystem(payload)
  addEffectResource(state, resourceKey, "particle", Hashing.sha1hex(particle.bytes), payload)
end

-- Stages every particle archive an effect instruction creates, in
-- resource-key order.
---@param state BattleEffectStaging
---@param instructions BattleAnimationInstruction[]
---@return { resourceKey: string, archiveSymbol: string, memberId: integer }[]|nil particle provenance
---@return unknown|nil failure
local function stageClosureParticles(state, instructions)
  local particleResourceKeys = {}
  for _, instruction in ipairs(instructions) do
    if instruction.op == "create-battler-effect" and instruction.resource ~= nil then
      particleResourceKeys[instruction.resource] = true
    end
  end
  local particleProvenance = {}
  for _, resourceKey in ipairs(sortedSetValues(particleResourceKeys)) do
    local particle, particleErr = closureParticle(state, resourceKey)
    if particle == nil then
      return nil, particleErr
    end
    local staged, stageErr = pcall(stageClosureParticle, state, resourceKey, particle)
    if not staged then
      return nil, structuredFailure(stageErr)
    end
    local source = particle.source
    particleProvenance[#particleProvenance + 1] =
      { resourceKey = resourceKey, archiveSymbol = source.archiveSymbol, memberId = source.memberId }
  end
  return particleProvenance
end

-- Pairs each lone pending character with the one staged palette its
-- creating instruction carries. Two different palettes claiming one
-- character fail the build.
---@param state BattleEffectStaging
---@param instructions BattleAnimationInstruction[]
---@return table<string, string> palette key by character key
local function pairPendingCharacterPalettes(state, instructions)
  local pairByCharacter = {}
  for _, instruction in ipairs(instructions) do
    if type(instruction.resourceKeys) == "table" then
      local characters, palettes = {}, {}
      for _, key in pairs(instruction.resourceKeys) do
        if state.pendingCharacterRasters[key] ~= nil then
          characters[#characters + 1] = key
        elseif type(state.resolvedResources[key]) == "table" and state.resolvedResources[key].kind == "palette" then
          palettes[#palettes + 1] = key
        end
      end
      if #palettes == 1 then
        for _, characterKey in ipairs(characters) do
          local paired = pairByCharacter[characterKey]
          if paired ~= nil and paired ~= palettes[1] then
            error(
              Errors.new(
                "BATTLE_EFFECT_CLOSURE_UNRESOLVED",
                "managed sprite character pairs with more than one staged palette",
                { effectKey = state.effectKey, resourceKey = characterKey }
              ),
              0
            )
          end
          pairByCharacter[characterKey] = palettes[1]
        end
      end
    end
  end
  return pairByCharacter
end

-- Rewrites every exact resource-key string inside one value tree.
---@param value unknown program or provenance subtree
---@param renames table<string, string> replacement key by original key
local function renameResourceKeys(value, renames)
  if type(value) ~= "table" then
    return
  end
  for field, nested in pairs(value) do
    if type(nested) == "string" and renames[nested] ~= nil then
      value[field] = renames[nested]
    else
      renameResourceKeys(nested, renames)
    end
  end
end

-- Rasterize every pending character tile set through its paired source
-- palette into the exact RGBA drawable the live image upload path
-- requires. A character with no discoverable palette fails the build
-- instead of publishing raw Nitro bitfields. The drawable's identity is
-- the character and palette pair: effects pairing one character set with
-- different palettes publish distinct shared resources instead of
-- contradicting one content-addressed artifact.
---@param state BattleEffectStaging
---@param program table<string, unknown> lowered program whose resource references follow the rasters
local function rasterizePendingCharacters(state, program)
  if next(state.pendingCharacterRasters) == nil then
    return
  end
  local instructions = program.instructions --[[@as BattleAnimationInstruction[] ]]
  local pairByCharacter = pairPendingCharacterPalettes(state, instructions)
  local renames = {}
  for characterKey, pending in pairs(state.pendingCharacterRasters) do
    local paletteKey = pending.paletteKey or pairByCharacter[characterKey]
    local paletteDescriptor = paletteKey ~= nil and state.resolvedResources[paletteKey] or nil
    local palettePayload = paletteDescriptor ~= nil and state.resourcePayloads[paletteDescriptor.payload] or nil
    -- Staged palettes carry their decoded colors field, the same record
    -- shape the runtime sprite task consumes: unwrap once here instead
    -- of publishing raw color lists beside wrapped records.
    local paletteColors = type(palettePayload) == "table" and palettePayload.colors or nil
    if type(paletteColors) ~= "table" or type(paletteColors[1]) ~= "table" or paletteColors[1].r == nil then
      error(
        Errors.new("BATTLE_EFFECT_CLOSURE_UNRESOLVED", "managed sprite character has no paired staged palette", {
          effectKey = state.effectKey,
          resourceKey = characterKey,
          role = pending.role,
        }),
        0
      )
    end
    local tileSize = pending.chars.depth == 3 and 32 or 64
    local tileCount = math.floor(#pending.chars.tiles / tileSize)
    local raster = G2dRasterizer.renderTileStrip(pending.chars, { colors = paletteColors }, 0, tileCount, 0, {
      role = "battle effect " .. state.effectKey .. " " .. pending.role .. " characters",
    })
    local characterDescriptor = state.resolvedResources[characterKey]
    assert(
      paletteDescriptor ~= nil and characterDescriptor ~= nil,
      "rasterized character and palette descriptors are staged"
    )
    local rasterKey = characterKey .. "/palette/" .. paletteDescriptor.contentIdentity
    local rasterPath = BattlePresentationCache.globalResourcePath(rasterKey)
    state.resourcePayloads[pending.payloadPath] = nil
    state.resolvedResources[characterKey] = nil
    state.resolvedResources[rasterKey] = {
      kind = characterDescriptor.kind,
      contentIdentity = Hashing.sha1hex(
        characterDescriptor.contentIdentity .. ":" .. paletteDescriptor.contentIdentity
      ),
      payload = rasterPath,
    }
    state.resourcePayloads[rasterPath] = {
      width = raster.width,
      height = raster.height,
      rgba8888 = raster.pixels,
    }
    renames[characterKey] = rasterKey
  end
  renameResourceKeys(program, renames)
  renameResourceKeys(state.resolvedSourceInputs, renames)
end

-- Validates the published effect record, re-raising a schema failure with
-- the failing instruction's source offset and continuation slot.
---@param effect BattlePresentationEffect
---@param sourceOffsets table<integer, integer>|nil source offset by instruction index
local function validateEffect(effect, sourceOffsets)
  local effectSchema = require("libs.assets.src.battle.BattleAnimationSchema")
  local valid, validationError = pcall(effectSchema.assertEffect, {
    schema = effect.schema,
    key = effect.key,
    catalogIdentity = effect.catalogIdentity,
    program = effect.program,
    dependencies = effect.dependencies,
    resources = effect.resources,
    requiredContext = effect.requiredContext,
    displayPolicy = effect.displayPolicy,
  })
  if valid then
    return
  end
  local validation = structuredFailure(validationError)
  local diagnosticContext = {}
  for key, value in pairs(validation.context) do
    diagnosticContext[key] = value
  end
  diagnosticContext.effectKey = effect.key
  local instructionIndex = validation.message:match("instructions%[(%d+)%]")
  if instructionIndex ~= nil then
    local index = tonumber(instructionIndex)
    assert(index ~= nil, "schema instruction index parses as an integer")
    diagnosticContext.instructionIndex = index
    if sourceOffsets ~= nil then
      diagnosticContext.sourceOffset = sourceOffsets[index]
    end
    local instruction = effect.program.instructions[index]
    if instruction ~= nil then
      diagnosticContext.continuationSlot = instruction.continuationSlot
    end
  end
  error(Errors.new(validation.code, validation.message, diagnosticContext), 0)
end

-- Compile one independently requested effect: a closed normalized program
-- lowered through the animation compiler with its transitive resources and
-- typed context. Source selection follows asm/overlay_07.s ov07_0221C01C
-- (pret/pokeheartgold@9d8b7591f09b65804da2fb2dfd56f320633e0d36).
---@param romFs RomFs
---@param opts? { versionId?: string }
---@param effectKey string flat semantic effect key
---@return BattlePresentationEffect|nil effect artifact
---@return unknown|nil reason
function BattlePresentationCompiler.compileEffect(romFs, opts, effectKey)
  opts = opts or {}
  local versionId = opts.versionId or romFs:version()
  checkVersion(versionId)
  local animationSources = require("romdump.src.config.BattleAnimationSources")
  local route, stream, sourceErr = readEffectSource(romFs, animationSources, effectKey)
  if route == nil then
    return nil, sourceErr
  end
  ---@type BattleEffectStaging
  local state = {
    romFs = romFs,
    effectKey = effectKey,
    sources = animationSources,
    resolvedResources = {},
    resourcePayloads = {},
    sourceInputs = {},
    resolvedSourceInputs = {},
    archives = {},
    managedSpriteResources = {},
    managedSpriteCapacities = {},
    -- Managed-sprite and background character tile sets staged as raw
    -- tile data until rasterizePendingCharacters pairs each with its
    -- palette, so no staged texture keeps raw Nitro bitfields.
    pendingCharacterRasters = {},
    particleByBattler = {},
    decodedParticleResources = {},
  }
  local function resolveSourceInput(role, operands)
    return (SOURCE_INPUT_RESOLVERS[role] or resolveSelectedSourceInput)(state, role, operands)
  end
  local AnimationCompiler = require("romdump.src.digest.battle.BattleAnimationCompiler")
  local ok, program = pcall(AnimationCompiler.compile, {
    key = effectKey,
    stream = stream,
    resolveSourceInput = resolveSourceInput,
  })
  if not ok then
    return nil, structuredFailure(program)
  end
  assert(type(program) == "table", "animation compiler returns a program")
  local effectProgram = {
    entry = program.entry,
    instructions = program.instructions,
    subprograms = program.subprograms,
    taskKinds = program.taskKinds,
  }
  local requiredContext = {
    actors = { type = "battle-actors" },
    targets = { type = "target-actors" },
    attackerPosition = { type = "battler-position" },
    targetPosition = { type = "battler-position" },
  }
  for _, instruction in ipairs(effectProgram.instructions) do
    collectRequiredContext(requiredContext, instruction)
  end
  if type(effectProgram.subprograms) ~= "table" then
    return nil,
      Errors.new("BATTLE_EFFECT_CLOSURE_UNRESOLVED", "effect program carries no subprogram closure", {
        effectKey = effectKey,
        archiveSymbol = route.archiveSymbol,
        memberId = route.memberId,
        resolvedSourceInputs = state.resolvedSourceInputs,
        resourceDescriptors = state.resolvedResources,
        resourcePayloads = state.resourcePayloads,
      })
  end
  for _, subprogram in pairs(effectProgram.subprograms) do
    collectRequiredContext(requiredContext, subprogram)
  end
  local audioProvenance, audioErr = effectAudioProvenance(state, effectProgram.instructions)
  if audioProvenance == nil then
    return nil, audioErr
  end
  local particleProvenance, particleErr = stageClosureParticles(state, effectProgram.instructions)
  if particleProvenance == nil then
    return nil, particleErr
  end
  local rasterOk, rasterErr = pcall(rasterizePendingCharacters, state, effectProgram)
  if not rasterOk then
    return nil, structuredFailure(rasterErr)
  end
  local effect = {
    schema = require("libs.assets.src.battle.BattleAnimationSchema").EFFECT_SCHEMA,
    key = effectKey,
    catalogIdentity = versionId .. ":" .. romFs:metadata().sha1,
    program = effectProgram,
    dependencies = sortedSetValues(state.resolvedResources),
    resources = state.resolvedResources,
    requiredContext = requiredContext,
    resourcePayloads = state.resourcePayloads,
    displayPolicy = rootDisplayPolicy(romFs, route),
    provenance = {
      archiveSymbol = route.archiveSymbol,
      memberId = route.memberId,
      sourceInputs = state.sourceInputs,
      resolvedSourceInputs = state.resolvedSourceInputs,
      audio = audioProvenance,
      particle = particleProvenance,
    },
  }
  validateEffect(effect, program.sourceOffsets)
  return effect
end

-- Stage one compiled effect through a worker artifact: the schema-valid
-- record and the completion marker. Returns the marker.
---@param artifact PreparedArtifact
---@param effect BattlePresentationEffect compileEffect record
---@param marker string completion marker
---@return string marker
function BattlePresentationCompiler.stageEffect(artifact, effect, marker)
  assert(type(marker) == "string" and marker ~= "", "effect staging requires its marker")
  local stage = artifact
  artifact:addOwnedRoot(BattlePresentationCache.effectPath(effect.key))
  artifact:addOwnedRoot(BattlePresentationCache.effectMarkerPath(effect.key))
  local resourcePaths = {}
  local referencedPaths = {}
  for _, descriptor in pairs(effect.resources) do
    assert(
      effect.resourcePayloads[descriptor.payload] ~= nil,
      "effect resource payload must be decoded before publication: " .. descriptor.payload
    )
    if not referencedPaths[descriptor.payload] then
      referencedPaths[descriptor.payload] = true
      resourcePaths[#resourcePaths + 1] = descriptor.payload
    end
  end
  for path in pairs(effect.resourcePayloads) do
    assert(referencedPaths[path], "decoded effect payload must have a semantic resource descriptor: " .. path)
  end
  table.sort(resourcePaths)
  for _, path in ipairs(resourcePaths) do
    artifact:addOwnedRoot(path)
    stage:writeLua(path, effect.resourcePayloads[path])
  end
  stage:writeLua(BattlePresentationCache.effectPath(effect.key), {
    schema = effect.schema,
    key = effect.key,
    catalogIdentity = effect.catalogIdentity,
    program = effect.program,
    dependencies = effect.dependencies,
    resources = effect.resources,
    requiredContext = effect.requiredContext,
    displayPolicy = effect.displayPolicy,
  })
  stage:write(BattlePresentationCache.effectMarkerPath(effect.key), marker)
  return marker
end

-- The content identity behind one effect completion marker.
---@param romSha1 string
---@param effect BattlePresentationEffect compileEffect record
---@return string marker
function BattlePresentationCompiler.effectMarker(romSha1, effect)
  local payloadHashes = {}
  for path, payload in pairs(effect.resourcePayloads) do
    payloadHashes[path] = Hashing.hashLua(payload)
  end
  return BattlePresentationCache.marker(
    romSha1,
    Hashing.hashLua({
      key = effect.key,
      program = effect.program,
      dependencies = effect.dependencies,
      resources = effect.resources,
      requiredContext = effect.requiredContext,
      displayPolicy = effect.displayPolicy,
      payloads = payloadHashes,
    })
  )
end

return BattlePresentationCompiler
