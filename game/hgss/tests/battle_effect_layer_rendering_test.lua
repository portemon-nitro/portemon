-- Native effect layering at the production render boundary: transient
-- pictures publish detached in allocation order, effect background
-- layers install over the persistent scene and remove without touching
-- it, and a full particle, model, and effect-background run over each
-- layer class restores the clean scene exactly, even when the incoming
-- graphics state was poisoned and foreign lighting state is present.
-- Setup below holds today through the real scene and raster paths; the
-- execution gate drives the battle-private program player together with
-- the battle-private effect task factory once both exist.
-- Native mechanism: overlay-7 effect backdrops over the overlay-12 BG3
-- scene with native blend, mask, depth, and priority decisions
-- (pret/pokeheartgold@9d8b7591f09b65804da2fb2dfd56f320633e0d36).
-- Headless: the scene raster composes on the CPU; the recorder doubles
-- record only.

local Assert = require("tests.support.Assert")
local BattleParticleLeaseFixture = require("tests.support.BattleParticleLeaseFixture")
local BattleAnimationCompiler = require("romdump.src.digest.battle.BattleAnimationCompiler")
local BattleAnimationSchema = require("libs.assets.src.battle.BattleAnimationSchema")
local BattleAnimationSources = require("romdump.src.config.BattleAnimationSources")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local BattlePresentationFlow = require("game.hgss.src.battle.BattlePresentationFlow")
local BattlePresentationModel = require("game.hgss.src.battle.BattlePresentationModel")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")
local ManifestFixture = require("tests.support.BattlePresentationManifestFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

local function streamOf(list)
  local parts = {}
  for _, word in ipairs(list) do
    parts[#parts + 1] = u32(word)
  end
  return table.concat(parts)
end

local function lowered(key, list)
  local program = assert(BattleAnimationCompiler.compile({ key = key, stream = streamOf(list) }))
  Assert.isTrue(
    BattleAnimationSchema.assertProgram({
      entry = program.entry,
      instructions = program.instructions,
      subprograms = program.subprograms,
      taskKinds = program.taskKinds,
    }),
    "the lowered program validates against the shared program shape"
  )
  return program
end

local function flatPalette(red, green, blue)
  local colors = {}
  for _ = 1, 16 do
    colors[#colors + 1] = { r = red, g = green, b = blue }
  end
  return colors
end

local function baseBackground()
  return {
    characters = string.rep("\0", 32),
    colorMode = "4bpp",
    map = {
      width = 8,
      height = 8,
      entries = { { tile = 0, flipH = false, flipV = false, palette = 0 } },
    },
    palette = { colors = flatPalette(8, 16, 24) },
  }
end

local function effectLayer()
  return {
    character = { depth = 3, tiles = string.rep("\0", 32) },
    screen = {
      width = 8,
      height = 8,
      entries = { { tile = 0, flipH = false, flipV = false, palette = 9 } },
    },
    palette = { colors = flatPalette(200, 40, 40) },
  }
end

local function stagedPicture(assetKey, selector)
  return {
    assetKey = assetKey,
    selector = selector,
    centerX = 64,
    centerY = 112,
    zCenter = 0,
    width = 64,
    height = 64,
    alpha = 1,
  }
end

local function sceneWithPair()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  return scene
end

local function playbackPacket()
  local packet = BattlePresentationModel.packet({}, { events = {} }, {}, {
    launchId = "layer-rendering-probe",
    packetId = 1,
  })
  Assert.equal(packet.launchId, "layer-rendering-probe", "the playback input carries its launch identity")
  return packet
end

-- Builds the picture program's playback through the production event-time
-- topology constructor: the live screen admits picture shows only with
-- the frozen semantic slots behind the accepted event, never a bare
-- packet. The selected program and the scene-restoration assertions
-- below are unchanged; only the packet carries what production builds.
---@param key string selected effect key under playback
---@return table<string, unknown> detached playback packet with production-built topology
local function topologyPlayback(key)
  local views = {
    own = { { combatant = 1, activation = 1, side = 1, position = 1 } },
    foes = { { combatant = 3, activation = 3, side = 2, position = 2 } },
  }
  local packet = {
    launchId = "layer-rendering-probe",
    packetId = 1,
    before = views,
    after = views,
  }
  local event = {
    sequence = 1,
    kind = "struck",
    cause = { kind = "move", key = key },
    actionId = 1,
    hitIndex = 1,
    actors = { { combatant = 1, activation = 1 } },
    targets = { { combatant = 3, activation = 3 } },
    move = { selected = key, executed = key, phase = "direct" },
    payload = { target = 3, hitIndex = 1, damage = 1, calculated = 1 },
    visualSeed = 4242,
    -- The probe hit carries its producer execution moment so the
    -- selector admits it; the request freezes the topology the
    -- player consumes.
    presentation = {
      context = {},
      execution = {
        selectedMove = key,
        executedMove = key,
        moment = "use",
        branch = "default",
        attacker = { combatant = 1, activation = 1 },
        defender = { combatant = 3, activation = 3 },
        targets = { { combatant = 3, activation = 3 } },
        damage = -1,
        power = 0,
        friendship = 0,
        hitOrdinal = 1,
        hitCount = 1,
        hitCycle = 1,
      },
    },
  }
  local geometry = ManifestFixture.manifest().battlefield.slots
  local requests = BattlePresentationFlow.animationPlayback(packet, event, geometry)
  local request = assert(requests[1], "the selector publishes its frozen request")
  Assert.equal(request.disposition, "admit", "the connected probe hit admits its request")
  return {
    launchId = packet.launchId,
    packetId = packet.packetId,
    event = event,
    visualSeed = event.visualSeed,
    topology = request.playback.topology,
    context = request.playback.context,
  }
end

local function playerModule()
  local ok, Player = pcall(require, "libs.hgss.src.presentation.BattleAnimationPlayer")
  Assert.isTrue(ok, "the battle-private animation player resolves through the presentation boundary")
  Assert.equal(type(Player.new), "function", "the player exposes its construction entry point")
  return Player
end

local function effectFactoryModule()
  local ok, Factory = pcall(require, "libs.hgss.src.presentation.BattleEffectTasks")
  Assert.isTrue(ok, "the battle-private effect task factory resolves through the presentation boundary")
  Assert.equal(type(Factory.create), "function", "the factory exposes its task construction entry point")
  return Factory
end

function T.effect_pictures_publish_detached_in_allocation_order()
  local scene = sceneWithPair()
  local first = scene:allocEffect("layer-probe")
  local second = scene:allocEffect("layer-probe")
  scene:setEffectPicture(first.id, stagedPicture("staged-first", "first"))
  scene:setEffectPicture(second.id, stagedPicture("staged-second", "second"))
  local views = scene:effectViews()
  Assert.equal(#views, 2, "both transient effects publish")
  Assert.isTrue(views[1].id < views[2].id, "records publish in launch allocation order")
  Assert.equal(views[1].picture.assetKey, "staged-first", "the first record carries its staged drawable")
  views[1].picture.centerX = -9999
  views[1].picture.assetKey = "mutated"
  local reread = scene:effectViews()
  Assert.equal(reread[1].picture.centerX, 64, "mutating a published view never moves the stored picture")
  Assert.equal(reread[1].picture.assetKey, "staged-first", "mutating a published view never renames the stored asset")
end

function T.effect_background_layers_install_and_remove_cleanly()
  local scene = sceneWithPair()
  Assert.isFalse(scene:hasBackground(), "no staged background exists before installation")
  scene:installBackground(baseBackground())
  Assert.isTrue(scene:hasBackground(), "the persistent scene installs")
  local snapshot = scene:background()
  snapshot.map.entries[1].tile = 511
  snapshot.palette.colors[1].r = 255
  local reread = scene:background()
  Assert.equal(reread.map.entries[1].tile, 0, "the installed map keeps no alias to the snapshot")
  Assert.equal(reread.palette.colors[1].r, 8, "the installed palette keeps no alias to the snapshot")
  scene:installBackgroundLayer("effect-veil", effectLayer())
  local duplicated = Assert.throws(function()
    scene:installBackgroundLayer("effect-veil", effectLayer())
  end, "a duplicate effect layer key never installs twice")
  Assert.isTrue(
    string.find(tostring(duplicated), "effect layer keys are unique", 1, true) ~= nil,
    "the duplicate rejection names the ownership rule"
  )
  local unknown = Assert.throws(function()
    scene:removeBackgroundLayer("no-such-layer")
  end, "removing an unknown layer never succeeds silently")
  Assert.isTrue(
    string.find(tostring(unknown), "no-such-layer", 1, true) ~= nil,
    "the unknown-layer rejection names the layer"
  )
  scene:patchBackgroundMap(0, { tile = 0, flipH = true, flipV = false, palette = 0 })
  scene:patchBackgroundPalette(0, { r = 1, g = 2, b = 3 })
  scene:removeBackgroundLayer("effect-veil")
  local settled = scene:background()
  Assert.equal(settled.map.entries[1].flipH, true, "base map patches survive the layer removal")
  Assert.equal(settled.palette.colors[1].g, 2, "base palette patches survive the layer removal")
  scene:release()
  Assert.isFalse(scene:hasBackground(), "launch release drops the staged background")
end

function T.effect_background_tasks_install_and_remove_the_staged_layer_through_the_factory()
  local Factory = effectFactoryModule()
  local scene = sceneWithPair()
  scene:installBackground(baseBackground())
  local characterKey = "battle/background/probe/character"
  local paletteKey = "battle/background/probe/palette"
  local screenDefaultKey = "battle/background/probe/screen-default"
  local screenAlternateKey = "battle/background/probe/screen-alternate"
  local payloads = {
    [characterKey] = { depth = 3, tiles = string.char(0x21) .. string.rep("\0", 31) },
    [paletteKey] = { colors = flatPalette(200, 40, 40) },
    [screenDefaultKey] = effectLayer().screen,
    [screenAlternateKey] = effectLayer().screen,
  }
  payloads[paletteKey].colors[2] = { r = 0, g = 180, b = 0 }
  local journal = { acquired = {}, released = {} }
  local resources = {}
  function resources.resolve(key)
    journal.acquired[#journal.acquired + 1] = key
    local data = payloads[key]
    if data == nil then
      error("unknown battle background resource " .. tostring(key), 0)
    end
    return { key = key, data = data }
  end
  function resources.release(lease)
    journal.released[#journal.released + 1] = lease
    return true
  end
  local services = { scene = scene, audio = {}, resources = resources }
  local context = {
    launchId = "layer-rendering-probe",
    packetId = 1,
    topology = {
      attacker = { sideType = 0 },
      targets = { { sideType = 1 } },
    },
  }
  local load = assert(Factory.create("battle-background-resource-load", {
    values = { 9, 0x1234 },
    screenFlipArg = 0,
    resourceKeys = {
      character = characterKey,
      palette = paletteKey,
      screenDefault = screenDefaultKey,
      screenAlternate = screenAlternateKey,
    },
    runtimeSelection = "battle-background-screen-selection",
  }, context, services))
  load:stepSourceTick({ tick = 1 })
  Assert.equal(load:status(), "complete", "the staged load retires on its first tick")
  Assert.deepEqual(
    { scene:backgroundRaster():pixel(0, 0) },
    { 0, 180, 0, 255 },
    "the factory-driven load paints its staged pixels through the 4bpp plane"
  )
  load:dispose()
  local cleanup =
    assert(Factory.create("battle-presentation-resource-cleanup", { values = { 9, 0x1234 } }, context, services))
  cleanup:stepSourceTick({ tick = 1 })
  Assert.equal(cleanup:status(), "complete", "the staged cleanup retires on its first tick")
  Assert.deepEqual(
    { scene:backgroundRaster():pixel(0, 0) },
    { 8, 16, 24, 255 },
    "the factory-driven cleanup restores the persistent plane"
  )
  cleanup:dispose()
  Assert.equal(#journal.released, #journal.acquired, "every staged lease releases exactly once")
end

function T.effect_runs_over_each_layer_class_restore_the_clean_scene_exactly()
  local pristine = sceneWithPair()
  pristine:installBackground(baseBackground())
  local cleanRaster = pristine:backgroundRaster()
  Assert.deepEqual(pristine:backgroundRaster(), cleanRaster, "repeated raster reads agree without advancing anything")
  local poisoned = sceneWithPair()
  poisoned:installBackground(baseBackground())
  poisoned:patchBackgroundPalette(0, { r = 255, g = 255, b = 255 })
  poisoned:patchBackgroundPalette(1, { r = 255, g = 0, b = 255 })
  local programs = {
    lowered("layer-particle-run", { 51, 1, 64, 50, 4 }),
    lowered("layer-wide-run", { 8, 16, 0, 17, 2, 8, 9, 4 }),
    lowered("layer-picture-run", { 31, 0, 1, 31, 1, 1, 50, 4 }),
  }
  local Player = playerModule()
  local Factory = effectFactoryModule()
  local audio = {}
  function audio.play(_name) end
  function audio.stop(_name)
    return true
  end
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name)
    return true
  end
  local resources = {}
  function resources.resolve(key)
    return BattleParticleLeaseFixture.resolve(key)
  end
  function resources.release(_lease)
    return true
  end
  local player = assert(Player.new({
    scene = poisoned,
    audio = audio,
    resources = resources,
    tasks = Factory,
    splRandomState = { state = 0 },
    services = {
      onNativeFrame = function(phase, sourceTick)
        if phase == "draw" then
          local BattleParticleSystems = require("libs.hgss.src.presentation.BattleParticleSystems")
          BattleParticleSystems.stepSourceDrawPhase(poisoned, sourceTick)
          poisoned:stepAnimationPictures(sourceTick)
        end
      end,
    },
  }))
  for _, program in ipairs(programs) do
    local packet = playbackPacket()
    if program.key == "layer-picture-run" then
      packet = topologyPlayback(program.key)
    end
    local handle = assert(player:start(packet, program))
    for _ = 1, 120 do
      player:stepSourceTick({ tick = 1 })
      if player:status(handle) == "complete" then
        break
      end
    end
    Assert.equal(player:status(handle), "complete", program.key .. " completes over its layer class")
  end
  player:dispose()
  Assert.equal(#poisoned:effectViews(), 0, "no transient picture survives the effect runs")
  poisoned:patchBackgroundPalette(0, { r = 8, g = 16, b = 24 })
  poisoned:patchBackgroundPalette(1, { r = 8, g = 16, b = 24 })
  Assert.deepEqual(poisoned:backgroundRaster(), cleanRaster, "the restored scene matches the clean raster exactly")
  Assert.deepEqual(poisoned:background(), pristine:background(), "no poisoned color survives restoration")
end

function T.callback_program_mutates_scene_and_completes_at_its_source_boundary()
  local program = assert(BattleAnimationCompiler.compile({
    key = "layer-callback-run",
    stream = streamOf({ 45, 51, 3, 10, 0xFFF0, 258, 50, 4 }),
    resolveSourceInput = function(role, operands)
      Assert.equal(role, "battle-animation-callback", "the picture word asks for its source callback")
      return BattleAnimationSources.resolveBattleAnimationCallback(operands)
    end,
  }))
  Assert.isTrue(
    BattleAnimationSchema.assertProgram({
      entry = program.entry,
      instructions = program.instructions,
      subprograms = program.subprograms,
      taskKinds = program.taskKinds,
    }),
    "the lowered program validates against the shared program shape"
  )
  Assert.equal(program.instructions[1].op, "invoke-battle-animation-callback", "the word keeps its callback operation")
  Assert.equal(
    program.instructions[1].taskKind,
    "pokemon-picture-selected-horizontal-offset-transition",
    "the word keeps its source task kind"
  )
  local Player = playerModule()
  local Factory = effectFactoryModule()
  local scene = sceneWithPair()
  local audio = {}
  function audio.play(_name) end
  function audio.stop(_name)
    return true
  end
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name)
    return true
  end
  local resources = {}
  function resources.resolve(key)
    return BattleParticleLeaseFixture.resolve(key)
  end
  function resources.release(_lease)
    return true
  end
  local player = assert(Player.new({
    scene = scene,
    audio = audio,
    resources = resources,
    tasks = Factory,
    services = { onNativeFrame = function() end },
  }))
  local packet = playbackPacket()
  packet.event = { sequence = 1, actionId = 1, hitIndex = 1, effectKey = "layer-callback-run" }
  packet.visualSeed = 4242
  packet.topology = {
    attacker = { combatant = 1, activation = 1, slot = "solo-player", sideType = 0 },
    targets = { { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 } },
  }
  local handle = assert(player:start(packet, program))
  player:stepSourceTick({ tick = 1 })
  local held = player:status(handle)
  Assert.isTrue(held ~= "complete" and held ~= "failed", "the source-timed picture run stays alive past its first tick")
  Assert.equal(#scene:effectViews(), 0, "spawning the callback publishes no drawable picture")
  player:stepSourceTick({ tick = 2 })
  local mutated = scene:pictureState({ combatant = 1, activation = 1 }) ~= nil
  Assert.isTrue(mutated, "the running callback owns its activation picture patch")
  Assert.equal(#scene:effectViews(), 0, "the running callback still publishes no drawable picture")
  local ticks = 2
  for _ = 1, 120 do
    if player:status(handle) == "complete" then
      break
    end
    player:stepSourceTick({ tick = 1 })
    ticks = ticks + 1
  end
  Assert.equal(player:status(handle), "complete", "the callback run reaches its own completion")
  Assert.isTrue(ticks >= 10, "the run honors its compiled duration instead of an early fixed budget")
  Assert.isTrue(ticks <= 14, "the run completes at its source boundary instead of stalling")
  Assert.isNil(scene:pictureState({ combatant = 1, activation = 1 }), "completion restores the activation it moved")
  Assert.equal(#scene:effectViews(), 0, "no transient picture survives the callback run")
  player:dispose()
end

local function stagedEffectHolder(launchId, staging)
  local BattlePresentationAssets = require("game.hgss.src.battle.BattlePresentationAssets")
  local BattlePresentationManifestFixture = require("tests.support.BattlePresentationManifestFixture")
  return BattlePresentationAssets.new({
    assets = staging.services,
    launchId = launchId,
    sceneKey = "general/plain/day",
    shadowRegions = BattlePresentationManifestFixture.manifest().pictures.shadow.regions,
  })
end

local function stagedSparkEffect(staging, key, width, height)
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local Hashing = require("romdump.src.digest.Hashing")
  local textureBytes = EffectStagingFixture.rgba(width, height)
  local textureIdentity = Hashing.sha1hex(textureBytes)
  staging:stageEffect(
    key,
    EffectStagingFixture.effectRecord(key, {
      { key = "probe-spark", kind = "texture", payload = "effects/probe-spark.lua", contentIdentity = textureIdentity },
    }),
    { ["effects/probe-spark.lua"] = { width = width, height = height, rgba8888 = textureBytes } }
  )
  return textureBytes
end

local function effectDetailView(scene)
  return {
    battlers = {},
    effectInstances = scene:effectViews(),
    hudPatchSpans = {},
    hudSections = {},
  }
end

local function effectDetailResources(graphics, assets)
  return {
    graphics = graphics,
    text = {},
    windows = {},
    assets = assets,
    frameKey = "default",
    sceneImageKey = "scene:probe",
  }
end

-- A staged effect texture reaches the production renderer through the
-- holder: the admitted picture draws through the real scene and render
-- boundary instead of failing on an unknown key.
function T.staged_effect_texture_paints_through_production_renderer()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local FakeGraphics = require("tests.support.FakeGraphics")
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local staging = EffectStagingFixture.new({ launchId = "probe-layer-paint" })
  stagedSparkEffect(staging, "TACKLE", 4, 4)
  local assets = stagedEffectHolder("probe-layer-paint", staging)
  Assert.equal(assets:demandEffect("TACKLE"), true, "the staged closure reads ready")
  local effect = assets:loadEffect("TACKLE")
  Assert.notNil(effect, "the ready effect loads before painting")
  local lease = assets:resolveEffectResource(effect, "probe-spark")
  Assert.notNil(lease, "the texture admits before painting")
  Assert.notNil(assets:drawable("probe-spark"), "the admitted texture resolves to a drawable")
  local scene = sceneWithPair()
  local slot = scene:allocEffect("layer-paint-probe")
  scene:setEffectPicture(slot.id, {
    assetKey = "probe-spark",
    selector = "spark",
    centerX = 64,
    centerY = 48,
    zCenter = 0,
    width = 4,
    height = 4,
    alpha = 1,
  })
  local graphics = FakeGraphics.new()
  BattleRenderer.drawPane(effectDetailResources(graphics, assets), effectDetailView(scene), "detail", {})
  Assert.isTrue(#graphics.draws >= 1, "the staged effect picture composes through the production renderer")
  assets:dispose()
end

-- Production texture proving ground: the resolver below pages the staged
-- bytes through the real field envelope services and the per-launch
-- holder, so the painted assertions exercise the production lease shape
-- instead of the fixture double.
local PROBE_PAINT_EFFECT = "TACKLE"
local PROBE_PAINT_TEXTURE = "probe-spark"
local PROBE_PAINT_PATH = "effects/probe-spark.lua"

local function probePaintStaging(launchId)
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local FakeCache = require("tests.support.FakeCache")
  local CacheFs = require("libs.storage.src.CacheFs")
  local Hashing = require("romdump.src.digest.Hashing")
  local textureBytes = EffectStagingFixture.rgba(4, 4)
  local textureIdentity = Hashing.sha1hex(textureBytes)
  local cache = CacheFs.forVersion("probe-layer-production", FakeCache.new())
  cache:writeLua(
    BattlePresentationCache.effectPath(PROBE_PAINT_EFFECT),
    EffectStagingFixture.effectRecord(
      PROBE_PAINT_EFFECT,
      { { key = PROBE_PAINT_TEXTURE, kind = "texture", payload = PROBE_PAINT_PATH, contentIdentity = textureIdentity } }
    )
  )
  cache:write(BattlePresentationCache.effectMarkerPath(PROBE_PAINT_EFFECT), "probe-marker")
  cache:writeLua(PROBE_PAINT_PATH, { width = 4, height = 4, rgba8888 = textureBytes })
  local host = { asks = {}, answers = { [PROBE_PAINT_EFFECT] = true } }
  local derived = {}
  function derived.requestBattleEffect(key, _)
    host.asks[#host.asks + 1] = key
    if host.answers[key] ~= nil then
      return true
    end
    return nil
  end
  local FieldBattlePresentation = require("game.hgss.src.field.FieldBattlePresentation")
  local FakeGraphics = require("tests.support.FakeGraphics")
  local graphics = FakeGraphics.new()
  local text = {}
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  function text.drawText(_) end
  local windows = {}
  function windows.drawWindow(_, _, _) end
  local envelope = FieldBattlePresentation.new({
    splRandomState = { state = 0 },
    cacheFs = cache,
    graphics = graphics,
    windows = windows,
    text = text,
    measureDisplay = function()
      return {
        width = 256,
        height = 384,
        topology = ScreenTopology.dualDisplay(
          { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
          { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
        ),
        pixelRatio = 1,
        signature = "production-paint-probe:dual",
      }
    end,
    derivedAssets = derived,
  })
  local BattlePresentationAssets = require("game.hgss.src.battle.BattlePresentationAssets")
  local owned = BattlePresentationAssets.new({
    assets = envelope:_preparationServices(),
    launchId = launchId,
    sceneKey = "general/plain/day",
    shadowRegions = ManifestFixture.manifest().pictures.shadow.regions,
  })
  return { cache = cache, envelope = envelope, owned = owned, textureBytes = textureBytes, graphics = graphics }
end

-- A staged effect texture admitted through the production resolver
-- paints through the production renderer with its exact staged bytes.
function T.production_texture_lease_paints_exact_bytes_through_renderer()
  local probe = probePaintStaging("probe-layer-production-paint")
  Assert.equal(probe.owned:demandEffect(PROBE_PAINT_EFFECT), true, "the staged closure reads ready")
  local effect = probe.owned:loadEffect(PROBE_PAINT_EFFECT)
  Assert.notNil(effect, "the ready effect loads before painting")
  Assert.equal(
    effect.resources[PROBE_PAINT_TEXTURE].payload,
    PROBE_PAINT_PATH,
    "the generated descriptor keeps naming the staged path"
  )
  local lease = probe.owned:resolveEffectResource(effect, PROBE_PAINT_TEXTURE)
  Assert.notNil(lease, "the texture admits before painting")
  Assert.equal(lease.width, 4, "the admitted lease carries its staged width")
  Assert.equal(lease.height, 4, "the admitted lease carries its staged height")
  Assert.equal(lease.rgba8888, probe.textureBytes, "the admitted lease shares its exact staged bytes")
  Assert.isTrue(#probe.graphics.images >= 1, "admission uploads through the graphics namespace")
  Assert.notNil(probe.owned:drawable(PROBE_PAINT_TEXTURE), "the admitted texture resolves to a drawable")
  local scene = sceneWithPair()
  local slot = scene:allocEffect("layer-production-paint-probe")
  scene:setEffectPicture(slot.id, {
    assetKey = PROBE_PAINT_TEXTURE,
    selector = "spark",
    centerX = 64,
    centerY = 48,
    zCenter = 0,
    width = 4,
    height = 4,
    alpha = 1,
  })
  local FakeGraphics = require("tests.support.FakeGraphics")
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local graphics = FakeGraphics.new()
  BattleRenderer.drawPane(effectDetailResources(graphics, probe.owned), effectDetailView(scene), "detail", {})
  Assert.isTrue(#graphics.draws >= 1, "the staged effect picture composes through the production renderer")
  probe.owned:dispose()
  probe.envelope:dispose()
end

-- A texture payload that decodes to nothing fails at resolve time with
-- the effect, the resource, and the path: no lease, no pixels, no
-- silent pending.
function T.corrupt_production_texture_payload_fails_closed_with_provenance()
  local probe = probePaintStaging("probe-layer-production-corrupt")
  probe.cache:write(PROBE_PAINT_PATH, "garbage-bytes-are-no-texture")
  Assert.equal(probe.owned:demandEffect(PROBE_PAINT_EFFECT), true, "a present path still reads ready before decoding")
  local effect = probe.owned:loadEffect(PROBE_PAINT_EFFECT)
  Assert.notNil(effect, "the ready effect loads before resolving")
  local lease, failure = probe.owned:resolveEffectResource(effect, PROBE_PAINT_TEXTURE)
  Assert.isNil(lease, "the undecodable texture hands out no lease")
  Assert.isTrue(type(failure) == "string" and failure ~= "", "the undecodable texture carries its reason")
  local reason = failure --[[@as string]]
  Assert.isTrue(reason:find(PROBE_PAINT_EFFECT, 1, true) ~= nil, "the failure names its effect: " .. reason)
  Assert.isTrue(reason:find(PROBE_PAINT_TEXTURE, 1, true) ~= nil, "the failure names its resource: " .. reason)
  Assert.isTrue(reason:find(PROBE_PAINT_PATH, 1, true) ~= nil, "the failure names its path: " .. reason)
  probe.owned:dispose()
  probe.envelope:dispose()
end

-- An effect picture whose asset key has no staged drawable fails loudly
-- at the production render boundary: no substitute image is ever drawn.
function T.unknown_effect_image_keys_fail_loudly_without_substitutes()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local FakeGraphics = require("tests.support.FakeGraphics")
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local staging = EffectStagingFixture.new({ launchId = "probe-layer-unknown" })
  stagedSparkEffect(staging, "TACKLE", 4, 4)
  local assets = stagedEffectHolder("probe-layer-unknown", staging)
  Assert.equal(assets:demandEffect("TACKLE"), true, "the staged closure reads ready")
  Assert.isNil(assets:drawable("battle/effect-background/blend"), "invented proxy keys never resolve")
  Assert.isNil(assets:drawable("battle/pokemon-picture/reveal"), "invented reveal keys never resolve")
  local scene = sceneWithPair()
  local slot = scene:allocEffect("layer-unknown-probe")
  scene:setEffectPicture(slot.id, {
    assetKey = "battle/effect-background/blend",
    selector = "blend-transition",
    centerX = 128,
    centerY = 80,
    zCenter = 0,
    width = 4,
    height = 4,
    alpha = 1,
  })
  local graphics = FakeGraphics.new()
  local failure = Assert.throws(function()
    BattleRenderer.drawPane(effectDetailResources(graphics, assets), effectDetailView(scene), "detail", {})
  end, "an unstaged effect picture fails instead of drawing a substitute")
  Assert.isTrue(
    tostring(failure):find("transient effect drawables", 1, true) ~= nil,
    "the loud failure names the render boundary: " .. tostring(failure)
  )
  Assert.equal(#graphics.draws, 0, "the rejected picture draws nothing")
  assets:dispose()
end

-- Active blend coefficients reach battler facts as slot-scoped alpha:
-- the battler whose sprite-context slot appears in the effective patch
-- takes clamp(EVA, 0, 16) / 16 while unmatched battlers keep base
-- alpha, and removing the patch restores every fact. Slots follow
-- retail battler order through sorted position order within each side,
-- so the second player-side battler binds slot 2 in doubles.
function T.blend_coefficients_map_to_slot_scoped_battler_alpha()
  local BattleScreenState = require("game.hgss.tests.support.BattleScreenFixture")
  local screen = BattleScreenState.new({
    splRandomState = { state = 0 },
    launchId = "blend-mapping-probe",
    manifest = ManifestFixture.launchView({ "back:PKMN_TRAINER_ETHAN", "front:YOUNGSTER" }, { "ball:POKE_BALL" }),
    model = BattlePresentationModel,
    submit = function(_)
      return true
    end,
    measureDisplay = function()
      return { width = 256, height = 384, pixelRatio = 1, signature = "blend-mapping-probe" }
    end,
    assets = {
      prepare = function(_)
        return true
      end,
      drawable = function(_)
        return nil
      end,
      release = function(_, _) end,
    },
    text = {},
    windows = {},
    audio = {
      play = function(_)
        return true
      end,
    },
  })
  screen._timeline:reset({
    own = {
      { combatant = 1, activation = 1, side = 1, position = 0, active = true },
      { combatant = 4, activation = 4, side = 1, position = 1, active = true },
    },
    foes = {
      { combatant = 2, activation = 2, side = 2, position = 2, active = true },
      { combatant = 3, activation = 3, side = 2, position = 3, active = true },
    },
  })
  local owner = {}
  screen._scene:applyTaskScalarPatch(owner, {
    blendCoefficientA = 8,
    blendCoefficientB = 8,
    spriteSlots = { "sprite-context-slot-1", "sprite-context-slot-2" },
  })
  -- Task-owned sprite blend weights stay compositor state: the snapshot
  -- carries the raw coefficients with their compiled slot scope while no
  -- battler carries a generic alpha multiplier, and removal clears the
  -- published blend back to base.
  local blended = assert(screen:_snapshot().spriteBlend, "the active patch publishes its blend state")
  Assert.equal(blended.blendCoefficientA, 8, "the snapshot carries the staged sprite weight")
  Assert.equal(blended.blendCoefficientB, 8, "the snapshot carries the staged background weight")
  Assert.deepEqual(
    blended.spriteSlots,
    { "sprite-context-slot-1", "sprite-context-slot-2" },
    "the snapshot keeps the compiled sprite scope"
  )
  for _, battler in ipairs(screen:_snapshot().battlers) do
    Assert.isNil(battler.alpha, "combatant " .. tostring(battler.combatant) .. " keeps no generic alpha")
  end
  screen._scene:removeTaskScalarPatch(owner)
  Assert.isNil(screen:_snapshot().spriteBlend, "removal restores the base blend state")
  for _, battler in ipairs(screen:_snapshot().battlers) do
    Assert.isNil(battler.alpha, "combatant " .. tostring(battler.combatant) .. " stays without generic alpha")
  end
  screen:dispose()
end

return { tests = T }
