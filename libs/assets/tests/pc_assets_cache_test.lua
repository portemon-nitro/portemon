-- A receipt and stale files never make an incomplete PC family ready.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local PcAssetSchema = require("libs.assets.src.PcAssetSchema")
local PcPresentationFixture = require("tests.support.PcPresentationFixture")
local PcCache = require("libs.assets.src.PcCache")

local T = {}

-- This explicit root-level fixture intentionally omits every semantic role.
-- It proves that matching metadata and a marker cannot make an incomplete
-- family ready without reverse-engineering a valid manifest from production.
local function incompletePcManifest()
  return {
    schema = "g4-pc-v3",
    storage = { wallpapers = {} },
    mailbox = {},
    mail = { stationery = {} },
    photoAlbum = {},
    text = {},
    sequences = {},
  }
end

function T.incomplete_pc_family_is_not_ready()
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  local marker = PcCache.marker("source", "dependencies")
  cache:writeLua(PcCache.manifestPath(), incompletePcManifest())
  cache:writeLua(PcCache.provenancePath(), {})
  cache:write(PcCache.markerPath(), marker)

  Assert.isFalse(PcCache.isReady(cache, marker), "a marker cannot make an incomplete semantic family ready")
  Assert.isFalse(
    PcCache.isReady(cache, PcCache.marker("current-rom", "current-dependencies")),
    "a stale marker cannot make an incomplete family ready"
  )
end

function T.generated_terminal_policy_does_not_expose_source_selectors()
  local manifest = PcPresentationFixture.manifest()
  Assert.isTrue(PcAssetSchema.isValidManifest(manifest), "the runtime terminal policy contains animation slots")
  manifest.terminal.candidateBuildModelMembers = { 33, 138 }
  Assert.isFalse(
    PcAssetSchema.isValidManifest(manifest),
    "physical building-model selectors remain in the producer configuration"
  )
end

function T.photo_locations_require_signed_coordinates_and_model_identities()
  local function mutated(mutate)
    local manifest = PcPresentationFixture.manifest()
    mutate(manifest.photoAlbum.photoLocations[0])
    return PcAssetSchema.isValidManifest(manifest)
  end
  Assert.isTrue(PcAssetSchema.isValidManifest(PcPresentationFixture.manifest()), "the fixture locations validate")
  Assert.isTrue(mutated(function(location)
    location.fieldX = -12
    location.fieldZ = -4
  end), "a negative chosen-cell local coordinate is a photo location")
  Assert.isFalse(mutated(function(location)
    location.fieldX = -65536
  end), "a local coordinate below the signed domain is not a photo location")
  Assert.isFalse(mutated(function(location)
    location.fieldZ = 65536
  end), "a local coordinate above the signed domain is not a photo location")
  Assert.isFalse(mutated(function(location)
    location.hiddenPropModels = { "22", false }
  end), "a bare hidden selector is not a building model identity")
  Assert.isFalse(mutated(function(location)
    location.subjectSprite = "0"
  end), "a zero subject is absent, never a sprite zero")
  Assert.isFalse(mutated(function(location)
    location.subjectSprite = "0352"
  end), "a non-canonical subject sprite identity is refused")
  Assert.isFalse(mutated(function(location)
    location.subjectSprite = "65536"
  end), "a subject sprite above the source u16 field is refused")
  local maxSubject = PcPresentationFixture.manifest()
  maxSubject.photoAlbum.photoLocations[0].subjectSprite = "65535"
  Assert.isTrue(
    PcAssetSchema.isValidManifest(maxSubject),
    "a canonical u16 subject sprite stays valid"
  )
  Assert.isFalse(mutated(function(location)
    location.hiddenPropModels = { "outdoor:22:", false }
  end), "a malformed building model identity is refused")
  Assert.isFalse(mutated(function(location)
    location.hiddenPropModels.extra = false
  end), "a non-source hidden prop key is refused")
  Assert.isFalse(mutated(function(location)
    location.hiddenPropModels = { [2] = false }
  end), "a hidden prop selector hole is refused")
  Assert.isFalse(mutated(function(location)
    location.sourceMember = 22
  end), "a physical source selector never enters the compiled location")
  Assert.isFalse(mutated(function(location)
    location.icon = 128
  end), "a location icon above the source seven-bit field is refused")
  local missing = PcPresentationFixture.manifest()
  missing.photoAlbum.photoLocations[92] = nil
  Assert.isFalse(PcAssetSchema.isValidManifest(missing), "a manifest missing a source photo row is refused")
  local extra = PcPresentationFixture.manifest()
  extra.photoAlbum.photoLocations[93] = extra.photoAlbum.photoLocations[0]
  Assert.isFalse(PcAssetSchema.isValidManifest(extra), "a manifest with a non-source extra photo row is refused")
end

function T.readiness_accepts_generic_provenance_without_source_archive_knowledge()
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion("heartgold", backend)
  local manifest = PcPresentationFixture.manifest()
  local marker = PcCache.marker("source", "dependencies")
  local provenance = {
    schema = PcCache.SCHEMA,
    cacheFormat = PcCache.FORMAT,
    versionRomSha1 = "source",
    dependencyHash = "dependencies",
    archives = {
      content = { path = "archive/source-specific-path", fileId = 9876, memberCount = 241, selectedMemberCount = 3 },
    },
    selections = { visual = { path = "archive/source-specific-path", fileId = 9876, members = { 17, 19 } } },
  }
  for _, path in ipairs(PcCache.referencedPaths(manifest)) do
    cache:write(path, "fixture asset")
  end
  cache:writeLua(PcCache.manifestPath(), manifest)
  cache:writeLua(PcCache.provenancePath(), provenance)
  cache:write(PcCache.markerPath(), marker)

  local assertManifest = PcAssetSchema.assertManifest
  local isValidManifest = PcAssetSchema.isValidManifest
  PcAssetSchema.assertManifest = function() end
  PcAssetSchema.isValidManifest = function()
    return true
  end
  local ok, ready = pcall(PcCache.isReady, cache, marker)
  PcAssetSchema.assertManifest = assertManifest
  PcAssetSchema.isValidManifest = isValidManifest

  Assert.isTrue(ok, "the cache readiness probe completes")
  Assert.isTrue(ready, "source-independent provenance metadata does not encode archive paths, IDs, or counts")

  local firstAssetPath = assert(PcCache.referencedPaths(manifest)[1], "the fixture references a PC asset")
  cache:remove(firstAssetPath)
  local missingAssetOk, missingAssetReady = pcall(PcCache.isReady, cache, marker)
  Assert.isTrue(missingAssetOk, "a missing generated asset is a readiness refusal, not an exception")
  Assert.isFalse(missingAssetReady, "a structurally valid cache still requires every referenced asset")
  cache:write(firstAssetPath, "fixture asset")

  local wrongMarkerOk, wrongMarkerReady = pcall(PcCache.isReady, cache, PcCache.marker("other", "dependencies"))
  Assert.isTrue(wrongMarkerOk, "a mismatched marker is a readiness refusal, not an exception")
  Assert.isFalse(wrongMarkerReady, "generic provenance remains bound to its marker identity")

  provenance.archives.content.fileId = "not-an-integer"
  cache:writeLua(PcCache.provenancePath(), provenance)
  local malformedOk, malformedReady = pcall(PcCache.isReady, cache, marker)
  Assert.isTrue(malformedOk, "malformed provenance is a readiness refusal, not an exception")
  Assert.isFalse(malformedReady, "malformed generic provenance is not ready")
end

local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local out = {}
  for key, child in pairs(value) do
    out[key] = copyValue(child)
  end
  return out
end

local function mailboxAnimationFrame(animId)
  return {
    image = "assets/generated/pc/test-mailbox-animation-" .. animId .. "-0.g4im",
    width = 16,
    height = 16,
    anchorX = 0,
    anchorY = 0,
    duration = 1,
  }
end

function T.mailbox_sprite_roles_and_list_menu_are_required_for_publication()
  local manifest = PcPresentationFixture.manifest()
  manifest.mailbox.ui.animations = {}
  for _, animId in ipairs({ 0, 1, 2, 4, 5 }) do
    manifest.mailbox.ui.animations[animId] = { frames = { mailboxAnimationFrame(animId) } }
  end
  Assert.isTrue(PcAssetSchema.isValidManifest(manifest), "the complete mailbox sprite roles validate")
  for _, missing in ipairs({ 0, 1, 2, 4, 5 }) do
    local without = copyValue(manifest)
    without.mailbox.ui.animations[missing] = nil
    Assert.isFalse(
      PcAssetSchema.isValidManifest(without),
      "a manifest without mailbox role " .. missing .. " is rejected"
    )
  end
  local emptied = copyValue(manifest)
  emptied.mailbox.ui.animations[5] = { frames = {} }
  Assert.isFalse(PcAssetSchema.isValidManifest(emptied), "a mailbox role with no rendered frames is rejected")
  local withoutListMenu = copyValue(manifest)
  withoutListMenu.mailbox.ui.listMenu = nil
  Assert.isFalse(
    PcAssetSchema.isValidManifest(withoutListMenu),
    "a mailbox manifest without its action-menu list menu is rejected"
  )
end

return { tests = T }
