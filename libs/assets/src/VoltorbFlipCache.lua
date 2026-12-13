-- Paths, closed manifest validation, and readiness for the
-- independently published Voltorb Flip presentation family. Readiness
-- verifies the persisted manifest against the one closed role contract
-- below, its provenance-derived marker, and every referenced image
-- before the artifact reads as available; publication and runtime load
-- consume the same validation so an incomplete manifest can neither
-- publish nor read as ready.

local Contract = require("libs.assets.src.DerivedAssetContract")
local Validate = require("libs.assets.src.Validate")

---@class VoltorbFlipCache
local VoltorbFlipCache = {}

VoltorbFlipCache.FORMAT = Contract.voltorbFlip.cacheFormat
VoltorbFlipCache.SCHEMA = Contract.voltorbFlip.schema

local DATA_DIR = "data/generated/voltorb-flip"
local ASSET_DIR = "assets/generated/voltorb-flip"

function VoltorbFlipCache.dir()
  return DATA_DIR
end

function VoltorbFlipCache.assetDir()
  return ASSET_DIR
end

function VoltorbFlipCache.manifestPath()
  return DATA_DIR .. "/manifest.lua"
end

function VoltorbFlipCache.provenancePath()
  return DATA_DIR .. "/provenance.lua"
end

function VoltorbFlipCache.markerPath()
  return DATA_DIR .. "/complete"
end

---@param versionRomSha1 string
---@param dependencyHash string
---@return string
function VoltorbFlipCache.marker(versionRomSha1, dependencyHash)
  return string.format("%s:%s:%s", VoltorbFlipCache.FORMAT, versionRomSha1, dependencyHash)
end

-- Every image path the manifest references, deduplicated and sorted. The
-- manifest has already passed producer validation; anything outside the
-- family asset root is malformed.
---@param manifest table<string, unknown>
---@return string[]
function VoltorbFlipCache.paths(manifest)
  assert(type(manifest) == "table", "voltorb flip paths require a manifest")
  local paths, seen = {}, {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    for key, child in pairs(value) do
      if (key == "path" or key == "image") and type(child) == "string" then
        local prefix = ASSET_DIR .. "/"
        assert(child:sub(1, #prefix) == prefix, "voltorb flip image path must be family-relative")
        assert(not child:find("..", 1, true), "voltorb flip image path must not traverse its family")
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

local SCREEN_ROLES = { "board", "coins", "hint", "howToPlay", "memoTutorial" }
local MEMO_FLAGS = { "voltorb", "one", "two", "three" }
local PALETTE_ROLES = { "main", "subLabel", "title", "boardLabel", "listNormal", "listSelected" }
-- The shared touchscreen list-menu frame tiles are the source strip
-- tiles 0..26 (the retail character offset 31 is a destination VRAM
-- base, never a source index).
local LIST_TILE_FIRST, LIST_TILE_LAST = 0, 26
local CURSOR_BANKS = { 2, 4 }
local CURSOR_SEQUENCES = { 4, 7, 18, 23, 24 }
-- The audible cue closure the runtime workflow plays, by source
-- sequence symbol: effect cues plus the three fanfares whose playback
-- completion gates workflow advancement.
local REQUIRED_SEQUENCES = {
  "SEQ_SE_GS_SLOT01",
  "SEQ_SE_GS_SLOT02",
  "SEQ_SE_GS_SLOT03",
  "SEQ_SE_DP_BOX03",
  "SEQ_SE_DP_SELECT",
  "SEQ_SE_DP_DECIDE",
  "SEQ_ME_CARDGAME1",
  "SEQ_SE_GS_PANERU_MEKURUMAE",
  "SEQ_SE_GS_PANERU_MEKURU",
  "SEQ_SE_GS_COIN_HAZURE",
  "SEQ_ME_CARDGAME2",
  "SEQ_ME_MUSHITORI3",
  "SEQ_SE_GS_COIN_PAYOUT_ONE",
  "SEQ_SE_GS_COIN_PAYOUT_LAST",
  "SEQ_SE_GS_OKOZUKAI",
  "SEQ_SE_DP_BUTTON3",
  "SEQ_SE_DP_CARD2",
  "SEQ_SE_DP_BOX01",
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

-- The closed manifest contract: every mandatory screen, card, memo,
-- digit, animation, message, palette, and audio role resolves with
-- positive dimensions and durations. Anything missing or malformed
-- fails validation with the role named in the reason.
---@param manifest unknown
---@return boolean, string? reason
function VoltorbFlipCache.validateManifest(manifest)
  if type(manifest) ~= "table" then
    return false, "voltorb flip manifest is not a table"
  end
  local root = manifest --[[@as table<string, unknown>]]
  if root.schema ~= VoltorbFlipCache.SCHEMA then
    return false, "voltorb flip manifest carries the wrong schema"
  end
  for key in pairs(root) do
    if
      key ~= "schema"
      and key ~= "versionId"
      and key ~= "screens"
      and key ~= "cards"
      and key ~= "memo"
      and key ~= "list"
      and key ~= "hint"
      and key ~= "coinDigits"
      and key ~= "animations"
      and key ~= "messages"
      and key ~= "palette"
      and key ~= "audio"
    then
      return false, "voltorb flip manifest carries an unknown role: " .. tostring(key)
    end
  end
  if root.versionId ~= "heartgold" and root.versionId ~= "soulsilver" then
    return false, "voltorb flip manifest carries no known version"
  end
  local screens = root.screens
  if type(screens) ~= "table" then
    return false, "voltorb flip manifest carries no screens"
  end
  for _, role in ipairs(SCREEN_ROLES) do
    local record = screens[role]
    if not isRecord(record) then
      return false, "voltorb flip screen role is missing: " .. role
    end
    local typed = record --[[@as table<string, unknown>]]
    if typed.width ~= 256 or typed.height ~= 192 then
      return false, "voltorb flip screen role is not the visible 256x192: " .. role
    end
    if not hasCanonicalPath(typed, "screen-" .. role) then
      return false, "voltorb flip screen role carries the wrong path: " .. role
    end
  end
  local cards = root.cards
  if type(cards) ~= "table" then
    return false, "voltorb flip manifest carries no cards"
  end
  local shared = cards.shared
  if type(shared) ~= "table" then
    return false, "voltorb flip shared cards are missing"
  end
  for _, role in ipairs({ "back", "edge", "backAngle" }) do
    if not isRecord(shared[role]) then
      return false, "voltorb flip shared card role is missing: " .. role
    end
    local typed = shared[role] --[[@as table<string, unknown>]]
    if typed.width ~= 24 or typed.height ~= 24 then
      return false, "voltorb flip shared card role is not 24x24: " .. role
    end
    local stem = role == "backAngle" and "card-back-angle" or "card-" .. role
    if not hasCanonicalPath(typed, stem) then
      return false, "voltorb flip shared card role carries the wrong path: " .. role
    end
  end
  local faces = cards.faces
  if type(faces) ~= "table" then
    return false, "voltorb flip card faces are missing"
  end
  for face = 0, 3 do
    local entry = faces[face]
    if type(entry) ~= "table" then
      return false, "voltorb flip card face is missing: " .. face
    end
    local typed = entry --[[@as table<string, unknown>]]
    if not isRecord(typed.angle) or not isRecord(typed.front) then
      return false, "voltorb flip card face art is incomplete: " .. face
    end
    local angle = typed.angle --[[@as table<string, unknown>]]
    local front = typed.front --[[@as table<string, unknown>]]
    if angle.width ~= 24 or angle.height ~= 24 or front.width ~= 24 or front.height ~= 24 then
      return false, "voltorb flip card face art is not 24x24: " .. face
    end
    if
      not hasCanonicalPath(angle, "card-face-" .. face .. "-angle")
      or not hasCanonicalPath(front, "card-face-" .. face .. "-front")
    then
      return false, "voltorb flip card face art carries the wrong path: " .. face
    end
  end
  local memo = root.memo
  if type(memo) ~= "table" then
    return false, "voltorb flip memo marks are missing"
  end
  for _, flag in ipairs(MEMO_FLAGS) do
    if not isRecord(memo[flag]) then
      return false, "voltorb flip memo mark is missing: " .. flag
    end
    local typed = memo[flag] --[[@as table<string, unknown>]]
    if typed.width ~= 8 or typed.height ~= 8 then
      return false, "voltorb flip memo mark is not 8x8: " .. flag
    end
    if not hasCanonicalPath(typed, "memo-" .. flag) then
      return false, "voltorb flip memo mark carries the wrong path: " .. flag
    end
  end
  local hint = root.hint
  if type(hint) ~= "table" or type(hint.pointsDigits) ~= "table" or type(hint.voltorbDigits) ~= "table" then
    return false, "voltorb flip hint digits are missing"
  end
  for digit = 0, 9 do
    if not isRecord(hint.pointsDigits[digit]) then
      return false, "voltorb flip hint points digit is missing: " .. digit
    end
    local typed = hint.pointsDigits[digit] --[[@as table<string, unknown>]]
    if typed.width ~= 8 or typed.height ~= 8 then
      return false, "voltorb flip hint points digit is not 8x8: " .. digit
    end
    if not hasCanonicalPath(typed, "hint-points-" .. digit) then
      return false, "voltorb flip hint points digit carries the wrong path: " .. digit
    end
  end
  for digit = 0, 5 do
    if not isRecord(hint.voltorbDigits[digit]) then
      return false, "voltorb flip hint voltorb digit is missing: " .. digit
    end
    local typed = hint.voltorbDigits[digit] --[[@as table<string, unknown>]]
    if typed.width ~= 8 or typed.height ~= 16 then
      return false, "voltorb flip hint voltorb digit is not 8x16: " .. digit
    end
    if not hasCanonicalPath(typed, "hint-voltorb-" .. digit) then
      return false, "voltorb flip hint voltorb digit carries the wrong path: " .. digit
    end
  end
  local list = root.list
  if type(list) ~= "table" or type(list.tiles) ~= "table" then
    return false, "voltorb flip list-menu frame tiles are missing"
  end
  for tileId = LIST_TILE_FIRST, LIST_TILE_LAST do
    local record = list.tiles[tileId]
    if not isRecord(record) then
      return false, "voltorb flip list-menu tile is missing: " .. tileId
    end
    local typed = record --[[@as table<string, unknown>]]
    if typed.width ~= 8 or typed.height ~= 8 then
      return false, "voltorb flip list-menu tile is not 8x8: " .. tileId
    end
    if not hasCanonicalPath(typed, "list-tile-" .. tileId) then
      return false, "voltorb flip list-menu tile carries the wrong path: " .. tileId
    end
  end
  local coinDigits = root.coinDigits
  if type(coinDigits) ~= "table" then
    return false, "voltorb flip coin digits are missing"
  end
  for digit = 0, 9 do
    if not isRecord(coinDigits[digit]) then
      return false, "voltorb flip coin digit is missing: " .. digit
    end
    local typed = coinDigits[digit] --[[@as table<string, unknown>]]
    if typed.width ~= 16 or typed.height ~= 32 then
      return false, "voltorb flip coin digit is not 16x32: " .. digit
    end
    if not hasCanonicalPath(typed, "coin-digit-" .. digit) then
      return false, "voltorb flip coin digit carries the wrong path: " .. digit
    end
  end
  local animations = root.animations
  if type(animations) ~= "table" or type(animations.main) ~= "table" then
    return false, "voltorb flip animations are missing"
  end
  for sequenceId = 0, 24 do
    if not isSequence(animations.main[sequenceId]) then
      return false, "voltorb flip main sequence is incomplete: " .. sequenceId
    end
  end
  if type(animations.cursor) ~= "table" then
    return false, "voltorb flip cursor animations are missing"
  end
  for _, bank in ipairs(CURSOR_BANKS) do
    local byBank = animations.cursor[bank]
    if type(byBank) ~= "table" then
      return false, "voltorb flip cursor bank is missing: " .. bank
    end
    for _, sequenceId in ipairs(CURSOR_SEQUENCES) do
      if not isSequence(byBank[sequenceId]) then
        return false, "voltorb flip cursor sequence is incomplete: " .. bank .. "." .. sequenceId
      end
    end
  end
  if type(animations.sub) ~= "table" or not isSequence(animations.sub[0]) then
    return false, "voltorb flip sub sequence is incomplete"
  end
  local messages = root.messages
  if type(messages) ~= "table" then
    return false, "voltorb flip messages are missing"
  end
  for messageId = 0, 43 do
    local tokens = messages[messageId]
    if type(tokens) ~= "table" or #tokens < 1 then
      return false, "voltorb flip message is missing: " .. messageId
    end
    local typed = tokens --[[@as table<integer, unknown>]]
    local last = typed[#tokens]
    if
      type(last) ~= "table" or (last --[[@as table<string, unknown>]]).kind ~= "eos"
    then
      return false, "voltorb flip message is unterminated: " .. messageId
    end
  end
  local palette = root.palette
  if type(palette) ~= "table" then
    return false, "voltorb flip palette roles are missing"
  end
  for _, role in ipairs(PALETTE_ROLES) do
    local entry = palette[role]
    if type(entry) ~= "table" then
      return false, "voltorb flip palette role is missing: " .. role
    end
    local typed = entry --[[@as table<string, unknown>]]
    if not isColor(typed.foreground) or not isColor(typed.shadow) or not isColor(typed.background) then
      return false, "voltorb flip palette role is incomplete: " .. role
    end
  end
  local audio = root.audio
  if type(audio) ~= "table" or type(audio.sequences) ~= "table" then
    return false, "voltorb flip audio sequences are missing"
  end
  local provided = {}
  for _, sequence in ipairs(audio.sequences) do
    if type(sequence) ~= "string" or sequence == "" then
      return false, "voltorb flip audio sequence entry is malformed"
    end
    provided[sequence] = true
  end
  for _, sequence in ipairs(REQUIRED_SEQUENCES) do
    if not provided[sequence] then
      return false, "voltorb flip audio sequence is missing: " .. sequence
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
    provenance.cacheFormat ~= VoltorbFlipCache.FORMAT
    or provenance.schema ~= VoltorbFlipCache.SCHEMA
    or not Validate.isSha1Key(provenance.versionRomSha1)
    or not Validate.isSha1Key(provenance.dependencyHash)
    or type(provenance.source) ~= "table"
    or type(provenance.dependencies) ~= "table"
  then
    return false
  end
  return VoltorbFlipCache.marker(provenance.versionRomSha1, provenance.dependencyHash) == expectedMarker
end

---@param cacheFs CacheFs
---@param expectedMarker string
---@return boolean
function VoltorbFlipCache.isReady(cacheFs, expectedMarker)
  if type(expectedMarker) ~= "string" or expectedMarker == "" then
    return false
  end
  if cacheFs:read(VoltorbFlipCache.markerPath()) ~= expectedMarker then
    return false
  end
  local manifest = cacheFs:loadLua(VoltorbFlipCache.manifestPath())
  local complete = VoltorbFlipCache.validateManifest(manifest)
  if not complete then
    return false
  end
  local provenance = cacheFs:loadLua(VoltorbFlipCache.provenancePath())
  local matches, result = pcall(provenanceMatches, provenance, expectedMarker)
  if not matches or not result then
    return false
  end
  local ok, paths = pcall(VoltorbFlipCache.paths, manifest)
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
function VoltorbFlipCache.loadManifest(cacheFs)
  local manifest = cacheFs:loadLua(VoltorbFlipCache.manifestPath())
  local complete, reason = VoltorbFlipCache.validateManifest(manifest)
  assert(complete, reason or "voltorb flip manifest is unavailable")
  return manifest --[[@as table<string, unknown>]]
end

return VoltorbFlipCache
