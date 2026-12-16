-- Byte-backed acceptance for the battle-trainer-picture recipe.
--
-- Each scenario builds one synthetic cartridge carrying the exact trainer
-- picture NARC members the Lua oracle consumes, drives the per-picture
-- generic G2D leaves and the selector-scoped emit.bundle finalizer over
-- the identical bytes through ProductionPlan's two-phase request, and
-- proves the committed payload is deep-equal to the oracle while the
-- current cache reader/schema accepts it. No commercial bytes are used.
--
-- Slice scope: battle-trainer-picture only (the smallest presentation
-- leaf: G2D OBJ char/palette/cell/animation raster plus identity
-- source-index re-render, no SPL particle compiler, no overlay reads, no
-- BG screen bake). The presentation singleton, ball, and evolution leaves
-- reuse distinct native pipelines and land as follow-up slices with their
-- own oracle parity. Battle scenes/effects stay demand-only: they are
-- requestable standalone but never enrolled in complete/sweep membership.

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
  return u16(value % 65536) .. u16(math.floor(value / 65536))
end

local function g2dBlock(magic, payload)
  return magic:reverse() .. u32(8 + #payload) .. payload
end

local function g2dContainer(magic, chunks)
  local body = table.concat(chunks)
  return magic .. "\255\254" .. u16(0x0100) .. u32(0x10 + #body) .. u16(0x10) .. u16(#chunks) .. body
end

-- Fixture encoders below mirror romdump/tests/battle_presentation_compiler_test.lua
-- (trainerMappingCharacters/Palette/Cell/Animation): 65 tiles with the
-- probe tile 32 carrying nibble 1, a 16-color palette, one single-object
-- cell, and one single-frame animation. Both the Lua oracle and the native
-- operation decode the same bytes.

local function trainerCharacters()
  local bytes = {}
  for tile = 0, 64 do
    local nibble = tile == 32 and 1 or (tile == 64 and 2 or 0)
    bytes[#bytes + 1] = string.rep(string.char(nibble * 17), 32)
  end
  local tiles = table.concat(bytes)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(#tiles) .. u32(0x18) .. tiles
  return g2dContainer("RGCN", { g2dBlock("CHAR", payload) })
end

local function trainerPalette()
  local colors = u16(0) .. u16(31) .. u16(31 * 32)
  for _ = 4, 16 do
    colors = colors .. u16(0)
  end
  local payload = string.char(3, 0) .. u16(16) .. u32(0) .. u32(12) .. colors
  return g2dContainer("NCLR", { g2dBlock("PLTT", payload) })
end

local function trainerCell()
  local object = u16(0x00D8) .. u16(0x01D8) .. u16(32)
  local cell = u16(1) .. u16(0) .. u32(0x18) .. u32(1) .. string.rep("\0", 12) .. u16(1) .. u16(0) .. u32(0) .. object
  return g2dContainer("RECN", { g2dBlock("CEBK", cell) })
end

local function trainerAnimation()
  local header = u16(1) .. u16(1) .. u32(0x18) .. u32(0x28) .. u32(0x30) .. string.rep("\0", 8)
  local animation = u32(1) .. u16(0) .. u16(1) .. u32(1) .. u32(0)
  local frame = u32(0) .. u16(1) .. u16(0) .. u16(0)
  return g2dContainer("RNAN", { g2dBlock("ABNK", header .. animation .. frame) })
end

-- Native NARC byte-order convention (bytes FF FE at offset 4, matching the
-- native cartridge parser): the Lua oracle ignores the byte-order field, so
-- the same patched bytes serve both paths.
local function nativeNarc(bytes)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function trainerMembers()
  return {
    trainerCharacters(),
    trainerPalette(),
    trainerCell(),
    trainerAnimation(),
    string.rep("\0", 16),
  }
end

local function fixtureNdsBytes()
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local path = HgssArchives.resolve("NARC_a_0_0_6", "heartgold").path
  local members = trainerMembers()
  local tree = { files = {}, dirs = {} }
  local node = tree
  local segments = {}
  for segment in path:gmatch("[^/]+") do
    segments[#segments + 1] = segment
  end
  for index = 1, #segments - 1 do
    local found
    for _, candidate in ipairs(node.dirs) do
      if candidate.name == segments[index] then
        found = candidate
        break
      end
    end
    if found == nil then
      found = { name = segments[index], files = {}, dirs = {} }
      node.dirs[#node.dirs + 1] = found
    end
    node = found
  end
  node.files[#node.files + 1] = { name = segments[#segments], content = nativeNarc(NarcBuilder.build(members)) }
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree }), members
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-battle-presentation-contract",
    romSha1 = romSha1,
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

local function trainerPictureFamilies(members)
  local framesName = "battle-trainer-picture.back-PKMN_TRAINER_ETHAN.frames"
  local paletteName = "battle-trainer-picture.back-PKMN_TRAINER_ETHAN.palette"
  local function bytes(data)
    return { kind = "bytes", data = data }
  end
  return {
    {
      name = framesName,
      operation = "nitro.g2d.animation",
      sources = {
        character = bytes(members[1]),
        palette = bytes(members[2]),
        cells = bytes(members[3]),
        animation = bytes(members[4]),
      },
      parameters = {
        allSequences = true,
        emptyCell = "transparent_pixel",
        sourceIndex = { paletteBase = 0, firstSlots = { 48, 64, 80, 96, 112 } },
      },
      outputs = {
        frames = {
          kind = "stem",
          directory = "assets/generated/battle/trainer-pictures/back-PKMN_TRAINER_ETHAN",
          suffix = ".g4im",
        },
        sourceIndices = {
          kind = "id",
          directory = "assets/generated/battle/trainer-back-PKMN_TRAINER_ETHAN-source-sequence-",
          suffix = ".source-index.rgba8",
        },
      },
      size = "normal",
    },
    {
      name = paletteName,
      operation = "nitro.g2d.palette",
      sources = { palette = bytes(members[2]) },
      parameters = { banks = { 0 } },
      outputs = {},
      size = "normal",
    },
    {
      name = "battle-trainer-picture",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        record = { kind = "id", directory = "data/generated/battle/trainer-pictures/", suffix = ".lua" },
        marker = { kind = "id", directory = "data/generated/battle/trainer-pictures/", suffix = ".complete" },
      },
      size = "normal",
    },
  }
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

local function awaitReady(session, ticket, timeoutSeconds)
  local deadline = love.timer.getTime() + (timeoutSeconds or 15)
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

local function admitBytes(runtime, romBytes, gameCode)
  local sha1 = love.data.hash("sha1", romBytes):gsub(".", function(value)
    return string.format("%02x", value:byte())
  end)
  local producer = runtime.newProducer()
  local sourceTicket = producer:beginSource(
    {
      kind = "bytes",
      data = romBytes,
      displayName = "battle-presentation.nds",
      format = "nds",
    },
    {
      {
        id = "battle-presentation-fixture",
        label = "Battle presentation fixture",
        displayName = "Byte-backed battle source",
        sha1 = sha1,
        gameCode = gameCode,
        expectedSize = #romBytes,
      },
    },
    "battle-presentation-fixture"
  )
  local deadline = love.timer.getTime() + 15
  while sourceTicket:status().state ~= "verified" do
    Assert.isTrue(sourceTicket:status().state ~= "failed", "byte-backed source admission succeeds")
    Assert.isTrue(love.timer.getTime() < deadline, "byte-backed source admission settles")
    love.timer.sleep(0.001)
  end
  return producer, sourceTicket, sha1
end

local function openOracleRom(bytes)
  local RomSource = require("romdump.src.source.RomSource")
  local RomFs = require("romdump.src.source.RomFs")
  local GameVersion = require("romdump.src.source.GameVersion")
  local source = RomSource.fromString(bytes, "synthetic-battle-presentation")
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
  return assert(result, "synthetic NDS should open as its injected test identity"), sha1
end

function T.production_plan_registers_the_battle_trainer_picture_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("4", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local picture = assert(byName["battle-trainer-picture"], "ProductionPlan owns the battle-trainer-picture root family")
  Assert.equal(picture.operation, "emit.bundle")
  Assert.equal(picture.outputs.record.kind, "id")
  Assert.equal(picture.outputs.record.directory, "data/generated/battle/trainer-pictures/")
  Assert.equal(picture.outputs.record.suffix, ".lua")
  Assert.equal(picture.outputs.marker.suffix, ".complete")
  local frames = assert(
    byName["battle-trainer-picture.front-YOUNGSTER.frames"],
    "ProductionPlan owns the front-YOUNGSTER frames leaf"
  )
  Assert.equal(frames.operation, "nitro.g2d.animation")
  Assert.isTrue(frames.parameters.allSequences, "the frames leaf renders every sequence")
  Assert.isTrue(frames.parameters.sourceIndex ~= nil, "the frames leaf publishes source-index planes")
  Assert.equal(frames.outputs.frames.kind, "stem")
  Assert.equal(frames.outputs.frames.directory, "assets/generated/battle/trainer-pictures/front-YOUNGSTER")
  Assert.equal(frames.outputs.sourceIndices.suffix, ".source-index.rgba8")
  local palette = assert(
    byName["battle-trainer-picture.front-YOUNGSTER.palette"],
    "ProductionPlan owns the front-YOUNGSTER palette leaf"
  )
  Assert.equal(palette.operation, "nitro.g2d.palette")
  Assert.deepEqual(palette.parameters.banks, { 0 })
  local valetPalette = assert(
    byName["battle-trainer-picture.front-CASTLE_VALET.palette"],
    "ProductionPlan owns the CASTLE_VALET palette leaf"
  )
  Assert.deepEqual(valetPalette.parameters.banks, { 0, 1 })
  local plan = ProductionPlan.create("heartgold")
  local selector = { side = "front", classKey = "YOUNGSTER" }
  local request, prerequisites = plan:request("battle-trainer-picture", selector)
  Assert.isNil(request, "the trainer root waits for its leaf projections")
  Assert.deepEqual(prerequisites, {
    plan:reference("battle-trainer-picture.front-YOUNGSTER.frames"),
    plan:reference("battle-trainer-picture.front-YOUNGSTER.palette"),
  }, "phase one surfaces exactly the selected picture leaves")
end

function T.battle_trainer_picture_matches_the_lua_oracle_and_current_reader()
  local runtime = require("portemon.runtime")
  local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
  local BattlePresentationCompiler = require("romdump.src.digest.battle.BattlePresentationCompiler")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local romBytes, members = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(
    BattlePresentationCompiler.compileTrainerPictureForSelector(
      oracleFs,
      { versionId = "heartgold" },
      "back:PKMN_TRAINER_ETHAN"
    )
  )
  oracleFs:close()

  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local families = trainerPictureFamilies(members)
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local selector = { side = "back", classKey = "PKMN_TRAINER_ETHAN" }
  local framesRef = plan:reference("battle-trainer-picture.back-PKMN_TRAINER_ETHAN.frames")
  local paletteRef = plan:reference("battle-trainer-picture.back-PKMN_TRAINER_ETHAN.palette")
  local phase1, prerequisites = plan:request("battle-trainer-picture", selector)
  Assert.isNil(phase1, "the trainer root waits for its leaf projections")
  Assert.deepEqual(prerequisites, { framesRef, paletteRef })
  for _, ref in ipairs(prerequisites) do
    local leafRequest = assert(plan:request(ref.family, ref.selector), "leaf request resolves: " .. ref.family)
    awaitReady(session, session:request(leafRequest, "required"))
    local metadata = session:lookup(ref).metadata
    Assert.isTrue(
      plan:adoptResult(ref, assert(metadata, "leaf projection publishes: " .. ref.family)),
      "leaf projection adopts: " .. ref.family
    )
  end
  local phase2 = assert(
    plan:request("battle-trainer-picture", selector),
    "the trainer root finalizes once leaf projections are adopted"
  )
  Assert.deepEqual(
    phase2.roots,
    { { family = "battle-trainer-picture", selector = selector } },
    "the semantic request keeps its stable root JobRef"
  )
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "battle-trainer-picture" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the trainer finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the trainer root carries its finalize payload")
  Assert.deepEqual(
    finalizeJob.depends,
    { framesRef, paletteRef },
    "the finalizer depends on exactly the selected picture leaves"
  )
  awaitReady(session, session:request(phase2, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(
    cache:loadLua(BattlePresentationCache.trainerPicturePath("back:PKMN_TRAINER_ETHAN")),
    "the trainer recipe publishes its record bytes"
  )
  local stagedOracle = {
    schema = require("libs.assets.src.battle.BattlePresentationSchema").TRAINER_PICTURE_SCHEMA,
    selector = oracle.selector,
    catalogIdentity = oracle.catalogIdentity,
    entry = oracle.entry,
  }
  Assert.deepEqual(emitted, stagedOracle, "emitted trainer picture record matches the Lua oracle leaf")
  local expectedMarker = BattlePresentationCompiler.trainerPictureMarker(sha1, oracle)
  Assert.equal(
    cache:read(BattlePresentationCache.trainerPictureMarkerPath("back:PKMN_TRAINER_ETHAN")),
    expectedMarker,
    "emitted trainer picture marker matches the current owner"
  )
  Assert.isTrue(
    BattlePresentationCache.isTrainerPictureReady(cache, "back:PKMN_TRAINER_ETHAN", expectedMarker),
    "the committed leaf passes the current cache reader"
  )
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  for path, raster in pairs(oracle.images) do
    Assert.equal(
      cache:read(path),
      RasterEncoder.encode(raster.width, raster.height, raster.pixels),
      "committed image bytes match the oracle raster encoding: " .. path
    )
  end
  for path, bytes in pairs(oracle.rawFiles) do
    Assert.equal(cache:read(path), bytes, "committed source-index bytes match the oracle: " .. path)
  end
  producer:shutdown()
end

function T.battle_trainer_picture_rejects_an_unknown_selector_without_publication()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local romBytes, members = fixtureNdsBytes()
  local _, sha1 = openOracleRom(romBytes)
  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local families = trainerPictureFamilies(members)
  local session = producer:select(profile(runtime, "d" .. string.rep("4", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  local ok, err = pcall(function()
    return plan:request("battle-trainer-picture", { side = "back", classKey = "NO_SUCH_CLASS" })
  end)
  Assert.isFalse(ok, "an unknown trainer picture class is rejected by the plan")
  Assert.isTrue(
    tostring(err):find("unknown battle-trainer-picture class", 1, true) ~= nil,
    "the rejection names the unknown class: " .. tostring(err)
  )
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isNil(
    cache:read("data/generated/battle/trainer-pictures/back-NO_SUCH_CLASS.lua"),
    "a rejected trainer picture request publishes no record"
  )
  producer:shutdown()
end

function T.demand_only_scenes_and_effects_stay_outside_complete_but_requestable()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local scriptGenerationKey = string.rep("a", 40)
  local scriptMarker = "script-cache-v8:" .. string.rep("b", 40) .. ":" .. scriptGenerationKey
  local plan = ProductionPlan.create("heartgold")
  local PokedexSources = require("romdump.src.config.PokedexSources")
  local messageBankIds = { 3, 9, 21, 224 }
  local seenBanks = { [3] = true, [9] = true, [21] = true, [224] = true }
  for _, bankId in ipairs(PokedexSources.messageBankIds()) do
    if not PokedexSources.unbuildableMessageBanks[bankId] and not seenBanks[bankId] then
      seenBanks[bankId] = true
      messageBankIds[#messageBankIds + 1] = bankId
    end
  end
  table.sort(messageBankIds)
  Assert.isTrue(
    plan:adopt("source-plan", {
      mapIds = { 0, 7 },
      messageBankIds = messageBankIds,
      cells = { { matrixMemberId = 3, index = 0 }, { matrixMemberId = 9, index = 2 } },
      mapCells = {
        { mapId = 0, cells = { { matrixMemberId = 3, index = 0 } } },
        { mapId = 7, cells = { { matrixMemberId = 9, index = 2 } } },
      },
      scriptMemberIds = { 0, 12 },
      scriptGenerationKey = scriptGenerationKey,
      scriptMarker = scriptMarker,
      audioBankIds = { 2, 18, 700, 750, 758 },
      audioSequences = {
        { sequenceId = 0, symbol = "SEQ_ZERO", bankId = 2 },
        { sequenceId = 2, bankId = 2 },
        { sequenceId = 3, symbol = "SEQ_GS_STARTING", bankId = 2 },
        { sequenceId = 4, symbol = "SEQ_GS_STARTING2", bankId = 18 },
        { sequenceId = 5, symbol = "SEQ_SE_DP_BOWA2", bankId = 18 },
        { sequenceId = 6, symbol = "SEQ_SE_DP_SELECT", bankId = 2 },
        { sequenceId = 7, symbol = "SEQ_SE_GS_HERO_SHUKUSHOU", bankId = 18 },
        { sequenceId = 8, symbol = "SEQ_GS_TITLE", bankId = 2 },
        { sequenceId = 9, symbol = "SEQ_GS_POKEMON_THEME", bankId = 18 },
        { sequenceId = 10, symbol = "SEQ_SE_GS_GEARCANCEL", bankId = 2 },
        { sequenceId = 11, symbol = "SEQ_SE_DP_BAG_004", bankId = 18 },
        { sequenceId = 12, symbol = "SEQ_SE_DP_BUTTON9", bankId = 2 },
        { sequenceId = 13, symbol = "SEQ_SE_DP_CUSTOM06", bankId = 18 },
        { sequenceId = 1603, bankId = 2 },
      },
      excludedMaps = { { mapId = 4, reason = "unsupported-layout" } },
    }),
    "source inventory covering the audio milestones is adopted"
  )
  Assert.isTrue(plan:adopt("mon-layout", { iconPageIds = {}, portraitPageIds = {} }), "empty mon layout is adopted")
  local trainerRequest, trainerMissing =
    plan:request("battle-trainer-picture", { side = "front", classKey = "YOUNGSTER" })
  Assert.isNil(trainerRequest, "the trainer root waits for its leaf projections")
  Assert.deepEqual(trainerMissing, {
    plan:reference("battle-trainer-picture.front-YOUNGSTER.frames"),
    plan:reference("battle-trainer-picture.front-YOUNGSTER.palette"),
  }, "trainer phase one surfaces exactly the selected picture leaves")
  local ballRequest, ballMissing = plan:request("battle-ball", { itemKey = "POKE_BALL" })
  Assert.isNil(ballRequest, "the ball root waits for its leaf projections")
  Assert.deepEqual(ballMissing, {
    plan:reference("battle-ball.POKE_BALL.throw"),
    plan:reference("battle-ball.POKE_BALL.opening"),
    plan:reference("battle-ball.POKE_BALL.palette"),
    plan:reference("battle-ball.fade-colors"),
    plan:reference("battle-ball.POKE_BALL.seal"),
    plan:reference("battle-ball.POKE_BALL.burst"),
    plan:reference("battle-ball.POKE_BALL.generic-burst"),
  }, "ball phase one surfaces exactly its leaves and needs no inventory")
  local evolutionRequest, evolutionMissing = plan:request("battle-evolution", {})
  Assert.isNil(evolutionRequest, "the evolution root waits for its leaf projections")
  Assert.deepEqual(evolutionMissing, {
    plan:reference("battle-evolution.particles"),
    plan:reference("battle-evolution.main"),
    plan:reference("battle-evolution.sub"),
    plan:reference("battle-evolution.menu"),
    plan:reference("battle-evolution.cursor-idle"),
    plan:reference("battle-evolution.cursor-select"),
    plan:reference("battle-evolution.text-palette"),
  }, "evolution phase one surfaces exactly its leaves and needs no inventory")
  local sceneRequest, sceneMissing = plan:request("battle-scene", { sceneKey = "general/plain/day" })
  Assert.isNil(sceneRequest, "the battle-scene root waits for its leaf projection")
  Assert.deepEqual(
    sceneMissing,
    plan:battleSceneLeafRefs({ sceneKey = "general/plain/day" }),
    "battle-scene phase one surfaces exactly its leaves and needs no inventory"
  )
  local effectRequest, effectMissing = plan:request("battle-effect", { effectKey = "POUND" })
  Assert.isNil(effectRequest, "the battle-effect root waits for its leaf projection")
  Assert.deepEqual(
    effectMissing,
    plan:battleEffectLeafRefs({ effectKey = "POUND" }),
    "battle-effect phase one surfaces exactly its leaves and needs no inventory"
  )
  local globalRequest, globalMissing = plan:request("battle-presentation", {})
  Assert.isNil(globalRequest, "the battle-presentation root waits for its leaf projections")
  Assert.deepEqual(
    globalMissing,
    plan:battleGlobalLeafRefs(),
    "battle-presentation phase one surfaces exactly its leaves and needs no inventory"
  )
  local scopes = assert(plan:scopes(), "scopes resolve once discovery is adopted")
  for _, root in ipairs(scopes.complete) do
    Assert.isTrue(
      root.family ~= "battle-scene" and root.family ~= "battle-effect",
      "complete membership never enrolls demand-only scenes/effects: " .. tostring(root.family)
    )
  end
  local seen = 0
  while true do
    local request, state = plan:nextSweep()
    if request == nil then
      Assert.equal(state, "done", "the sweep drains its declared membership")
      break
    end
    Assert.equal(state, "pending", "each sweep step stays bounded")
    seen = seen + 1
    Assert.isTrue(seen < 100000, "the sweep terminates")
    for _, job in ipairs(request.jobs) do
      Assert.isTrue(
        job.family ~= "battle-scene" and job.family ~= "battle-effect",
        "sweep steps never expand demand-only scenes/effects: " .. tostring(job.family)
      )
    end
  end
  Assert.isTrue(seen == #scopes.complete, "the sweep enumerates exactly the declared complete membership")
end

return { metadata = { capabilities = {} }, tests = T }
