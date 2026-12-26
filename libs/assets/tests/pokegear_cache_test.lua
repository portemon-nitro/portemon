-- The Pokegear cache owns its family paths, marker identity, and readiness:
-- a receipt plus complete output reads ready, a stale marker or a missing
-- asset refuses without raising, and asset paths stay inside the family.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")

local T = {}

local function visualRef(path)
  return { image = path, width = 32, height = 32, anchorX = 0, anchorY = 0 }
end

-- Per-skin radio text palette banks (title and window, sixteen colors
-- each): the schema requires them on every validating manifest.
local function radioTextPalette()
  local bank = {}
  for index = 1, 16 do
    bank[index] = { r = index, g = index, b = index }
  end
  local palettes = {}
  for skin = 0, 5 do
    palettes[skin] = { title = bank, window = bank }
  end
  return palettes
end

-- The required phone call-dim roles beside the panel stub: cache
-- readiness validates the manifest, so the staged family carries them.
local function phoneDimSection()
  local section = {
    panel = visualRef("assets/generated/pokegear/phone-panel.g4im"),
    foregroundDim = {},
    foregroundDimChoice = {},
    dimShellForeground = {},
    listPaletteDim = {},
  }
  for skin = 0, 5 do
    local suffix = "-skin-" .. skin .. ".g4im"
    section.foregroundDim[skin] = visualRef("assets/generated/pokegear/phone-foreground-dim" .. suffix)
    section.foregroundDimChoice[skin] = visualRef("assets/generated/pokegear/phone-foreground-dim-choice" .. suffix)
    section.dimShellForeground[skin] = visualRef("assets/generated/pokegear/phone-dim-shell-foreground" .. suffix)
    local palette = {}
    for index = 1, 16 do
      palette[index] = { r = index, g = index, b = index }
    end
    section.listPaletteDim[skin] = palette
  end
  local dimSprites = {}
  for sequence = 1, 9 do
    dimSprites[sequence] = {
      frames = {
        {
          image = "assets/generated/pokegear/phone-sprite-dim-phone-" .. sequence .. "-1.g4im",
          width = 16,
          height = 16,
          anchorX = -8,
          anchorY = -8,
          duration = 1,
        },
      },
      playMode = "forward",
      loopStartFrameIdx = 0,
    }
  end
  section.spritesDim = { phone = dimSprites }
  return section
end

local function fixtureManifest()
  return {
    schema = "g4-pokegear-assets-v9",
    skins = { 0, 1, 2, 3, 4, 5 },
    shell = { foreground = visualRef("assets/generated/pokegear/shell-foreground-skin-0.g4im") },
    configure = {
      foreground = { [0] = visualRef("assets/generated/pokegear/configure-foreground-skin-0.g4im") },
      patch = { [0] = visualRef("assets/generated/pokegear/configure-patch-skin-0.g4im") },
      sprites = {
        configure = {
          [1] = {
            frames = {
              {
                image = "assets/generated/pokegear/configure-sprite-1-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
        },
      },
    },
    phone = phoneDimSection(),
    map = {
      foreground = { [0] = visualRef("assets/generated/pokegear/map-foreground-skin-0.g4im") },
      world = { [0] = visualRef("assets/generated/pokegear/map-world-skin-0.g4im") },
      markingPanel = { [0] = visualRef("assets/generated/pokegear/map-marking-panel-skin-0.g4im") },
      markingBackdrop = { [0] = visualRef("assets/generated/pokegear/map-marking-backdrop-skin-0.g4im") },
      upper = { [0] = visualRef("assets/generated/pokegear/map-upper-skin-0.g4im") },
      previews = { [0] = visualRef("assets/generated/pokegear/map-previews-skin-0.g4im") },
      sprites = {
        markers = {
          [1] = {
            frames = {
              {
                image = "assets/generated/pokegear/map-sprite-markers-1-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
        },
      },
      textPalette = { [0] = { { r = 0, g = 0, b = 0 } } },
      wordPalette = { { r = 0, g = 0, b = 0 } },
    },
    fly = {
      world = { [0] = visualRef("assets/generated/pokegear/fly-world-skin-0.g4im") },
      foreground = { [0] = visualRef("assets/generated/pokegear/fly-foreground-skin-0.g4im") },
      top = { [0] = visualRef("assets/generated/pokegear/fly-top-skin-0.g4im") },
      upper = { [0] = visualRef("assets/generated/pokegear/fly-upper-skin-0.g4im") },
      previews = { [0] = visualRef("assets/generated/pokegear/fly-previews-skin-0.g4im") },
      menuTiles = { [0] = visualRef("assets/generated/pokegear/fly-menu-tiles-skin-0.g4im") },
      menuPalette = { { r = 0, g = 0, b = 0 } },
      textPalette = { [0] = { { r = 0, g = 0, b = 0 } } },
    },
    radio = {
      main = { [0] = visualRef("assets/generated/pokegear/radio-main-skin-0.g4im") },
      second = { [0] = visualRef("assets/generated/pokegear/radio-second-skin-0.g4im") },
      upper = { [0] = visualRef("assets/generated/pokegear/radio-upper-skin-0.g4im") },
      sprites = {
        radio = {
          [1] = {
            frames = {
              {
                image = "assets/generated/pokegear/radio-sprite-radio-1-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
        },
      },
      textPalette = radioTextPalette(),
    },
    catalog = {
      contacts = {},
      contactOrder = {},
      callDefinitions = {},
      callTriggers = {},
      rematches = {},
      gifts = {},
      momPurchases = {},
      locations = {},
      flypoints = {},
      regionMap = require("tests.support.PokegearRegionMapFixture").build(),
      reception = {},
      shows = {},
      radioEffects = {},
      radioAudio = {},
      outbreakMaps = {},
      outbreakOrder = {},
      talkMaps = {},
    },
    text = {},
    sequences = {},
  }
end

local function stagedCache(manifest, marker, assetManifest)
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion("heartgold", backend)
  for _, path in ipairs(PokegearCache.referencedPaths(assetManifest or manifest or fixtureManifest())) do
    cache:write(path, "fixture asset")
  end
  cache:writeLua(PokegearCache.manifestPath(), manifest or fixtureManifest())
  cache:writeLua(PokegearCache.provenancePath(), { staged = true })
  cache:write(PokegearCache.markerPath(), marker)
  return cache, backend
end

function T.complete_publication_reads_ready_and_loads_its_manifest()
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local marker = PokegearCache.marker("rom-sha", "deps-sha")
  local cache = stagedCache(nil, marker)
  Assert.isTrue(PokegearCache.isReady(cache, marker), "a complete publication must read ready")
  local manifest = PokegearCache.loadManifest(cache)
  Assert.equal(manifest.schema, "g4-pokegear-assets-v9", "the loaded manifest keeps its schema identity")
end

function T.stale_markers_and_missing_assets_refuse_without_raising()
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local marker = PokegearCache.marker("rom-sha", "deps-sha")
  local cache, backend = stagedCache(nil, marker)
  local stale = PokegearCache.marker("rom-sha", "other-deps")
  local staleOk, staleReady = pcall(PokegearCache.isReady, cache, stale)
  Assert.isTrue(staleOk, "a stale marker is a readiness refusal, not an exception")
  Assert.isFalse(staleReady, "a stale marker must not read ready")

  local firstPath = PokegearCache.referencedPaths(fixtureManifest())[1]
  cache:remove(firstPath)
  local missingOk, missingReady = pcall(PokegearCache.isReady, cache, marker)
  Assert.isTrue(missingOk, "a missing asset is a readiness refusal, not an exception")
  Assert.isFalse(missingReady, "a publication missing an asset must not read ready")
  Assert.isTrue(backend ~= nil, "the fixture backend exists for the next stage")
end

function T.incomplete_manifests_never_read_ready()
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local marker = PokegearCache.marker("rom-sha", "deps-sha")
  local cache = stagedCache({ schema = "g4-pokegear-assets-v2" }, marker, fixtureManifest())
  local ok, ready = pcall(PokegearCache.isReady, cache, marker)
  Assert.isTrue(ok, "an incomplete manifest is a readiness refusal, not an exception")
  Assert.isFalse(ready, "a marker cannot make an incomplete family ready")
end

function T.previous_flypoint_contract_is_not_reused_as_current()
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local marker = PokegearCache.marker("rom-sha", "deps-sha")
  local oldManifest = fixtureManifest()
  oldManifest.schema = "g4-pokegear-assets-v5"
  local cache = stagedCache(oldManifest, marker, fixtureManifest())
  Assert.isFalse(PokegearCache.isReady(cache, marker), "the previous flypoint schema must be regenerated")
  Assert.isFalse(pcall(PokegearCache.loadManifest, cache), "the trusted runtime loader rejects the old schema too")
end

function T.referenced_paths_cover_every_published_visual_once()
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local manifest = fixtureManifest()
  local paths = PokegearCache.referencedPaths(manifest)
  Assert.isTrue(#paths >= 6, "every section contributes its visuals")
  local seen = {}
  for _, path in ipairs(paths) do
    Assert.isNil(seen[path], "referenced paths carry no duplicates: " .. path)
    seen[path] = true
    Assert.equal(path:sub(1, #"assets/generated/pokegear/"), "assets/generated/pokegear/", "assets stay in the family")
  end
end

function T.predecessor_schema_manifests_never_read_ready()
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local marker = PokegearCache.marker("rom-sha", "deps-sha")
  local manifest = fixtureManifest()
  manifest.schema = "g4-pokegear-assets-v4"
  local cache = stagedCache(manifest, marker, fixtureManifest())
  local ok, ready = pcall(PokegearCache.isReady, cache, marker)
  Assert.isTrue(ok, "a predecessor manifest is a readiness refusal, not an exception")
  Assert.isFalse(ready, "a v4 pokegear manifest must not read ready under the v5 contract")
  Assert.isFalse(pcall(PokegearCache.loadManifest, cache), "a v4 pokegear manifest must not load under the v5 contract")
end

function T.marker_binds_format_and_source_identities()
  local PokegearCache = require("libs.assets.src.PokegearCache")
  local marker = PokegearCache.marker("rom-sha", "deps-sha")
  Assert.equal(marker:sub(1, #PokegearCache.FORMAT + 1), PokegearCache.FORMAT .. ":", "the marker names its format")
  Assert.isTrue(marker:find("rom-sha", 1, true) ~= nil, "the marker binds the source identity")
  Assert.isTrue(marker:find("deps-sha", 1, true) ~= nil, "the marker binds the dependency identity")
  Assert.equal(PokegearCache.manifestPath(), "data/generated/pokegear/manifest.lua", "the manifest path is stable")
  Assert.equal(PokegearCache.assetDir(), "assets/generated/pokegear", "the asset directory is stable")
end

return { tests = T }
