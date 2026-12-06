-- Selects which compiled atlas frame a field actor displays, from its facing,
-- its pose name, and the fixed simulation tick.
--
-- The original timeline advances an actor's animation clock one frame per field
-- update while it walks and never advances it while it stands, so a pose is a
-- list of (frame, ticks) pairs walked by a tick counter rather than a uniform
-- frame length. Frame indices are 1-based into the visual's `frames` list, which
-- is also the atlas strip order. Pure domain module: no love dependency.

local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")

local FieldActorPose = {}

-- Bounded per-pose timeline lookup built by prepare(): a dense frame-per-tick
-- table for short timelines, a compact cumulative-end array for longer ones,
-- or an invalid marker when the compiled pose cannot be indexed.
---@class FieldActorPose.Lookup
---@field total integer? tick count the timeline wraps or clamps against
---@field loop boolean? true when the timeline wraps on its total duration
---@field dense FieldActorCache.PoseSegment[]? frame per tick position for short timelines
---@field ends integer[]? cumulative end ticks per frame for longer timelines
---@field records FieldActorCache.PoseSegment[]? frames indexed by the cumulative ends
---@field invalid boolean? true when the compiled pose cannot be indexed

-- Walk the pose's per-frame durations. A looping pose wraps on its total
-- duration; a one-shot pose holds its last frame. Poses arrive compiled:
-- the frame list, durations, and total are trusted and read directly.
local function linearSampleAt(pose, tick)
  local total = pose.durationTicks
  local position = pose.loop and (tick % total) or math.min(tick, total - 1)
  for _, frame in ipairs(pose.frames) do
    if position < frame.ticks then
      return frame
    end
    position = position - frame.ticks
  end
  return pose.frames[#pose.frames]
end

---@param pose FieldActorCache.Pose compiled pose with `frames`, `durationTicks` and `loop`
---@param total integer validated total tick count
---@return FieldActorPose.Lookup compact cumulative-end lookup sharing the pose frames
local function buildEndsLookup(pose, total)
  local ends, cumulative = {}, 0
  for index, frame in ipairs(pose.frames) do
    cumulative = cumulative + frame.ticks
    ends[index] = cumulative
  end
  return { total = total, loop = pose.loop, ends = ends, records = pose.frames }
end

---@param pose FieldActorCache.Pose compiled pose with `frames`, `durationTicks` and `loop`
---@param denseBudget integer remaining dense positions for the visual
---@return FieldActorPose.Lookup the bounded index for the pose, or an invalid marker
local function buildPoseLookup(pose, denseBudget)
  if type(pose.frames) ~= "table" or type(pose.durationTicks) ~= "number" then
    return { invalid = true }
  end
  local total = pose.durationTicks
  if total ~= total or total == math.huge or total == math.huge * -1 or total <= 0 or total ~= math.floor(total) then
    return { invalid = true }
  end
  for _, frame in ipairs(pose.frames) do
    if type(frame) ~= "table" or type(frame.ticks) ~= "number" then
      return { invalid = true }
    end
  end
  -- Over-budget poses never construct the dense array: the admitted
  -- duration and remaining budget already determine the representation.
  if total > 65536 or total > denseBudget then
    return buildEndsLookup(pose, total)
  end
  local dense = {}
  for _, frame in ipairs(pose.frames) do
    local ticks = frame.ticks
    if ticks ~= math.floor(ticks) or ticks < 0 then
      return buildEndsLookup(pose, total)
    end
    for _ = 1, ticks do
      dense[#dense + 1] = frame
    end
  end
  if #dense ~= total then
    return buildEndsLookup(pose, total)
  end
  return { total = total, loop = pose.loop, dense = dense }
end

-- Resident timeline index for one visual definition. Maps each distinct pose
-- table to a bounded lookup; the source definition is only read, never
-- mutated. At most 65536 dense positions are retained per visual across all
-- distinct poses; a pose that does not fit the remaining budget (or is
-- longer than the limit on its own) uses a compact cumulative-end array
-- with binary search. Identical pose tables share one prepared lookup.
---@param visualDef FieldActorCache.Visual compiled actor visual with `directions` and `gestures`
---@return table<FieldActorCache.Pose, FieldActorPose.Lookup> map from pose table to its lookup
function FieldActorPose.prepare(visualDef)
  assert(type(visualDef) == "table", "pose preparation needs a visual definition")
  local map = {}
  local denseBudget = 65536
  local function addPose(pose)
    if type(pose) ~= "table" or map[pose] ~= nil then
      return
    end
    local lookup = buildPoseLookup(pose, denseBudget)
    if lookup.dense ~= nil then
      denseBudget = denseBudget - #lookup.dense
    end
    map[pose] = lookup
  end
  if type(visualDef.directions) == "table" then
    local dirKeys = {}
    for key in pairs(visualDef.directions) do
      dirKeys[#dirKeys + 1] = key
    end
    table.sort(dirKeys, function(a, b)
      return tostring(a) < tostring(b)
    end)
    for _, dirKey in ipairs(dirKeys) do
      local set = visualDef.directions[dirKey]
      if type(set) == "table" then
        local poseKeys = {}
        for key in pairs(set) do
          poseKeys[#poseKeys + 1] = key
        end
        table.sort(poseKeys, function(a, b)
          return tostring(a) < tostring(b)
        end)
        for _, poseKey in ipairs(poseKeys) do
          local pose = set[poseKey]
          if type(pose) == "table" and pose.frames ~= nil then
            addPose(pose)
          end
        end
      end
    end
  end
  if type(visualDef.gestures) == "table" then
    local gestureKeys = {}
    for key in pairs(visualDef.gestures) do
      gestureKeys[#gestureKeys + 1] = key
    end
    table.sort(gestureKeys, function(a, b)
      return tostring(a) < tostring(b)
    end)
    for _, gestureKey in ipairs(gestureKeys) do
      local record = visualDef.gestures[gestureKey]
      if type(record) == "table" and type(record.pose) == "table" then
        addPose(record.pose)
      end
    end
  end
  return map
end

---@param pose FieldActorCache.Pose
---@param prepared FieldActorPose.Lookup? resolved per-pose lookup; whole-map inputs normalize through the pose index
---@return unknown the matching lookup, or nil when the input carries none
local function resolveLookup(pose, prepared)
  if type(prepared) ~= "table" then
    return nil
  end
  local byPose = prepared[pose]
  if byPose ~= nil then
    return byPose
  end
  if prepared.dense ~= nil or prepared.ends ~= nil or prepared.invalid ~= nil then
    return prepared
  end
  return nil
end

function FieldActorPose.sampleAt(pose, tick, prepared)
  local lookup = resolveLookup(pose, prepared)
  if lookup == nil or lookup.invalid then
    return linearSampleAt(pose, tick)
  end
  if type(tick) ~= "number" or tick ~= tick or tick == math.huge or tick == -math.huge then
    return linearSampleAt(pose, tick)
  end
  if tick < 0 or tick ~= math.floor(tick) then
    return linearSampleAt(pose, tick)
  end
  local total = lookup.total
  local position
  if lookup.loop then
    position = tick % total
  elseif tick >= total then
    position = total - 1
  else
    position = tick
  end
  if lookup.dense ~= nil then
    return lookup.dense[position + 1] or pose.frames[#pose.frames]
  end
  local ends, records = lookup.ends, lookup.records
  local low, high = 1, #ends
  while low < high do
    local mid = math.floor((low + high) / 2)
    if position < ends[mid] then
      high = mid
    else
      low = mid + 1
    end
  end
  return records[low] or records[#records]
end

function FieldActorPose.frameIndexAt(pose, tick, prepared)
  return FieldActorPose.sampleAt(pose, tick, prepared).frameIndex
end

-- Resolve the pose set for a facing. `poseName` is "idle", "walk", or
-- "run"; an actor class whose compiled definition lacks the requested clip
-- falls back to its verified idle pose and reports that it did, so the
-- caller can warn once. A missing run clip first tries the walk clip -- the
-- pre-run-cache behavior -- before falling back to idle. Facings resolve
-- through the compiled direction sets directly: a declared extra direction
-- samples, while a missing set raises.
function FieldActorPose.select(visualDef, facing, poseName)
  local set = visualDef.directions[facing]
  if not set then
    Errors.raise(
      FieldErrors.ACTOR_POSE_DIRECTION_MISSING,
      "sprite " .. tostring(visualDef.spriteId) .. " has no " .. facing .. " pose set",
      { spriteId = visualDef.spriteId, facing = facing }
    )
  end
  local pose = set[poseName]
  if pose then
    return pose, false
  end
  if poseName == "run" and set.walk then
    return set.walk, true
  end
  if not set.idle then
    Errors.raise(
      FieldErrors.ACTOR_POSE_MISSING,
      "sprite " .. tostring(visualDef.spriteId) .. " has no " .. tostring(poseName) .. " or idle pose facing " .. facing,
      { spriteId = visualDef.spriteId, facing = facing, pose = poseName }
    )
  end
  return set.idle, true
end

-- The frame a facing/pose/tick triple displays, plus whether idle was
-- substituted for a missing clip.
function FieldActorPose.frameIndex(visualDef, facing, poseName, tick, prepared)
  local pose, fellBack = FieldActorPose.select(visualDef, facing, poseName)
  return FieldActorPose.frameIndexAt(pose, tick, prepared), fellBack
end

function FieldActorPose.gestureFrameIndex(visualDef, gestureName, tick, prepared)
  local record = visualDef.gestures[gestureName]
  if not record or type(record.pose) ~= "table" then
    Errors.raise(
      FieldErrors.ACTOR_POSE_MISSING,
      "sprite " .. tostring(visualDef.spriteId) .. " has no " .. tostring(gestureName) .. " gesture pose",
      { spriteId = visualDef.spriteId, gesture = gestureName, pose = gestureName }
    )
  end
  return FieldActorPose.frameIndexAt(record.pose, tick, prepared)
end

return FieldActorPose
