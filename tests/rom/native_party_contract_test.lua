-- Byte-backed acceptance for the party family. Synthetic party, resdat,
-- message, font, status, feedback, badge, and shared-icon NARCs carry
-- every member the Lua oracle consumes; the Lua recipe leaves plus the
-- emit.bundle root must publish a bundle deep-equal to PartyAssetCompiler
-- over the same bytes with reader parity.

local Assert = require("tests.support.Assert")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local NativeAssetContract = require("libs.assets.src.NativeAssetContract")
local Schema = require("libs.script.src.Schema")
local NarcBuilder = require("tests.support.NarcBuilder")
local NdsBuilder = require("tests.support.NdsBuilder")

local T = {}

local function u16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

local function block(magic, payload)
  return magic:reverse() .. u32(8 + #payload) .. payload
end

local function container(magic, parts)
  local body = table.concat(parts)
  return magic .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #body) .. u16(0x10) .. u16(#parts) .. body
end

local function charFile(tileCount)
  local tiles = {}
  for index = 1, tileCount * 32 do
    tiles[#tiles + 1] = string.char((index * 7) % 256)
  end
  return container("RGCN", {
    block(
      "CHAR",
      u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(tileCount * 32) .. u32(0x18)
        .. table.concat(tiles)
    ),
  })
end

local function paletteFile(colorCount)
  local colors = {}
  for slot = 0, colorCount - 1 do
    colors[#colors + 1] = u16((slot * 733 + 41) % 0x8000)
  end
  colors = table.concat(colors)
  local payload = "TTLP" .. u32(24 + #colors) .. u32(3) .. u32(0) .. u32(#colors) .. u32(16) .. colors
  return "RLCN" .. string.char(0xFF, 0xFE) .. u16(0x0100) .. u32(0x10 + #payload) .. u16(0x10) .. u16(1) .. payload
end

local function screenFile(width, height, palette)
  local count = (width / 8) * (height / 8)
  local entries = {}
  local word = (palette or 0) * 4096
  for _ = 1, count do
    entries[#entries + 1] = u16(word)
  end
  return container("RCSN", {
    block("SCRN", u16(width) .. u16(height) .. u32(0) .. u32(count * 2) .. table.concat(entries)),
  })
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-party-contract",
    romSha1 = romSha1 or string.rep("c", 40),
    luaDigest = luaDigest,
    assetContract = {
      revision = DerivedAssetContract.revision,
      scriptApi = Schema.API_VERSION,
      sourceDigest = runtime.info().assetContractSourceDigest,
      definitions = NativeAssetContract,
    },
    families = families,
  }
end

local function reference(family)
  return { family = family, selector = {} }
end

local function awaitActive(session)
  local deadline = love.timer.getTime() + 15
  while true do
    local status = session:status()
    if status.state == "active" then
      return
    end
    Assert.isTrue(status.state ~= "failed", "synthetic profile must activate: " .. tostring(status.error))
    Assert.isTrue(love.timer.getTime() < deadline, "native profile activation must settle")
    love.timer.sleep(0.001)
  end
end

local function awaitReady(session, ticket)
  local deadline = love.timer.getTime() + 30
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(
        observation.state,
        "ready",
        "native operation must publish its requested outputs: "
          .. tostring(observation.error and observation.error.message or observation.error)
      )
      return
    end
    Assert.isTrue(love.timer.getTime() < deadline, "native operation must settle")
    love.timer.sleep(0.001)
  end
end

local GLYPH_B, GLYPH_O = 0x012C, 0x0139
local EOS = 0xFFFF
local EXT = 0xFFFE

local function partyMessages()
  local messages = {}
  for index = 0, 189 do
    messages[index + 1] = { GLYPH_B, GLYPH_O, EOS }
  end
  -- chooseMon (29): name substitution.
  messages[29 + 1] = { GLYPH_B, EXT, 0x0101, 1, 7, GLYPH_O, EOS }
  -- learnMove (53): two distinct move buffers.
  messages[53 + 1] = { EXT, 0x0106, 1, 5, GLYPH_B, EXT, 0x0106, 1, 9, EOS }
  -- hpRestored (65): quantity substitution, line break, dropped pause.
  messages[65 + 1] = { GLYPH_B, EXT, 0x0134, 1, 2, 0xE000, EXT, 0x0201, 0, GLYPH_O, EOS }
  -- giveHeldItem (107): item substitution slots by string buffer.
  messages[107 + 1] = { GLYPH_B, EXT, 0x0108, 1, 3, EXT, 0x0108, 1, 3, EXT, 0x0108, 1, 4, GLYPH_O, EOS }
  -- levelUp (177): prompt break.
  messages[177 + 1] = { GLYPH_B, 0x25BC, GLYPH_O, EOS }
  return messages
end

local function messagesNarc()
  local FieldMessageBank = require("romdump.src.digest.ui.FieldMessageBank")
  local members = {}
  for memberId = 0, 300 do
    members[memberId + 1] = "\0"
  end
  members[300 + 1] = FieldMessageBank.encodeForTests(partyMessages(), 0x1234)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function blankMembers(count)
  local members = {}
  for memberId = 0, count - 1 do
    members[memberId + 1] = "\0"
  end
  return members
end

local function cellBank(objects)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  return G2dBankFixture.cellBank({ objects or { { x = 0, y = 0, tile = 0, pal = 0 } } })
end

local function animBank(count, durations)
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local anims = {}
  for _ = 1, count do
    local frames = {}
    for _, duration in ipairs(durations or { 2 }) do
      frames[#frames + 1] = { cell = 0, duration = duration }
    end
    anims[#anims + 1] = { frames = frames, playMode = 1 }
  end
  return G2dBankFixture.animBank(anims)
end

local function spriteMembers(members, charId, paletteId, cellId, animId, animCount)
  members[charId + 1] = charFile(8)
  members[paletteId + 1] = paletteFile(16)
  members[cellId + 1] = cellBank()
  members[animId + 1] = animBank(animCount)
end

local function mainNarc()
  local members = blankMembers(27)
  spriteMembers(members, 2, 8, 1, 0, 2)
  spriteMembers(members, 7, 8, 6, 5, 4)
  spriteMembers(members, 11, 8, 10, 9, 4)
  spriteMembers(members, 20, 21, 19, 18, 3)
  members[12 + 1] = charFile(64)
  members[13 + 1] = paletteFile(16)
  members[14 + 1] = screenFile(256, 192, 0)
  members[15 + 1] = charFile(64)
  members[16 + 1] = paletteFile(192)
  members[17 + 1] = screenFile(256, 192, 0)
  members[22 + 1] = screenFile(128, 144, 0)
  members[23 + 1] = paletteFile(16)
  members[24 + 1] = charFile(64)
  members[25 + 1] = screenFile(256, 192, 0)
  members[26 + 1] = charFile(32)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function headersNarc()
  local members = blankMembers(85)
  members[48 + 1] = string.rep("\0", 196)
  members[49 + 1] = string.rep("\0", 196)
  members[50 + 1] = string.rep("\0", 316)
  members[51 + 1] = string.rep("\0", 148)
  members[84 + 1] = string.rep("\0", 416)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function fontNarc()
  local members = blankMembers(9)
  members[5 + 1] = charFile(16)
  members[8 + 1] = paletteFile(16)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function statusNarc()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local members = blankMembers(66)
  members[62 + 1] = animBank(7)
  members[63 + 1] = G2dBankFixture.cellBank({
    {
      { x = 0, y = 0, tile = 0, pal = 0 },
      { x = 8, y = 0, tile = 1, pal = 0 },
      { x = 16, y = 0, tile = 2, pal = 0 },
    },
  })
  members[64 + 1] = charFile(8)
  members[65 + 1] = paletteFile(16)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function feedbackNarc()
  local members = blankMembers(30)
  members[27 + 1] = animBank(1, { 3, 2, 1 })
  members[28 + 1] = cellBank()
  members[29 + 1] = charFile(8)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function badgesNarc()
  local members = blankMembers(69)
  members[65 + 1] = paletteFile(32)
  members[66 + 1] = charFile(8)
  members[67 + 1] = cellBank()
  members[68 + 1] = animBank(8)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function iconsNarc()
  local G2dBankFixture = require("tests.support.G2dBankFixture")
  local PartySources = require("romdump.src.config.PartySources")
  local members = blankMembers(4)
  local anims = {}
  for sequence = 1, #PartySources.iconPeriods do
    anims[#anims + 1] = {
      frames = { { cell = sequence % 2, duration = PartySources.iconPeriods[sequence] } },
      playMode = 1,
    }
  end
  members[3 + 1] = G2dBankFixture.animBank(anims)
  local bytes = NarcBuilder.build(members)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function fixtureNdsBytes()
  local tree = { files = {}, dirs = {} }
  local function mkdir(path)
    local node = tree
    for _, segment in ipairs(path) do
      local found
      for _, candidate in ipairs(node.dirs) do
        if candidate.name == segment then
          found = candidate
          break
        end
      end
      if found == nil then
        found = { name = segment, files = {}, dirs = {} }
        node.dirs[#node.dirs + 1] = found
      end
      node = found
    end
    return node
  end
  local function put(path, name, content)
    local node = mkdir(path)
    node.files[#node.files + 1] = { name = name, content = content }
  end
  put({ "a", "0", "2" }, "1", mainNarc())
  put({ "a", "1", "7" }, "5", headersNarc())
  put({ "a", "0", "2" }, "7", messagesNarc())
  put({ "a", "0", "1" }, "6", fontNarc())
  put({ "a", "0", "3" }, "9", statusNarc())
  put({ "a", "0", "1" }, "5", feedbackNarc())
  put({ "a", "1", "6" }, "2", badgesNarc())
  put({ "a", "0", "2" }, "0", iconsNarc())
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree })
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-party")
  local sha1 = source:sha1()
  local version = { id = "heartgold", sha1 = sha1, gameCode = "IPKE", expectedSize = #bytes }
  local oldForSha1, oldForGameCode = GameVersion.forSha1, GameVersion.forGameCode
  GameVersion.forSha1 = function(candidate)
    return candidate == sha1 and version or nil
  end
  GameVersion.forGameCode = function(candidate)
    return candidate == "IPKE" and version or nil
  end
  local ok, result = pcall(RomFs.open, "heartgold", source)
  GameVersion.forSha1, GameVersion.forGameCode = oldForSha1, oldForGameCode
  if not ok then
    error(result, 0)
  end
  return assert(result, "synthetic NDS should open"), sha1
end

local function partyFamilies()
  local Menus = require("romdump.src.build.recipes.Menus")
  local families = {}
  for _, family in ipairs(Menus.families({ id = "heartgold" })) do
    if family.name == "party" or family.name:sub(1, 6) == "party." then
      families[#families + 1] = family
    end
  end
  assert(#families > 1, "party recipe leaves are missing")
  return families
end

local function syntheticSourcePlan(audioSequences, audioBankIds)
  local generationKey = string.rep("a", 40)
  return {
    mapIds = {},
    cells = {},
    mapCells = {},
    messageBankIds = {},
    scriptMemberIds = {},
    scriptGenerationKey = generationKey,
    scriptMarker = "script-cache-v8:" .. string.rep("b", 40) .. ":" .. generationKey,
    audioBankIds = audioBankIds,
    audioSequences = audioSequences,
    excludedMaps = {},
  }
end

function T.party_operation_publishes_the_current_cache_contract()
  local runtime = require("portemon.runtime")
  local PartyCache = require("libs.assets.src.PartyCache")
  local PartyAssetCompiler = require("romdump.src.digest.ui.PartyAssetCompiler")
  local PartyCacheWriter = require("romdump.src.digest.ui.PartyCacheWriter")
  local romBytes = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(PartyAssetCompiler.compile(oracleFs))
  local backend = require("tests.support.FakeCache").new()
  local oracleCache = require("libs.storage.src.CacheFs").forVersion("heartgold", backend)
  Assert.isTrue(
    require("tests.support.ResidentArtifactFixture").publish(oracleCache, "party", "global", function(artifact)
      return PartyCacheWriter.stage(artifact, oracle)
    end),
    "the real bundle publishes"
  )
  Assert.isTrue(PartyCache.isReady(oracleCache, oracle.marker), "the current cache accepts the Lua bundle")
  oracleFs:close()

  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "party.nds", format = "nds",
  }, {{
    id = "party-fixture", label = "Party fixture",
    displayName = "Synthetic party source", sha1 = sha1,
    gameCode = "IPKE", expectedSize = #romBytes,
  }}, "party-fixture")
  local sourceDeadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "synthetic source admission succeeds")
    Assert.isTrue(love.timer.getTime() < sourceDeadline, "source admission settles")
    love.timer.sleep(0.001)
  end
  local families = partyFamilies()
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  Assert.isTrue(plan:adopt("source-plan", syntheticSourcePlan({
    { sequenceId = 10, symbol = "SEQ_SE_DP_SELECT", bankId = 2 },
    { sequenceId = 11, symbol = "SEQ_SE_GS_GEARCANCEL", bankId = 2 },
    { sequenceId = 12, symbol = "SEQ_SE_DP_POKELIST_001", bankId = 18 },
  }, { 2, 18 })), "synthetic source inventory adopts")
  local phase1, prerequisites = plan:request("party")
  Assert.isNil(phase1, "party waits for its leaf projections before finalizing")
  local prerequisiteFamilies = {}
  for _, prerequisite in ipairs(prerequisites) do
    prerequisiteFamilies[prerequisite.family] = true
  end
  Assert.isTrue(prerequisiteFamilies["audio-catalog"], "phase one surfaces the audio catalog prerequisite")
  Assert.isTrue(prerequisiteFamilies["audio-bank"], "phase one surfaces the audio bank prerequisite")
  Assert.isTrue(prerequisiteFamilies["party.source-facts"], "phase one surfaces the source-facts leaf")
  Assert.isTrue(prerequisiteFamilies["party.messages"], "phase one surfaces the message leaf")
  for _, family in ipairs(families) do
    if family.name ~= "party" then
      local leafRequest = assert(plan:request(family.name), "leaf request resolves: " .. family.name)
      awaitReady(session, session:request(leafRequest, "required"))
      local metadata = session:lookup(reference(family.name)).metadata
      if metadata ~= nil then
        Assert.isTrue(
          plan:adoptResult(reference(family.name), metadata),
          "leaf projection adopts: " .. family.name
        )
      end
    end
  end
  local phase2 = assert(plan:request("party"), "party finalizes once leaf projections are adopted")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "party" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the party finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the party root carries its finalize payload")
  local dependsFamilies = {}
  local committedDepends = {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
    if dependency.family:sub(1, 6) == "party." then
      committedDepends[#committedDepends + 1] = dependency
    end
  end
  Assert.isTrue(dependsFamilies["audio-catalog"], "the finalizer depends on the audio catalog prerequisite")
  Assert.isTrue(dependsFamilies["audio-bank"], "the finalizer depends on the audio bank prerequisite")
  Assert.isTrue(dependsFamilies["party.source-facts"], "the finalizer depends on the source-facts leaf")
  -- The synthetic fixture carries no audio ROM data, so the test session
  -- admits the finalizer over its committed party leaves; the full
  -- prerequisite depends are asserted on the plan job above.
  awaitReady(session, session:request({
    roots = { reference("party") },
    jobs = { {
      family = "party",
      selector = {},
      depends = committedDepends,
      finalize = finalizeJob.finalize,
    } },
  }, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(cache:loadLua(PartyCache.manifestPath()), "native party publishes manifest")
  Assert.deepEqual(emitted, oracle.manifest, "native party manifest matches the Lua oracle")
  local emittedProvenance =
    assert(cache:loadLua(PartyCache.provenancePath()), "native party publishes provenance")
  Assert.deepEqual(emittedProvenance, oracle.dependencies, "native party provenance matches the Lua oracle")
  Assert.equal(cache:read(PartyCache.markerPath()), oracle.marker, "native party marker matches")
  for _, path in ipairs(PartyCache.referencedPaths(oracle.manifest)) do
    Assert.equal(cache:read(path), oracle.assets[path], "native party image matches the oracle: " .. path)
  end
  Assert.isTrue(PartyCache.isReady(cache, oracle.marker), "the current cache accepts the native bundle")
  producer:shutdown()
end

function T.production_plan_registers_the_party_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PartyCache = require("libs.assets.src.PartyCache")
  local plan = ProductionPlan.create("heartgold")
  local profileData = plan:profile("d" .. string.rep("4", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local family = assert(byName["party"], "ProductionPlan owns the party family")
  Assert.equal(family.operation, "emit.bundle")
  local distinct = 0
  for _ in pairs(byName) do
    distinct = distinct + 1
  end
  Assert.equal(distinct, #profileData.families, "family names are unique")
  Assert.equal(family.outputs.manifest.path, PartyCache.manifestPath())
  Assert.equal(family.outputs.provenance.path, PartyCache.provenancePath())
  Assert.equal(family.outputs.marker.path, PartyCache.markerPath())
  local leaves = {
    ["party.backdrop-main"] = "nitro.g2d.screen",
    ["party.panel-aux"] = "nitro.g2d.screen",
    ["party.metrics-screens"] = "raster.metrics",
    ["party.hp-green"] = "raster.compose",
    ["party.ball-0"] = "nitro.g2d.animation",
    ["party.icon-metadata"] = "nitro.g2d.animation_metadata",
    ["party.palette-text"] = "nitro.g2d.palette",
    ["party.palette-message-role"] = "nitro.g2d.palette",
    ["party.digit-0"] = "nitro.g2d.tiles",
    ["party.context-standard-raised"] = "nitro.g2d.tiles",
    ["party.decoration"] = "nitro.g2d.tiles",
    ["party.messages"] = "hgss.message_entries",
    ["party.source-facts"] = "hgss.source_facts",
  }
  for name, operation in pairs(leaves) do
    local leaf = assert(byName[name], "party leaf is registered: " .. name)
    Assert.equal(leaf.operation, operation, "party leaf operation: " .. name)
  end

  -- Without an adopted source-plan the party request waits for it.
  local gated, prerequisites = plan:request("party")
  Assert.isNil(gated, "party request waits for the adopted source-plan")
  Assert.deepEqual(prerequisites, { { family = "source-plan", selector = {} } })

  local function adopt(audioSequences, audioBankIds)
    local adopted = ProductionPlan.create("heartgold")
    Assert.isTrue(adopted:adopt("source-plan", syntheticSourcePlan(audioSequences, audioBankIds)), "party source-plan inventory is adopted")
    return adopted
  end
  local function phaseOneAudioBanks(resolvedPlan)
    local pending, phasePrerequisites = resolvedPlan:request("party")
    Assert.isNil(pending, "party waits for its leaf projections before finalizing")
    local banks, hasCatalog, hasSourceFacts = {}, false, false
    for _, prerequisite in ipairs(phasePrerequisites) do
      if prerequisite.family == "audio-bank" then
        banks[#banks + 1] = prerequisite.selector.bankId
      elseif prerequisite.family == "audio-catalog" then
        hasCatalog = true
      elseif prerequisite.family == "party.source-facts" then
        hasSourceFacts = true
      end
    end
    table.sort(banks)
    return banks, hasCatalog, hasSourceFacts
  end

  -- Absent symbols (CUSTOM06, KAIFUKU) skip silently, mirroring the
  -- baseline dependenciesParty semantics; present banks dedupe sorted.
  local banks, hasCatalog, hasSourceFacts = phaseOneAudioBanks(adopt({
    { sequenceId = 10, symbol = "SEQ_SE_DP_SELECT", bankId = 2 },
    { sequenceId = 11, symbol = "SEQ_SE_GS_GEARCANCEL", bankId = 2 },
    { sequenceId = 12, symbol = "SEQ_SE_DP_POKELIST_001", bankId = 18 },
  }, { 2, 18 }))
  Assert.deepEqual(banks, { 2, 18 }, "party phase one surfaces the resolved deduped banks, skipping absent symbols")
  Assert.isTrue(hasCatalog, "party phase one surfaces the audio catalog")
  Assert.isTrue(hasSourceFacts, "party phase one surfaces the source-facts leaf")
  local emptyBanks, emptyCatalog = phaseOneAudioBanks(adopt({}, {}))
  Assert.deepEqual(emptyBanks, {}, "party keeps no audio-bank edge when no party symbol is adopted")
  Assert.isTrue(emptyCatalog, "party keeps the catalog edge when no party symbol is adopted")
end

return { metadata = { capabilities = {} }, tests = T }
