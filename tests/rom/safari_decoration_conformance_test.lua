-- Safari decoration source closure in the ready dumps: the message
-- bank the arrangement application prints from carries every role it
-- reads (place messages, four errors, back label, page template,
-- twenty-four names and twenty-four descriptions), the 2D archive
-- carries the thirteen members the application loads with their
-- native shapes, and the model-info members name the animation
-- companions the preview attaches. Source facts are asserted as
-- counts, kinds, and identities, never as copied dump bytes.

local Assert = require("tests.support.Assert")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local Lz10 = require("romdump.src.digest.Lz10")
local Narc = require("libs.nds.src.nitro.Narc")
local RomSuite = require("tests.rom.support.RomSuite")

local T = {}

local MESSAGE_PATH = "a/0/2/7"
local DECORATION_BANK = 430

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
  return plain(assert(archive:readMember(memberId), "member " .. memberId .. " must exist in the dump"))
end

-- Bank 430 decodes in every ready edition and carries at least the
-- sixty-two messages the application reads by fixed identity.
function T.decoration_message_bank_carries_every_role(romFs, _)
  local reader = assert(romFs.readSourcePath, "the dump reader exposes source paths")
  local bytes, err = reader(romFs, MESSAGE_PATH)
  Assert.notNil(bytes, "the dump must expose the message archive: " .. tostring(err))
  local archive, narcErr = Narc.open(assert(bytes), MESSAGE_PATH)
  Assert.notNil(archive, "the message archive must open: " .. tostring(narcErr))
  local bank = assert(
    FieldMessageBank.decode(memberBytes(assert(archive), DECORATION_BANK), { label = "decoration bank" }),
    "bank 430 decodes"
  )
  Assert.isTrue(#bank.messages > 61, "bank 430 carries past the twenty-four descriptions")
  for messageId = 0, 61 do
    local message = bank.messages[messageId + 1]
    Assert.notNil(message, "message " .. messageId .. " exists")
    Assert.isTrue(#message.raw > 1, "message " .. messageId .. " carries text beyond its terminator")
    Assert.equal(message.messageId, messageId, "message " .. messageId .. " keeps its identity")
  end
end

-- The decoration archive resolves by its retail symbol and carries
-- the thirteen members the application reads: two character sets,
-- two palettes, five screens, and the sprite companions.
function T.decoration_archive_carries_the_loaded_member_census(romFs, _)
  local entry = assert(romFs:resolvedNarc("NARC_a_2_2_3"), "the decoration archive must resolve")
  Assert.equal(entry.path, "a/2/2/3", "the decoration archive resolves to its retail path")
  local archive = assert(romFs:openNarc("NARC_a_2_2_3"))
  Assert.equal(archive:memberCount(), 13, "the decoration archive carries all thirteen members")
  for _, memberId in ipairs({ 0, 4, 9 }) do
    local palette = assert(
      G2dDecoder.decodePalette(memberBytes(archive, memberId), { label = "decoration palette" }),
      "palette member " .. memberId .. " decodes"
    )
    Assert.isTrue(#palette.colors > 0, "palette member " .. memberId .. " carries colors")
  end
  for _, memberId in ipairs({ 2, 3, 6, 7, 8 }) do
    local screen = assert(
      G2dDecoder.decodeScreen(memberBytes(archive, memberId), { label = "decoration screen" }),
      "screen member " .. memberId .. " decodes"
    )
    Assert.equal(screen.width, 256, "screen member " .. memberId .. " spans the native width")
  end
  local mainModel = assert(G2dDecoder.decodeScreen(memberBytes(archive, 2), { label = "model backdrop" }))
  local mainSecond = assert(G2dDecoder.decodeScreen(memberBytes(archive, 3), { label = "second main screen" }))
  Assert.equal(mainModel.height, 192, "the model backdrop screen is one display tall")
  Assert.equal(mainSecond.height, 192, "the second main screen is one display tall")
  Assert.isFalse(
    memberBytes(archive, 6) == memberBytes(archive, 7),
    "the list and confirm sub-screens are distinct members"
  )
  for _, memberId in ipairs({ 1, 5, 10 }) do
    Assert.notNil(
      G2dDecoder.decodeChar(memberBytes(archive, memberId), { label = "decoration character" }),
      "character member " .. memberId .. " decodes"
    )
  end
  Assert.notNil(
    G2dDecoder.decodeCell(memberBytes(archive, 11), { label = "decoration sprite cells" }),
    "the sprite cells decode"
  )
  Assert.notNil(
    G2dDecoder.decodeAnimation(memberBytes(archive, 12), { label = "decoration sprite animation" }),
    "the sprite animation decodes"
  )
end

-- The model archives carry one model and one info member per build
-- model, and the animated companions name their animation members in
-- the animation archive: fountain and water-hole water motion, both
-- flag waves, and the lamp's four day/night companions.
function T.object_model_archives_carry_the_companion_closure(romFs, _)
  local models = assert(romFs:openNarc("NARC_a_0_4_0"), "the build model archive must open")
  local infos = assert(romFs:openNarc("NARC_a_1_0_7"), "the model info archive must open")
  local anims = assert(romFs:openNarc("NARC_a_1_0_6"), "the animation archive must open")
  Assert.equal(models:memberCount(), infos:memberCount(), "every build model carries its info member")
  local function animIds(buildModel)
    local bytes = memberBytes(infos, buildModel)
    Assert.equal(#bytes, 24, "model info member " .. buildModel .. " is one record")
    local ids = {}
    for slot = 1, 4 do
      local at = 9 + (slot - 1) * 4
      local value = string.byte(bytes, at)
        + string.byte(bytes, at + 1) * 256
        + string.byte(bytes, at + 2) * 65536
        + string.byte(bytes, at + 3) * 16777216
      ids[slot] = value
    end
    return ids
  end
  Assert.equal(animIds(199)[1], 244, "the fountain model names the first water animation companion")
  Assert.equal(animIds(200)[1], 245, "the water-hole model names its palette animation companion")
  Assert.equal(animIds(209)[1], 250, "the male flag names its wave companion")
  Assert.equal(animIds(210)[1], 251, "the female flag names her wave companion")
  local lamp = animIds(211)
  Assert.deepEqual(
    { lamp[1], lamp[2], lamp[3], lamp[4] },
    { 246, 247, 248, 249 },
    "the lamp names its four day/night companions"
  )
  local shrubbery = animIds(189)
  Assert.equal(shrubbery[1], 0xFFFFFFFF, "a static model's first animation slot stays empty")
  for _, animId in ipairs({ 244, 245, 246, 247, 248, 249, 250, 251 }) do
    Assert.isTrue(#memberBytes(anims, animId) > 0, "animation companion " .. animId .. " exists in its archive")
  end
end

local suite = RomSuite.fromFacts(T)
suite.metadata.tags = { "safari" }
return suite
