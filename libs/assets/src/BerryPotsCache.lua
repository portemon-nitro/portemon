-- Paths, closed manifest validation, and readiness for the generated
-- Berry Pots presentation class. The manifest is the only runtime
-- contract: both native panes, the ten common clips, three plant clips
-- per berry, the sixty-four growth tuples joined to their berry item
-- keys, the bank-248 message roles, the twenty-seven shared list-menu
-- tiles, and the four window ink triples. No source archive or member
-- identity survives into this reader.

local Contract = require("libs.assets.src.DerivedAssetContract")
local Validate = require("libs.assets.src.Validate")

---@class BerryPotsCache
local BerryPotsCache = {}

BerryPotsCache.FORMAT = Contract.berryPots.cacheFormat
BerryPotsCache.SCHEMA = Contract.berryPots.schema

local DATA_DIR = "data/generated/berry-pots"
local ASSET_DIR = "assets/generated/berry-pots"

function BerryPotsCache.dir()
  return DATA_DIR
end

function BerryPotsCache.assetDir()
  return ASSET_DIR
end

function BerryPotsCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

function BerryPotsCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end

function BerryPotsCache.markerPath()
  return DATA_DIR .. "/complete"
end

---@param versionRomSha1 string
---@param dependencyHash string
---@return string
function BerryPotsCache.marker(versionRomSha1, dependencyHash)
  return string.format("%s:%s:%s", BerryPotsCache.FORMAT, versionRomSha1, dependencyHash)
end

-- Every image the manifest references, family-relative, deduplicated
-- and sorted. The manifest has already passed producer validation;
-- anything outside the family asset root is malformed.
---@param manifest table<string, unknown>
---@return string[]
function BerryPotsCache.referencedPaths(manifest)
  local paths = {}
  local seen = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" then
      local path = value.image
      local prefix = ASSET_DIR .. "/"
      assert(path:sub(1, #prefix) == prefix, "berry pots image path must be family-relative")
      assert(not path:find("..", 1, true), "berry pots image path must not traverse its family")
      if not seen[path] then
        paths[#paths + 1] = path
        seen[path] = true
      end
    end
    for _, child in pairs(value) do
      visit(child)
    end
  end
  visit(manifest)
  table.sort(paths)
  return paths
end

BerryPotsCache.paths = BerryPotsCache.referencedPaths

local COMMON_CLIPS = {
  cancel = true,
  cancelPressed = true,
  cursorShort = true,
  cursorTall = true,
  soil = true,
  seed = true,
  sprout = true,
  growthEffect = true,
  canRest = true,
  canPour = true,
}
local PLANT_STAGES = { growing = true, bloom = true, ripe = true }
local MESSAGE_ROLES = {
  close = true,
  exit = true,
  water = true,
  plant = true,
  fertilize = true,
  take = true,
  idle = true,
  noBerries = true,
  noFertilizer = true,
  wateringHelp = true,
  softSoil = true,
  mulchLaid = true,
  planted = true,
  sprouted = true,
  growing = true,
  bloom = true,
  hasBerries = true,
  mulchScattered = true,
  berryPlanted = true,
  watered = true,
  picked = true,
  putAway = true,
  bagFull = true,
}
local INK_ROLES = { status = true, close = true, listNormal = true, listSelected = true }
local PLAYBACKS = { once = true, loop = true, static = true }
local BERRY_COUNT = 64
local LIST_TILE_COUNT = 27

---@param value unknown
---@return boolean
local function isPositiveInteger(value)
  return type(value) == "number" and value % 1 == 0 and value > 0 and value < math.huge
end

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0 and value ~= math.huge and value ~= -math.huge
end

---@param record table<string, unknown>
---@param allowed table<string, boolean>
---@return boolean
local function hasExactKeys(record, allowed)
  local count = 0
  for key in pairs(record) do
    if not allowed[key] then
      return false
    end
    count = count + 1
  end
  local expected = 0
  for _ in pairs(allowed) do
    expected = expected + 1
  end
  return count == expected
end

---@param record unknown
---@param allowed table<string, boolean>
---@return boolean record is a table with exactly the allowed keys
local function isExactRecord(record, allowed)
  return type(record) == "table" and hasExactKeys(record, allowed)
end

---@param path unknown
---@return boolean
local function isFamilyPath(path)
  return type(path) == "string" and path:sub(1, #ASSET_DIR + 1) == ASSET_DIR .. "/" and path:find("..", 1, true) == nil
end

local VISUAL_KEYS = { image = true, width = true, height = true, offsetX = true, offsetY = true }
local FRAME_KEYS = { image = true, width = true, height = true, offsetX = true, offsetY = true, ticks = true }
local CLIP_KEYS = { frames = true, playback = true, loopFrom = true, totalTicks = true }

---@param visual unknown
---@return boolean
local function isVisual(visual)
  if not isExactRecord(visual, VISUAL_KEYS) then
    return false
  end
  local record = visual --[[@as table<string, unknown>]]
  return isFamilyPath(record.image)
    and isPositiveInteger(record.width)
    and isPositiveInteger(record.height)
    and isInteger(record.offsetX)
    and isInteger(record.offsetY)
end

---@param clip unknown
---@return boolean
local function isClip(clip)
  if not isExactRecord(clip, CLIP_KEYS) then
    return false
  end
  local record = clip --[[@as table<string, unknown>]]
  if not PLAYBACKS[record.playback] then
    return false
  end
  local frames = record.frames
  if type(frames) ~= "table" or not Validate.isArray(frames) or #frames == 0 then
    return false
  end
  if not isInteger(record.loopFrom) or record.loopFrom < 1 or record.loopFrom > #frames then
    return false
  end
  local totalTicks = 0
  for _, frame in ipairs(frames) do
    if not isExactRecord(frame, FRAME_KEYS) then
      return false
    end
    local entry = frame --[[@as table<string, unknown>]]
    if not isFamilyPath(entry.image) or not isPositiveInteger(entry.width) or not isPositiveInteger(entry.height) then
      return false
    end
    if not isInteger(entry.offsetX) or not isInteger(entry.offsetY) or not isPositiveInteger(entry.ticks) then
      return false
    end
    totalTicks = totalTicks + entry.ticks
  end
  return record.totalTicks == totalTicks and totalTicks > 0
end

---@param color unknown
---@return boolean
local function isColor(color)
  if not isExactRecord(color, { r = true, g = true, b = true }) then
    return false
  end
  local entry = color --[[@as table<string, unknown>]]
  for _, component in ipairs({ "r", "g", "b" }) do
    local value = entry[component]
    if type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > 255 then
      return false
    end
  end
  return true
end

---@param ink unknown
---@return boolean
local function isInk(ink)
  if not isExactRecord(ink, { foreground = true, shadow = true, background = true }) then
    return false
  end
  local record = ink --[[@as table<string, unknown>]]
  return isColor(record.foreground) and isColor(record.shadow) and isColor(record.background)
end

---@param token table<string, unknown>
---@return boolean
local function isSubstitutionToken(token)
  local control = token.control
  local args = token.args
  return type(control) == "number"
    and control % 1 == 0
    and control >= 0
    and control <= 0xFFFF
    and Validate.isArray(args)
    and type(args[1]) == "number"
    and args[1] % 1 == 0
end

---@param tokens unknown
---@return boolean
local function isMessageTokens(tokens)
  if type(tokens) ~= "table" or not Validate.isArray(tokens) or #tokens == 0 then
    return false
  end
  for _, token in ipairs(tokens) do
    if type(token) ~= "table" or type(token.kind) ~= "string" or token.kind == "" then
      return false
    end
    if token.kind == "substitution" and not isSubstitutionToken(token) then
      return false
    end
  end
  return true
end

-- The closed manifest contract: every background, clip, growth record,
-- plant binding, message role, list tile, and ink role resolves in its
-- exact shape. Anything missing, extra, or malformed fails validation
-- with the role named in the reason.
---@param manifest unknown
---@return boolean, string? reason
function BerryPotsCache.validateManifest(manifest)
  if type(manifest) ~= "table" then
    return false, "berry pots manifest is not a table"
  end
  local root = manifest --[[@as table<string, unknown>]]
  if root.schema ~= BerryPotsCache.SCHEMA then
    return false, "berry pots manifest carries the wrong schema"
  end
  if
    not hasExactKeys(root, {
      schema = true,
      versionId = true,
      backgrounds = true,
      growth = true,
      plants = true,
      common = true,
      messages = true,
      listMenu = true,
      textColors = true,
    })
  then
    return false, "berry pots manifest carries an unknown or missing role"
  end
  if root.versionId ~= "heartgold" and root.versionId ~= "soulsilver" then
    return false, "berry pots manifest carries no known version"
  end

  local backgrounds = root.backgrounds
  if type(backgrounds) ~= "table" or not hasExactKeys(backgrounds, { top = true, bottom = true }) then
    return false, "berry pots backgrounds are incomplete"
  end
  for _, role in ipairs({ "top", "bottom" }) do
    local visual = backgrounds[role]
    if not isVisual(visual) then
      return false, "berry pots background is malformed: " .. role
    end
    local record = visual --[[@as table<string, unknown>]]
    if record.width ~= 256 or record.height ~= 192 or record.offsetX ~= 0 or record.offsetY ~= 0 then
      return false, "berry pots background is not the native 256x192 pane at the origin: " .. role
    end
  end

  local growth = root.growth
  if type(growth) ~= "table" then
    return false, "berry pots growth map is missing"
  end
  local growthKeys = {}
  local growthCount = 0
  for key, record in pairs(growth) do
    growthCount = growthCount + 1
    if type(key) ~= "string" or key == "" then
      return false, "berry pots growth map carries a malformed berry key"
    end
    growthKeys[key] = true
    if not isExactRecord(record, { intervalMinutes = true, drainPerHour = true, yieldMultiplier = true }) then
      return false, "berry pots growth record is malformed: " .. key
    end
    local entry = record --[[@as table<string, unknown>]]
    if
      not isPositiveInteger(entry.intervalMinutes)
      or not isPositiveInteger(entry.drainPerHour)
      or not isPositiveInteger(entry.yieldMultiplier)
    then
      return false, "berry pots growth record carries a non-positive or fractional field: " .. key
    end
    -- The premises of the save bounds (yield health 5 x multiplier
    -- capped at 15; ripe timer interval x 6 capped at 8640 minutes)
    -- are enforced where the growth facts enter, not at capture.
    if entry.yieldMultiplier > 3 or entry.intervalMinutes > 1440 then
      return false, "berry pots growth record exceeds the save bounds: " .. key
    end
  end
  if growthCount ~= BERRY_COUNT then
    return false, "berry pots growth map does not carry exactly sixty-four berries"
  end

  local plants = root.plants
  if type(plants) ~= "table" then
    return false, "berry pots plant clips are missing"
  end
  local plantCount = 0
  for key, entryForKey in pairs(plants) do
    plantCount = plantCount + 1
    if type(key) ~= "string" or not growthKeys[key] then
      return false, "berry pots plant clips carry a berry outside the growth map: " .. tostring(key)
    end
    if type(entryForKey) ~= "table" or not hasExactKeys(entryForKey, PLANT_STAGES) then
      return false, "berry pots plant clips are incomplete: " .. key
    end
    for stage in pairs(PLANT_STAGES) do
      if not isClip(entryForKey[stage]) then
        return false, "berry pots plant clip is malformed: " .. key .. " " .. stage
      end
    end
  end
  if plantCount ~= BERRY_COUNT then
    return false, "berry pots plant clips do not cover exactly the growth berries"
  end

  local common = root.common
  if type(common) ~= "table" or not hasExactKeys(common, COMMON_CLIPS) then
    return false, "berry pots common clips are incomplete"
  end
  for role in pairs(COMMON_CLIPS) do
    if not isClip(common[role]) then
      return false, "berry pots common clip is malformed: " .. role
    end
  end

  local messages = root.messages
  if type(messages) ~= "table" or not hasExactKeys(messages, MESSAGE_ROLES) then
    return false, "berry pots messages are incomplete"
  end
  for role in pairs(MESSAGE_ROLES) do
    if not isMessageTokens(messages[role]) then
      return false, "berry pots message is malformed: " .. role
    end
  end

  local listMenu = root.listMenu
  if type(listMenu) ~= "table" or not hasExactKeys(listMenu, { tiles = true }) then
    return false, "berry pots list menu is incomplete"
  end
  local tiles = listMenu.tiles
  if type(tiles) ~= "table" or not Validate.isArray(tiles) or #tiles ~= LIST_TILE_COUNT then
    return false, "berry pots list menu does not carry exactly twenty-seven tiles"
  end
  for index, tile in ipairs(tiles) do
    if not isVisual(tile) then
      return false, "berry pots list tile is malformed: " .. index
    end
    local record = tile --[[@as table<string, unknown>]]
    if record.width ~= 8 or record.height ~= 8 or record.offsetX ~= 0 or record.offsetY ~= 0 then
      return false, "berry pots list tile is not a native 8x8 tile at the origin: " .. index
    end
  end

  local textColors = root.textColors
  if type(textColors) ~= "table" or not hasExactKeys(textColors, INK_ROLES) then
    return false, "berry pots text colors are incomplete"
  end
  for role in pairs(INK_ROLES) do
    if not isInk(textColors[role]) then
      return false, "berry pots text color is malformed: " .. role
    end
  end

  return true
end

---@param manifest unknown
---@return boolean, string? reason
function BerryPotsCache.isValidManifest(manifest)
  return BerryPotsCache.validateManifest(manifest)
end

local function provenanceMatches(provenance, expectedMarker)
  if type(provenance) ~= "table" then
    return false
  end
  for key in pairs(provenance) do
    if
      key ~= "cacheFormat"
      and key ~= "schema"
      and key ~= "versionRomSha1"
      and key ~= "source"
      and key ~= "dependencies"
      and key ~= "dependencyHash"
    then
      return false
    end
  end
  if
    provenance.cacheFormat ~= BerryPotsCache.FORMAT
    or provenance.schema ~= BerryPotsCache.SCHEMA
    or not Validate.isSha1Key(provenance.versionRomSha1)
    or not Validate.isSha1Key(provenance.dependencyHash)
    or type(provenance.source) ~= "table"
    or type(provenance.dependencies) ~= "table"
  then
    return false
  end
  return BerryPotsCache.marker(provenance.versionRomSha1, provenance.dependencyHash) == expectedMarker
end

---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function BerryPotsCache.isReady(cacheFs, expectedMarker)
  if type(expectedMarker) ~= "string" or cacheFs:read(BerryPotsCache.markerPath()) ~= expectedMarker then
    return false
  end
  local manifest = cacheFs:loadLua(BerryPotsCache.manifestPath())
  if type(manifest) ~= "table" or manifest.schema ~= BerryPotsCache.SCHEMA then
    return false
  end
  local provenance = cacheFs:loadLua(BerryPotsCache.provenancePath())
  local matches, result = pcall(provenanceMatches, provenance, expectedMarker)
  if not matches or not result then
    return false
  end
  local ok, paths = pcall(BerryPotsCache.referencedPaths, manifest)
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

-- Trusted runtime load: presence plus the current schema identity is
-- sufficient; whole-manifest validation stays with the producer writer.
---@param cacheFs CacheFs
---@return table<string, unknown>
function BerryPotsCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(BerryPotsCache.manifestPath())
  assert(type(manifest) == "table" and manifest.schema == BerryPotsCache.SCHEMA, "berry pots manifest is unavailable")
  return manifest
end

return BerryPotsCache
