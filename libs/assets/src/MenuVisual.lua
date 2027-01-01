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
---@field elapsedScale integer positive multiplier from caller elapsed frames to canonical clip ticks

local MenuVisual = {}

local VISUAL_KEYS = { image = true, width = true, height = true, offsetX = true, offsetY = true, region = true }
local REGION_KEYS = { x = true, y = true, width = true, height = true }
local CLIP_KEYS = { frames = true, direction = true, playback = true, loopFrom = true, elapsedScale = true }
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

---@param spec { frames: { visual: MenuVisualRecord, durationTicks: integer }[], direction: string, playback: string, loopFrom: integer, elapsedScale: integer? }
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
  local elapsedScale = 1
  if spec.elapsedScale ~= nil then
    elapsedScale = requireInteger(spec.elapsedScale, "a menu clip elapsed scale", 1)
  end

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
    elapsedScale = elapsedScale,
  }
end

-- Generated-manifest records arrive in the shapes their caches publish,
-- and those shapes differ by family: Berry Pots and the Alph families
-- flatten a visual into its frames (offsetX/offsetY, duration in
-- `ticks`, playback loop/once/static with a one-based loopFrom), Easy
-- Chat names the source duration/playMode with a zero-based
-- loopStartFrameIdx, and Party nests the offset as {x, y} (absent means
-- the zero origin its consumers already documented) beside
-- durationTicks and loopFrom. The conversions below accept exactly
-- those published fields, reject every other combination with the
-- caller's context, and delegate to `visual`/`prepareClip` so sampling
-- semantics are defined once.
local MANIFEST_VISUAL_KEYS =
  { image = true, width = true, height = true, offsetX = true, offsetY = true, offset = true, region = true }
local MANIFEST_FRAME_KEYS = {
  image = true,
  width = true,
  height = true,
  offsetX = true,
  offsetY = true,
  offset = true,
  region = true,
  ticks = true,
  duration = true,
  durationTicks = true,
}
local MANIFEST_CLIP_KEYS = {
  frames = true,
  direction = true,
  playback = true,
  loopFrom = true,
  totalTicks = true,
  elapsedScale = true,
  playMode = true,
  loopStartFrameIdx = true,
  hideAtFrame = true,
}
---@type table<string, { direction: string, playback: string }>
local PLAY_MODES = {
  forward = { direction = "forward", playback = "once" },
  forward_loop = { direction = "forward", playback = "loop" },
  reverse = { direction = "reverse", playback = "once" },
  reverse_loop = { direction = "reverse", playback = "loop" },
}

---@param context unknown
---@param fallback string
---@return string
local function checkContext(context, fallback)
  assert(type(context) == "string" and context ~= "", fallback .. " requires its context label")
  return context --[[@as string]]
end

---@param context string
---@param message string
local function manifestFail(context, message)
  error(context .. ": " .. message, 0)
end

-- Resolves the offset spellings published by the menu caches: a nested
-- {x, y} offset, an offsetX/offsetY pair (both or neither), or neither
-- at all, which the Party and Easy Chat consumers already read as the
-- zero origin. Mixing the nested and flat spellings is ambiguous and
-- fails instead of silently picking one.
---@param fields table<string, unknown> visual fields already stripped of frame durations
---@param context string
---@return MenuVisualRecord detached canonical record
local function manifestVisualFromFields(fields, context)
  local offsetX, offsetY
  if fields.offset ~= nil then
    if fields.offsetX ~= nil or fields.offsetY ~= nil then
      manifestFail(context, "carries both a nested offset and offsetX/offsetY")
    end
    local offset = fields.offset
    assert(type(offset) == "table", context .. ": its offset is a record")
    for key in
      pairs(offset --[[@as table<string, unknown>]])
    do
      assert(key == "x" or key == "y", context .. ": its offset carries no unsupported field " .. tostring(key))
    end
    offsetX = (offset --[[@as table<string, unknown>]]).x
    offsetY = (offset --[[@as table<string, unknown>]]).y
  elseif fields.offsetX ~= nil or fields.offsetY ~= nil then
    if fields.offsetX == nil or fields.offsetY == nil then
      manifestFail(context, "carries only one of offsetX/offsetY")
    end
    offsetX, offsetY = fields.offsetX, fields.offsetY
  else
    offsetX, offsetY = 0, 0
  end
  local spec = {
    image = fields.image,
    width = fields.width,
    height = fields.height,
    offsetX = offsetX,
    offsetY = offsetY,
  }
  if fields.region ~= nil then
    spec.region = fields.region
  end
  local ok, visual = pcall(MenuVisual.visual, spec)
  assert(ok, context .. ": " .. tostring(visual))
  return visual --[[@as MenuVisualRecord]]
end

---@param record unknown
---@param context string caller label carried by every rejection (for example "background top")
---@return MenuVisualRecord detached canonical record
function MenuVisual.manifestVisual(record, context)
  local label = checkContext(context, "a manifest menu visual")
  assert(type(record) == "table", label .. ": publishes its visual")
  local fields = record --[[@as table<string, unknown>]]
  for key in pairs(fields) do
    if MANIFEST_VISUAL_KEYS[key] ~= true then
      manifestFail(label, "carries the unsupported field " .. tostring(key))
    end
  end
  return manifestVisualFromFields(fields, label)
end

---@param frame unknown
---@param context string
---@param index integer
---@return { visual: MenuVisualRecord, durationTicks: integer }
local function manifestFrame(frame, context, index)
  local frameLabel = context .. " frame " .. index
  assert(type(frame) == "table", frameLabel .. " publishes")
  local fields = frame --[[@as table<string, unknown>]]
  for key in pairs(fields) do
    if MANIFEST_FRAME_KEYS[key] ~= true then
      manifestFail(frameLabel, "carries the unsupported field " .. tostring(key))
    end
  end
  local duration, durationCount = nil, 0
  for _, key in ipairs({ "ticks", "duration", "durationTicks" }) do
    if fields[key] ~= nil then
      duration, durationCount = fields[key], durationCount + 1
    end
  end
  if durationCount == 0 then
    manifestFail(frameLabel, "carries no duration (ticks, duration, or durationTicks)")
  end
  if durationCount > 1 then
    manifestFail(frameLabel, "carries more than one duration field")
  end
  local visualFields = {}
  for _, key in ipairs({ "image", "width", "height", "offsetX", "offsetY", "offset", "region" }) do
    visualFields[key] = fields[key]
  end
  return {
    visual = manifestVisualFromFields(visualFields, frameLabel),
    durationTicks = duration --[[@as integer]],
  }
end

-- Converts one published manifest clip record to a prepared clip.
-- Playback forms: `playback` loop/once (forward unless an explicit
-- canonical `direction` forward/reverse sits beside it) or static
-- (normalized to a validated one-frame once; `direction` forward keeps
-- that rule and reverse fails), or the source `playMode` forward,
-- forward_loop, reverse, reverse_loop mapped onto direction/playback
-- without changing sampling. The loop index is the one-based
-- `loopFrom` beside `playback`, or the zero-based `loopStartFrameIdx`
-- beside `playMode`; mixing the two spellings, carrying `direction`
-- beside `playMode`, or carrying `hideAtFrame`, which no canonical
-- clip can express, fails loudly. A published `totalTicks`, when
-- present, must equal the summed frame durations.
---@param record unknown
---@param context string caller label carried by every rejection
---@param opts { elapsedScale: integer? }? optional elapsed-scale override
---@return MenuVisualPreparedClip detached prepared clip
function MenuVisual.manifestClip(record, context, opts)
  local label = checkContext(context, "a manifest menu clip")
  assert(type(record) == "table", label .. " publishes its clip")
  local clip = record --[[@as table<string, unknown>]]
  for key in pairs(clip) do
    if MANIFEST_CLIP_KEYS[key] ~= true then
      manifestFail(label, "carries the unsupported field " .. tostring(key))
    end
  end
  if clip.hideAtFrame ~= nil then
    manifestFail(label, "carries the unsupported hideAtFrame")
  end
  local optsElapsedScale
  if opts ~= nil then
    assert(type(opts) == "table", label .. ": its options are a record")
    for key in
      pairs(opts --[[@as table<string, unknown>]])
    do
      if key ~= "elapsedScale" then
        manifestFail(label, "carries the unsupported option " .. tostring(key))
      end
    end
    optsElapsedScale = (opts --[[@as { elapsedScale: integer? }]]).elapsedScale
  end
  if clip.elapsedScale ~= nil and optsElapsedScale ~= nil and clip.elapsedScale ~= optsElapsedScale then
    manifestFail(
      label,
      "carries elapsedScale "
        .. tostring(clip.elapsedScale)
        .. " beside a conflicting option "
        .. tostring(optsElapsedScale)
    )
  end
  local elapsedScale = clip.elapsedScale
  if elapsedScale == nil then
    elapsedScale = optsElapsedScale
  end
  local direction, playback, loopFrom, isStatic
  if clip.direction ~= nil and clip.playMode ~= nil then
    manifestFail(label, "carries both direction and playMode")
  end
  if clip.direction ~= nil and clip.direction ~= "forward" and clip.direction ~= "reverse" then
    manifestFail(label, "carries the unsupported direction: " .. tostring(clip.direction))
  end
  if clip.playback ~= nil and clip.playMode ~= nil then
    manifestFail(label, "carries both playback and playMode")
  elseif clip.playMode ~= nil then
    if clip.loopFrom ~= nil then
      manifestFail(label, "carries loopFrom beside playMode; its loop index is loopStartFrameIdx")
    end
    local mode = assert(
      PLAY_MODES[
        clip.playMode --[[@as string]]
      ],
      label .. ": carries the unsupported playMode: " .. tostring(clip.playMode)
    )
    local loopStart = clip.loopStartFrameIdx
    if
      not isInteger(loopStart)
      or loopStart --[[@as integer]]
        < 0
    then
      manifestFail(label, "carries no valid zero-based loopStartFrameIdx")
    end
    direction, playback = mode.direction, mode.playback
    loopFrom = loopStart --[[@as integer]] + 1
  elseif clip.playback ~= nil then
    if clip.loopStartFrameIdx ~= nil then
      manifestFail(label, "carries loopStartFrameIdx beside playback; its loop index is loopFrom")
    end
    local canonicalDirection = clip.direction or "forward"
    if clip.playback == "loop" then
      direction, playback = canonicalDirection, "loop"
    elseif clip.playback == "once" then
      direction, playback = canonicalDirection, "once"
    elseif clip.playback == "static" then
      if canonicalDirection == "reverse" then
        manifestFail(label, "is static but carries the reverse direction")
      end
      direction, playback, isStatic = canonicalDirection, "once", true
    else
      manifestFail(label, "carries the unsupported playback: " .. tostring(clip.playback))
    end
    loopFrom = clip.loopFrom
  else
    manifestFail(label, "carries neither playback nor playMode")
  end

  local frames = clip.frames
  assert(type(frames) == "table" and #frames >= 1, label .. " carries its frames")
  local frameList = frames --[[@as table]]
  local frameCount = 0
  for key in pairs(frameList) do
    frameCount = frameCount + 1
    assert(type(key) == "number" and isInteger(key) and key >= 1 and key <= #frameList, label .. " frames are dense")
  end
  assert(frameCount == #frameList, label .. " frames are dense")
  if isStatic == true and #frameList ~= 1 then
    manifestFail(label, "is static but carries " .. #frameList .. " frames")
  end
  local specFrames = {}
  for index = 1, #frameList do
    specFrames[index] = manifestFrame(frameList[index], label, index)
  end
  local ok, prepared = pcall(MenuVisual.prepareClip, {
    frames = specFrames,
    direction = direction --[[@as string]],
    playback = playback --[[@as string]],
    loopFrom = loopFrom --[[@as integer]],
    elapsedScale = elapsedScale --[[@as integer?]],
  })
  assert(ok, label .. ": " .. tostring(prepared))
  local preparedClip = prepared --[[@as MenuVisualPreparedClip]]
  if clip.totalTicks ~= nil and clip.totalTicks ~= preparedClip.totalTicks then
    manifestFail(
      label,
      "carries totalTicks " .. tostring(clip.totalTicks) .. " but its frames sum to " .. preparedClip.totalTicks
    )
  end
  return preparedClip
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
---@param tick integer nonnegative caller elapsed frames; the clip's elapsed
--- scale converts them to canonical clip ticks for frame selection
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
      and clip.suffixTicks >= 1
      and (clip.elapsedScale == nil or (isInteger(clip.elapsedScale) and clip.elapsedScale >= 1)),
    "sampling requires a prepared clip"
  )
  assert(isInteger(tick) and tick >= 0, "sampling requires a nonnegative integer tick")
  local index = frameIndexAt(clip, tick --[[@as integer]] * (clip.elapsedScale or 1))
  return clip.frames[index].visual, index
end

return MenuVisual
