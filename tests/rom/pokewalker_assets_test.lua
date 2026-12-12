-- ROM conformance: the walker course catalog and its scene art compile
-- from a real user-owned dump. Ordinary courses arrive in source order
-- with semantic names, descriptions, and watt thresholds; every scene
-- reference resolves to compiled pixels; the semantic catalog carries
-- no physical source identities. Both supported editions are required:
-- a run with only one edition ready says so explicitly instead of
-- reporting partial coverage as complete.

local Assert = require("tests.support.Assert")
local GameVersion = require("romdump.src.source.GameVersion")
local RomSourcePath = require("tests.rom.support.RomSourcePath")

local T = {}

---@type table<string, table> opened source readers by version id
local opened = {}
---@type table<string, string> unavailable cause by version id
local unavailable = {}
---@type table<string, table> compiled walker bundles by version id
local compiledByVersion = {}

local function closeAll()
  for _, handle in pairs(opened) do
    handle.romFs:close()
    if handle.source ~= nil then
      handle.source:release()
    end
  end
  opened = {}
end

---@param behavior string missing walker asset behavior under test
---@return table the loaded walker asset compiler
local function compilerModule(behavior)
  local ok, loaded = pcall(require, "romdump.src.build.PokewalkerAssets")
  Assert.isTrue(
    ok,
    "the walker asset compiler must compile the course catalog from the dump so "
      .. behavior
      .. ": "
      .. tostring(loaded)
  )
  assert(loaded ~= nil, "the walker asset compiler module loads")
  return loaded --[[@as table]]
end

---@param versionId string
---@return table compiled walker bundle for the version
local function bundleFor(versionId)
  if compiledByVersion[versionId] == nil then
    local compiler = compilerModule("compiled courses match the source table")
    local handle = assert(opened[versionId], "the version source is open")
    local bundle = compiler.compile(handle.romFs)
    Assert.notNil(bundle, "compiling the walker assets for " .. versionId .. " publishes a bundle")
    compiledByVersion[versionId] = bundle
  end
  return compiledByVersion[versionId]
end

---@param bundle table compiled walker bundle
---@return table courses keyed by stable course id
local function coursesOf(bundle)
  local courses = bundle.courses
  if courses == nil and type(bundle.manifest) == "table" then
    courses = bundle.manifest.courses
  end
  Assert.notNil(courses, "the compiled bundle publishes the course catalog")
  return courses --[[@as table]]
end

---@param course table one semantic course record
---@return string scene logical image path behind the course scene reference
local function scenePathOf(course)
  local scene = course.scene
  Assert.notNil(scene, "course " .. tostring(course.id) .. " names its scene")
  if type(scene) == "string" then
    return scene
  end
  Assert.isTrue(type(scene) == "table", "the course scene is a semantic image reference")
  local typed = scene --[[@as table<string, unknown>]]
  local path = typed.image
  if path == nil and type(typed.visual) == "table" then
    path = typed.visual.image
  end
  Assert.isTrue(type(path) == "string" and path ~= "", "the course scene names a logical image path")
  return path --[[@as string]]
end

local SOURCE_KEYS = { "narcId", "memberId", "fileId", "animIndex", "oam", "overlayId" }

local function assertNoSourceKeys(record, where)
  Assert.isTrue(type(record) == "table", where .. " is a record")
  for key, value in pairs(record) do
    for _, banned in ipairs(SOURCE_KEYS) do
      Assert.isTrue(key ~= banned, where .. " leaks source identity " .. tostring(key))
    end
    if type(value) == "table" then
      assertNoSourceKeys(value, where .. "." .. tostring(key))
    end
  end
end

---@param versionId string
local function assertCatalog(versionId)
  local bundle = bundleFor(versionId)
  local courses = coursesOf(bundle)
  local previousWatts = -1
  for courseId = 0, 19 do
    local course = courses[courseId]
    Assert.notNil(course, "ordinary course " .. courseId .. " compiles for " .. versionId)
    Assert.equal(course.id, courseId, "course records key by their stable id")
    Assert.isTrue(
      type(course.name) == "string" and course.name ~= "",
      "course " .. courseId .. " carries its source name"
    )
    Assert.isTrue(
      type(course.description) == "string" and course.description ~= "",
      "course " .. courseId .. " carries its source description"
    )
    Assert.isTrue(
      type(course.requiredWatts) == "number"
        and course.requiredWatts % 1 == 0
        and course.requiredWatts >= 0,
      "course " .. courseId .. " carries a nonnegative watt threshold"
    )
    Assert.isTrue(
      course.requiredWatts >= previousWatts,
      "ordinary thresholds never decrease along the source course order"
    )
    previousWatts = course.requiredWatts
    assertNoSourceKeys(course, "course " .. courseId)
    local scenePath = scenePathOf(course)
    Assert.notNil(
      bundle.assets and bundle.assets[scenePath],
      "course " .. courseId .. " scene pixels compile for " .. versionId .. ": " .. scenePath
    )
  end
  Assert.isNil(courses[20], "event rows never join the ordinary catalog")
  Assert.equal(courses[0].requiredWatts, 0, "the first ordinary course is available initially")
end

local suite = {}

function suite.beforeAll(context)
  for _, versionId in ipairs(GameVersion.ORDER) do
    local romFs, sourceOrErr = RomSourcePath.openReader(versionId)
    if romFs == nil then
      unavailable[versionId] = tostring(sourceOrErr)
    else
      opened[versionId] = { romFs = romFs, source = sourceOrErr }
    end
  end
  if next(opened) == nil then
    local causes = {}
    for _, versionId in ipairs(GameVersion.ORDER) do
      causes[#causes + 1] = versionId .. ": " .. (unavailable[versionId] or "unavailable")
    end
    context:skip("no openable source ROM for the walker catalog: " .. table.concat(causes, "; "))
  end
end

function suite.afterAll()
  compiledByVersion = {}
  closeAll()
  unavailable = {}
end

T.both_supported_editions_are_required = function(context)
  local missing = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if opened[versionId] == nil then
      missing[#missing + 1] = versionId .. " (" .. (unavailable[versionId] or "unavailable") .. ")"
    end
  end
  if #missing > 0 then
    context:skip(
      "the walker catalog witness needs both canonical editions; unavailable: " .. table.concat(missing, "; ")
    )
  end
  for _, versionId in ipairs(GameVersion.ORDER) do
    assertCatalog(versionId)
  end
end

T.compiled_catalog_matches_the_source_courses = function()
  for versionId in pairs(opened) do
    assertCatalog(versionId)
  end
end

T.recompilation_is_deterministic = function()
  local Hashing = require("romdump.src.digest.Hashing")
  for versionId in pairs(opened) do
    local first = bundleFor(versionId)
    compiledByVersion[versionId] = nil
    local second = bundleFor(versionId)
    Assert.equal(
      Hashing.hashLua(coursesOf(first)),
      Hashing.hashLua(coursesOf(second)),
      "the catalog recompiles identically for " .. versionId
    )
  end
end

return {
  metadata = { capabilities = { "rom_dump" } },
  beforeAll = suite.beforeAll,
  afterAll = suite.afterAll,
  tests = T,
}
