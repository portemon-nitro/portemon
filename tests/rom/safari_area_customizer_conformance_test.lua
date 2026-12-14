-- Safari area customizer source closure in the ready dumps: the
-- message bank the editor prints from carries every role it reads
-- (slot menu, confirmations, category labels, page and count
-- templates, and the twelve area names), and the twelve area picture
-- members are pairwise distinct character payloads. Source facts are
-- asserted as counts and identities, never as copied dump bytes.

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
local SafariAreaCustomizerCompiler = require("romdump.src.digest.ui.SafariAreaCustomizerCompiler")
local SafariAreaCustomizerSources = require("romdump.src.config.SafariAreaCustomizerSources")
local Sdat = require("libs.nds.src.nitro.sound.Sdat")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")

local T = {}

local MESSAGE_PATH = "a/0/2/7"
local CUSTOMIZER_BANK = 429
local SDAT_PATH = "data/sound/gs_sound_data.sdat"
-- The field town music the continuity proof starts before the cues:
-- its bank is staged as a fixture prerequisite so the proof observes a
-- genuinely playing BGM, never a silent placeholder.
local FIELD_MUSIC_SYMBOL = "SEQ_GS_T_WAKABA"
local FIELD_MUSIC_BANK = "702"
local AUDIO_SYMBOLS = {
  "SEQ_SE_DP_SELECT",
  "SEQ_SE_DP_BUTTON3",
  "SEQ_SE_DP_SELECT5",
  "SEQ_SE_DP_SYU02",
  "SEQ_SE_DP_BUTTON9",
}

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

-- Every real customizer cue resolves through the adopted audio index
-- to a planned bank, and the customizer dependency graph carries
-- exactly those banks beside the shared families and catalog: no
-- unrelated bank joins and the full audio summary never enrolls.
-- The retail sound-only group behind the application entry is a
-- resource group, not a cue or music identity: its entries are real
-- sequences on one of the cue banks, and none of them is an app cue.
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
    Assert.notNil(sequenceId, versionId .. " audio index resolves real customizer cue " .. symbol)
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
  local dependencies, complete = ArtifactJobs.dependencies("safari-area-customizer", "global", { audioPlan = plan })
  Assert.isTrue(complete, versionId .. " customizer dependencies are complete against the adopted audio index")
  local seen = {}
  for _, job in ipairs(assert(dependencies, "customizer dependencies asserted above")) do
    local jobKey = job.kind .. ":" .. job.key
    Assert.isNil(seen[jobKey], versionId .. " customizer dependencies carry no duplicate: " .. jobKey)
    seen[jobKey] = true
  end
  Assert.isTrue(seen["field-ui:global"] == true, versionId .. " customizer dependencies carry the field UI family")
  Assert.isTrue(seen["field-font:global"] == true, versionId .. " customizer dependencies carry the field font family")
  Assert.isTrue(
    seen["audio-catalog:global"] == true,
    versionId .. " customizer dependencies carry the shared audio catalog"
  )
  Assert.isNil(
    seen["audio-summary:global"],
    versionId .. " customizer dependencies never enroll the full audio summary"
  )
  local requiredCount = 0
  for bankId in pairs(requiredBanks) do
    requiredCount = requiredCount + 1
    Assert.isTrue(
      seen["audio-bank:" .. tostring(bankId)] == true,
      versionId .. " customizer dependencies carry the resolved bank " .. tostring(bankId)
    )
  end
  local dependencyCount = 0
  for _ in pairs(seen) do
    dependencyCount = dependencyCount + 1
  end
  Assert.equal(
    dependencyCount,
    requiredCount + 3,
    versionId .. " customizer dependencies carry no bank beyond the resolved real cue banks"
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
    Assert.isTrue(
      requiredBanks[member.bankId] == true,
      versionId .. " NAMEIN entry " .. tostring(member.symbol) .. " rides a bank the app cues already resolve through"
    )
  end
end

-- Every customizer cue starts through the real sound owner over the
-- prepared app closure: each resolves to the bank its index record
-- names, the effect reaches the output host as audible samples, and
-- starting it never installs or disturbs the current music. The
-- silent case stays silent, a playing field BGM keeps its identity
-- and keeps sounding across the cues, and stopping it leaves the
-- next cue with no music installed.
function T.app_cues_play_from_their_resolved_banks_with_field_music_continuous(_, versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local index = cacheFs:loadLua(AudioCache.indexPath())
  Assert.notNil(index, versionId .. " customizer closure stages the audio catalog its cues resolve through")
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

    Assert.isNil(sound:currentMusic(), versionId .. " no music is current before the customizer cues")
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
    Assert.isTrue(audibleSince(musicFirstChunk), versionId .. " field music keeps sounding after the customizer cues")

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
suite.metadata.derivedAssets = { "safari-area-customizer:global", "audio-bank:" .. FIELD_MUSIC_BANK }
return suite
