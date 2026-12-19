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

-- The closed fixed-raster role set with exact geometries: every role
-- publishes exactly once as its paired width/height index raster.
local REQUIRED_LCD_ROLES = {}

local function addLcdRole(key, width, height)
  REQUIRED_LCD_ROLES[#REQUIRED_LCD_ROLES + 1] = { key = key, width = width, height = height }
end

for digit = 0, 9 do
  addLcdRole("digit." .. digit, 8, 16)
end
addLcdRole("watts", 16, 16)
addLcdRole("ball", 8, 8)
addLcdRole("treasure", 8, 8)
for _, direction in ipairs({ "up", "down", "left", "right" }) do
  for variant = 0, 2 do
    addLcdRole("cursor." .. direction .. "." .. variant, 8, 8)
  end
end
addLcdRole("returnArrow", 8, 16)
addLcdRole("next", 8, 8)
addLcdRole("battery", 8, 8)
addLcdRole("menu.radar.label", 80, 16)
addLcdRole("menu.dowsing.label", 80, 16)
addLcdRole("menu.radar.icon", 16, 16)
addLcdRole("menu.dowsing.icon", 16, 16)
addLcdRole("grass", 16, 16)
addLcdRole("litGrass", 16, 16)
addLcdRole("attemptsLabel", 32, 16)
addLcdRole("attemptsSuffix", 24, 16)
addLcdRole("radarGrass", 32, 24)
addLcdRole("bubble.0", 16, 16)
addLcdRole("bubble.1", 16, 16)
addLcdRole("bubble.2", 16, 16)
addLcdRole("revealMarker", 16, 16)
addLcdRole("hitEffect", 16, 32)
addLcdRole("criticalHitEffect", 16, 32)
addLcdRole("cloud", 32, 24)
addLcdRole("hpSegment", 8, 8)
addLcdRole("star", 8, 8)
addLcdRole("battleMenu", 96, 32)
for message = 0, 67 do
  addLcdRole("message." .. message, 96, 16)
end
addLcdRole("confirmationPrompt", 80, 16)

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

---@param value unknown
---@param where string
local function assertSemanticKey(value, where)
  assert(type(value) == "string" and value ~= "", where .. " names a semantic key")
end

---@param value unknown
---@param where string
---@param expected integer
---@return table<integer, unknown> dense record
local function assertDenseRecord(value, where, expected)
  assert(type(value) == "table", where .. " is present")
  local count = 0
  for _ in pairs(value) do
    count = count + 1
  end
  assert(count == expected and #value == expected, where .. " is a dense record of " .. expected)
  return value
end

-- Validates the closed LCD family: every fixed raster role once at its
-- exact geometry with LCD-range indices, both eight-column masks, and
-- the glyph catalog keyed by encoded glyph code with its text-to-code
-- charmap. Charmap consistency is checked only over the codes the
-- charmap covers; glyphs key by code whether or not the frozen
-- charmap carries text for them.
---@param lcd unknown
local function assertLcd(lcd)
  assert(type(lcd) == "table", "walker manifest carries its fixed LCD art")
  assertNoSourceKeys(lcd, "lcd")
  local rasters = lcd.rasters
  assert(type(rasters) == "table", "fixed LCD art carries its raster roles")
  local rasterCount = 0
  for _ in pairs(rasters) do
    rasterCount = rasterCount + 1
  end
  assert(rasterCount == #REQUIRED_LCD_ROLES, "fixed LCD art carries every raster role exactly once")
  for _, role in ipairs(REQUIRED_LCD_ROLES) do
    local raster = rasters[role.key]
    assert(type(raster) == "table", "fixed raster role is present: " .. role.key)
    assert(raster.width == role.width and raster.height == role.height, "fixed raster geometry is exact: " .. role.key)
    assert(
      type(raster.pixels) == "string" and #raster.pixels == role.width * role.height,
      "fixed raster length is exact: " .. role.key
    )
    for index = 1, #raster.pixels do
      assert(string.byte(raster.pixels, index) <= 3, "fixed raster indices stay in the LCD range: " .. role.key)
    end
  end
  local masks = lcd.masks
  assert(type(masks) == "table", "fixed LCD art carries its masks")
  local maskCount = 0
  for _ in pairs(masks) do
    maskCount = maskCount + 1
  end
  assert(maskCount == 2, "fixed LCD art carries exactly its two masks")
  for _, key in ipairs({ "ballMask", "nextMask" }) do
    assert(type(masks[key]) == "string" and #masks[key] == 8, "mask carries its eight columns: " .. key)
  end
  local font = lcd.font
  assert(type(font) == "table", "fixed LCD art carries its glyph catalog")
  local glyphs = font.glyphs
  assert(type(glyphs) == "table", "glyph catalog is present")
  local glyphSeen = false
  for key, glyph in pairs(glyphs) do
    glyphSeen = true
    assert(
      type(key) == "string" and key:match("^%d+$") ~= nil and tostring(tonumber(key)) == key and tonumber(key) >= 1,
      "glyph key is a canonical encoded code: " .. tostring(key)
    )
    assert(type(glyph) == "table", "glyph record is present: " .. key)
    assert(isInteger(glyph.width) and glyph.width >= 1, "glyph width is valid: " .. key)
    assert(isInteger(glyph.height) and glyph.height >= 1, "glyph height is valid: " .. key)
    assert(isInteger(glyph.advance) and glyph.advance >= 0, "glyph advance is valid: " .. key)
    assert(
      type(glyph.pixels) == "string" and #glyph.pixels == glyph.width * glyph.height,
      "glyph length matches its geometry: " .. key
    )
    for index = 1, #glyph.pixels do
      assert(string.byte(glyph.pixels, index) <= 3, "glyph indices stay in the LCD range: " .. key)
    end
  end
  assert(glyphSeen, "glyph catalog is not empty")
  local charmap = font.charmap
  assert(type(charmap) == "table", "glyph catalog carries its charmap")
  local charmapSeen = false
  for text, code in pairs(charmap) do
    charmapSeen = true
    assert(type(text) == "string" and text ~= "", "charmap keys are text")
    assert(isInteger(code) and glyphs[tostring(code)] ~= nil, "charmap code resolves to a glyph: " .. text)
  end
  assert(charmapSeen, "glyph catalog charmap is not empty")
  assert(
    isInteger(font.letterSpacing) and font.letterSpacing >= 0,
    "glyph catalog carries its nonnegative integer letter spacing"
  )
  assert(isInteger(font.lineHeight) and font.lineHeight >= 1, "glyph catalog carries its positive integer line height")
end

-- Validates the sixteen normalized note scores keyed 0..15: dense
-- ordered events with positive rational durations, positive Timer W
-- compare-A periods, nonnegative frequencies, explicit legato flags,
-- and a well-formed repeat mark.
---@param scores unknown
local function assertScores(scores)
  assert(type(scores) == "table", "walker manifest carries its note scores")
  assertNoSourceKeys(scores, "scores")
  local count = 0
  for _ in pairs(scores) do
    count = count + 1
  end
  assert(count == 16, "walker manifest carries its sixteen note scores")
  for scoreId = 0, 15 do
    local score = scores[scoreId]
    assert(type(score) == "table", "note score is present: " .. scoreId)
    assert(type(score.events) == "table" and #score.events >= 1, "note score carries events: " .. scoreId)
    local eventCount = 0
    for _ in pairs(score.events) do
      eventCount = eventCount + 1
    end
    assert(eventCount == #score.events, "note score " .. scoreId .. " events are dense")
    local events = score.events
    for _, event in ipairs(events) do
      assert(type(event) == "table", "note event is present: " .. scoreId)
      assert(
        isInteger(event.durationNumerator) and event.durationNumerator >= 1,
        "note duration is positive: " .. scoreId
      )
      assert(
        isInteger(event.durationDenominator) and event.durationDenominator >= 1,
        "note duration base is positive: " .. scoreId
      )
      assert(isInteger(event.periodTicks) and event.periodTicks >= 1, "note period is present: " .. scoreId)
      assert(
        type(event.frequency) == "number"
          and event.frequency >= 0
          and event.frequency == event.frequency
          and event.frequency < math.huge,
        "note frequency is exact: " .. scoreId
      )
      assert(type(event.legato) == "boolean", "note event carries legato: " .. scoreId)
    end
    assert(
      score.repeatFrom == false
        or (isInteger(score.repeatFrom) and score.repeatFrom >= 1 and score.repeatFrom <= #events),
      "note score repeat marking is well formed: " .. scoreId
    )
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
  -- One encounter record's exact shape, shared by course rows and
  -- the optional bonus encounter.
  local function assertEncounter(encounter, where)
    assert(type(encounter) == "table", where .. " is present")
    assertSemanticKey(encounter.species, where .. " species")
    assert(isInteger(encounter.level) and encounter.level >= 1 and encounter.level <= 100, where .. " level is exact")
    assert(isInteger(encounter.form) and encounter.form >= 0, where .. " form is exact")
    assert(
      encounter.gender == "male" or encounter.gender == "female" or encounter.gender == "genderless",
      where .. " gender is exact"
    )
    assert(
      encounter.heldItem == false or (type(encounter.heldItem) == "string" and encounter.heldItem ~= ""),
      where .. " held item is explicit"
    )
    local moves = assertDenseRecord(encounter.moves, where .. " moves", 4)
    for _, move in ipairs(moves) do
      assert(move == false or (type(move) == "string" and move ~= ""), where .. " move slots are explicit")
    end
    assert(isInteger(encounter.minimumSteps) and encounter.minimumSteps >= 0, where .. " step threshold is exact")
    assert(
      isInteger(encounter.chance) and encounter.chance >= 0 and encounter.chance <= 100,
      where .. " chance is exact"
    )
    assert(type(encounter.fixedFacing) == "boolean", where .. " carries its facing fact")
  end
  local previousWatts = -1
  for courseId = 0, 26 do
    local course = courses[courseId]
    assert(type(course) == "table", "course " .. courseId .. " is present")
    assert(course.id == courseId, "course records key by their stable id")
    assert(type(course.name) == "string" and course.name ~= "", "course carries its name")
    assert(type(course.description) == "string" and course.description ~= "", "course carries its description")
    assert(isInteger(course.requiredWatts) and course.requiredWatts >= 0, "course carries a nonnegative watt threshold")
    if courseId < 20 then
      assert(course.requiredWatts >= previousWatts, "ordinary thresholds never decrease in source order")
      previousWatts = course.requiredWatts
    end
    assert(type(course.scene) == "string" and course.scene ~= "", "course names its scene")
    local encounters = assertDenseRecord(course.encounters, "course " .. courseId .. " encounters", 6)
    for encounterIndex, encounter in ipairs(encounters) do
      assertEncounter(encounter, "course " .. courseId .. " encounter " .. encounterIndex)
    end
    local items = assertDenseRecord(course.items, "course " .. courseId .. " items", 10)
    for itemIndex, item in ipairs(items) do
      local where = "course " .. courseId .. " item " .. itemIndex
      assert(type(item) == "table", where .. " is present")
      assertSemanticKey(item.item, where .. " item")
      assert(isInteger(item.minimumSteps) and item.minimumSteps >= 0, where .. " step threshold is exact")
      assert(isInteger(item.chance) and item.chance >= 0 and item.chance <= 100, where .. " chance is exact")
    end
    local advantageTypes = assertDenseRecord(course.advantageTypes, "course " .. courseId .. " advantage types", 3)
    for _, typeKey in ipairs(advantageTypes) do
      assertSemanticKey(typeKey, "course " .. courseId .. " advantage type")
    end
    -- The optional event-course bonus payload (download-defined;
    -- absent from static cartridge data): one-time item and
    -- encounter rules with their receipt ids.
    if course.bonus ~= nil then
      local bonus = course.bonus
      local where = "course " .. courseId .. " bonus"
      assert(type(bonus) == "table", where .. " is present")
      if bonus.item ~= nil then
        assert(type(bonus.item) == "table", where .. " item is present")
        assertSemanticKey(bonus.item.item, where .. " item key")
        assert(
          isInteger(bonus.item.minimumSteps) and bonus.item.minimumSteps >= 0,
          where .. " item step threshold is exact"
        )
        assert(
          isInteger(bonus.item.chance) and bonus.item.chance >= 0 and bonus.item.chance <= 100,
          where .. " item chance is exact"
        )
        assert(
          isInteger(bonus.item.receipt) and bonus.item.receipt >= 0 and bonus.item.receipt <= 255,
          where .. " item receipt is exact"
        )
      end
      if bonus.pokemon ~= nil then
        assert(type(bonus.pokemon) == "table", where .. " pokemon is present")
        assertEncounter(bonus.pokemon.encounter, where .. " encounter")
        assert(
          isInteger(bonus.pokemon.minimumSteps) and bonus.pokemon.minimumSteps >= 0,
          where .. " encounter step threshold is exact"
        )
        assert(
          isInteger(bonus.pokemon.chance) and bonus.pokemon.chance >= 0 and bonus.pokemon.chance <= 100,
          where .. " encounter chance is exact"
        )
        assert(
          isInteger(bonus.pokemon.receipt) and bonus.pokemon.receipt >= 0 and bonus.pokemon.receipt <= 255,
          where .. " encounter receipt is exact"
        )
      end
    end
    assertNoSourceKeys(course, "course " .. courseId)
  end
  local courseCount = 0
  for _ in pairs(courses) do
    courseCount = courseCount + 1
  end
  assert(courseCount == 27, "the catalog carries exactly twenty-seven courses")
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
  assertLcd(manifest.lcd)
  assertScores(manifest.scores)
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
  for courseId = 0, 26 do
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
  assert(
    type(manifest.lcd) == "table"
      and type(manifest.lcd.rasters) == "table"
      and type(manifest.lcd.masks) == "table"
      and type(manifest.lcd.font) == "table"
      and type(manifest.scores) == "table",
    "walker catalog is unavailable"
  )
  return manifest
end

return PokewalkerCache
