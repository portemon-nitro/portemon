-- Safari decoration source closure in the ready dumps: the message
-- bank the arrangement application prints from carries every role it
-- reads (place messages, four errors, back label, page template,
-- twenty-four names and twenty-four descriptions), the 2D archive
-- carries the thirteen members the application loads with their
-- native shapes, and the model-info members name the animation
-- companions the preview attaches. Source facts are asserted as
-- counts, kinds, and identities, never as copied dump bytes.

local Assert = require("tests.support.Assert")
local AudioCache = require("libs.assets.src.audio.AudioCache")
local AudioCompiler = require("romdump.src.digest.audio.AudioCompiler")
local ArtifactJobs = require("romdump.src.build.ArtifactJobs")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
local G2dDecoder = require("romdump.src.digest.ui.G2dDecoder")
local GameAudio = require("game.hgss.src.audio.GameAudio")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local Lz10 = require("romdump.src.digest.Lz10")
local Narc = require("libs.nds.src.nitro.Narc")
local RomSuite = require("tests.rom.support.RomSuite")
local Sdat = require("libs.nds.src.nitro.sound.Sdat")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")

local T = {}

local MESSAGE_PATH = "a/0/2/7"
local DECORATION_BANK = 430
local SDAT_PATH = "data/sound/gs_sound_data.sdat"
-- The field town music the continuity proof starts before the cues:
-- its bank is staged as a fixture prerequisite so the proof observes a
-- genuinely playing BGM, never a silent placeholder.
local FIELD_MUSIC_SYMBOL = "SEQ_GS_T_WAKABA"
local FIELD_MUSIC_BANK = "702"
local AUDIO_SYMBOLS = {
  "SEQ_SE_DP_BUTTON3",
  "SEQ_SE_DP_SELECT",
  "SEQ_SE_DP_BOX03",
  "SEQ_SE_DP_SELECT5",
  "SEQ_SE_DP_BUTTON9",
}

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

-- Every real decoration cue resolves through the adopted audio index
-- to a planned bank, and the decoration dependency graph carries
-- exactly those banks beside the shared families, the object-model
-- closure, and the catalog: no unrelated bank joins and the full
-- audio summary never enrolls. The retail sound-only group behind
-- the application entry is a resource group, not a cue or music
-- identity: its entries are real sequences and none of them is an
-- app cue.
function T.audio_cues_resolve_to_exact_bank_dependencies(romFs, versionId)
  local plan =
    assert(AudioCompiler.plan(romFs), versionId .. " audio catalog plan resolves from the source sound archive")
  local plannedBanks = {}
  for _, bankPlan in ipairs(plan.bankPlans) do
    plannedBanks[bankPlan.bankId] = true
  end
  local requiredBanks = {}
  local cueSet = {}
  for _, symbol in ipairs(AUDIO_SYMBOLS) do
    cueSet[symbol] = true
    local sequenceId = plan.index.sequenceBySymbol[symbol]
    Assert.notNil(sequenceId, versionId .. " audio index resolves real decoration cue " .. symbol)
    assert(sequenceId ~= nil, "sequence resolution asserted above")
    local sequence = plan.index.sequences[sequenceId]
    Assert.notNil(sequence, versionId .. " audio index carries the record for " .. symbol)
    assert(sequence ~= nil, "sequence record asserted above")
    Assert.isTrue(type(sequence.bankId) == "number", versionId .. " cue " .. symbol .. " names its bank")
    requiredBanks[sequence.bankId] = true
    Assert.isTrue(
      plannedBanks[sequence.bankId] == true,
      versionId .. " planned bank closure covers the bank behind " .. symbol
    )
  end
  local dependencies, complete = ArtifactJobs.dependencies("safari-decoration", "global", { audioPlan = plan })
  Assert.isTrue(complete, versionId .. " decoration dependencies are complete against the adopted audio index")
  local seen = {}
  for _, job in ipairs(assert(dependencies, "decoration dependencies asserted above")) do
    local jobKey = job.kind .. ":" .. job.key
    Assert.isNil(seen[jobKey], versionId .. " decoration dependencies carry no duplicate: " .. jobKey)
    seen[jobKey] = true
  end
  Assert.isTrue(seen["field-ui:global"] == true, versionId .. " decoration dependencies carry the field UI family")
  Assert.isTrue(seen["field-font:global"] == true, versionId .. " decoration dependencies carry the field font family")
  Assert.isTrue(
    seen["safari-object-models:global"] == true,
    versionId .. " decoration dependencies keep the object-model closure"
  )
  Assert.isTrue(
    seen["audio-catalog:global"] == true,
    versionId .. " decoration dependencies carry the shared audio catalog"
  )
  Assert.isNil(
    seen["audio-summary:global"],
    versionId .. " decoration dependencies never enroll the full audio summary"
  )
  local requiredCount = 0
  for bankId in pairs(requiredBanks) do
    requiredCount = requiredCount + 1
    Assert.isTrue(
      seen["audio-bank:" .. tostring(bankId)] == true,
      versionId .. " decoration dependencies carry the resolved bank " .. tostring(bankId)
    )
  end
  local dependencyCount = 0
  for _ in pairs(seen) do
    dependencyCount = dependencyCount + 1
  end
  Assert.equal(
    dependencyCount,
    requiredCount + 4,
    versionId .. " decoration dependencies carry no bank beyond the resolved real cue banks"
  )

  local sdatBytes = assert(romFs:readSourcePath(SDAT_PATH), versionId .. " sound archive reads from the dump")
  local sdat = assert(Sdat.open(sdatBytes, SDAT_PATH), versionId .. " sound archive opens")
  local groupId = nil
  for id, name in pairs(sdat.symbols.groups or {}) do
    if name == "GROUP_SE_NAMEIN" then
      groupId = id
    end
  end
  Assert.notNil(groupId, versionId .. " sound archive names the NAMEIN resource group")
  assert(groupId ~= nil, "group resolution asserted above")
  local group = assert(sdat.groups[groupId], versionId .. " NAMEIN group record resolves")
  Assert.isTrue(#group.entries > 0, versionId .. " NAMEIN group carries entries")
  for _, entry in ipairs(group.entries) do
    Assert.equal(entry.type, 0, versionId .. " NAMEIN group entries are sequence resources")
    local member = plan.index.sequences[entry.id]
    Assert.notNil(member, versionId .. " NAMEIN entry " .. tostring(entry.id) .. " resolves as a sequence")
    assert(member ~= nil, "group entry resolution asserted above")
    Assert.isTrue(
      cueSet[member.symbol] == nil,
      versionId .. " NAMEIN entry " .. tostring(member.symbol) .. " is not an app cue masquerading as group membership"
    )
  end
end

-- Every decoration cue starts through the real sound owner over the
-- prepared app closure: each resolves to the bank its index record
-- names, the effect reaches the output host as audible samples, and
-- starting it never installs or disturbs the current music. The
-- silent case stays silent, a playing field BGM keeps its identity
-- and keeps sounding across the cues, and stopping it leaves the
-- next cue with no music installed.
function T.app_cues_play_from_their_resolved_banks_with_field_music_continuous(_, versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local index = cacheFs:loadLua(AudioCache.indexPath())
  Assert.notNil(index, versionId .. " decoration closure stages the audio catalog its cues resolve through")
  assert(index ~= nil, "audio catalog asserted above")
  local output = FakeAudioOutput.new()
  local runtime, releaseRuntime = SelectedAssetRuntimeFixture.new(cacheFs)
  local core
  local ok, err = xpcall(function()
    core = GameAudio.compose({
      cacheFs = cacheFs,
      outputRate = 32768,
      outputHost = { audio = output.audio, sound = output.sound },
      acquireSource = SelectedAssetRuntimeFixture.acquireSource(runtime),
    })
    local sound = core.sound
    local function pump(elapsed)
      for _ = 1, elapsed do
        sound:updateSoundFrame()
        local sink = assert(core.sink, versionId .. " audio composition carries its output sink")
        sink:update()
      end
    end
    local function audibleSince(firstChunk)
      for chunkIndex = firstChunk, #output.chunks do
        if output.chunks[chunkIndex].nonZero then
          return true
        end
      end
      return false
    end
    local function playAudible(symbol)
      local firstChunk = #output.chunks + 1
      Assert.isTrue(sound:play(symbol), versionId .. " " .. symbol .. " starts through the sound owner")
      Assert.isTrue(sound:isEffectPlaying(symbol), versionId .. " " .. symbol .. " is playing on its player")
      for _ = 1, 240 do
        pump(1)
        if audibleSince(firstChunk) then
          break
        end
      end
      Assert.isTrue(
        audibleSince(firstChunk),
        versionId .. " " .. symbol .. " reaches the output host as audible samples from its resolved bank"
      )
    end
    for _, symbol in ipairs(AUDIO_SYMBOLS) do
      local sequenceId =
        assert(index.sequenceBySymbol[symbol], versionId .. " prepared audio index resolves " .. symbol)
      local sequence = assert(index.sequences[sequenceId], versionId .. " prepared index carries " .. symbol)
      Assert.equal(sequence.symbol, symbol, versionId .. " prepared index names " .. symbol)
      local bankRecord =
        assert(index.banks[sequence.bankId], versionId .. " prepared index carries the bank for " .. symbol)
      Assert.equal(
        bankRecord.id,
        sequence.bankId,
        versionId .. " bank behind " .. symbol .. " carries its index identity"
      )
      local bank = cacheFs:loadLua(AudioCache.bankPath(bankRecord.id))
      Assert.notNil(
        bank,
        versionId .. " prepared bank for " .. symbol .. " loads at " .. AudioCache.bankPath(bankRecord.id)
      )
      assert(bank ~= nil, "bank load asserted above")
      Assert.equal(bank.id, bankRecord.id, versionId .. " bank behind " .. symbol .. " carries its index identity")
      Assert.equal(
        bank.symbol,
        bankRecord.symbol,
        versionId .. " bank behind " .. symbol .. " carries its index symbol"
      )
    end

    Assert.isNil(sound:currentMusic(), versionId .. " no music is current before the decoration cues")
    for _, symbol in ipairs(AUDIO_SYMBOLS) do
      playAudible(symbol)
      Assert.isNil(sound:currentMusic(), versionId .. " " .. symbol .. " installs no music in the silent field")
      Assert.isFalse(sound:isMusicFadeActive(), versionId .. " " .. symbol .. " starts no music fade")
      sound:stop(symbol)
    end

    local musicSequenceId = assert(
      index.sequenceBySymbol[FIELD_MUSIC_SYMBOL],
      versionId .. " prepared audio index resolves the field music " .. FIELD_MUSIC_SYMBOL
    )
    Assert.isTrue(
      sound:playMusic(FIELD_MUSIC_SYMBOL),
      versionId .. " field music " .. FIELD_MUSIC_SYMBOL .. " starts through the sound owner"
    )
    Assert.equal(
      sound:currentMusic(),
      musicSequenceId,
      versionId .. " the playing field music is the current music before the cues"
    )
    pump(30)
    for _, symbol in ipairs(AUDIO_SYMBOLS) do
      playAudible(symbol)
      Assert.equal(
        sound:currentMusic(),
        musicSequenceId,
        versionId .. " " .. symbol .. " leaves the playing field music identity untouched"
      )
      Assert.isTrue(
        sound:isEffectPlaying(FIELD_MUSIC_SYMBOL),
        versionId .. " field music keeps playing across " .. symbol
      )
      Assert.isFalse(sound:isMusicFadeActive(), versionId .. " " .. symbol .. " starts no music fade")
      sound:stop(symbol)
    end
    local musicFirstChunk = #output.chunks + 1
    pump(120)
    Assert.isTrue(audibleSince(musicFirstChunk), versionId .. " field music keeps sounding after the decoration cues")

    Assert.isTrue(sound:stopMusic(), versionId .. " field music stops on exit")
    Assert.isNil(sound:currentMusic(), versionId .. " no music is current after exit")
    playAudible(AUDIO_SYMBOLS[1])
    Assert.isNil(sound:currentMusic(), versionId .. " a cue on reopen installs no music")
    sound:stop(AUDIO_SYMBOLS[1])
  end, debug.traceback)
  if core ~= nil then
    pcall(core.dispose, core)
  end
  releaseRuntime()
  if not ok then
    error(versionId .. ": " .. tostring(err), 0)
  end
end

local suite = RomSuite.fromFacts(T)
suite.metadata.tags = { "safari" }
-- The prepared snapshot is the app closure under test (plus the field
-- music bank fixture): the catalog and exact cue banks reach the
-- playback proof only through the app dependency closure.
suite.metadata.derivedAssets = { "safari-decoration:global", "audio-bank:" .. FIELD_MUSIC_BANK }
return suite
