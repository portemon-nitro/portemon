-- Safari area customizer source closure in the ready dumps: the
-- message bank the editor prints from carries every role it reads
-- (slot menu, confirmations, category labels, page and count
-- templates, and the twelve area names), and the twelve area picture
-- members are pairwise distinct character payloads. Source facts are
-- asserted as counts and identities, never as copied dump bytes.

local Assert = require("tests.support.Assert")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local Lz10 = require("romdump.src.digest.Lz10")
local Narc = require("libs.nds.src.nitro.Narc")
local RomSuite = require("tests.rom.support.RomSuite")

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

local suite = RomSuite.fromFacts(T)
suite.metadata.tags = { "safari" }
return suite
