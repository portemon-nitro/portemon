-- Safari area customizer producer conformance: the overlay-108 art
-- archive resolves through its retail symbol in every ready edition,
-- its BG screens, characters, palettes, sprite companions, and
-- twelve area pictures decode with the shapes the application loads,
-- and the semantic compiler publishes the full closure (both unlock
-- screen variants, all twelve area pictures, and the customizer
-- message bank) through the ordinary cache reader. Assertions are
-- kinds, counts, dimensions, and identity, never copied dump bytes.

local Assert = require("tests.support.Assert")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local Lz10 = require("romdump.src.digest.Lz10")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

-- Loads a producer module that does not exist yet at this baseline.
-- The failure names the missing behavior instead of surfacing as a
-- suite load error, so the pre-implementation red stays attributable.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@param bytes string
---@return string
local function plain(bytes)
  if string.byte(bytes, 1) == 0x10 then
    return assert(Lz10.decode(bytes))
  end
  return bytes
end

---@param archive table
---@param memberId integer
---@return string
local function memberBytes(archive, memberId)
  return plain(assert(archive:readMember(memberId), "customizer member " .. memberId .. " must exist"))
end

-- The archive behind the application resolves by its retail symbol to
-- the version-local path, and carries the thirty members the
-- application reads: BG character/screen/palette sets, the sprite
-- companions, and one character member per area picture.
function T.archive_resolves_by_symbol_with_the_full_member_census(romFs, _)
  local entry = assert(romFs:resolvedNarc("NARC_a_1_6_6"), "the customizer archive must resolve")
  Assert.equal(entry.path, "a/1/6/6", "the customizer archive resolves to its retail path")
  local archive = assert(romFs:openNarc("NARC_a_1_6_6"), "the customizer archive must open")
  Assert.equal(archive:memberCount(), 30, "the customizer archive carries all thirty members")
end

-- Every member family the application loads decodes with its native
-- shape: screens are full 256x192 BG surfaces, palettes carry their
-- banks, and each of the twelve area pictures is a character member.
function T.members_decode_with_their_native_shapes(romFs, _)
  local archive = assert(romFs:openNarc("NARC_a_1_6_6"))
  for _, memberId in ipairs({ 0, 5, 11, 15 }) do
    local palette = assert(
      G2dDecoder.decodePalette(memberBytes(archive, memberId), { label = "customizer palette" }),
      "palette member " .. memberId .. " decodes"
    )
    Assert.isTrue(#palette.colors > 0, "palette member " .. memberId .. " carries colors")
  end
  for _, memberId in ipairs({ 2, 3, 4, 7, 8, 9, 10 }) do
    local screen = assert(
      G2dDecoder.decodeScreen(memberBytes(archive, memberId), { label = "customizer screen" }),
      "screen member " .. memberId .. " decodes"
    )
    Assert.equal(screen.width, 256, "screen member " .. memberId .. " spans the native width")
    Assert.equal(screen.height, 256, "screen member " .. memberId .. " spans the native height")
  end
  for _, memberId in ipairs({ 1, 6, 12 }) do
    Assert.notNil(
      G2dDecoder.decodeChar(memberBytes(archive, memberId), { label = "customizer character" }),
      "character member " .. memberId .. " decodes"
    )
  end
  Assert.notNil(
    G2dDecoder.decodeCell(memberBytes(archive, 13), { label = "customizer cells" }),
    "the unmanaged sprite cells decode"
  )
  Assert.notNil(
    G2dDecoder.decodeCell(memberBytes(archive, 16), { label = "customizer area cells" }),
    "the area sprite cells decode"
  )
  Assert.notNil(
    G2dDecoder.decodeAnimation(memberBytes(archive, 14), { label = "customizer animation" }),
    "the unmanaged sprite animation decodes"
  )
  Assert.notNil(
    G2dDecoder.decodeAnimation(memberBytes(archive, 17), { label = "customizer area animation" }),
    "the area sprite animation decodes"
  )
  for areaType = 0, 11 do
    Assert.notNil(
      G2dDecoder.decodeChar(memberBytes(archive, 18 + areaType), { label = "area picture" }),
      "area picture " .. areaType .. " decodes as character data"
    )
  end
end

-- The two unlock-variant sub-screen maps are distinct members the
-- application selects between, never one surface drawn twice.
function T.unlock_variant_screens_are_distinct_members(romFs, _)
  local archive = assert(romFs:openNarc("NARC_a_1_6_6"))
  Assert.isFalse(
    memberBytes(archive, 2) == memberBytes(archive, 3),
    "the unlocked and locked sub-screen maps differ"
  )
end

-- The compiled manifest closes over the whole application: twelve
-- distinct area pictures keyed by area type, both unlock screen
-- variants, and the message roles the window texts consume (slot
-- menu, prompts, category labels, page and count templates, and the
-- twelve area names). Every referenced image path resolves through
-- the semantic cache reader's closure walk.
function T.compiled_manifest_carries_the_full_customizer_closure(romFs, versionId)
  local Compiler = requireFeature(
    "romdump.src.digest.ui.SafariAreaCustomizerCompiler",
    versionId .. " has no safari area customizer producer yet: the compiled art closure cannot exist"
  )
  local Cache = requireFeature(
    "libs.assets.src.SafariAreaCustomizerCache",
    versionId .. " has no safari area customizer cache yet: the compiled closure cannot load"
  )
  local bundle, err = Compiler.compile(romFs, versionId)
  Assert.notNil(bundle, versionId .. " compiles the customizer closure: " .. tostring(err))
  local manifest = assert(bundle.manifest)

  local picturePaths = {}
  for areaType = 0, 11 do
    local picture = assert(manifest.areas[areaType + 1], "area picture " .. areaType .. " is published")
    Assert.equal(picture.areaType, areaType, "area pictures key by semantic area type")
    Assert.isTrue(type(picture.image) == "string", "area picture " .. areaType .. " names its image")
    Assert.isNil(picturePaths[picture.image], "area pictures never share one image")
    picturePaths[picture.image] = true
  end

  local locked = assert(manifest.screens.locked, "the locked sub-screen variant publishes")
  local unlocked = assert(manifest.screens.unlocked, "the unlocked sub-screen variant publishes")
  Assert.isFalse(locked.image == unlocked.image, "the unlock variants publish distinct screens")

  local listMenu = assert(manifest.listMenu, "the slot-menu list-menu tiles publish")
  Assert.isTrue(type(listMenu.tiles.image) == "string", "the list-menu tile strip names its image")
  Assert.isTrue(listMenu.tiles.width >= 8 and listMenu.tiles.height == 8, "the list-menu strip is one tile row")
  Assert.equal(#listMenu.palette, 16, "the list-menu palette carries its first bank")
  for _, color in ipairs(listMenu.palette) do
    Assert.isTrue(
      type(color.r) == "number" and type(color.g) == "number" and type(color.b) == "number",
      "list-menu colors carry rgb"
    )
  end

  for _, messageId in ipairs({ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 15 }) do
    Assert.notNil(manifest.messages[messageId], "message " .. messageId .. " publishes its tokens")
  end
  for areaType = 0, 11 do
    Assert.notNil(
      manifest.messages[16 + areaType],
      "the name of area type " .. areaType .. " publishes its tokens"
    )
  end

  local paths = Cache.referencedPaths(manifest)
  Assert.isTrue(#paths >= 14, "the closure references screens and pictures beyond the area set")
end

local suite = RomSuite.fromFacts(T)
suite.metadata.tags = { "safari" }
return suite
