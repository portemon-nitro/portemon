-- Safari area customizer source closure in the ready dumps: the
-- message bank the editor prints from carries every role it reads
-- (slot menu, confirmations, category labels, page and count
-- templates, and the twelve area names), and the twelve area picture
-- members are pairwise distinct character payloads. Source facts are
-- asserted as counts and identities, never as copied dump bytes.

local Assert = require("tests.support.Assert")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local Lz10 = require("romdump.src.digest.Lz10")
local Narc = require("libs.nds.src.nitro.Narc")
local RomSuite = require("tests.rom.support.RomSuite")
local SafariAreaCustomizerCompiler = require("romdump.src.digest.ui.SafariAreaCustomizerCompiler")
local SafariAreaCustomizerSources = require("romdump.src.config.SafariAreaCustomizerSources")

local T = {}

local MESSAGE_PATH = "a/0/2/7"
local CUSTOMIZER_BANK = 429

---@param archive table
---@param memberId integer
---@return string
local function plainMember(archive, memberId)
  local bytes = assert(archive:readMember(memberId), "member " .. memberId .. " must exist in the dump")
  if string.byte(bytes, 1) == 0x10 then
    return assert(Lz10.decode(bytes))
  end
  return bytes
end

-- Bank 429 decodes in every ready edition and carries at least the
-- twenty-eight messages the application reads by fixed identity:
-- four window texts, five labels, the page template, the count
-- template, and twelve area names.
function T.customizer_message_bank_carries_every_role(romFs, _)
  local reader = assert(romFs.readSourcePath, "the dump reader exposes source paths")
  local bytes, err = reader(romFs, MESSAGE_PATH)
  Assert.notNil(bytes, "the dump must expose the message archive: " .. tostring(err))
  local archive, narcErr = Narc.open(assert(bytes), MESSAGE_PATH)
  Assert.notNil(archive, "the message archive must open: " .. tostring(narcErr))
  local bank = assert(
    FieldMessageBank.decode(plainMember(assert(archive), CUSTOMIZER_BANK), { label = "customizer bank" }),
    "bank 429 decodes"
  )
  Assert.isTrue(#bank.messages > 27, "bank 429 carries past the twelve area names")
  for messageId = 0, 27 do
    local message = bank.messages[messageId + 1]
    Assert.notNil(message, "message " .. messageId .. " exists")
    Assert.isTrue(#message.raw > 1, "message " .. messageId .. " carries text beyond its terminator")
    Assert.equal(message.messageId, messageId, "message " .. messageId .. " keeps its identity")
  end
end

-- The twelve area pictures are twelve distinct payloads: no two area
-- types share a picture member.
function T.area_pictures_are_pairwise_distinct(romFs, _)
  local archive = assert(romFs:openNarc("NARC_a_1_6_6"), "the customizer archive must open")
  local seen = {}
  for areaType = 0, 11 do
    local bytes = plainMember(archive, 18 + areaType)
    Assert.isNil(seen[bytes], "area picture " .. areaType .. " repeats another picture's payload")
    seen[bytes] = true
  end
end

-- The Cancel admission mask over the native 64x24 rect at (192,168):
-- every published bit equals the source character nibble being
-- nonzero, sampled straight from the map entries and character tiles
-- (tile flips applied, palette bank irrelevant to membership), never
-- from the compiled raster the producer derives the mask from. The
-- source character set is the 4bpp depth the native text background
-- loads, so the mask admits indices 1..15 and rejects index 0.
function T.cancel_hit_mask_matches_every_source_pixel(romFs, versionId)
  local members = SafariAreaCustomizerSources.archive.members
  local archive = assert(romFs:openNarc("NARC_a_1_6_6"), "the customizer archive must open")
  local function member(memberId)
    return plainMember(archive, memberId)
  end
  local character = assert(
    G2dDecoder.decodeChar(member(members.mainChar), { label = "customizer main characters" }),
    "the MAIN character set decodes"
  )
  Assert.equal(character.depth, 3, "the MAIN character set is 4bpp, the depth the native predicate reads")
  local screen = assert(
    G2dDecoder.decodeScreen(member(members.mainScreen), { label = "customizer main screen" }),
    "the MAIN screen map decodes"
  )
  Assert.equal(screen.width, 256, "the MAIN screen spans the native width")
  Assert.isTrue(screen.height >= 192, "the MAIN screen covers the full native height")

  -- Sample the source predicate for every pixel of the rect.
  local expectedMask, opaque = {}, 0
  for row = 1, 24 do
    local y = 168 + row - 1
    local bits = {}
    for column = 1, 64 do
      local x = 192 + column - 1
      local tileX, tileY = math.floor(x / 8), math.floor(y / 8)
      local entry = assert(screen.entries[tileY * (screen.width / 8) + tileX + 1], "every native pixel names a tile")
      local localX, localY = x % 8, y % 8
      if entry.flipH then
        localX = 7 - localX
      end
      if entry.flipV then
        localY = 7 - localY
      end
      local byteOffset = entry.tile * 32 + localY * 4 + math.floor(localX / 2) + 1
      local packed = assert(character.tiles:byte(byteOffset), "the sampled character byte exists")
      local nibble = localX % 2 == 0 and packed % 16 or math.floor(packed / 16)
      bits[column] = nibble ~= 0 and "1" or "0"
      if nibble ~= 0 then
        opaque = opaque + 1
      end
    end
    expectedMask[row] = table.concat(bits)
  end
  local bundle, err = SafariAreaCustomizerCompiler.compile(romFs, versionId)
  Assert.notNil(bundle, versionId .. " compiles the customizer closure: " .. tostring(err))
  Assert.isTrue(opaque > 0, "the retail Cancel art carries opaque source pixels")

  local mask = assert(bundle.manifest).exitHitMask
  Assert.notNil(mask, "the compiled manifest publishes the Cancel hit mask")
  Assert.equal(#mask, 24, "the Cancel hit mask carries one row per native pixel row of the rect")
  for row = 1, 24 do
    Assert.equal(#mask[row], 64, "mask row " .. row .. " spans the full native rect width")
    Assert.isTrue(mask[row]:match("^[01]+$") ~= nil, "mask row " .. row .. " is dense binary")
    Assert.equal(mask[row], expectedMask[row], "mask row " .. row .. " equals the source pixels on that row")
  end
end

local suite = RomSuite.fromFacts(T)
suite.metadata.tags = { "safari" }
return suite
