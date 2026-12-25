-- Contract scenarios for the generated Berry Pots presentation class.
-- Fixtures model the public manifest only: sixty-four growth records
-- keyed by berry item identity, two native pane backgrounds, the
-- shared animation clips, three plant clips per berry, the authored
-- message roles, the list-menu tiles, and the window ink triples.
-- Source archive and member identities stay producer-side and are
-- absent here by design. The retail Berry Pots application loads its
-- art archive a/2/1/6, its growth archive a/0/6/6 (sixty-four
-- twelve-byte records), bank 248 messages, and the shared list-menu
-- tiles; the compiler those facts feed does not exist yet.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
local ItemSources = require("romdump.src.config.ItemSources")

local T = {}

local MESSAGE_ROLES = {
  "close",
  "exit",
  "water",
  "plant",
  "fertilize",
  "take",
  "idle",
  "noBerries",
  "noFertilizer",
  "wateringHelp",
  "softSoil",
  "mulchLaid",
  "planted",
  "sprouted",
  "growing",
  "bloom",
  "hasBerries",
  "mulchScattered",
  "berryPlanted",
  "watered",
  "picked",
  "putAway",
  "bagFull",
}

local COMMON_CLIPS = {
  cancel = { ticks = { 2 }, playback = "once" },
  cancelPressed = { ticks = { 2, 2, 2, 2 }, playback = "once" },
  cursorShort = { ticks = { 15, 15 }, playback = "loop" },
  cursorTall = { ticks = { 15, 15 }, playback = "loop" },
  soil = { ticks = { 1, 1, 1 }, playback = "once" },
  seed = { ticks = { 1, 1, 1 }, playback = "once" },
  sprout = { ticks = { 30, 30 }, playback = "loop" },
  growthEffect = { ticks = { 10, 10 }, playback = "loop" },
  canRest = { ticks = { 30 }, playback = "once" },
  canPour = { ticks = { 6, 6, 6 }, playback = "loop" },
}

-- Loads the cache contract module that does not exist yet at this
-- baseline. The failure names the missing behavior instead of
-- surfacing as a bare require error, so the pre-implementation red
-- stays attributable to the absent generated class.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage .. " [" .. moduleName .. ": " .. tostring(mod) .. "]", 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@return table cache module
local function cacheModule()
  return requireFeature(
    "libs.assets.src.BerryPotsCache",
    "the Berry Pots generated class has no semantic cache contract yet: "
      .. "its manifest cannot be validated, read back, or proven ready"
  )
end

---@param manifest table
---@return boolean valid, string? why
local function isValid(manifest)
  local Cache = cacheModule()
  if type(Cache.isValidManifest) == "function" then
    local ok, result = Cache.isValidManifest(manifest)
    if ok == true then
      return true
    end
    if ok == false then
      return false, type(result) == "string" and result or nil
    end
    return ok == true
  end
  local validate = Cache.assertManifest or Cache.validateManifest
  Assert.isTrue(
    type(validate) == "function",
    "the Berry Pots cache publishes a manifest validator (isValidManifest, assertManifest, or validateManifest)"
  )
  local ok, err = pcall(validate, manifest)
  return ok, ok and nil or tostring(err)
end

---@param manifest table
---@return string[] paths
local function referencedPaths(manifest)
  local Cache = cacheModule()
  local enumerate = Cache.referencedPaths or Cache.paths
  Assert.isTrue(type(enumerate) == "function", "the Berry Pots cache enumerates its referenced image paths")
  assert(type(enumerate) == "function", "referenced-path enumeration asserted above")
  return assert(enumerate(manifest), "the valid manifest enumerates its referenced paths")
end

---@param key string berry item key
---@return table growth record
local function growthRecord(key)
  return { intervalMinutes = 180, drainPerHour = 15, yieldMultiplier = 1 }
end

---@param stem string
---@param ticks integer[]
---@param playback string
---@return table clip record
local function clipRecord(stem, ticks, playback)
  local frames, totalTicks = {}, 0
  for index, ticksForFrame in ipairs(ticks) do
    totalTicks = totalTicks + ticksForFrame
    frames[index] = {
      image = "assets/generated/berry-pots/" .. stem .. "-" .. (index - 1) .. ".g4im",
      width = 16,
      height = 16,
      offsetX = -8,
      offsetY = -8,
      ticks = ticksForFrame,
    }
  end
  return { frames = frames, playback = playback, loopFrom = 1, totalTicks = totalTicks }
end

---@param stem string
---@return table plant clips
local function plantClips(stem)
  return {
    growing = clipRecord(stem .. "-growing", { 30, 30 }, "loop"),
    bloom = clipRecord(stem .. "-bloom", { 30, 30 }, "loop"),
    ripe = clipRecord(stem .. "-ripe", { 30, 30 }, "loop"),
  }
end

---@return table valid manifest
local function validManifest()
  local Cache = cacheModule()
  local assetDir = Cache.assetDir()
  local growth, plants = {}, {}
  for ordinal = 0, 63 do
    local key = assert(ItemSources.itemKeys[149 + ordinal], "berry ordinal " .. ordinal .. " resolves an item key")
    growth[key] = growthRecord(key)
    plants[key] = plantClips("plant-" .. ordinal)
  end
  local common = {}
  for role, spec in pairs(COMMON_CLIPS) do
    common[role] = clipRecord("common-" .. role, spec.ticks, spec.playback)
  end
  local messages = {}
  for _, role in ipairs(MESSAGE_ROLES) do
    messages[role] = { { kind = "glyph", code = 87, text = "W", raw = { 87 } } }
  end
  local tiles = {}
  for tileId = 0, 26 do
    tiles[tileId + 1] = {
      image = assetDir .. "/list-tile-" .. tileId .. ".g4im",
      width = 8,
      height = 8,
      offsetX = 0,
      offsetY = 0,
    }
  end
  local function ink()
    return {
      foreground = { r = 255, g = 255, b = 255 },
      shadow = { r = 115, g = 115, b = 115 },
      background = { r = 0, g = 0, b = 0 },
    }
  end
  return {
    schema = Cache.SCHEMA,
    versionId = "heartgold",
    backgrounds = {
      top = { image = assetDir .. "/background-top.g4im", width = 256, height = 192, offsetX = 0, offsetY = 0 },
      bottom = { image = assetDir .. "/background-bottom.g4im", width = 256, height = 192, offsetX = 0, offsetY = 0 },
    },
    growth = growth,
    plants = plants,
    common = common,
    messages = messages,
    listMenu = { tiles = tiles },
    textColors = {
      status = ink(),
      close = ink(),
      listNormal = ink(),
      listSelected = ink(),
    },
  }
end

---@return table provenance
local function provenanceFor(cacheModuleTable)
  return {
    cacheFormat = cacheModuleTable.FORMAT,
    schema = cacheModuleTable.SCHEMA,
    versionRomSha1 = string.rep("a", 40),
    source = { repository = "retail ROM" },
    dependencies = { { name = "berryPotsSources", sha1 = string.rep("b", 40) } },
    dependencyHash = string.rep("b", 40),
  }
end

function T.the_contract_publishes_one_current_family_identity()
  local Cache = cacheModule()
  Assert.equal(Cache.SCHEMA, "g4-berry-pots-v1", "the Berry Pots schema identity is current")
  Assert.equal(Cache.FORMAT, "berry-pots-cache-v1", "the Berry Pots cache format identity is current")
  Assert.isTrue(type(DerivedAssetContract.berryPots) == "table", "the derived contract registers the family")
  Assert.equal(DerivedAssetContract.berryPots.schema, Cache.SCHEMA, "the contract schema matches the cache reader")
  Assert.equal(
    DerivedAssetContract.berryPots.cacheFormat,
    Cache.FORMAT,
    "the contract cache format matches the cache reader"
  )
  Assert.equal(Cache.manifestPath(), "data/generated/berry-pots/manifest.lua", "the manifest path is family-local")
  Assert.equal(Cache.assetDir(), "assets/generated/berry-pots", "the image root is family-local")
end

function T.a_complete_manifest_validates_and_reads_back_only_when_whole()
  local Cache = cacheModule()
  local manifest = validManifest()
  local valid, why = isValid(manifest)
  Assert.isTrue(valid, "the complete fixture must pass the schema" .. (why and ": " .. why or ""))

  local paths = referencedPaths(manifest)
  Assert.isTrue(#paths > 0, "the complete manifest references its images")
  local seen = {}
  for _, path in ipairs(paths) do
    Assert.isNil(seen[path], "referenced paths carry no duplicate: " .. path)
    seen[path] = true
    Assert.isTrue(
      path:sub(1, #Cache.assetDir() + 1) == Cache.assetDir() .. "/",
      "referenced path stays inside the family: " .. path
    )
  end

  local provenance = provenanceFor(Cache)
  local marker = Cache.marker(provenance.versionRomSha1, provenance.dependencyHash)
  local cacheFs = CacheFs.forVersion("heartgold", FakeCache.new())
  Assert.isFalse(Cache.isReady(cacheFs, marker), "a cold cache never reads ready")
  cacheFs:writeLua(Cache.manifestPath(), manifest)
  for _, path in ipairs(paths) do
    cacheFs:write(path, "payload")
  end
  cacheFs:writeLua(Cache.provenancePath(), provenance)
  cacheFs:write(Cache.markerPath(), marker)
  Assert.isTrue(Cache.isReady(cacheFs, marker), "the complete published class reads ready")
  Assert.deepEqual(Cache.loadManifest(cacheFs), manifest, "the published manifest reads back unchanged")

  local firstPath = paths[1]
  cacheFs:remove(firstPath)
  Assert.isFalse(Cache.isReady(cacheFs, marker), "one missing referenced image revokes readiness")
end

function T.substitution_tokens_carry_their_source_field_slot()
  local manifest = validManifest()
  manifest.messages.hasBerries = {
    { kind = "substitution", control = 0x0133, args = { 1, 0 } },
    { kind = "glyph", code = 87, text = "W", raw = { 87 } },
    { kind = "substitution", control = 0x0108, args = { 0, 0 } },
  }
  local valid, why = isValid(manifest)
  Assert.isTrue(valid, "a message with slotted substitutions must pass the schema" .. (why and ": " .. why or ""))
end

function T.malformed_manifests_are_rejected()
  local function assertInvalid(mutate, why)
    local manifest = validManifest()
    mutate(manifest)
    local valid = isValid(manifest)
    Assert.isFalse(valid, why)
  end

  assertInvalid(function(manifest)
    manifest.schema = "g4-berry-pots-v0"
  end, "a stale schema identity must fail")
  assertInvalid(function(manifest)
    manifest.extraField = {}
  end, "an unknown manifest field must fail")
  assertInvalid(function(manifest)
    manifest.growth.CHERI_BERRY = nil
  end, "a growth map missing one berry must fail")
  assertInvalid(function(manifest)
    manifest.growth.BOGUS_BERRY = growthRecord("BOGUS_BERRY")
    manifest.plants.BOGUS_BERRY = plantClips("plant-bogus")
  end, "a sixty-fifth berry identity must fail")
  assertInvalid(function(manifest)
    manifest.plants.CHESTO_BERRY = nil
  end, "plant clips missing one berry must fail")
  assertInvalid(function(manifest)
    manifest.growth.PECHA_BERRY.intervalMinutes = 0
  end, "a non-positive growth interval must fail")
  assertInvalid(function(manifest)
    manifest.growth.PECHA_BERRY.yieldMultiplier = 1.5
  end, "a fractional yield multiplier must fail")
  assertInvalid(function(manifest)
    manifest.growth.PECHA_BERRY.yieldMultiplier = 4
  end, "a yield multiplier past the save yield bound must fail")
  assertInvalid(function(manifest)
    manifest.growth.PECHA_BERRY.intervalMinutes = 1441
  end, "an interval past the save timer bound must fail")
  assertInvalid(function(manifest)
    manifest.backgrounds.top.offsetX = 8
  end, "a background pane offset must fail")
  assertInvalid(function(manifest)
    manifest.listMenu.tiles[1].width = 16
  end, "a non-native list tile size must fail")
  assertInvalid(function(manifest)
    manifest.listMenu.tiles[1].offsetY = 8
  end, "a list tile offset must fail")
  assertInvalid(function(manifest)
    manifest.common.soil.frames[1].ticks = 0
  end, "a zero-duration clip frame must fail")
  assertInvalid(function(manifest)
    manifest.common.cursorShort.playback = "reverse"
  end, "an unsupported clip playback must fail")
  assertInvalid(function(manifest)
    manifest.common.sprout = nil
  end, "a missing common clip must fail")
  assertInvalid(function(manifest)
    manifest.messages.picked = nil
  end, "a missing message role must fail")
  assertInvalid(function(manifest)
    manifest.messages = {}
  end, "an empty message set must fail")
  assertInvalid(function(manifest)
    manifest.messages.hasBerries = { { kind = "substitution", control = 0x0133, args = {} } }
  end, "a substitution token without its source field slot must fail")
  assertInvalid(function(manifest)
    manifest.messages.hasBerries = { { kind = "substitution", args = { 0, 0 } } }
  end, "a substitution token without its control code must fail")
  assertInvalid(function(manifest)
    manifest.backgrounds.top.width = 255
  end, "a background narrower than the native pane must fail")
  assertInvalid(function(manifest)
    manifest.backgrounds.top.image = "../escape.g4im"
  end, "a traversing image path must fail")
  assertInvalid(function(manifest)
    manifest.listMenu.tiles[27] = nil
  end, "a missing list tile must fail")
  assertInvalid(function(manifest)
    manifest.textColors.status.foreground.r = 256
  end, "an out-of-range ink channel must fail")
  assertInvalid(function(manifest)
    manifest.textColors.listSelected = nil
  end, "a missing ink role must fail")
end

return { tests = T }
