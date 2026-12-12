-- Readiness and paths for the derived walker cache. The walker class is
-- one independently rebuildable derived class: the ordinary course catalog
-- keyed by stable course id, the compiled course motif scenes, and the
-- retail monochrome walker icon frames. A class is ready only when the
-- completion marker matches on format and dependency hash and the manifest
-- plus every referenced artifact is present with the expected schema, so a
-- partial build never reads as complete. The marker's ROM SHA-1 component
-- is provenance recorded at publication, not a readiness gate. Course
-- records carry no physical source identities;
-- all ROM references stay in the producer.
-- Paths are cache-relative; all IO goes through a CacheFs.

local Contract = require("libs.assets.src.DerivedAssetContract")

---@class PokewalkerCache
local PokewalkerCache = {}

PokewalkerCache.FORMAT = Contract.pokewalker.cacheFormat
PokewalkerCache.SCHEMA = Contract.pokewalker.schema

local DATA_DIR = "data/generated/pokewalker"
local ASSET_DIR = "assets/generated/pokewalker"

local SOURCE_KEYS = { narcId = true, memberId = true, fileId = true, overlayId = true, address = true }

function PokewalkerCache.dir()
  return DATA_DIR
end

function PokewalkerCache.assetDir()
  return ASSET_DIR
end

function PokewalkerCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

function PokewalkerCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end

function PokewalkerCache.markerPath()
  return DATA_DIR .. "/complete"
end

---@param romSha1 string
---@param depHash string
---@return string
function PokewalkerCache.marker(romSha1, depHash)
  return string.format("%s:%s:%s", PokewalkerCache.FORMAT, romSha1, depHash)
end

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

---@param record table<string, unknown>
---@param where string
local function assertNoSourceKeys(record, where)
  for key, value in pairs(record) do
    assert(SOURCE_KEYS[key] ~= true, where .. " leaks a physical source identity: " .. tostring(key))
    if type(value) == "table" then
      assertNoSourceKeys(value, where .. "." .. tostring(key))
    end
  end
end

-- Validates the semantic course catalog: ordinary courses 0-19 in source
-- order with nonempty labels, nondecreasing nonnegative watt thresholds,
-- the first course available initially, and a scene reference per course.
---@param manifest table<string, unknown>
---@return table<integer, table<string, unknown>> courses keyed by stable course id
function PokewalkerCache.assertManifest(manifest)
  assert(type(manifest) == "table", "walker manifest is a record")
  assert(manifest.schema == PokewalkerCache.SCHEMA, "walker manifest schema is current")
  local courses = manifest.courses
  assert(type(courses) == "table", "walker manifest carries the course catalog")
  local previousWatts = -1
  for courseId = 0, 19 do
    local course = courses[courseId]
    assert(type(course) == "table", "ordinary course " .. courseId .. " is present")
    assert(course.id == courseId, "course records key by their stable id")
    assert(type(course.name) == "string" and course.name ~= "", "course carries its name")
    assert(type(course.description) == "string" and course.description ~= "", "course carries its description")
    assert(isInteger(course.requiredWatts) and course.requiredWatts >= 0, "course carries a nonnegative watt threshold")
    assert(course.requiredWatts >= previousWatts, "ordinary thresholds never decrease in source order")
    previousWatts = course.requiredWatts
    assert(type(course.scene) == "string" and course.scene ~= "", "course names its scene")
    assertNoSourceKeys(course, "course " .. courseId)
  end
  assert(courses[20] == nil, "event rows never join the ordinary catalog")
  assert(courses[0].requiredWatts == 0, "the first ordinary course is available initially")
  -- Retail walker icons key by the canonical icon selector a mon
  -- resolves to (species key plus form, or the egg selector), never by a
  -- physical member position. Every record carries its selector so a
  -- duplicate keying is malformed rather than silently overwritten.
  local walkerIcons = manifest.walkerIcons
  assert(type(walkerIcons) == "table" and #walkerIcons >= 1, "walker icon records are present")
  local iconCount = 0
  for _ in pairs(walkerIcons) do
    iconCount = iconCount + 1
  end
  assert(iconCount == #walkerIcons, "walker icon records are a dense catalog")
  local seenSelectors = {}
  for _, icon in ipairs(walkerIcons) do
    assert(type(icon) == "table", "walker icon record is present")
    local selector = icon.selector
    assert(type(selector) == "string" and selector ~= "", "walker icon record names its selector")
    local formText = selector:match("^[^/]+/f(%d+)$")
    assert(
      (formText ~= nil and tostring(tonumber(formText)) == formText) or selector:match("^[^/]+/egg$") ~= nil,
      "walker icon selector is canonical: " .. selector
    )
    assert(seenSelectors[selector] ~= true, "walker icon selector is unique: " .. selector)
    seenSelectors[selector] = true
    if icon.iconFingerprint ~= nil then
      assert(
        type(icon.iconFingerprint) == "string" and icon.iconFingerprint ~= "",
        "walker icon fingerprint is present: " .. selector
      )
    end
    -- The narrow typed override declaration: a mod replacement of
    -- this catalog marks deliberately authored monochrome records
    -- with override=true, and the companion screen gives those
    -- frames explicit precedence over the fingerprint-gated retail
    -- path. Producer records never carry it.
    if icon.override ~= nil then
      assert(type(icon.override) == "boolean", "walker icon override flag must be boolean: " .. selector)
    end
    assertNoSourceKeys(icon, "walker icon " .. selector)
    assert(type(icon.frames) == "table" and #icon.frames >= 1, "walker icon frames exist")
    for _, frame in ipairs(icon.frames) do
      assert(type(frame.image) == "string" and frame.image ~= "", "walker icon frame names its image")
      assert(isInteger(frame.width) and frame.width >= 1, "walker icon frame width is valid")
      assert(isInteger(frame.height) and frame.height >= 1, "walker icon frame height is valid")
      assert(isInteger(frame.durationTicks) and frame.durationTicks >= 1, "walker icon frame timing is valid")
    end
  end
  return courses
end

-- Every cache-relative path the manifest references.
---@param manifest table<string, unknown>
---@return string[]
function PokewalkerCache.referencedPaths(manifest)
  local courses = PokewalkerCache.assertManifest(manifest)
  local paths = {}
  local seen = {}
  local function addPath(path)
    if seen[path] ~= true then
      seen[path] = true
      paths[#paths + 1] = path
    end
  end
  for courseId = 0, 19 do
    addPath(courses[courseId].scene)
  end
  -- Selectors sharing one retail source share its frame images, so the
  -- referenced set lists each image once.
  for _, icon in ipairs(manifest.walkerIcons) do
    for _, frame in ipairs(icon.frames) do
      addPath(frame.image)
    end
  end
  return paths
end

-- Splits a completion marker into its format and dependency-hash
-- components. The ROM SHA-1 component between them must be present but
-- its value is provenance only and is not returned for comparison.
---@param marker unknown
---@return string? format
---@return string? depHash
local function parseMarker(marker)
  if type(marker) ~= "string" then
    return nil, nil
  end
  local format, depHash = marker:match("^([^:]+):[^:]+:([^:]+)$")
  return format, depHash
end

-- True only when the stored and expected markers agree on format and
-- dependency hash, the manifest loads with the expected schema, and
-- every referenced artifact is present. A differing ROM SHA-1
-- component alone never blocks readiness.
---@param cacheFs table<string, unknown>
---@param expectedMarker string?
---@return boolean
function PokewalkerCache.isReady(cacheFs, expectedMarker)
  local storedFormat, storedDepHash = parseMarker(cacheFs:read(PokewalkerCache.markerPath()))
  local expectedFormat, expectedDepHash = parseMarker(expectedMarker)
  if
    storedFormat ~= PokewalkerCache.FORMAT
    or expectedFormat ~= PokewalkerCache.FORMAT
    or storedDepHash == nil
    or storedDepHash ~= expectedDepHash
  then
    return false
  end
  local manifest = cacheFs:loadLua(PokewalkerCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= PokewalkerCache.SCHEMA then
    return false
  end
  local provenance = cacheFs:loadLua(PokewalkerCache.provenancePath())
  if
    type(provenance) ~= "table"
    or provenance.cacheFormat ~= PokewalkerCache.FORMAT
    or provenance.schema ~= PokewalkerCache.SCHEMA
  then
    return false
  end
  local ok, paths = pcall(PokewalkerCache.referencedPaths, manifest)
  if not ok then
    return false
  end
  for _, path in ipairs(paths) do
    if not cacheFs:exists(path, "file") then
      return false
    end
  end
  return true
end

-- Trusted runtime load: the shipped catalog for the selected version.
-- Publication already proved the staged bytes; normal runtime loading
-- trusts the adopted artifact (schema identity only) instead of
-- re-auditing every referenced record. Structural verification stays in
-- assertManifest, exercised by isReady and producer/audit paths.
---@param cacheFs table<string, unknown>
---@return table<string, unknown> catalog manifest carrying courses and walker icon records
function PokewalkerCache.loadCatalog(cacheFs)
  local manifest = cacheFs:loadLua(PokewalkerCache.manifestPath())
  assert(type(manifest) == "table" and manifest.schema == PokewalkerCache.SCHEMA, "walker catalog is unavailable")
  assert(type(manifest.courses) == "table" and type(manifest.walkerIcons) == "table", "walker catalog is unavailable")
  return manifest
end

return PokewalkerCache
