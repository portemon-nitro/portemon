-- Byte-backed acceptance for the battle-evolution leaf operation.
--
-- Each scenario builds one synthetic cartridge carrying the exact
-- EvolutionScene members the Lua oracle consumes, requests the closed
-- native operation over the identical bytes, and proves the committed
-- payload is deep-equal to the oracle while the current cache
-- reader/schema accepts it. No commercial bytes are used.
--
-- Slice scope: battle-evolution only (the singleton EvolutionScene bundle
-- composed in Lua from generic leaves plus the singleton emit.bundle
-- finalizer: SPL particle set, the main/sub/menu BG screen bakes, the
-- animated cursor, and the menu text palette). The evolution message
-- entries stay in the global battle-presentation pipeline: tokenizing
-- them needs the message-bank dependency and the menu composition owner,
-- so this recipe stops at the particle/graphic bundle and never stages
-- message records. Battle scenes/effects stay demand-only: they are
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

-- Fixture encoders mirror romdump/tests/evolution_background_compiler_test.lua:
-- one 4bpp tile, a 16-color palette, a 256x192 tilemap, one single-object
-- cell, and the four-sequence cursor animation (idle is sequence 1 with two
-- frames, select is sequence 3 with two frames).

local function evolutionCharacters()
  local tiles = string.rep("\17", 32)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(#tiles) .. u32(0x18) .. tiles
  return g2dContainer("RGCN", { g2dBlock("CHAR", payload) })
end

local function evolutionPalette()
  local colors = {}
  for color = 0, 15 do
    colors[#colors + 1] = u16(color)
  end
  local payload = string.char(3, 0) .. u16(16) .. u32(0) .. u32(12) .. table.concat(colors)
  return g2dContainer("NCLR", { g2dBlock("PLTT", payload) })
end

local function evolutionScreen()
  local entries = {}
  for _ = 1, 32 * 24 do
    entries[#entries + 1] = u16(0)
  end
  local payload = u16(256) .. u16(192) .. u32(0) .. u32(#entries * 2) .. table.concat(entries)
  return g2dContainer("RCSN", { g2dBlock("SCRN", payload) })
end

local function evolutionCursorCharacters()
  -- 128 4bpp tiles back the four 64x32 cursor objects (32 tiles each).
  local tiles = string.rep("\17", 192 * 32)
  local payload = u16(8) .. u16(0x20) .. u32(3) .. u16(0) .. u16(0) .. u32(0) .. u32(#tiles) .. u32(0x18) .. tiles
  return g2dContainer("RGCN", { g2dBlock("CHAR", payload) })
end

local function evolutionCell()
  -- Retail cursor shape: cell 0 composes the 256x48 idle/select raster from
  -- four 64x32 objects at y=-24, x in {-128,-64,0,64} (origin (-128,-24));
  -- cell 1 is objectless and stages the pinned 1x1 transparent drawable.
  -- Select frames 0 and 2 use the blank cell; retail timing and geometry
  -- stay pinned by the current cache reader.
  local function obj(attr0, attr1, tile)
    return u16(attr0) .. u16(attr1) .. u16(tile)
  end
  -- Four 64x32 objects at y=-24 plus eight 32x16 objects at y=8 compose
  -- the 256x48 composite at origin (-128,-24). Stored tile indices are
  -- halved: the 1D mapping doubles them for 4bpp characters.
  local objects = obj(0x40E8, 0xC180, 0)
    .. obj(0x40E8, 0xC1C0, 16)
    .. obj(0x40E8, 0xC000, 32)
    .. obj(0x40E8, 0xC040, 48)
    .. obj(0x4008, 0x8180, 64)
    .. obj(0x4008, 0x81A0, 68)
    .. obj(0x4008, 0x81C0, 72)
    .. obj(0x4008, 0x81E0, 76)
    .. obj(0x4008, 0x8000, 80)
    .. obj(0x4008, 0x8020, 84)
    .. obj(0x4008, 0x8040, 88)
    .. obj(0x4008, 0x8060, 92)
  local payload = u16(2)
    .. u16(0)
    .. u32(0x18)
    .. u32(1)
    .. string.rep("\0", 12)
    .. u16(12)
    .. u16(0)
    .. u32(0)
    .. u16(0)
    .. u16(0)
    .. u32(72)
    .. objects
  return g2dContainer("RECN", { g2dBlock("CEBK", payload) })
end

local function evolutionAnimation()
  -- Retail cursor sequences: sequence 1 (idle) is one full-cell frame with
  -- forward_loop; sequence 3 (select) alternates blank/full cells across
  -- four frames with forward play. Durations 4,4,4,4,2 match the staged
  -- reader contract.
  local header = u16(4) .. u16(5) .. u32(0x18) .. u32(0x58) .. u32(0x80) .. string.rep("\0", 8)
  local sequences = u16(1)
    .. u16(0)
    .. u32(0x00010000)
    .. u32(1)
    .. u32(0)
    .. u16(1)
    .. u16(0)
    .. u32(0x00010000)
    .. u32(2)
    .. u32(0)
    .. u16(1)
    .. u16(0)
    .. u32(0x00010000)
    .. u32(1)
    .. u32(8)
    .. u16(4)
    .. u16(0)
    .. u32(0x00010000)
    .. u32(1)
    .. u32(8)
  local frameSpecs = {
    { data = 0, duration = 4, cell = 0 },
    { data = 4, duration = 4, cell = 1 },
    { data = 8, duration = 4, cell = 0 },
    { data = 12, duration = 4, cell = 1 },
    { data = 16, duration = 2, cell = 0 },
  }
  local frames = {}
  local frameData = {}
  for _, spec in ipairs(frameSpecs) do
    frames[#frames + 1] = u32(spec.data) .. u16(spec.duration) .. u16(0)
    frameData[#frameData + 1] = u16(spec.cell) .. u16(0)
  end
  return g2dContainer("RNAN", { g2dBlock("ABNK", header .. sequences .. table.concat(frames) .. table.concat(frameData)) })
end

local function splMember(emitterCount)
  local header = " APS12_1" .. u16(emitterCount) .. u16(1) .. string.rep("\0", 20)
  local emitters = {}
  for _ = 1, emitterCount do
    local base = string.rep("\0", 88)
    local parts = {}
    for index = 1, 88 do
      parts[#parts + 1] = base:sub(index, index)
    end
    parts[1] = string.char(0)
    parts[2] = string.char(0)
    parts[3] = string.char(0)
    parts[4] = string.char(1)
    parts[69] = string.char(1)
    parts[73] = string.char(1)
    local field = u16(4096) .. u16(0) .. u16(0) .. u16(0)
    emitters[#emitters + 1] = table.concat(parts) .. field
  end
  local colors = {}
  for color = 0, 15 do
    colors[#colors + 1] = u16(color)
  end
  local paletteBytes = table.concat(colors)
  local texels = string.rep("\0", 64)
  local texture = u32(0x53505420)
    .. u32(4)
    .. u32(#texels)
    .. u32(32)
    .. u32(#paletteBytes)
    .. string.rep("\0", 8)
    .. u32(32 + #texels + #paletteBytes)
    .. texels
    .. paletteBytes
  return header .. table.concat(emitters) .. texture
end

-- Native NARC byte-order convention (bytes FF FE at offset 4, matching the
-- native cartridge parser): the Lua oracle ignores the byte-order field, so
-- the same patched bytes serve both paths.
local function nativeNarc(bytes)
  return bytes:sub(1, 4) .. string.char(0xFF, 0xFE) .. bytes:sub(7)
end

local function memberList(count, overrides)
  local members = {}
  for _ = 0, count - 1 do
    members[#members + 1] = "\0"
  end
  for memberId, bytes in pairs(overrides) do
    members[memberId + 1] = bytes
  end
  return members
end

local function fixtureNdsBytes()
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local particlesPath = HgssArchives.resolve("NARC_a_1_1_9", "heartgold").path
  local mainPath = HgssArchives.resolve("NARC_a_1_1_5", "heartgold").path
  local subPath = HgssArchives.resolve("NARC_a_2_3_7", "heartgold").path
  local fontPath = HgssArchives.resolve("NARC_graphic_font", "heartgold").path
  local characters = evolutionCharacters()
  local palette = evolutionPalette()
  local screen = evolutionScreen()
  local particleMembers = memberList(1, { [0] = splMember(13) })
  local mainMembers = memberList(9, { [0] = characters, [1] = screen, [8] = palette })
  local subMembers = memberList(18, {
    [0] = palette,
    [1] = characters,
    [10] = screen,
    [11] = palette,
    [12] = evolutionCursorCharacters(),
    [13] = evolutionCell(),
    [14] = evolutionAnimation(),
    [15] = palette,
    [16] = characters,
    [17] = screen,
  })
  local fontMembers = memberList(10, { [9] = palette })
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
  addFile(particlesPath, nativeNarc(NarcBuilder.build(particleMembers)))
  addFile(mainPath, nativeNarc(NarcBuilder.build(mainMembers)))
  addFile(subPath, nativeNarc(NarcBuilder.build(subMembers)))
  addFile(fontPath, nativeNarc(NarcBuilder.build(fontMembers)))
  return NdsBuilder.build({ gameCode = "IPKE", tree = tree }),
    particleMembers, mainMembers, subMembers, fontMembers
end

local function profile(runtime, luaDigest, families, romSha1)
  return {
    versionId = "native-battle-evolution-contract",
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

local function evolutionFamilies(members)
  local function bytes(data)
    return { kind = "bytes", data = data }
  end
  local function screenLeaf(name, layer)
    return {
      name = name,
      operation = "nitro.g2d.screen",
      sources = {
        character = bytes(layer.characters),
        palette = bytes(layer.palette),
        screen = bytes(layer.screen),
      },
      parameters = {
        transparentZero = true,
        backdrop = true,
        region = { x = 0, y = 0, widthTiles = 32, heightTiles = 24 },
        pixelsSha1 = true,
      },
      outputs = {
        image = {
          kind = "file",
          path = "assets/generated/battle/evolution-" .. name:sub(#"battle-evolution." + 1) .. ".g4im",
        },
      },
      size = "normal",
    }
  end
  local function cursorLeaf(name, sequenceId, role)
    return {
      name = name,
      operation = "nitro.g2d.animation",
      sources = {
        character = bytes(members.cursor.characters),
        palette = bytes(members.cursor.palette),
        cells = bytes(members.cursor.cell),
        animation = bytes(members.cursor.animation),
      },
      parameters = {
        sequenceId = sequenceId,
        emptyCell = "transparent_pixel",
        pixelsSha1 = true,
      },
      outputs = {
        frames = {
          kind = "id",
          directory = "assets/generated/battle/evolution-cursor-" .. role .. "-",
          suffix = ".g4im",
          minDigits = 0,
        },
      },
      size = "normal",
    }
  end
  return {
    {
      name = "battle-evolution",
      operation = "emit.bundle",
      sources = {},
      parameters = {},
      outputs = {
        record = { kind = "file", path = "data/generated/battle/evolution/presentation.lua" },
        marker = { kind = "file", path = "data/generated/battle/evolution/presentation.complete" },
      },
      size = "normal",
    },
    {
      name = "battle-evolution.particles",
      operation = "nitro.spl.particles",
      sources = { source = bytes(members.particles) },
      parameters = { emitterCount = 13, shape = "plain" },
      outputs = {
        textures = {
          kind = "id",
          directory = "assets/generated/battle/evolution-particles-",
          suffix = ".g4im",
          minDigits = 0,
        },
      },
      size = "normal",
    },
    screenLeaf("battle-evolution.main", members.main),
    screenLeaf("battle-evolution.sub", members.sub),
    screenLeaf("battle-evolution.menu", members.menu),
    cursorLeaf("battle-evolution.cursor-idle", 1, "idle"),
    cursorLeaf("battle-evolution.cursor-select", 3, "select"),
    {
      name = "battle-evolution.text-palette",
      operation = "nitro.g2d.palette",
      sources = { palette = bytes(members.textPalette) },
      parameters = { banks = { 0 } },
      outputs = {},
      size = "normal",
    },
  }
end

local function fixtureMembers(particleMembers, mainMembers, subMembers, fontMembers)
  return {
    particles = particleMembers[1],
    main = { characters = mainMembers[1], screen = mainMembers[2], palette = mainMembers[9] },
    sub = { characters = subMembers[17], screen = subMembers[18], palette = subMembers[1] },
    menu = { characters = subMembers[2], screen = subMembers[11], palette = subMembers[16] },
    cursor = {
      palette = subMembers[12],
      characters = subMembers[13],
      cell = subMembers[14],
      animation = subMembers[15],
    },
    textPalette = fontMembers[10],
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
      Assert.equal(observation.state, "ready", "native operation must publish its requested outputs: " ..
        tostring(observation.error and observation.error.message or observation.error))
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
  local sourceTicket = producer:beginSource({
    kind = "bytes", data = romBytes, displayName = "battle-evolution.nds", format = "nds",
  }, {{
    id = "battle-evolution-fixture", label = "Battle evolution fixture",
    displayName = "Byte-backed battle source", sha1 = sha1,
    gameCode = gameCode, expectedSize = #romBytes,
  }}, "battle-evolution-fixture")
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
  local source = RomSource.fromString(bytes, "synthetic-battle-evolution")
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

function T.production_plan_registers_the_battle_evolution_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profileData = ProductionPlan.create("heartgold"):profile("d" .. string.rep("e", 64), {
    revision = DerivedAssetContract.revision,
    scriptApi = Schema.API_VERSION,
    sourceDigest = require("portemon.runtime").info().assetContractSourceDigest,
    definitions = NativeAssetContract,
  })
  local byName = {}
  for _, family in ipairs(profileData.families) do
    byName[family.name] = family
  end
  local evolution = assert(byName["battle-evolution"], "ProductionPlan owns the battle-evolution root family")
  Assert.equal(evolution.operation, "emit.bundle")
  Assert.deepEqual(evolution.sources, {})
  Assert.equal(evolution.outputs.record.kind, "file")
  Assert.equal(evolution.outputs.record.path, "data/generated/battle/evolution/presentation.lua")
  Assert.equal(evolution.outputs.marker.path, "data/generated/battle/evolution/presentation.complete")
  local particles = assert(byName["battle-evolution.particles"], "ProductionPlan owns the particle leaf")
  Assert.equal(particles.operation, "nitro.spl.particles")
  Assert.equal(particles.parameters.shape, "plain")
  Assert.equal(particles.parameters.emitterCount, 13)
  Assert.equal(particles.outputs.textures.directory, "assets/generated/battle/evolution-particles-")
  for _, layer in ipairs({ "main", "sub", "menu" }) do
    local leaf = assert(byName["battle-evolution." .. layer], "ProductionPlan owns the " .. layer .. " screen leaf")
    Assert.equal(leaf.operation, "nitro.g2d.screen")
    Assert.equal(leaf.parameters.transparentZero, true)
    Assert.equal(leaf.parameters.backdrop, true)
    Assert.deepEqual(leaf.parameters.region, { x = 0, y = 0, widthTiles = 32, heightTiles = 24 })
    Assert.equal(leaf.parameters.pixelsSha1, true)
    Assert.equal(leaf.outputs.image.path, "assets/generated/battle/evolution-" .. layer .. ".g4im")
  end
  local idle = assert(byName["battle-evolution.cursor-idle"], "ProductionPlan owns the idle cursor leaf")
  Assert.equal(idle.operation, "nitro.g2d.animation")
  Assert.equal(idle.parameters.sequenceId, 1)
  Assert.equal(idle.parameters.emptyCell, "transparent_pixel")
  Assert.equal(idle.parameters.pixelsSha1, true)
  Assert.equal(idle.outputs.frames.directory, "assets/generated/battle/evolution-cursor-idle-")
  local selectLeaf = assert(byName["battle-evolution.cursor-select"], "ProductionPlan owns the select cursor leaf")
  Assert.equal(selectLeaf.parameters.sequenceId, 3)
  Assert.equal(selectLeaf.outputs.frames.directory, "assets/generated/battle/evolution-cursor-select-")
  local textPalette = assert(byName["battle-evolution.text-palette"], "ProductionPlan owns the text palette leaf")
  Assert.equal(textPalette.operation, "nitro.g2d.palette")
  Assert.deepEqual(textPalette.parameters.banks, { 0 })
  local plan = ProductionPlan.create("heartgold")
  local request, prerequisites = plan:request("battle-evolution", {})
  Assert.isNil(request, "the evolution root waits for its leaf projections")
  Assert.deepEqual(prerequisites, {
    plan:reference("battle-evolution.particles"),
    plan:reference("battle-evolution.main"),
    plan:reference("battle-evolution.sub"),
    plan:reference("battle-evolution.menu"),
    plan:reference("battle-evolution.cursor-idle"),
    plan:reference("battle-evolution.cursor-select"),
    plan:reference("battle-evolution.text-palette"),
  }, "phase one surfaces exactly the evolution leaves")
end

function T.battle_evolution_matches_the_lua_oracle_and_current_reader()
  local runtime = require("portemon.runtime")
  local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
  local BattlePresentationCompiler = require("romdump.src.digest.battle.BattlePresentationCompiler")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local romBytes, particleMembers, mainMembers, subMembers, fontMembers = fixtureNdsBytes()
  local oracleFs, sha1 = openOracleRom(romBytes)
  local oracle = assert(BattlePresentationCompiler.compileEvolution(oracleFs, { versionId = "heartgold" }))
  oracleFs:close()

  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local families = evolutionFamilies(fixtureMembers(particleMembers, mainMembers, subMembers, fontMembers))
  local session = producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  plan.version.sha1 = sha1
  local phase1, prerequisites = plan:request("battle-evolution", {})
  Assert.isNil(phase1, "the evolution root waits for its leaf projections")
  for _, ref in ipairs(prerequisites) do
    local leafRequest = assert(plan:request(ref.family, ref.selector), "leaf request resolves: " .. ref.family)
    awaitReady(session, session:request(leafRequest, "required"))
    local metadata = session:lookup(ref).metadata
    Assert.isTrue(
      plan:adoptResult(ref, assert(metadata, "leaf projection publishes: " .. ref.family)),
      "leaf projection adopts: " .. ref.family
    )
  end
  local phase2 = assert(plan:request("battle-evolution", {}), "the evolution root finalizes once leaves are adopted")
  Assert.deepEqual(phase2.roots, { { family = "battle-evolution", selector = {} } }, "the root JobRef is unchanged")
  local finalizeJob
  for _, job in ipairs(phase2.jobs) do
    if job.family == "battle-evolution" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the evolution finalizer job")
  Assert.isTrue(finalizeJob.finalize ~= nil, "the evolution root carries its finalize payload")
  Assert.deepEqual(finalizeJob.depends, prerequisites, "the finalizer depends on exactly the evolution leaves")
  awaitReady(session, session:request(phase2, "required"))
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  local emitted = assert(cache:loadLua(BattlePresentationCache.evolutionPath()), "the recipe publishes its record bytes")
  local stagedOracle = {
    schema = require("libs.assets.src.battle.BattlePresentationSchema").EVOLUTION_SCHEMA,
    kind = "evolution",
    catalogIdentity = oracle.catalogIdentity,
    particles = oracle.particles,
    graphics = oracle.graphics,
  }
  Assert.deepEqual(emitted, stagedOracle, "emitted evolution record matches the Lua oracle bundle")
  local expectedMarker = BattlePresentationCompiler.evolutionMarker(sha1, oracle)
  Assert.equal(
    cache:read(BattlePresentationCache.evolutionMarkerPath()),
    expectedMarker,
    "emitted evolution marker matches the current owner"
  )
  Assert.isTrue(BattlePresentationCache.isEvolutionReady(cache, expectedMarker), "the committed bundle passes the current cache reader")
  Assert.isTrue(
    BattlePresentationCache.isEvolutionGraphicsReady(cache, expectedMarker),
    "the committed BG bake passes the graphics reader"
  )
  Assert.isTrue(
    BattlePresentationCache.isEvolutionParticlesReady(cache, expectedMarker),
    "the committed particle set passes the particle reader"
  )
  local RasterEncoder = require("romdump.src.digest.RasterEncoder")
  for path, raster in pairs(oracle.images) do
    Assert.equal(
      cache:read(path),
      RasterEncoder.encode(raster.width, raster.height, raster.pixels),
      "committed image bytes match the oracle raster encoding: " .. path
    )
  end
  for path, bytes in pairs(oracle.rasterImages) do
    Assert.equal(cache:read(path), bytes, "committed particle texture bytes match the oracle: " .. path)
  end
  producer:shutdown()
end

function T.battle_evolution_rejects_a_truncated_member_without_publication()
  local runtime = require("portemon.runtime")
  local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local romBytes, particleMembers, mainMembers, subMembers, fontMembers = fixtureNdsBytes()
  subMembers[18] = "\0\1\2"
  local _, sha1 = openOracleRom(romBytes)
  local producer, sourceTicket = admitBytes(runtime, romBytes, "IPKE")
  local families = evolutionFamilies(fixtureMembers(particleMembers, mainMembers, subMembers, fontMembers))
  local session = producer:select(profile(runtime, "d" .. string.rep("e", 64), families, sha1), nil, "interactive")
  session:offerSource(sourceTicket:takeSource().source)
  awaitActive(session)
  local plan = ProductionPlan.create("heartgold")
  local _, prerequisites = plan:request("battle-evolution", {})
  local subRef
  for _, ref in ipairs(prerequisites) do
    if ref.family == "battle-evolution.sub" then
      subRef = ref
    end
  end
  local leafRequest = assert(plan:request(subRef.family, subRef.selector), "the sub screen leaf resolves")
  local ticket = session:request(leafRequest, "required")
  local deadline = love.timer.getTime() + 15
  while true do
    local observation = session:observe(ticket)
    if observation.state ~= "pending" then
      Assert.equal(observation.state, "failed", "a truncated evolution BG member must fail the leaf")
      break
    end
    Assert.isTrue(love.timer.getTime() < deadline, "the failing leaf must settle")
    love.timer.sleep(0.001)
  end
  local CacheFs = require("libs.storage.src.CacheFs")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local cache = CacheFs.fromStore(ResidentCache.fromNative(session:store()))
  Assert.isNil(cache:read(BattlePresentationCache.evolutionPath()), "a failed evolution leaf publishes no record")
  producer:shutdown()
end

return { metadata = { capabilities = {} }, tests = T }
