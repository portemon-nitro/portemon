-- Pure party declaration and assembly for the ball, cursor, and button
-- sprite groups. Member selection and sequence lists follow the retail
-- party archive; assembly projects compact executor results into the
-- source-order sequence records the party manifest has always published.
-- No source is read or decoded here.

local PartyCache = require("libs.assets.src.PartyCache")
local PartySources = require("romdump.src.config.PartySources")
local UiAssets = require("romdump.src.build.recipes.UiAssets")

---@class PartyUiAssets
local PartyUiAssets = {}

local GROUPS = {
  {
    key = "balls",
    family = "party.ball.",
    stem = "ball",
    char = 2,
    palette = 8,
    cell = 1,
    anim = 0,
    sequences = { 0, 1 },
  },
  {
    key = "cursor",
    family = "party.cursor.",
    stem = "cursor",
    char = 7,
    palette = 8,
    cell = 6,
    anim = 5,
    sequences = { 0, 1, 2, 3 },
  },
  {
    key = "buttons",
    family = "party.button.",
    stem = "button",
    char = 11,
    palette = 8,
    cell = 10,
    anim = 9,
    sequences = { 0, 1, 2, 3 },
  },
}

local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

---@param versionId string active version selecting catalog archives
---@return table<string, unknown>[] dense frozen descriptor list
function PartyUiAssets.declare(versionId)
  assert(type(versionId) == "string" and #versionId > 0, "party recipe declaration requires a version")
  local alias = PartySources.archive.symbol
  local directory = PartyCache.assetDir()
  local descriptors = {}
  for _, group in ipairs(GROUPS) do
    for _, sequenceId in ipairs(group.sequences) do
      descriptors[#descriptors + 1] = UiAssets.animation(group.family .. sequenceId, {
        character = UiAssets.member(versionId, alias, group.char),
        palette = UiAssets.member(versionId, alias, group.palette),
        cells = UiAssets.member(versionId, alias, group.cell),
        animation = UiAssets.member(versionId, alias, group.anim),
      }, { sequenceId = sequenceId, paletteOverride = 0, mapping = 0 }, {
        kind = "id",
        directory = directory,
        prefix = group.stem .. "-" .. sequenceId .. "-",
        suffix = ".g4im",
        minDigits = 0,
      })
    end
  end
  return descriptors
end

local PLAYBACK_BY_MODE = { forward = "once", forward_loop = "loop", reverse = "once", reverse_loop = "loop" }

local function sequenceRecord(result, family, stem, directory)
  assert(type(result) == "table", family .. " projection is missing")
  local playback = PLAYBACK_BY_MODE[result.playMode]
  assert(playback ~= nil, family .. " projection carries an unsupported source play mode")
  assert(type(result.frames) == "table" and #result.frames > 0, family .. " projection frames are missing")
  assert(
    isInteger(result.loopStartFrameIdx) and result.loopStartFrameIdx >= 0 and result.loopStartFrameIdx < #result.frames,
    family .. " projection loop origin is outside the sequence"
  )
  local frames = {}
  for position, frame in ipairs(result.frames) do
    assert(type(frame) == "table", family .. " projection frame is malformed")
    local frameId = position - 1
    assert(frame.frameId == frameId, family .. " projection frames keep source order")
    assert(
      frame.path == directory .. "/" .. stem .. "-" .. frameId .. ".g4im",
      family .. " projection frame path does not match its declaration"
    )
    assert(isInteger(frame.width) and frame.width > 0, family .. " projection frame width is invalid")
    assert(isInteger(frame.height) and frame.height > 0, family .. " projection frame height is invalid")
    assert(isInteger(frame.duration) and frame.duration > 0, family .. " projection frame duration must be positive")
    assert(type(frame.origin) == "table", family .. " projection frame origin is missing")
    assert(isInteger(frame.origin.x) and isInteger(frame.origin.y), family .. " projection frame origin is invalid")
    local record = {
      image = frame.path,
      width = frame.width,
      height = frame.height,
      durationTicks = frame.duration,
    }
    if frame.origin.x ~= 0 or frame.origin.y ~= 0 then
      record.offset = { x = frame.origin.x, y = frame.origin.y }
    end
    frames[position] = record
  end
  if #frames == 1 then
    playback = "static"
  end
  return { frames = frames, loopFrom = result.loopStartFrameIdx + 1, playback = playback }
end

---@param results table<string, unknown> compact projections keyed by declared family name
---@return table<string, unknown> semantic manifest fragments
function PartyUiAssets.assemble(results)
  assert(type(results) == "table", "party assembly requires the compact result map")
  local directory = PartyCache.assetDir()
  local fragments = {}
  for _, group in ipairs(GROUPS) do
    local sequences = {}
    for position, sequenceId in ipairs(group.sequences) do
      local family = group.family .. sequenceId
      sequences[position] = sequenceRecord(results[family], family, group.stem .. "-" .. sequenceId, directory)
    end
    fragments[group.key] = { sequences = sequences }
  end
  return fragments
end

return PartyUiAssets
