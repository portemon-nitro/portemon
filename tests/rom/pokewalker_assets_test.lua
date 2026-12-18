-- ROM conformance: the walker course catalog, its scene art, and the
-- complete fixed LCD art, glyph, mask, and note-score family compile
-- from a real user-owned dump. Ordinary courses arrive in source order
-- with semantic names, descriptions, watt thresholds, encounter and
-- item rows, and advantage types; every scene reference resolves to
-- compiled pixels; every fixed raster publishes at its exact geometry
-- with LCD-range indices; the semantic catalog carries no physical
-- source identities. Both supported editions are required: a run with
-- only one edition ready says so explicitly instead of reporting
-- partial coverage as complete.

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

-- Fixed LCD roles and their exact geometries.
---@return table[] roles {key, width, height} records
local function requiredLcdRoles()
  local roles = {}
  local function add(key, width, height)
    roles[#roles + 1] = { key = key, width = width, height = height }
  end
  for digit = 0, 9 do
    add("digit." .. digit, 8, 16)
  end
  add("watts", 16, 16)
  add("ball", 8, 8)
  add("treasure", 8, 8)
  for _, direction in ipairs({ "up", "down", "left", "right" }) do
    for variant = 0, 2 do
      add("cursor." .. direction .. "." .. variant, 8, 8)
    end
  end
  add("returnArrow", 8, 16)
  add("next", 8, 8)
  add("battery", 8, 8)
  add("menu.radar.label", 80, 16)
  add("menu.dowsing.label", 80, 16)
  add("menu.radar.icon", 16, 16)
  add("menu.dowsing.icon", 16, 16)
  add("grass", 16, 16)
  add("litGrass", 16, 16)
  add("attemptsLabel", 32, 16)
  add("attemptsSuffix", 24, 16)
  add("radarGrass", 32, 24)
  add("bubble.0", 16, 16)
  add("bubble.1", 16, 16)
  add("bubble.2", 16, 16)
  add("revealMarker", 16, 16)
  add("hitEffect", 16, 32)
  add("criticalHitEffect", 16, 32)
  add("cloud", 32, 24)
  add("hpSegment", 8, 8)
  add("star", 8, 8)
  add("battleMenu", 96, 32)
  for message = 0, 67 do
    add("message." .. message, 96, 16)
  end
  add("confirmationPrompt", 80, 16)
  return roles
end

-- The eight column bytes of one mask role, wherever the catalog keeps
-- mask records: a plain string, a record carrying its bytes, or an
-- array of column values.
---@param lcd table?
---@param key string
---@return string? mask columns
local function maskBytesOf(lcd, key)
  if type(lcd) ~= "table" then
    return nil
  end
  local record = (type(lcd.masks) == "table" and lcd.masks[key]) or (type(lcd.rasters) == "table" and lcd.rasters[key])
  if type(record) == "string" then
    return record
  end
  if type(record) == "table" then
    if type(record.pixels) == "string" then
      return record.pixels
    end
    if type(record.bytes) == "string" then
      return record.bytes
    end
    if type(record.mask) == "string" then
      return record.mask
    end
    local chars = {}
    for column = 1, 8 do
      if type(record[column]) ~= "number" then
        return nil
      end
      chars[#chars + 1] = string.char(record[column])
    end
    return table.concat(chars)
  end
  return nil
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
  for courseId = 0, 26 do
    local course = courses[courseId]
    Assert.notNil(course, "course " .. courseId .. " compiles for " .. versionId)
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
      type(course.requiredWatts) == "number" and course.requiredWatts % 1 == 0 and course.requiredWatts >= 0,
      "course " .. courseId .. " carries a nonnegative watt threshold"
    )
    if courseId < 20 then
      Assert.isTrue(
        course.requiredWatts >= previousWatts,
        "ordinary thresholds never decrease along the source course order"
      )
      previousWatts = course.requiredWatts
    end
    assertNoSourceKeys(course, "course " .. courseId)
    local scenePath = scenePathOf(course)
    Assert.notNil(
      bundle.assets and bundle.assets[scenePath],
      "course " .. courseId .. " scene pixels compile for " .. versionId .. ": " .. scenePath
    )
    local encounters = course.encounters
    Assert.isTrue(
      type(encounters) == "table" and #encounters == 6,
      "course " .. courseId .. " carries six encounter rows"
    )
    for encounterIndex, encounter in ipairs(encounters) do
      local where = "course " .. courseId .. " encounter " .. encounterIndex
      Assert.isTrue(type(encounter.species) == "string" and encounter.species ~= "", where .. " names its species")
      Assert.isTrue(
        type(encounter.level) == "number"
          and encounter.level % 1 == 0
          and encounter.level >= 1
          and encounter.level <= 100,
        where .. " level is exact"
      )
      Assert.isTrue(
        encounter.heldItem == false or (type(encounter.heldItem) == "string" and encounter.heldItem ~= ""),
        where .. " held item is explicit"
      )
      Assert.isTrue(
        type(encounter.form) == "number" and encounter.form % 1 == 0 and encounter.form >= 0,
        where .. " form is exact"
      )
      Assert.notNil(encounter.gender, where .. " carries its gender")
      Assert.isTrue(type(encounter.moves) == "table" and #encounter.moves == 4, where .. " carries four move slots")
      for _, move in ipairs(encounter.moves) do
        Assert.isTrue(move == false or (type(move) == "string" and move ~= ""), where .. " move slots are explicit")
      end
      Assert.isTrue(
        type(encounter.minimumSteps) == "number" and encounter.minimumSteps >= 0,
        where .. " step threshold is exact"
      )
      Assert.isTrue(
        type(encounter.chance) == "number" and encounter.chance >= 0 and encounter.chance <= 100,
        where .. " chance is exact"
      )
      Assert.isTrue(type(encounter.fixedFacing) == "boolean", where .. " carries its facing fact")
      assertNoSourceKeys(encounter, where)
    end
    local items = course.items
    Assert.isTrue(type(items) == "table" and #items == 10, "course " .. courseId .. " carries ten item rows")
    for itemIndex, item in ipairs(items) do
      local where = "course " .. courseId .. " item " .. itemIndex
      Assert.isTrue(type(item.item) == "string" and item.item ~= "", where .. " names its item")
      Assert.isTrue(type(item.minimumSteps) == "number" and item.minimumSteps >= 0, where .. " step threshold is exact")
      Assert.isTrue(
        type(item.chance) == "number" and item.chance >= 0 and item.chance <= 100,
        where .. " chance is exact"
      )
      assertNoSourceKeys(item, where)
    end
    local advantageTypes = course.advantageTypes
    Assert.isTrue(
      type(advantageTypes) == "table" and #advantageTypes == 3,
      "course " .. courseId .. " carries three advantage types"
    )
    for _, typeKey in ipairs(advantageTypes) do
      Assert.isTrue(type(typeKey) == "string" and typeKey ~= "", "course " .. courseId .. " advantage types resolve")
    end
  end
  Assert.notNil(courses[20], "the first event course joins the catalog")
  Assert.notNil(courses[26], "the last event course joins the catalog")
  Assert.equal(courses[0].requiredWatts, 0, "the first ordinary course is available initially")

  local manifest = bundle.manifest
  Assert.notNil(manifest, "the compiled bundle publishes its manifest for " .. versionId)
  Assert.equal(manifest.schema, "g4-pokewalker-assets-v6", "the walker family publishes the complete current schema")
  local lcd = manifest.lcd
  Assert.notNil(lcd, "the fixed LCD art compiles for " .. versionId)
  assert(lcd ~= nil)
  Assert.isTrue(type(lcd.rasters) == "table", "the fixed LCD art publishes its raster roles")
  for _, role in ipairs(requiredLcdRoles()) do
    local raster = lcd.rasters[role.key]
    Assert.notNil(raster, "fixed raster " .. role.key .. " compiles for " .. versionId)
    assert(raster ~= nil)
    Assert.equal(raster.width, role.width, "fixed raster width is exact: " .. role.key)
    Assert.equal(raster.height, role.height, "fixed raster height is exact: " .. role.key)
    Assert.equal(#raster.pixels, role.width * role.height, "fixed raster length is exact: " .. role.key)
    for index = 1, #raster.pixels do
      Assert.isTrue(string.byte(raster.pixels, index) <= 3, "fixed raster indices stay in the LCD range: " .. role.key)
    end
    assertNoSourceKeys(raster, "fixed raster " .. role.key)
  end
  Assert.equal(
    maskBytesOf(lcd, "ballMask"),
    string.rep(string.char(0), 8),
    "the ball mask columns are the zero gap for " .. versionId
  )
  local nextMask = maskBytesOf(lcd, "nextMask")
  Assert.isTrue(nextMask ~= nil and #nextMask == 8, "the next mask carries eight columns for " .. versionId)
  local font = lcd.font
  Assert.notNil(font, "the glyph catalog compiles for " .. versionId)
  assert(font ~= nil)
  Assert.isTrue(type(font.glyphs) == "table" and next(font.glyphs) ~= nil, "the glyph catalog is not empty")
  Assert.isTrue(type(font.charmap) == "table" and next(font.charmap) ~= nil, "the glyph catalog carries its charmap")
  Assert.isTrue(type(font.letterSpacing) == "number", "the glyph catalog carries its letter spacing")
  Assert.isTrue(type(font.lineHeight) == "number" and font.lineHeight > 0, "the glyph catalog carries its line height")
  local latinGlyph = font.glyphs[0x012B] or font.glyphs[tostring(0x012B)] or font.glyphs["012B"]
  Assert.notNil(latinGlyph, "the glyph catalog publishes its Latin glyphs")
  assert(latinGlyph ~= nil)
  Assert.isTrue(type(latinGlyph.advance) == "number" and latinGlyph.advance > 0, "glyph advances are positive")
  Assert.isTrue(type(latinGlyph.pixels) == "string", "glyph pixels publish as index bytes")
  if type(latinGlyph.pixels) == "string" then
    Assert.equal(#latinGlyph.pixels, latinGlyph.width * latinGlyph.height, "glyph length matches its geometry")
    for index = 1, #latinGlyph.pixels do
      Assert.isTrue(string.byte(latinGlyph.pixels, index) <= 3, "glyph indices stay in the LCD range")
    end
  end
  local scores = manifest.scores
  Assert.notNil(scores, "the note scores compile for " .. versionId)
  assert(scores ~= nil)
  for scoreId = 0, 15 do
    local score = scores[scoreId]
    Assert.notNil(score, "note score " .. scoreId .. " publishes for " .. versionId)
    assert(score ~= nil)
    Assert.isTrue(type(score.events) == "table" and #score.events >= 1, "note score " .. scoreId .. " carries events")
    for _, event in ipairs(score.events) do
      Assert.isTrue(
        event.durationNumerator >= 1 and event.durationDenominator >= 1,
        "note score " .. scoreId .. " durations are positive"
      )
      Assert.isTrue(
        type(event.frequency) == "number" and event.frequency >= 0,
        "note score " .. scoreId .. " frequencies are exact"
      )
      Assert.isTrue(type(event.legato) == "boolean", "note score " .. scoreId .. " events carry legato")
    end
    Assert.isTrue(
      score.repeatFrom == false or (type(score.repeatFrom) == "number" and score.repeatFrom >= 1),
      "note score " .. scoreId .. " repeat marking is well formed"
    )
  end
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
    -- A plain run may skip the missing edition, but a strict
    -- completion run (PORTEMON_REQUIRE_ROM_TESTS=1) must fail
    -- loudly instead of reporting an unwitnessed edition as passed.
    local message = "the walker catalog witness needs both canonical editions; unavailable: "
      .. table.concat(missing, "; ")
    if os.getenv("PORTEMON_REQUIRE_ROM_TESTS") == "1" then
      error(message, 0)
    end
    context:skip(message)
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
