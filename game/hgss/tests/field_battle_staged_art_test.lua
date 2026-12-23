-- Unit coverage for the presented battle envelope's staged menu and HUD
-- art resolution: every drawable key the battle renderers request
-- resolves to the exact staged path the verified manifest names, per-control
-- artwork without a staged counterpart resolves to nothing, and a planning
-- inventory stages nothing at all. Resolution is observed through the
-- shared image owner's requested paths.

local Assert = require("tests.support.Assert")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local BattlePresentationSchema = require("libs.assets.src.battle.BattlePresentationSchema")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local ManifestFixture = require("tests.support.BattlePresentationManifestFixture")
local FieldBattlePresentation = require("game.hgss.src.field.FieldBattlePresentation")
local MonCache = require("libs.assets.src.MonCache")
local MonIconAssetProvider = require("libs.hgss.src.presentation.MonIconAssetProvider")
local MoveIconCache = require("libs.assets.src.MoveIconCache")

local T = {}

local ART = "assets/generated/battle/"

---@param manifest table<string, unknown>
---@param path string
local function stageImage(manifest, path, width, height)
  manifest.menus.images[path] = { width = width or 256, height = height or 256 }
  return path
end

---@param name string stable synthetic asset stem
---@param width integer pixel width
---@param height integer pixel height
---@return table<string, unknown> source-index descriptor
local function sourceIndices(name, width, height)
  return {
    path = ART .. name .. ".source-index.rgba8",
    format = "source-index-rgba8",
    plane = "subBg",
    width = width,
    height = height,
  }
end

-- The shared fixture extended with every per-screen art family the
-- resolver indexes: distinct section and screen images, background and
-- touch variants (including a digit-bearing background name), pressed
-- feedback patches, and the four fight-menu move buttons.
---@return table<string, unknown> schema-valid staged manifest
local function stagedManifest()
  local manifest = ManifestFixture.manifest()
  for _, name in ipairs({ "command", "moves", "target", "twoOption" }) do
    local section = manifest.menus[name]
    section.image = stageImage(manifest, ART .. name .. "-section.g4im")
    section.screens[1].image = stageImage(manifest, ART .. name .. "-screen-1.g4im")
  end
  local command = manifest.menus.command.screens[1]
  command.backgrounds = {
    general = ART .. "command-screen-1-general.g4im",
    building_1 = ART .. "command-screen-1-building-1.g4im",
  }
  command.touchBackgrounds = { general = ART .. "command-screen-1-touch-general.g4im" }
  command.feedback = {
    fight = {
      pressed = {
        image = stageImage(manifest, ART .. "command-fight-pressed.g4im", 8, 8),
        x = 0,
        y = 0,
        width = 8,
        height = 8,
        sourceIndices = sourceIndices("command-fight-pressed", 8, 8),
      },
    },
  }
  local buttons = {}
  for slot = 1, 4 do
    local stem = "move-button-" .. slot
    buttons[slot] = {
      x = 0,
      y = 0,
      width = 8,
      height = 8,
      empty = stageImage(manifest, ART .. stem .. "-empty.g4im", 8, 8),
      types = {
        fire = {
          normal = stageImage(manifest, ART .. stem .. "-fire-normal.g4im", 8, 8),
          pressed = stageImage(manifest, ART .. stem .. "-fire-pressed.g4im", 8, 8),
        },
      },
      sourceIndices = {
        empty = sourceIndices(stem .. "-empty", 8, 8),
        types = {
          fire = {
            normal = sourceIndices(stem .. "-fire-normal", 8, 8),
            pressed = sourceIndices(stem .. "-fire-pressed", 8, 8),
          },
        },
      },
    }
  end
  manifest.menus.moves.screens[1].moveButtons = buttons
  BattlePresentationSchema.assertManifest(manifest)
  return manifest
end

---@param value unknown table to inspect
---@param path string staged source-index path to find
---@return table<string, unknown>? descriptor matching the path
local function findSourceIndices(value, path)
  if type(value) ~= "table" then
    return nil
  end
  if value.path == path and value.format == "source-index-rgba8" then
    return value
  end
  if value.format == "source-index-rgba8" and type(value.variants) == "table" then
    for _, variant in pairs(value.variants) do
      if type(variant) == "table" and variant.path == path then
        return { width = value.width, height = value.height }
      end
    end
  end
  for _, child in pairs(value) do
    local found = findSourceIndices(child, path)
    if found ~= nil then
      return found
    end
  end
  return nil
end

---@return table<string, unknown> shared image owner double recording requested paths by key
local function recordingPool()
  local pool = { paths = {}, acquired = {}, samplers = {} }
  function pool:request(path, sampler, _)
    self.paths[#self.paths + 1] = path
    self.samplers[path] = sampler
    return path
  end
  function pool:poll(_)
    return "ready"
  end
  function pool:acquire(token)
    self.acquired[#self.acquired + 1] = token
    return { image = {}, path = token }
  end
  function pool:release(_) end
  return pool
end

---@param staged table<string, unknown>? staged manifest the cache answers, nil for the planning inventory
---@param battleMenus table<string, unknown>? borrowed field bag and party services behind icon keys
---@param monIconProvider table<string, unknown>? shared field icon page provider behind battle icons
---@return FieldBattlePresentation
---@return table<string, unknown> recording pool
local function envelopeFor(staged, headless, battleMenus, monIconProvider)
  local cacheFs = { versionId = "staged-art-probe" }
  function cacheFs:resolveAsset()
    return nil
  end
  function cacheFs:loadLua(path)
    if path == BattlePresentationCache.manifestPath() then
      return staged
    end
    if path == MoveIconCache.manifestPath() then
      return { schema = MoveIconCache.SCHEMA, types = {}, categories = {} }
    end
    return nil
  end
  function cacheFs:read(path)
    local source = staged ~= nil and findSourceIndices(staged, path) or nil
    if source ~= nil then
      return string.rep("\0", source.width * source.height * 4)
    end
    return "staged"
  end
  function cacheFs:exists(_, _)
    return true
  end
  local pool = recordingPool()
  local graphics = {}
  if headless then
    graphics = nil
  end
  local envelope = FieldBattlePresentation.new({
    cacheFs = cacheFs,
    windows = {},
    text = {},
    measureDisplay = function()
      return {}
    end,
    graphics = graphics,
    imagePool = pool,
    battleMenus = battleMenus,
    monIconProvider = monIconProvider,
  })
  return envelope, pool
end

---@param envelope FieldBattlePresentation
---@param pool table<string, unknown>
---@param key string drawable key under resolution
---@return string? staged path the key borrowed, nil when it resolved to nothing
local function resolvedPath(envelope, pool, key)
  local before = #pool.paths
  local handle, failure = envelope._services.drawable(key)
  Assert.isNil(failure, "staged art resolution never fails for " .. key)
  if #pool.paths == before then
    Assert.isNil(handle, "an unresolved key hands out no drawable: " .. key)
    return nil
  end
  Assert.notNil(handle, "a resolved key hands out its borrowed drawable: " .. key)
  return pool.paths[#pool.paths]
end

function T.staged_keys_resolve_to_their_verified_manifest_paths()
  local manifest = stagedManifest()
  local envelope, pool = envelopeFor(manifest)
  local hud, menus = manifest.hud, manifest.menus
  local command = menus.command.screens[1]
  local button = menus.moves.screens[1].moveButtons[2]
  local expected = {
    ["shadow"] = manifest.pictures.shadow.image,
    ["hud:enemy"] = hud.enemy.image,
    ["hud:player"] = hud.player.image,
    ["hud:player-left"] = hud.doubles.playerLeft.image,
    ["hud:player-right"] = hud.doubles.playerRight.image,
    ["hud:enemy-left"] = hud.doubles.enemyLeft.image,
    ["hud:enemy-right"] = hud.doubles.enemyRight.image,
    ["arrow"] = hud.arrow.image,
    ["cursor"] = hud.cursor.image,
    ["gauges:player"] = hud.partyGauges[2].image,
    ["gauges:enemy"] = hud.partyGauges[1].image,
    ["menu:command"] = menus.command.image,
    ["menu:moves"] = menus.moves.image,
    ["menu:target"] = menus.target.image,
    ["menu:pulse-mask"] = menus.lower.pulseMask,
    ["menu:command:screen:1"] = command.image,
    ["menu:command:screen:1@general"] = command.backgrounds.general,
    ["menu:command:screen:1@general:touch"] = command.touchBackgrounds.general,
    ["menu:command:screen:1@building_1"] = command.backgrounds.building_1,
    ["menu:command:screen:1@building_1:touch"] = command.backgrounds.building_1,
    ["menu:command:screen:1@forest"] = command.image,
    ["menu:command:screen:1@forest:touch"] = command.image,
    ["menu:moves:screen:1@general"] = menus.moves.screens[1].image,
    ["menu:target:screen:1@general:touch"] = menus.target.screens[1].image,
    ["menu:two-option:screen:1@general"] = menus.twoOption.screens[1].image,
    ["menu:command:feedback:fight:pressed"] = command.feedback.fight.pressed.image,
    ["menu:moves:move-button:1:empty"] = button.empty,
    ["menu:moves:move-button:1:fire:normal"] = button.types.fire.normal,
    ["menu:moves:move-button:1:fire:pressed"] = button.types.fire.pressed,
    ["bag:screen:1"] = manifest.bag.pages[1].image,
    ["bag:screen:2"] = manifest.bag.pages[2].image,
    ["bag:screen:3"] = manifest.bag.pages[3].image,
    -- The d-pad focus corners frame every bag and party-wrapper focus box
    -- (BattleDpadCursor_SetRect); each corner name resolves its own staged
    -- pulse art.
    ["battle:cursor-tl"] = manifest.bag.cursor.tl.image,
    ["battle:cursor-tr"] = manifest.bag.cursor.tr.image,
    ["battle:cursor-bl"] = manifest.bag.cursor.bl.image,
    ["battle:cursor-br"] = manifest.bag.cursor.br.image,
  }
  for key, path in pairs(expected) do
    Assert.equal(resolvedPath(envelope, pool, key), path, "staged key resolves its manifest path: " .. key)
  end
  for _, key in ipairs({
    "menu:command:fight",
    "menu:moves:move:0",
    "menu:two-option",
    "menu:command:screen:2@general",
    "menu:bogus:screen:1@general",
    "menu:command:feedback:fight:selected",
    "menu:command:feedback:run:pressed",
    "menu:target:feedback:fight:pressed",
    "menu:moves:move-button:4:empty",
    "menu:moves:move-button:1:water:normal",
    "hud:doubles",
    "gauges",
    "bag:screen:0",
    "bag:screen:4",
    "bag:screen:1@general",
    "bag:bogus",
    "bag",
    "battle:cursor",
  }) do
    Assert.isNil(resolvedPath(envelope, pool, key), "key without staged art resolves to nothing: " .. key)
  end
  envelope:dispose()
end

-- Battle-bag item icons resolve through the shared field item atlas
-- behind the borrowed field bag icons, never a second battle atlas:
-- one staged quad per semantic item key with its 32-pixel extent, while
-- malformed icon keys resolve to nothing like any other unknown
-- decorative key.
function T.battle_item_icons_resolve_through_the_shared_provider()
  local manifest = stagedManifest()
  local fakeIcons = {}
  function fakeIcons:dimensions(_)
    return { width = 32, height = 32 }
  end
  function fakeIcons:handle()
    return nil
  end
  function fakeIcons:image()
    return { atlas = true }
  end
  function fakeIcons:quadFor(key)
    return { quad = key }
  end
  local envelope, _ = envelopeFor(manifest, false, { bag = { icons = fakeIcons } })
  local handle, failure = envelope._services.drawable("battle:item-icon:POTION")
  Assert.isNil(failure, "bag icon resolution never fails")
  Assert.notNil(handle, "the shared atlas answers the stocked item")
  assert(handle ~= nil, "the bag icon resolved")
  local width, height = handle:getDimensions()
  Assert.equal(width, 32, "bag icons keep their staged width")
  Assert.equal(height, 32, "bag icons keep their staged height")
  for _, key in ipairs({ "battle:item-icon:", "battle:item-icon", "battle:bogus:POTION" }) do
    Assert.isNil(envelope._services.drawable(key), "a malformed icon key resolves to nothing: " .. key)
  end
  envelope:dispose()
end

function T.trainer_sequence_drawable_resolves_its_exact_staged_image()
  local selector = "back:PKMN_TRAINER_ETHAN"
  local record = ManifestFixture.trainerPictureRecord(selector)
  local staged = stagedManifest()
  local cacheFs = { versionId = "staged-art-leaf-probe" }
  function cacheFs:resolveAsset()
    return nil
  end
  function cacheFs:loadLua(path)
    if path == BattlePresentationCache.manifestPath() then
      return staged
    end
    if path == BattlePresentationCache.trainerPicturePath(selector) then
      return record
    end
    if path == MoveIconCache.manifestPath() then
      return { schema = MoveIconCache.SCHEMA, types = {}, categories = {} }
    end
    return nil
  end
  -- Validated source-index maps need their exact byte size, both from the
  -- staged core and from the demanded trainer leaf, while every other
  -- staged image answers with a non-empty placeholder like the probe pool.
  function cacheFs:read(path)
    local source = findSourceIndices(staged, path) or findSourceIndices(record, path)
    if source ~= nil then
      return string.rep("\0", source.width * source.height * 4)
    end
    return "staged"
  end
  function cacheFs:exists(_, _)
    return true
  end
  local pool = recordingPool()
  local host = { derivedAssets = {} }
  function host.derivedAssets.requestBattleTrainerPicture(_, _)
    return true, nil
  end
  local envelope = FieldBattlePresentation.new({
    cacheFs = cacheFs,
    windows = {},
    text = {},
    measureDisplay = function()
      return {}
    end,
    graphics = {},
    imagePool = pool,
    derivedAssets = host.derivedAssets,
  })
  -- A non-base source sequence proves sequence drawables resolve
  -- through the staged leaf, not just the base frame.
  local animation = assert(record.entry.animation, "the staged leaf carries trainer animation")
  local sequence = assert(animation.sequences[2], "the staged leaf carries a second source sequence")
  local sequenceFrame = assert(sequence.frames[1], "the second sequence carries its source frame")
  local ready, failure = envelope._services.prepare({
    launchId = "staged-art-leaf",
    scenes = {},
    pages = {},
    trainerPictures = { selector },
    battleBalls = {},
    iconKeys = {},
    audio = { roles = {}, banks = {}, cries = {} },
  })
  Assert.isTrue(ready, "all source-sequence images are enrolled before trainer drawing: " .. tostring(failure))
  local expectedImages = { [record.entry.image] = true }
  for _, stagedSequence in ipairs(animation.sequences) do
    for _, frame in ipairs(stagedSequence.frames) do
      expectedImages[frame.image] = true
    end
  end
  for image in pairs(expectedImages) do
    Assert.isTrue(
      table.concat(pool.paths, "\n"):find(image, 1, true) ~= nil,
      "source sequence images are enrolled before a renderer asks for them: " .. image
    )
  end
  local handle, drawableFailure = envelope._services.drawable(sequenceFrame.drawableKey)
  Assert.isNil(drawableFailure, "a valid source-sequence drawable resolves without failure")
  Assert.notNil(handle, "a valid source-sequence drawable hands out its image")
  local handleFields = {}
  for key, value in pairs(handle) do
    handleFields[#handleFields + 1] = tostring(key) .. "=" .. tostring(value)
  end
  Assert.isTrue(
    table.concat(pool.acquired, "\n"):find(sequenceFrame.image, 1, true) ~= nil,
    "sequence keys acquire their exact staged image: "
      .. table.concat(pool.acquired, ", ")
      .. " ("
      .. table.concat(handleFields, ", ")
      .. ")"
  )
  envelope:dispose()
end

function T.evolution_particle_drawable_resolves_without_core_sections_and_through_the_staged_leaf()
  local manifest = stagedManifest()
  Assert.isNil(manifest.evolutionParticles, "the strict shared core carries no evolution particle section")
  Assert.isNil(manifest.evolutionGraphics, "the strict shared core carries no evolution graphics section")
  local envelope, pool = envelopeFor(manifest)
  -- The core without evolution sections resolves the particle key to
  -- nothing instead of raising on the absent section.
  Assert.isNil(
    resolvedPath(envelope, pool, "battle:evolution-particle:0"),
    "an unstaged evolution particle resolves to nothing on a core without evolution sections"
  )
  envelope:dispose()

  -- Once the committed evolution stages its leaf, the same key resolves
  -- the staged leaf texture through the pool-backed drawables.
  local record = ManifestFixture.evolutionRecord()
  -- The retail SPL textures tile by mirrored repeat (the emitters'
  -- texRepeat spans two tiles per quad): the drawable borrow must carry
  -- the staged sampler, not the shared clamped borrow, or the tiled
  -- half of every quad smears its edge texels into a square.
  record.particles.textures[1].sampler = {
    minFilter = "nearest",
    magFilter = "nearest",
    wrapX = "mirroredrepeat",
    wrapY = "mirroredrepeat",
  }
  local cacheFs = { versionId = "staged-art-evolution-probe" }
  function cacheFs:resolveAsset()
    return nil
  end
  function cacheFs:loadLua(path)
    if path == BattlePresentationCache.manifestPath() then
      return manifest
    end
    if path == BattlePresentationCache.evolutionPath() then
      return record
    end
    if path == MoveIconCache.manifestPath() then
      return { schema = MoveIconCache.SCHEMA, types = {}, categories = {} }
    end
    return nil
  end
  function cacheFs:read(_)
    return "staged"
  end
  function cacheFs:exists(_, _)
    return true
  end
  local leafPool = recordingPool()
  local host = { derivedAssets = {} }
  function host.derivedAssets.requestBattleEvolution(_)
    return true, nil
  end
  local leafEnvelope = FieldBattlePresentation.new({
    cacheFs = cacheFs,
    windows = {},
    text = {},
    measureDisplay = function()
      return {}
    end,
    graphics = {},
    imagePool = leafPool,
    derivedAssets = host.derivedAssets,
  })
  local stored, evolutionErr = leafEnvelope._services.prepareEvolution()
  Assert.isNil(evolutionErr, "the staged evolution leaf prepares without failure")
  Assert.equal(stored, record, "the prepared evolution leaf is the staged record")
  Assert.equal(
    resolvedPath(leafEnvelope, leafPool, "battle:evolution-particle:0"),
    record.particles.textures[1].image,
    "a staged evolution particle resolves its leaf texture"
  )
  Assert.deepEqual(
    leafPool.samplers[record.particles.textures[1].image],
    record.particles.textures[1].sampler,
    "an evolution particle borrows its staged sampler so texRepeat tiling mirrors instead of clamping"
  )
  leafEnvelope:dispose()
end

local DEMAND_SCENE_KEY = "general/plain/day"

---@return table<string, unknown> minimal trusted scene record for exact-demand admission
local function demandSceneRecord()
  local function terrainSource(side, width, height)
    return {
      path = ART .. "terrain-" .. side .. ".source-index.rgba8",
      format = "source-index-rgba8",
      plane = "mainObj",
      width = width,
      height = height,
    }
  end
  return {
    key = DEMAND_SCENE_KEY,
    layers = {
      {
        characters = { path = ART .. "scene.characters", format = "indexed8" },
        baseCharacters = { path = ART .. "scene.base-characters", format = "indexed8" },
        map = { path = ART .. "scene.map" },
        palette = { path = ART .. "scene.palette" },
      },
    },
    introLayer = { image = ART .. "scene-intro.g4im", width = 256, height = 192 },
    terrainSprites = {
      player = {
        image = ART .. "terrain-player.g4im",
        width = 48,
        height = 24,
        origin = { x = 0, y = 0 },
        sourceIndices = terrainSource("player", 48, 24),
      },
      foe = {
        image = ART .. "terrain-foe.g4im",
        width = 40,
        height = 20,
        origin = { x = 0, y = 0 },
        sourceIndices = terrainSource("foe", 40, 20),
      },
    },
    encounterParticles = {},
    paletteSource = { path = ART .. "scene.palette-source" },
  }
end

---@param manifest table<string, unknown> staged manifest under admission
---@param record table<string, unknown> staged scene record under admission
---@param poison table<string, boolean> unreadable paths proving they stay closed
---@return table<string, unknown> counting cache double
local function countingCacheFs(manifest, record, poison)
  local cacheFs = { versionId = "exact-demand-probe", reads = {} }
  function cacheFs:resolveAsset()
    return nil
  end
  function cacheFs:loadLua(path)
    if path == BattlePresentationCache.manifestPath() then
      return manifest
    end
    if path == BattlePresentationCache.scenePath(DEMAND_SCENE_KEY) then
      return record
    end
    if path == record.layers[1].map.path then
      return { width = 512, height = 256, entries = {} }
    end
    if path == record.layers[1].palette.path then
      return { colors = {} }
    end
    if path == record.paletteSource.path then
      return {
        mainObjSources = {},
        subObjOpaque = { [1] = 0x001F },
        initialDisplayed = { subObj = { [1] = 0x001F } },
      }
    end
    if path == MoveIconCache.manifestPath() then
      return { schema = MoveIconCache.SCHEMA, types = {}, categories = {} }
    end
    return nil
  end
  function cacheFs:read(path)
    self.reads[path] = (self.reads[path] or 0) + 1
    if poison[path] then
      error("unreadable unused file: " .. path, 0)
    end
    local source = findSourceIndices(manifest, path)
    if source ~= nil then
      return string.rep("\0", source.width * source.height * 4)
    end
    if path == record.layers[1].characters.path then
      return string.rep("c", 64)
    end
    if path == record.layers[1].baseCharacters.path then
      return string.rep("b", 64)
    end
    if path == record.terrainSprites.player.sourceIndices.path then
      return string.rep("\0", 48 * 24 * 4)
    end
    if path == record.terrainSprites.foe.sourceIndices.path then
      return string.rep("\0", 40 * 20 * 4)
    end
    return "staged"
  end
  function cacheFs:exists(_, _)
    return true
  end
  return cacheFs
end

---@param manifest table<string, unknown> staged manifest under admission
---@param record table<string, unknown> staged scene record under admission
---@param poison table<string, boolean> unreadable paths proving they stay closed
---@return FieldBattlePresentation admitted envelope
---@return table<string, unknown> counting cache double
local function demandEnvelope(manifest, record, poison)
  local cacheFs = countingCacheFs(manifest, record, poison)
  local pool = recordingPool()
  local envelope = FieldBattlePresentation.new({
    cacheFs = cacheFs,
    windows = {},
    text = {},
    measureDisplay = function()
      return {}
    end,
    graphics = {},
    imagePool = pool,
  })
  envelope._manifest = manifest
  return envelope, cacheFs
end

---@param envelope FieldBattlePresentation admitted envelope under test
---@return table<string, unknown> admitted scene layer
local function admitCommandScene(envelope)
  local ready, failure = envelope._services.prepare({
    launchId = "command-admission",
    scenes = { DEMAND_SCENE_KEY },
    pages = {},
    trainerPictures = {},
    battleBalls = {},
    iconKeys = {},
    audio = { roles = {}, banks = {}, cries = {} },
  })
  Assert.isTrue(ready, "command admission never opens unused battle art: " .. tostring(failure))
  return assert(envelope._services.sceneLayer(), "admission stages its scene layer")
end

function T.command_admission_ignores_unreadable_unused_battle_art()
  local manifest = stagedManifest()
  local record = demandSceneRecord()
  local moves = manifest.menus.moves.screens[1]
  local unusedButton = moves.moveButtons[4]
  local poison = {
    [unusedButton.sourceIndices.types.fire.pressed.path] = true,
    [unusedButton.types.fire.pressed] = true,
    [manifest.hud.doubles.playerLeft.sourceIndices.path] = true,
    [manifest.messages.roles.menu.font] = true,
  }
  local envelope, cacheFs = demandEnvelope(manifest, record, poison)
  admitCommandScene(envelope)
  for path in pairs(poison) do
    Assert.equal(cacheFs.reads[path] or 0, 0, "unused battle art stays closed: " .. path)
  end
  envelope:dispose()
end

function T.visible_source_maps_read_once_and_unused_variants_stay_closed()
  local manifest = stagedManifest()
  local record = demandSceneRecord()
  local envelope, cacheFs = demandEnvelope(manifest, record, {})
  local layer = admitCommandScene(envelope)
  local commandSource = manifest.menus.command.screens[1].sourceIndices
  local first = layer.sourceMapFor(commandSource)
  Assert.deepEqual(
    { first.plane, first.width, first.height },
    { commandSource.plane, commandSource.width, commandSource.height },
    "the visible command map keeps its staged geometry"
  )
  Assert.equal(#first.pixels, commandSource.width * commandSource.height * 4, "the visible map reads its bytes")
  local second = layer.sourceMapFor(commandSource)
  Assert.isTrue(first == second, "repeated visible requests share one memoized read")
  Assert.equal(cacheFs.reads[commandSource.path], 1, "selected source bytes load exactly once")
  local moves = manifest.menus.moves.screens[1]
  local unusedVariant = moves.moveButtons[2].sourceIndices.types.fire.pressed.path
  Assert.equal(cacheFs.reads[unusedVariant] or 0, 0, "requesting command art opens no unused move-variant file")
  Assert.equal(
    cacheFs.reads[record.terrainSprites.player.sourceIndices.path] or 0,
    0,
    "terrain bytes wait for their first palette use"
  )
  envelope:dispose()
end

function T.planning_inventory_resolves_no_staged_art()
  local envelope, pool = envelopeFor(nil)
  for _, key in ipairs({
    "shadow",
    "hud:enemy",
    "hud:player-left",
    "cursor",
    "gauges:player",
    "menu:command",
    "menu:pulse-mask",
    "menu:command:screen:1@general",
    "menu:command:feedback:fight:pressed",
    "menu:moves:move-button:0:empty",
  }) do
    Assert.isNil(resolvedPath(envelope, pool, key), "a planning inventory stages nothing: " .. key)
  end
  envelope:dispose()
end

-- Retail catching-tutorial finger art (BattleFinger_LoadResources from
-- NARC_a_1_6_4): the staged idle frame resolves through battle:finger
-- while the auto-play finger centers on its per-page spot. Missing
-- staged art keeps the page under the existing pending path.
function T.tutorial_finger_resolves_its_staged_image()
  local manifest = stagedManifest()
  manifest.bag.finger = {
    image = stageImage(manifest, ART .. "battle-finger.g4im", 16, 32),
    width = 16,
    height = 32,
  }
  BattlePresentationSchema.assertManifest(manifest)
  local envelope, pool = envelopeFor(manifest)
  Assert.equal(
    resolvedPath(envelope, pool, "battle:finger"),
    manifest.bag.finger.image,
    "the lesson finger resolves its staged image"
  )
  -- During the tutorial auto-play the pocket menu centers the finger
  -- on its staged spot behind the same drawable demand the renderer
  -- consumes: the browser projects the key and the envelope resolves
  -- it instead of nil-matching.
  local BattleBagPockets = require("game.hgss.src.battle.BattleBagPockets")
  local native = { open = true, tutorial = true, bagPage = "pocket_menu", fingerTicks = 0 }
  local finger = assert(BattleBagPockets.fingerDraw(native), "the lesson auto-play projects its finger")
  Assert.equal(finger.key, "battle:finger", "the auto-play finger names its drawable")
  Assert.deepEqual({ finger.x, finger.y }, { 192, 24 }, "the auto-play finger centers on its balls spot")
  Assert.notNil(envelope._services.drawable(finger.key), "the auto-play finger demand resolves instead of nil-matching")
  envelope:dispose()
end

-- Retail detail icons resolve through their staged manifests: the
-- move-detail damage-category sprite rides the shared move-icon
-- categories (MoveCategoryIcon_GetCharFile over NARC_a_0_0_8) and the
-- wrapper status sprite rides the staged party visuals (ShowStatusIcon
-- over NARC_a_0_3_9). Unknown keys in either family resolve to nothing.
function T.battle_detail_icons_resolve_through_their_staged_manifests()
  local manifest = stagedManifest()
  local categoryVisual = {
    image = ART .. "move-category-physical.g4im",
    width = 32,
    height = 16,
    offset = { x = -16, y = -8 },
  }
  local statusVisual = { image = ART .. "party-status-poison.g4im", width = 24, height = 8 }
  local heldVisuals = {
    { image = ART .. "party-held.g4im", width = 8, height = 8, offset = { x = -8, y = 0 } },
    { image = ART .. "party-mail.g4im", width = 8, height = 8, offset = { x = -8, y = 0 } },
    { image = ART .. "party-capsule.g4im", width = 8, height = 8, offset = { x = -8, y = 0 } },
  }
  local partyManifest = {
    visuals = {
      status = { poison = statusVisual },
      held = {
        sequences = {
          { frames = { heldVisuals[1] } },
          { frames = { heldVisuals[2] } },
          { frames = { heldVisuals[3] } },
        },
      },
    },
  }
  local cacheFs = { versionId = "staged-art-detail-icons-probe" }
  function cacheFs:resolveAsset()
    return nil
  end
  function cacheFs:loadLua(path)
    if path == BattlePresentationCache.manifestPath() then
      return manifest
    end
    if path == MoveIconCache.manifestPath() then
      return { schema = MoveIconCache.SCHEMA, types = {}, categories = { physical = categoryVisual } }
    end
    return nil
  end
  function cacheFs:read(path)
    local source = findSourceIndices(manifest, path)
    if source ~= nil then
      return string.rep("\0", source.width * source.height * 4)
    end
    return "staged"
  end
  function cacheFs:exists(_, _)
    return true
  end
  local pool = recordingPool()
  local envelope = FieldBattlePresentation.new({
    cacheFs = cacheFs,
    windows = {},
    text = {},
    measureDisplay = function()
      return {}
    end,
    graphics = {},
    imagePool = pool,
    battleMenus = { party = { manifest = partyManifest } },
  })
  Assert.equal(
    resolvedPath(envelope, pool, "battle:move-category-icon:physical"),
    categoryVisual.image,
    "the physical category icon resolves its staged image"
  )
  Assert.isNil(
    resolvedPath(envelope, pool, "battle:move-category-icon:bogus"),
    "an unknown category resolves to nothing"
  )
  Assert.equal(
    resolvedPath(envelope, pool, "battle:status-icon:poison"),
    statusVisual.image,
    "the poison status icon resolves its staged party image"
  )
  local handle =
    assert(envelope._services.drawable("battle:status-icon:poison"), "the status icon hands out its drawable")
  local width, height = handle:getDimensions()
  Assert.equal(width, 24, "status icons keep their staged width")
  Assert.equal(height, 8, "status icons keep their staged height")
  Assert.isNil(resolvedPath(envelope, pool, "battle:status-icon:bogus"), "an unknown status resolves to nothing")
  for index, name in ipairs({ "item", "mail", "capsule" }) do
    local key = "battle:party-held-marker:" .. name
    Assert.equal(
      resolvedPath(envelope, pool, key),
      heldVisuals[index].image,
      "the " .. name .. " party held marker resolves its staged sequence image"
    )
    local marker = assert(envelope._services.drawable(key), "the party held marker hands out its drawable")
    local markerWidth, markerHeight = marker:getDimensions()
    Assert.equal(markerWidth, 8, "party held markers keep their source 8-pixel width")
    Assert.equal(markerHeight, 8, "party held markers keep their source 8-pixel height")
    Assert.deepEqual(marker.offset, { x = -8, y = 0 }, "party held markers carry their source cell offset")
  end
  Assert.isNil(resolvedPath(envelope, pool, "battle:party-held-marker:bogus"), "an unknown marker resolves to nothing")
  envelope:dispose()
end

-- A shared field icon page provider whose demand the test drives directly:
-- one manifest page behind CHIKORITA/f0 and one behind TOTODILE/f0, with
-- the shared image owner answering ready only on its second poll so the
-- still-preparing window stays observable.
---@return table<string, unknown> real icon page provider over a synthetic cache
local function iconPageProvider()
  local function pageEntry(pageId, x, y)
    return {
      x = x,
      y = y,
      width = 32,
      height = 32,
      frames = { { x = x, y = y, width = 32, height = 32, duration = 1 } },
      pageId = pageId,
    }
  end
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  cache:writeLua(MonCache.iconManifestPath(), {
    schema = MonCache.ICON_MANIFEST_SCHEMA,
    version = { id = "heartgold", language = "english" },
    pages = {
      [0] = { pageId = 0, image = MonCache.iconPagePath(0), width = 256, height = 128 },
      [1] = { pageId = 1, image = MonCache.iconPagePath(1), width = 256, height = 128 },
    },
    pageIds = { 0, 1 },
    entries = {
      ["CHIKORITA/f0"] = pageEntry(0, 0, 0),
      ["TOTODILE/f0"] = pageEntry(1, 64, 0),
    },
    representative = { "CHIKORITA/f0", "TOTODILE/f0" },
  })
  cache:write(MonCache.iconPagePath(0), "page-zero-bytes")
  cache:write(MonCache.iconPagePath(1), "page-one-bytes")
  local polls = 0
  local pool = {}
  function pool:request(path, _, _)
    return path
  end
  function pool:poll(_)
    polls = polls + 1
    return polls > 1 and "ready" or "pending"
  end
  function pool:acquire(_)
    local image = {
      getWidth = function()
        return 256
      end,
      getHeight = function()
        return 128
      end,
    }
    return { image = image, width = 256, height = 128, kind = "rgba8" }
  end
  function pool:release(_) end
  function pool:cancel(_) end
  return MonIconAssetProvider.new(cache, {
    graphics = {
      newImage = function()
        return {}
      end,
      newQuad = function(x, y, width, height)
        return { x = x, y = y, width = width, height = height }
      end,
    },
    imagePool = pool,
    derivedAssets = {
      requestIconPage = function()
        return true
      end,
    },
  })
end

-- Battle mon icons ride the shared field icon provider, whose pages stage
-- asynchronously. A page still preparing answers unavailable so a live
-- battle frame skips the icon instead of raising mid-draw, and the same
-- key draws once its page adopts. Unknown selectors still fail loudly.
function T.battle_icons_wait_for_their_prepared_page()
  local icons = iconPageProvider()
  local envelope = envelopeFor(stagedManifest(), false, nil, icons)
  local key = "battle:icon:CHIKORITA/f0:frame:1"
  local unprepared, unpreparedFailure = envelope._services.drawable(key)
  Assert.isNil(unprepared, "an undemanded icon page answers unavailable")
  Assert.isNil(unpreparedFailure, "an undemanded icon page is not a failure")
  Assert.isFalse(icons:prepareKeys({ "CHIKORITA/f0" }), "the demanded page stays preparing")
  Assert.isNil(envelope._services.drawable(key), "a preparing icon page answers unavailable")
  Assert.isTrue(icons:prepareKeys({ "CHIKORITA/f0" }), "the demanded page adopts on the next round")
  local handle, failure = envelope._services.drawable(key)
  Assert.isNil(failure, "the adopted icon page resolves without failure")
  Assert.notNil(handle, "the adopted icon page hands out its drawable")
  local width, height = handle:getDimensions()
  Assert.equal(width, 32, "battle icons keep their staged width")
  Assert.equal(height, 32, "battle icons keep their staged height")
  local unknownOk = pcall(function()
    return envelope._services.drawable("battle:icon:MISSINGNO/f0:frame:1")
  end)
  Assert.isFalse(unknownOk, "an unknown icon selector still fails loudly")
  icons:release()
  envelope:dispose()
end

return { tests = T }
