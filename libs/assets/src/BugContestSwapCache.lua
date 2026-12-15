-- Paths, closed manifest validation, and readiness for the
-- independently published catch comparison presentation family.
-- Readiness verifies the persisted manifest against the one closed
-- role contract below, its provenance-derived marker, and every
-- referenced image before the artifact reads as available;
-- publication and runtime load consume the same validation so an
-- incomplete manifest can neither publish nor read as ready.

local Contract = require("libs.assets.src.DerivedAssetContract")
local Validate = require("libs.assets.src.Validate")

---@class BugContestSwapCache
local BugContestSwapCache = {}

BugContestSwapCache.FORMAT = Contract.bugContestSwap.cacheFormat
BugContestSwapCache.SCHEMA = Contract.bugContestSwap.schema

local DATA_DIR = "data/generated/bug-contest-swap"
local ASSET_DIR = "assets/generated/bug-contest-swap"

function BugContestSwapCache.dir()
  return DATA_DIR
end

function BugContestSwapCache.assetDir()
  return ASSET_DIR
end

function BugContestSwapCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

function BugContestSwapCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end

function BugContestSwapCache.markerPath()
  return DATA_DIR .. "/complete"
end

---@param versionRomSha1 string
---@param dependencyHash string
---@return string
function BugContestSwapCache.marker(versionRomSha1, dependencyHash)
  return string.format("%s:%s:%s", BugContestSwapCache.FORMAT, versionRomSha1, dependencyHash)
end

-- Every image path the manifest references, deduplicated and sorted. The
-- manifest has already passed producer validation; anything outside the
-- family asset root is malformed.
---@param manifest table<string, unknown>
---@return string[]
function BugContestSwapCache.paths(manifest)
  assert(type(manifest) == "table", "catch comparison paths require a manifest")
  local paths, seen = {}, {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    for key, child in pairs(value) do
      if key == "path" and type(child) == "string" then
        local prefix = ASSET_DIR .. "/"
        assert(child:sub(1, #prefix) == prefix, "catch comparison image path must be family-relative")
        assert(not child:find("..", 1, true), "catch comparison image path must not traverse its family")
        if not seen[child] then
          seen[child] = true
          paths[#paths + 1] = child
        end
      elseif type(child) == "table" then
        visit(child)
      end
    end
  end
  visit(manifest)
  table.sort(paths)
  return paths
end

local HP_ROLES = { "green", "yellow", "red" }
local PALETTE_ROLES = { "main", "panel", "panelMale", "panelFemale" }
-- The audible cue closure the runtime workflow plays, by source
-- sequence symbol: the acknowledgement cue and the prompt decision cue.
local REQUIRED_SEQUENCES = {
  "SEQ_SE_DP_SELECT",
  "SEQ_SE_DP_BUTTON9",
}

---@param value unknown
---@return boolean
local function isPositiveInteger(value)
  return type(value) == "number" and value % 1 == 0 and value > 0 and value < math.huge
end

---@param value unknown
---@return boolean
local function isRecord(value)
  if type(value) ~= "table" then
    return false
  end
  local record = value --[[@as table<string, unknown>]]
  local origin = record.origin
  return type(record.path) == "string"
    and record.path ~= ""
    and isPositiveInteger(record.width)
    and isPositiveInteger(record.height)
    and type(origin) == "table"
    and type((origin --[[@as table<string, unknown>]]).x) == "number"
    and (origin --[[@as table<string, unknown>]]).x % 1 == 0
    and type((origin --[[@as table<string, unknown>]]).y) == "number"
    and (origin --[[@as table<string, unknown>]]).y % 1 == 0
end

-- The canonical compiler path for one image role: roles are closed,
-- so a record naming another role's path (a same-size swap) fails
-- validation instead of silently mis-rendering.
---@param record table<string, unknown>
---@param stem string
---@return boolean
local function hasCanonicalPath(record, stem)
  return record.path == ASSET_DIR .. "/" .. stem .. ".g4im"
end

---@param value unknown
---@param stem string
---@return boolean
local function isScreenRecord(value, stem)
  if not isRecord(value) then
    return false
  end
  local typed = value --[[@as table<string, unknown>]]
  return typed.width == 256 and typed.height == 192 and hasCanonicalPath(typed, stem)
end

---@param sequence unknown
---@return boolean
local function isSequence(sequence)
  if type(sequence) ~= "table" then
    return false
  end
  local seq = sequence --[[@as table<string, unknown>]]
  if type(seq.playMode) ~= "string" or seq.playMode == "" then
    return false
  end
  if type(seq.loopStartFrameIdx) ~= "number" or seq.loopStartFrameIdx % 1 ~= 0 or seq.loopStartFrameIdx < 0 then
    return false
  end
  local frames = seq.frames
  if type(frames) ~= "table" or #frames < 1 or seq.loopStartFrameIdx >= #frames then
    return false
  end
  for _, frame in ipairs(frames) do
    local entry = frame --[[@as table<string, unknown>]]
    if not isRecord(frame) or not isPositiveInteger(entry.duration) then
      return false
    end
  end
  return true
end

---@param sequence unknown
---@param frameCount integer
---@param duration integer
---@param stem string
---@return boolean
local function isCanonicalSequence(sequence, frameCount, duration, stem)
  if not isSequence(sequence) then
    return false
  end
  local frames = (sequence --[[@as table<string, unknown>]]).frames --[[@as table<integer, unknown>]]
  if #frames ~= frameCount then
    return false
  end
  for index, frame in ipairs(frames) do
    local typed = frame --[[@as table<string, unknown>]]
    if typed.duration ~= duration or not hasCanonicalPath(typed, stem .. "-" .. (index - 1)) then
      return false
    end
  end
  return true
end

---@param color unknown
---@return boolean
local function isColor(color)
  if type(color) ~= "table" then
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

-- The closed manifest contract: every mandatory screen, animation,
-- health-bar tile, message, palette, and audio role
-- resolves with positive dimensions and durations. Anything missing
-- or malformed fails validation with the role named in the reason.
---@param manifest unknown
---@return boolean, string? reason
function BugContestSwapCache.validateManifest(manifest)
  if type(manifest) ~= "table" then
    return false, "catch comparison manifest is not a table"
  end
  local root = manifest --[[@as table<string, unknown>]]
  if root.schema ~= BugContestSwapCache.SCHEMA then
    return false, "catch comparison manifest carries the wrong schema"
  end
  for key in pairs(root) do
    if
      key ~= "schema"
      and key ~= "versionId"
      and key ~= "screens"
      and key ~= "animations"
      and key ~= "hpBar"
      and key ~= "numberGlyphs"
      and key ~= "messages"
      and key ~= "palette"
      and key ~= "audio"
    then
      return false, "catch comparison manifest carries an unknown role: " .. tostring(key)
    end
  end
  if root.versionId ~= "heartgold" and root.versionId ~= "soulsilver" then
    return false, "catch comparison manifest carries no known version"
  end
  local screens = root.screens
  if type(screens) ~= "table" then
    return false, "catch comparison manifest carries no screens"
  end
  for _, role in ipairs({ "main", "sub" }) do
    if not isScreenRecord(screens[role], "screen-" .. role) then
      return false, "catch comparison screen role is incomplete: " .. role
    end
  end
  local animations = root.animations
  if type(animations) ~= "table" then
    return false, "catch comparison animations are missing"
  end
  if not isCanonicalSequence(animations.panel, 1, 4, "panel-0") then
    return false, "catch comparison panel sequence is incomplete"
  end
  if not isCanonicalSequence(animations.cursor, 3, 8, "cursor-1") then
    return false, "catch comparison cursor sequence is incomplete"
  end
  local hpBar = root.hpBar
  if type(hpBar) ~= "table" then
    return false, "catch comparison health-bar tiles are missing"
  end
  for _, role in ipairs(HP_ROLES) do
    local family = hpBar[role]
    if type(family) ~= "table" or type(family.tiles) ~= "table" then
      return false, "catch comparison health-bar role is incomplete: " .. role
    end
    local tiles = family.tiles --[[@as table<integer, unknown>]]
    for fill = 0, 8 do
      local tile = tiles[fill]
      if not isRecord(tile) then
        return false, "catch comparison health-bar tile is missing: " .. role .. " " .. fill
      end
      local typed = tile --[[@as table<string, unknown>]]
      if typed.width ~= 8 or typed.height ~= 8 or not hasCanonicalPath(typed, "hp-" .. role .. "-" .. fill) then
        return false, "catch comparison health-bar tile is malformed: " .. role .. " " .. fill
      end
    end
  end
  local numberGlyphs = root.numberGlyphs
  if type(numberGlyphs) ~= "table" then
    return false, "catch comparison number glyphs are missing"
  end
  local glyphs = numberGlyphs --[[@as table<string, unknown>]]
  if glyphs.advance ~= 8 or glyphs.height ~= 8 or type(glyphs.digits) ~= "table" then
    return false, "catch comparison number glyphs are malformed"
  end
  local digits = glyphs.digits --[[@as table<integer, unknown>]]
  if #digits ~= 10 then
    return false, "catch comparison number glyphs are incomplete"
  end
  for digit = 0, 9 do
    local record = digits[digit + 1]
    if not isRecord(record) then
      return false, "catch comparison digit glyph is missing: " .. digit
    end
    local typed = record --[[@as table<string, unknown>]]
    if typed.width ~= 8 or typed.height ~= 8 or not hasCanonicalPath(typed, "digit-" .. digit) then
      return false, "catch comparison digit glyph is malformed: " .. digit
    end
  end
  local slash = glyphs.slash
  if not isRecord(slash) then
    return false, "catch comparison slash glyph is missing"
  end
  local slashRecord = slash --[[@as table<string, unknown>]]
  if slashRecord.width ~= 8 or slashRecord.height ~= 8 or not hasCanonicalPath(slashRecord, "slash") then
    return false, "catch comparison slash glyph is malformed"
  end
  local level = glyphs.level
  if not isRecord(level) then
    return false, "catch comparison level glyph is missing"
  end
  local levelRecord = level --[[@as table<string, unknown>]]
  if levelRecord.width ~= 16 or levelRecord.height ~= 8 or not hasCanonicalPath(levelRecord, "level") then
    return false, "catch comparison level glyph is malformed"
  end
  local messages = root.messages
  if type(messages) ~= "table" then
    return false, "catch comparison messages are missing"
  end
  for messageId = 0, 7 do
    local tokens = messages[messageId]
    if type(tokens) ~= "table" or #tokens < 1 then
      return false, "catch comparison message is missing: " .. messageId
    end
    local typed = tokens --[[@as table<integer, unknown>]]
    local last = typed[#tokens]
    if
      type(last) ~= "table" or (last --[[@as table<string, unknown>]]).kind ~= "eos"
    then
      return false, "catch comparison message is unterminated: " .. messageId
    end
  end
  local palette = root.palette
  if type(palette) ~= "table" then
    return false, "catch comparison palette roles are missing"
  end
  for _, role in ipairs(PALETTE_ROLES) do
    local entry = palette[role]
    if type(entry) ~= "table" then
      return false, "catch comparison palette role is missing: " .. role
    end
    local typed = entry --[[@as table<string, unknown>]]
    if not isColor(typed.foreground) or not isColor(typed.shadow) or not isColor(typed.background) then
      return false, "catch comparison palette role is incomplete: " .. role
    end
  end
  local audio = root.audio
  if type(audio) ~= "table" or type(audio.sequences) ~= "table" then
    return false, "catch comparison audio sequences are missing"
  end
  local provided = {}
  for _, sequence in ipairs(audio.sequences) do
    if type(sequence) ~= "string" or sequence == "" then
      return false, "catch comparison audio sequence entry is malformed"
    end
    provided[sequence] = true
  end
  for _, sequence in ipairs(REQUIRED_SEQUENCES) do
    if not provided[sequence] then
      return false, "catch comparison audio sequence is missing: " .. sequence
    end
  end
  return true
end

---@param provenance unknown
---@param expectedMarker string
---@return boolean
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
    provenance.cacheFormat ~= BugContestSwapCache.FORMAT
    or provenance.schema ~= BugContestSwapCache.SCHEMA
    or not Validate.isSha1Key(provenance.versionRomSha1)
    or not Validate.isSha1Key(provenance.dependencyHash)
    or type(provenance.source) ~= "table"
    or type(provenance.dependencies) ~= "table"
  then
    return false
  end
  return BugContestSwapCache.marker(provenance.versionRomSha1, provenance.dependencyHash) == expectedMarker
end

---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function BugContestSwapCache.isReady(cacheFs, expectedMarker)
  if type(expectedMarker) ~= "string" or expectedMarker == "" then
    return false
  end
  if cacheFs:read(BugContestSwapCache.markerPath()) ~= expectedMarker then
    return false
  end
  local manifest = cacheFs:loadLua(BugContestSwapCache.manifestPath())
  local complete = BugContestSwapCache.validateManifest(manifest)
  if not complete then
    return false
  end
  local provenance = cacheFs:loadLua(BugContestSwapCache.provenancePath())
  local matches, result = pcall(provenanceMatches, provenance, expectedMarker)
  if not matches or not result then
    return false
  end
  local ok, paths = pcall(BugContestSwapCache.paths, manifest)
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

-- Runtime load through the one closed contract: an incomplete
-- manifest fails here with the missing role named, never as a
-- half-usable bundle downstream.
---@param cacheFs CacheFs
---@return table<string, unknown>
function BugContestSwapCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(BugContestSwapCache.manifestPath())
  local complete, reason = BugContestSwapCache.validateManifest(manifest)
  assert(complete, reason or "catch comparison manifest is unavailable")
  return manifest --[[@as table<string, unknown>]]
end

return BugContestSwapCache
