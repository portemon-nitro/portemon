-- Source-free menu visual records and fixed-tick clip sampling. A visual
-- names one logical image with explicit signed offsets and an optional
-- atlas region; a prepared clip owns detached frame visuals, positive
-- durations, direction, playback policy, and a one-based loop start.
-- Sampling is pure arithmetic over the caller's tick: it allocates
-- nothing, advances no clock, and borrows the prepared visual. This is
-- runtime-only data, never a persisted schema or graphics handle.

---@class MenuVisualRecord
---@field image string logical image path
---@field width integer positive visual width in pixels
---@field height integer positive visual height in pixels
---@field offsetX integer signed x origin relative to the caller anchor
---@field offsetY integer signed y origin relative to the caller anchor
---@field region { x: integer, y: integer, width: integer, height: integer }? atlas crop in source pixels

---@class MenuVisualPreparedClip
---@field frames { visual: MenuVisualRecord, durationTicks: integer }[]
---@field direction "forward"|"reverse"
---@field playback "once"|"loop"
---@field loopFrom integer one-based first frame of the loop suffix
---@field totalTicks integer sum of every frame duration
---@field suffixTicks integer sum of the loop-suffix durations

local MenuVisual = {}

local VISUAL_KEYS = { image = true, width = true, height = true, offsetX = true, offsetY = true, region = true }
local REGION_KEYS = { x = true, y = true, width = true, height = true }
local CLIP_KEYS = { frames = true, direction = true, playback = true, loopFrom = true }
local FRAME_KEYS = { visual = true, durationTicks = true }

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

---@param value unknown
---@param what string
---@param minimum number
---@return integer
local function requireInteger(value, what, minimum)
  assert(isInteger(value), what .. " must be an integer")
  local number = value --[[@as integer]]
  assert(number >= minimum, what .. " must be at least " .. minimum)
  return number
end

---@param path unknown
local function checkImagePath(path)
  assert(type(path) == "string" and path ~= "", "a menu visual names its logical image")
  local text = path --[[@as string]]
  assert(text:sub(1, 1) ~= "/", "a menu visual image is a relative logical path")
  assert(text:find("\\", 1, true) == nil, "a menu visual image uses forward separators only")
  assert(text:find("%c") == nil, "a menu visual image carries no control characters")
  for segment in (text .. "/"):gmatch("([^/]*)/") do
    assert(segment ~= "" and segment ~= "." and segment ~= "..", "a menu visual image is a canonical relative path")
  end
end

---@param record MenuVisualRecord
---@return MenuVisualRecord detached canonical record
function MenuVisual.visual(record)
  assert(type(record) == "table", "a menu visual record is required")
  for key in pairs(record) do
    assert(VISUAL_KEYS[key] == true, "a menu visual carries no unknown field " .. tostring(key))
  end
  checkImagePath(record.image)
  local width = requireInteger(record.width, "a menu visual width", 1)
  local height = requireInteger(record.height, "a menu visual height", 1)
  local offsetX = requireInteger(record.offsetX, "a menu visual x offset", -math.huge)
  local offsetY = requireInteger(record.offsetY, "a menu visual y offset", -math.huge)
  local visual = {
    image = record.image,
    width = width,
    height = height,
    offsetX = offsetX,
    offsetY = offsetY,
  }
  if record.region ~= nil then
    local region = record.region
    assert(type(region) == "table", "a menu visual region is a record")
    for key in pairs(region) do
      assert(REGION_KEYS[key] == true, "a menu visual region carries no unknown field " .. tostring(key))
    end
    local regionX = requireInteger(region.x, "a menu visual region x", 0)
    local regionY = requireInteger(region.y, "a menu visual region y", 0)
    local regionWidth = requireInteger(region.width, "a menu visual region width", 1)
    local regionHeight = requireInteger(region.height, "a menu visual region height", 1)
    assert(regionWidth == width, "a menu visual region width equals the visual width")
    assert(regionHeight == height, "a menu visual region height equals the visual height")
    visual.region = { x = regionX, y = regionY, width = regionWidth, height = regionHeight }
  end
  return visual
end

---@param spec { frames: { visual: MenuVisualRecord, durationTicks: integer }[], direction: string, playback: string, loopFrom: integer }
---@return MenuVisualPreparedClip detached prepared clip
function MenuVisual.prepareClip(spec)
  assert(type(spec) == "table", "a menu clip specification is required")
  for key in pairs(spec) do
    assert(CLIP_KEYS[key] == true, "a menu clip carries no unknown field " .. tostring(key))
  end
  local frames = spec.frames
  assert(type(frames) == "table" and #frames >= 1, "a menu clip carries frames")
  local frameCount = 0
  for key in pairs(frames) do
    frameCount = frameCount + 1
    assert(type(key) == "number" and isInteger(key) and key >= 1 and key <= #frames, "a menu clip frames are dense")
  end
  assert(frameCount == #frames, "a menu clip frames are dense")
  assert(spec.direction == "forward" or spec.direction == "reverse", "a menu clip direction is forward or reverse")
  assert(spec.playback == "once" or spec.playback == "loop", "a menu clip playback is once or loop")
  local loopFrom = requireInteger(spec.loopFrom, "a menu clip loop start", 1)
  assert(loopFrom <= #frames, "a menu clip loop start addresses a frame")

  local prepared = {}
  local totalTicks = 0
  local suffixTicks = 0
  for index = 1, #frames do
    local frame = frames[index]
    assert(type(frame) == "table", "a menu clip frame is a record")
    for key in pairs(frame) do
      assert(FRAME_KEYS[key] == true, "a menu clip frame carries no unknown field " .. tostring(key))
    end
    assert(frame.visual ~= nil, "a menu clip frame carries its visual")
    local durationTicks = requireInteger(frame.durationTicks, "a menu clip frame duration", 1)
    prepared[index] = {
      visual = MenuVisual.visual(frame.visual --[[@as MenuVisualRecord]]),
      durationTicks = durationTicks,
    }
    totalTicks = totalTicks + durationTicks
    if index >= loopFrom then
      suffixTicks = suffixTicks + durationTicks
    end
  end
  return {
    frames = prepared,
    direction = spec.direction,
    playback = spec.playback,
    loopFrom = loopFrom,
    totalTicks = totalTicks,
    suffixTicks = suffixTicks,
  }
end

---@param clip MenuVisualPreparedClip
---@param tick integer nonnegative elapsed fixed ticks
---@return integer frame index selected at the tick
local function frameIndexAt(clip, tick)
  local frames = clip.frames
  local count = #frames
  if count == 1 then
    return 1
  end
  local reversed = clip.direction == "reverse"
  if clip.playback == "loop" and tick >= clip.totalTicks then
    local elapsed = (tick - clip.totalTicks) % clip.suffixTicks
    if reversed then
      for index = count, clip.loopFrom, -1 do
        local duration = frames[index].durationTicks
        if elapsed < duration then
          return index
        end
        elapsed = elapsed - duration
      end
      return clip.loopFrom
    end
    for index = clip.loopFrom, count do
      local duration = frames[index].durationTicks
      if elapsed < duration then
        return index
      end
      elapsed = elapsed - duration
    end
    return count
  end
  if tick >= clip.totalTicks then
    -- Once playback only: clamp on the terminal frame of the pass.
    return reversed and 1 or count
  end
  local elapsed = tick
  if reversed then
    for index = count, 1, -1 do
      local duration = frames[index].durationTicks
      if elapsed < duration then
        return index
      end
      elapsed = elapsed - duration
    end
    return 1
  end
  for index = 1, count do
    local duration = frames[index].durationTicks
    if elapsed < duration then
      return index
    end
    elapsed = elapsed - duration
  end
  return count
end

---@param clip MenuVisualPreparedClip prepared clip from prepareClip
---@param tick integer nonnegative elapsed fixed ticks from the caller clock
---@return MenuVisualRecord borrowed prepared visual
---@return integer one-based frame index in canonical array order
function MenuVisual.sample(clip, tick)
  assert(
    type(clip) == "table" and type(clip.frames) == "table" and #clip.frames >= 1,
    "sampling requires a prepared clip"
  )
  assert(
    (clip.direction == "forward" or clip.direction == "reverse")
      and (clip.playback == "once" or clip.playback == "loop")
      and isInteger(clip.loopFrom)
      and clip.loopFrom >= 1
      and clip.loopFrom <= #clip.frames
      and isInteger(clip.totalTicks)
      and clip.totalTicks >= 1
      and isInteger(clip.suffixTicks)
      and clip.suffixTicks >= 1,
    "sampling requires a prepared clip"
  )
  assert(isInteger(tick) and tick >= 0, "sampling requires a nonnegative integer tick")
  local index = frameIndexAt(clip, tick --[[@as integer]])
  return clip.frames[index].visual, index
end

return MenuVisual
