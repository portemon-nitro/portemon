-- Byte-backed acceptance for the battle-ball recipe.
--
-- Each scenario builds one synthetic cartridge carrying the exact ball
-- sprite/particle/overlay members the Lua oracle consumes, requests the
-- closed native operation over the identical bytes, and proves the
-- committed payload is deep-equal to the oracle while the current cache
-- reader/schema accepts it. No commercial bytes are used.
--
-- Slice scope: battle-ball only (one selected `ball:ITEM` through the
-- per-ball generic leaves and the selector-scoped emit.bundle finalizer:
-- G2D sprite throw/opening frames plus identity source-index re-render,
-- SPL seal/burst/genericBurst particle sets, overlay fade-color read).
-- Evolution and
-- the presentation global reuse distinct native pipelines and land as
-- follow-up slices with their own oracle parity. Battle scenes/effects stay
-- demand-only: they are requestable standalone but never enrolled in
-- complete/sweep membership.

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

-- Fixture encoders mirror romdump/tests/battle_presentation_compiler_test.lua
-- (trainerMappingCharacters/Palette/Cell): 65 tiles with the probe tile 32
-- carrying nibble 1, a 16-color palette, one single-object cell. The ball
-- animation carries two source sequences: the throw cycle (one frame) and
-- the opening (three frames) BallThrow ticks when the ball lands.

local function ballCharacters()
  local bytes = {}
  for tile = 0, 64 do
    local nibble = tile == 32 and 1 or (tile == 64 and 2 or 0)
    bytes[#bytes + 1] = string.rep(string.char(nibble * 17), 32)
  end
  local tiles = table.concat(bytes)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(#tiles) .. u32(0x18) .. tiles
  return g2dContainer("RGCN", { g2dBlock("CHAR", payload) })
end

local function ballPalette(colors)
  local payload = string.char(3, 0) .. u16(16) .. u32(0) .. u32(12) .. colors
  return g2dContainer("NCLR", { g2dBlock("PLTT", payload) })
end

local function sixteenColors()
  local words = { 0, 31, 31 * 32 }
  for _ = 4, 16 do
    words[#words + 1] = 0
  end
  local parts = {}
  for _, word in ipairs(words) do
    parts[#parts + 1] = u16(word)
  end
  return table.concat(parts)
end

local function ballCell()
  local object = u16(0x00D8) .. u16(0x01D8) .. u16(32)
  local cell = u16(1) .. u16(0) .. u32(0x18) .. u32(1) .. string.rep("\0", 12) .. u16(1) .. u16(0) .. u32(0) .. object
  return g2dContainer("RECN", { g2dBlock("CEBK", cell) })
end

local function ballAnimation()
  local header = u16(2) .. u16(4) .. u32(0x18) .. u32(0x38) .. u32(0x58) .. string.rep("\0", 8)
  local throwSequence = u16(1) .. u16(0) .. u32(0x00010000) .. u32(1) .. u32(0)
  local openingSequence = u16(3) .. u16(0) .. u32(0x00010000) .. u32(1) .. u32(8)
  local frames = u32(0)
    .. u16(4)
    .. u16(0)
    .. u32(2)
    .. u16(2)
    .. u16(0)
    .. u32(4)
    .. u16(3)
    .. u16(0)
    .. u32(6)
    .. u16(5)
    .. u16(0)
  local frameData = u16(0) .. u16(0) .. u16(0) .. u16(0)
  return g2dContainer("RNAN", { g2dBlock("ABNK", header .. throwSequence .. openingSequence .. frames .. frameData) })
end

-- Minimal SPL member: the resource header, `emitterCount` emitters with one
-- generation interval, one loop frame, the first texture, and one gravity
-- field (unit +X magnitude), plus a single 8x8 256-color texture whose
-- texels all select palette entry zero.
local function splMember(emitterCount)
  local header = " APS12_1" .. u16(emitterCount) .. u16(1) .. string.rep("\0", 20)
  local emitters = {}
  for _ = 1, emitterCount do
    local base = string.rep("\0", 88)
    local parts = {}
    for index = 1, 88 do
      parts[#parts + 1] = base:sub(index, index)
    end
    -- flag bit 24 selects the gravity field block after the base record.
    parts[1] = string.char(0)
    parts[2] = string.char(0)
    parts[3] = string.char(0)
    parts[4] = string.char(1)
    -- generationInterval (byte 68) and loopFrame (word1 low byte at 72).
    parts[69] = string.char(1)
    parts[73] = string.char(1)
    -- gravity magnitude: +4096 x (unit), zero y/z, two pad bytes.
    local field = u16(4096) .. u16(0) .. u16(0) .. u16(0)
    emitters[#emitters + 1] = table.concat(parts) .. field
  end
  local texels = string.rep("\0", 64)
  local palette = sixteenColors()
  local texture = u32(0x53505420)
    .. u32(4)
    .. u32(#texels)
    .. u32(32)
    .. u32(#palette)
    .. string.rep("\0", 8)
    .. u32(32 + #texels + #palette)
    .. texels
    .. palette
  return header .. table.concat(emitters) .. texture
end

-- Overlay 12 fixture: the sBallColors table (25 BGR555 words) at the
-- retail overlay-12 symbol address, preceded by padding from the fixture
-- RAM base.
local function overlayTwelve()
  local base = 0x0226D000
  local address = 0x0226D15A
  local pad = address - base
  local words = {}
  for ballId = 0, 24 do
    words[#words + 1] = u16(0x1000 + ballId)
  end
  return base, string.rep("\0", pad) .. table.concat(words)
end

-- Native NARC byte-order convention (bytes FF FE at offset 4, matching the
-- native cartridge parser): the Lua oracle ignores the byte-order field, so
-- the same patched bytes serve both paths.
local function nativeNarc(bytes)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function memberList(count, overrides)
  local members = {}
  for index = 0, count - 1 do
    members[#members + 1] = "\0"
  end
  for memberId, bytes in pairs(overrides) do
    members[memberId + 1] = bytes
  end
  return members
end

local function fixtureNdsBytes()
  local Archives = require("romdump.src.config.HgssArchives")
  local spritePath = Archives.resolve("NARC_a_0_0_8", "heartgold").path
  local particlePath = Archives.resolve("NARC_a_0_9_5", "heartgold").path
  -- POKE_BALL is ball 4: animation 268, cell 269, char 270, palette 86.
  -- CHERISH_BALL is ball 16: animation 304, cell 305, char 306, palette 98.
  local characters = ballCharacters()
  local palette = ballPalette(sixteenColors())
  local cell = ballCell()
  local animation = ballAnimation()
  local spriteMembers = memberList(307, {
    [268] = animation,
    [269] = cell,
    [270] = characters,
    [86] = palette,
    [304] = animation,
    [305] = cell,
    [306] = characters,
    [98] = palette,
  })
  -- POKE_BALL seal 4 (3 emitters), burst 30 (5 emitters), generic 52 (2).
  local particleMembers = memberList(53, {
    [4] = splMember(3),
    [30] = splMember(5),
    [52] = splMember(2),
  })
  local tree = { files = {}, dirs = {} }
  local function addFile(path, content)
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
    node.files[#node.files + 1] = { name = segments[#segments], content = content }
  end
  addFile(spritePath, nativeNarc(NarcBuilder.build(spriteMembers)))
  addFile(particlePath, nativeNarc(NarcBuilder.build(particleMembers)))
  local ramBase, overlayContent = overlayTwelve()
  local overlays = {}
  for _ = 0, 11 do
    overlays[#overlays + 1] = { content = "", ramAddress = 0x02200000, ramSize = 0 }
  end
  overlays[#overlays + 1] = { content = overlayContent, ramAddress = ramBase, ramSize = #overlayContent }
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree, overlays9 = overlays }), spriteMembers, particleMembers
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-battle-ball-contract",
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

local function ballFamilies(itemKey, members, particleMembers, represented)
  local function bytes(data)
    return { kind = "bytes", data = data }
  end
  local lower = itemKey:lower()
  local function animationFamily(name, sequenceId, imageDirectory, indexDirectory)
    return {
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = bytes(members.character),
        palette = bytes(members.palette),
        cells = bytes(members.cell),
        animation = bytes(members.animation),
      },
      parameters = {
        sequenceId = sequenceId,
        emptyCell = "transparent_pixel",
        sourceIndex = { paletteBase = 48, firstSlots = { 48, 64, 80, 96 } },
      },
      outputs = {
        frames = { kind = "id", directory = imageDirectory, suffix = ".g4im", minDigits = 0 },
        sourceIndices = { kind = "id", directory = indexDirectory, suffix = ".source-index.rgba8" },
      },
      size = "normal",
    }
  end
  local families = {
    animationFamily(
      "battle-ball." .. itemKey .. ".throw",
      0,
      "assets/generated/battle/balls/" .. itemKey .. "-",
      "assets/generated/battle/battle-ball-" .. itemKey .. "-"
    ),
    animationFamily(
      "battle-ball." .. itemKey .. ".opening",
      1,
      "assets/generated/battle/balls/" .. itemKey .. "-open-",
      "assets/generated/battle/battle-ball-open-" .. itemKey .. "-"
    ),
    {
      name = "battle-ball." .. itemKey .. ".palette",
      operation = "nitro.g2d.palette",
      sources = { palette = bytes(members.palette) },
      parameters = { banks = { 0 } },
      outputs = {},
      size = "normal",
    },
    {
      name = "battle-ball.fade-colors",
      operation = "hgss.overlay_words",
      sources = {},
      parameters = { cpu = "arm9", overlayId = 12, address = 0x0226D15A, count = 25 },
      outputs = {},
      size = "normal",
    },
  }
  if represented then
    local function particleFamily(name, kind, member, emitterCount)
      return {
        name = name,
        operation = "nitro.spl.particles",
        sources = { source = bytes(member) },
        parameters = { emitterCount = emitterCount, shape = "plain" },
        outputs = {
          textures = {
            kind = "id",
            directory = "assets/generated/battle/battle-ball-particles-" .. lower .. "-" .. kind .. "-",
            suffix = ".g4im",
            minDigits = 0,
          },
        },
        size = "normal",
      }
    end
    families[#families + 1] =
      particleFamily("battle-ball." .. itemKey .. ".seal", "seal", particleMembers.seal, particleMembers.sealCount)
    families[#families + 1] =
      particleFamily("battle-ball." .. itemKey .. ".burst", "burst", particleMembers.burst, particleMembers.burstCount)
    families[#families + 1] = particleFamily(
      "battle-ball." .. itemKey .. ".generic-burst",
      "genericBurst",
      particleMembers.generic,
      particleMembers.genericCount
    )
  end
  families[#families + 1] = {
    name = "battle-ball",
    operation = "emit.bundle",
    sources = {},
    parameters = {},
    outputs = {
      record = { kind = "id", directory = "data/generated/battle/balls/", suffix = ".lua" },
      marker = { kind = "id", directory = "data/generated/battle/balls/", suffix = ".complete" },
    },
    size = "normal",
  }
  return families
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
      displayName = "battle-ball.nds",
      format = "nds",
    },
    {
      {
        id = "battle-ball-fixture",
        label = "Battle ball fixture",
        displayName = "Byte-backed battle source",
        sha1 = sha1,
        gameCode = gameCode,
        expectedSize = #romBytes,
      },
    },
    "battle-ball-fixture"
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
  local source = RomSource.fromString(bytes, "synthetic-battle-ball")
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

function T.production_plan_registers_the_battle_ball_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("b", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local ball = assert(byName["battle-ball"], "ProductionPlan owns the battle-ball root family")
  Assert.equal(ball.operation, "emit.bundle")
  Assert.equal(ball.outputs.record.kind, "id")
  Assert.equal(ball.outputs.record.directory, "data/generated/battle/balls/")
  Assert.equal(ball.outputs.record.suffix, ".lua")
  Assert.equal(ball.outputs.marker.suffix, ".complete")
  local throw = assert(byName["battle-ball.POKE_BALL.throw"], "ProductionPlan owns the POKE_BALL throw leaf")
  Assert.equal(throw.operation, "nitro.g2d.animation")
  Assert.equal(throw.parameters.sequenceId, 0)
  Assert.deepEqual(throw.parameters.sourceIndex, { paletteBase = 48, firstSlots = { 48, 64, 80, 96 } })
  Assert.equal(throw.outputs.frames.directory, "assets/generated/battle/balls/POKE_BALL-")
  Assert.equal(throw.outputs.sourceIndices.directory, "assets/generated/battle/battle-ball-POKE_BALL-")
  Assert.equal(throw.outputs.sourceIndices.suffix, ".source-index.rgba8")
  local opening = assert(byName["battle-ball.POKE_BALL.opening"], "ProductionPlan owns the POKE_BALL opening leaf")
  Assert.equal(opening.parameters.sequenceId, 1)
  Assert.equal(opening.outputs.frames.directory, "assets/generated/battle/balls/POKE_BALL-open-")
  local palette = assert(byName["battle-ball.POKE_BALL.palette"], "ProductionPlan owns the POKE_BALL palette leaf")
  Assert.equal(palette.operation, "nitro.g2d.palette")
  Assert.deepEqual(palette.parameters.banks, { 0 })
  local seal = assert(byName["battle-ball.POKE_BALL.seal"], "ProductionPlan owns the POKE_BALL seal leaf")
  Assert.equal(seal.operation, "nitro.spl.particles")
  Assert.equal(seal.parameters.shape, "plain")
  Assert.equal(seal.parameters.emitterCount, 3)
  Assert.equal(seal.outputs.textures.directory, "assets/generated/battle/battle-ball-particles-poke_ball-seal-")
  local burst = assert(byName["battle-ball.POKE_BALL.burst"], "ProductionPlan owns the POKE_BALL burst leaf")
  Assert.equal(burst.parameters.emitterCount, 5)
  local generic =
    assert(byName["battle-ball.POKE_BALL.generic-burst"], "ProductionPlan owns the POKE_BALL generic burst leaf")
  Assert.equal(generic.parameters.emitterCount, 2)
  local fade = assert(byName["battle-ball.fade-colors"], "ProductionPlan owns the shared fade-color leaf")
  Assert.equal(fade.operation, "hgss.overlay_words")
  Assert.equal(fade.parameters.overlayId, 12)
  Assert.equal(fade.parameters.count, 25)
  Assert.isNil(byName["battle-ball.CHERISH_BALL.seal"], "the unrepresented ball declares no particle leaves")
  local plan = ProductionPlan.create("heartgold")
  local selector = { itemKey = "POKE_BALL" }
  local request, prerequisites = plan:request("battle-ball", selector)
  Assert.isNil(request, "the ball root waits for its leaf projections")
  Assert.deepEqual(prerequisites, {
    plan:reference("battle-ball.POKE_BALL.throw"),
    plan:reference("battle-ball.POKE_BALL.opening"),
    plan:reference("battle-ball.POKE_BALL.palette"),
    plan:reference("battle-ball.fade-colors"),
    plan:reference("battle-ball.POKE_BALL.seal"),
    plan:reference("battle-ball.POKE_BALL.burst"),
    plan:reference("battle-ball.POKE_BALL.generic-burst"),
  }, "phase one surfaces exactly the selected ball leaves")
end

local function driveBall(itemKey, romBytes, members, particleMembers, represented)
  local runtime = require("portemon.runtime")
  local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
  local BattlePresentationCompiler = require("romdump.src.digest.battle.BattlePresentationCompiler")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle =
    assert(BattlePresentationCompiler.compileBallForSelector(oracleFs, { versionId = "heartgold" }, "ball:" .. itemKey))
  oracleFs:close()
  if not represented then
    Assert.isNil(oracle.entry.particles, "the oracle omits particle sets for the unrepresented ball")
  end

  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local families = ballFamilies(itemKey, members, particleMembers, represented)
  local session = producer:select(profile(runtime, "d" .. string.rep("b", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local selector = { itemKey = itemKey }
  local phase1, prerequisites = plan:request("battle-ball", selector)
  Assert.isNil(phase1, "the ball root waits for its leaf projections")
  for _, ref in ipairs(prerequisites) do
    local leafRequest = assert(plan:request(ref.family, ref.selector), "leaf request resolves: " .. ref.family)
    awaitReady(session, session:request(leafRequest, "required"))
    local metadata = session:lookup(ref).metadata
    Assert.isTrue(
      plan:adoptResult(ref, assert(metadata, "leaf projection publishes: " .. ref.family)),
      "leaf projection adopts: " .. ref.family
    )
  end
  local phase2 =
    assert(plan:request("battle-ball", selector), "the ball root finalizes once leaf projections are adopted")
  Assert.deepEqual(
    phase2.roots,
    { { family = "battle-ball", selector = selector } },
    "the semantic request keeps its stable root JobRef"
  )
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "battle-ball" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the ball finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the ball root carries its finalize payload")
  Assert.deepEqual(finalizeJob.depends, prerequisites, "the finalizer depends on exactly the selected ball leaves")
  awaitReady(session, session:request(phase2, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(
    cache:loadLua(BattlePresentationCache.ballPath("ball:" .. itemKey)),
    "the ball recipe publishes its record bytes"
  )
  local stagedOracle = {
    schema = require("libs.assets.src.battle.BattlePresentationSchema").BALL_SCHEMA,
    selector = oracle.selector,
    catalogIdentity = oracle.catalogIdentity,
    entry = oracle.entry,
  }
  Assert.deepEqual(emitted, stagedOracle, "emitted ball record matches the Lua oracle leaf")
  local expectedMarker = BattlePresentationCompiler.ballMarker(sha1, oracle)
  Assert.equal(
    cache:read(BattlePresentationCache.ballMarkerPath("ball:" .. itemKey)),
    expectedMarker,
    "emitted ball marker matches the current owner"
  )
  Assert.isTrue(
    BattlePresentationCache.isBallReady(cache, "ball:" .. itemKey, expectedMarker),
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
  for path, bytes in pairs(oracle.rasterImages) do
    Assert.equal(cache:read(path), bytes, "committed particle texture bytes match the oracle: " .. path)
  end
  producer:shutdown()
end

function T.battle_ball_matches_the_lua_oracle_and_current_reader()
  local romBytes, spriteMembers, particleMembers = fixtureNdsBytes()
  driveBall("POKE_BALL", romBytes, {
    animation = spriteMembers[269],
    cell = spriteMembers[270],
    character = spriteMembers[271],
    palette = spriteMembers[87],
  }, {
    seal = particleMembers[5],
    sealCount = 3,
    burst = particleMembers[31],
    burstCount = 5,
    generic = particleMembers[53],
    genericCount = 2,
  }, true)
end

function T.battle_ball_without_particles_omits_the_particle_sets()
  local romBytes, spriteMembers, particleMembers = fixtureNdsBytes()
  driveBall("CHERISH_BALL", romBytes, {
    animation = spriteMembers[305],
    cell = spriteMembers[306],
    character = spriteMembers[307],
    palette = spriteMembers[99],
  }, {
    seal = "",
    sealCount = 0,
    burst = "",
    burstCount = 0,
    generic = "",
    genericCount = 0,
  }, false)
end

function T.battle_ball_rejects_an_unknown_selector_without_publication()
  local runtime = require("portemon.runtime")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local romBytes, spriteMembers, particleMembers = fixtureNdsBytes()
  local _, sha1 = openOracleRom(romBytes)
  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local families = ballFamilies("POKE_BALL", {
    animation = spriteMembers[269],
    cell = spriteMembers[270],
    character = spriteMembers[271],
    palette = spriteMembers[87],
  }, {
    seal = particleMembers[5],
    sealCount = 3,
    burst = particleMembers[31],
    burstCount = 5,
    generic = particleMembers[53],
    genericCount = 2,
  }, true)
  local session = producer:select(profile(runtime, "d" .. string.rep("b", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  local ok, err = pcall(function()
    return plan:request("battle-ball", { itemKey = "NO_SUCH_BALL" })
  end)
  Assert.isFalse(ok, "an unknown ball item is rejected by the plan")
  Assert.isTrue(
    tostring(err):find("unknown battle-ball item", 1, true) ~= nil,
    "the rejection names the unknown item: " .. tostring(err)
  )
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isNil(
    cache:read("data/generated/battle/balls/NO_SUCH_BALL.lua"),
    "a rejected ball request publishes no record"
  )
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
