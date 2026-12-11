-- Source-free menu visuals and fixed-tick clip sampling: canonical records
-- carry explicit signed origins and optional atlas regions, prepared clips
-- detach from their inputs once, and sampling preserves the whole first
-- pass before repeating only the loop suffix in the declared direction.
-- Pure synthetic records; no source format, graphics object, or clock.

local Assert = require("tests.support.Assert")

local T = {}

local function menuVisualModule()
  local ok, module = pcall(require, "libs.assets.src.MenuVisual")
  Assert.isTrue(
    ok,
    "the source-free menu visual sampler must exist so sprite timing has one canonical owner: " .. tostring(module)
  )
  return module
end

---@param name string
---@param offsetX integer?
---@param offsetY integer?
---@return table<string, unknown>
local function visualRecord(name, offsetX, offsetY)
  return {
    image = "assets/generated/menu/" .. name .. ".g4im",
    width = 8,
    height = 8,
    offsetX = offsetX or 0,
    offsetY = offsetY or 0,
  }
end

---@param durations integer[]
---@param loopFrom integer
---@param direction string
---@param playback string
---@return table<string, unknown>
local function clipSpec(durations, loopFrom, direction, playback)
  local frames = {}
  for index, duration in ipairs(durations) do
    frames[index] = {
      visual = visualRecord("frame-" .. index, index, -index),
      durationTicks = duration,
    }
  end
  return { frames = frames, direction = direction, playback = playback, loopFrom = loopFrom }
end

---@param clip table<string, unknown>
---@param tick integer
---@return integer index
---@return table<string, unknown> visual
local function sampledFrame(clip, tick)
  local visual, index = menuVisualModule().sample(clip, tick)
  Assert.notNil(visual, "sampling tick " .. tick .. " resolves a visual")
  Assert.isTrue(type(index) == "number", "sampling tick " .. tick .. " resolves a frame index")
  return index, visual
end

function T.visual_returns_a_detached_canonical_record_with_signed_offsets_and_region()
  local MenuVisual = menuVisualModule()
  local region = { x = 4, y = 2, width = 8, height = 8 }
  local record = visualRecord("atlas", -3, 5)
  record.region = region
  local visual = MenuVisual.visual(record)

  Assert.deepEqual(visual, {
    image = "assets/generated/menu/atlas.g4im",
    width = 8,
    height = 8,
    offsetX = -3,
    offsetY = 5,
    region = { x = 4, y = 2, width = 8, height = 8 },
  }, "the canonical visual keeps signed offsets and the atlas region exactly once")
  Assert.isTrue(visual ~= record, "the canonical visual detaches from the authored record")
  Assert.isTrue(visual.region ~= region, "the canonical region detaches from the authored region")

  record.offsetX = 99
  region.x = 99
  Assert.equal(visual.offsetX, -3, "later author mutation never rewrites the admitted visual")
  Assert.equal(visual.region.x, 4, "later region mutation never rewrites the admitted visual")

  local plain = MenuVisual.visual(visualRecord("plain", 0, 0))
  Assert.deepEqual(plain, visualRecord("plain", 0, 0), "zero offsets stay explicit on a full-image visual")
end

function T.visual_rejects_missing_malformed_and_extra_fields()
  local MenuVisual = menuVisualModule()
  local function rejected(mutator, why)
    local record = visualRecord("frame", 1, 1)
    mutator(record)
    Assert.isFalse(pcall(MenuVisual.visual, record), why)
  end

  rejected(function(record)
    record.image = nil
  end, "a visual without a logical image path fails")
  rejected(function(record)
    record.image = ""
  end, "a visual with an empty image path fails")
  rejected(function(record)
    record.image = 12
  end, "a visual with a non-string image path fails")
  rejected(function(record)
    record.width = 0
  end, "a visual with zero width fails")
  rejected(function(record)
    record.height = -1
  end, "a visual with negative height fails")
  rejected(function(record)
    record.width = 1.5
  end, "a visual with fractional width fails")
  rejected(function(record)
    record.offsetX = nil
  end, "a new canonical visual requires an explicit x offset, even when zero")
  rejected(function(record)
    record.offsetY = nil
  end, "a new canonical visual requires an explicit y offset, even when zero")
  rejected(function(record)
    record.offsetX = 0.5
  end, "a visual with a fractional offset fails")
  rejected(function(record)
    record.region = { x = -1, y = 0, width = 8, height = 8 }
  end, "a region with a negative source coordinate fails")
  rejected(function(record)
    record.region = { x = 0, y = 0, width = 4, height = 8 }
  end, "a region narrower than its visual fails")
  rejected(function(record)
    record.region = { x = 0, y = 0, width = 8, height = 9 }
  end, "a region taller than its visual fails")
  rejected(function(record)
    record.region = { x = 0, y = 0, width = 8 }
  end, "a region without every dimension fails")
  rejected(function(record)
    record.narcId = 7
  end, "a visual carrying source provenance instead of source-free data fails")
end

function T.visual_rejects_noncanonical_image_paths()
  local MenuVisual = menuVisualModule()
  local function rejected(image, why)
    local record = visualRecord("frame", 0, 0)
    record.image = image
    Assert.isFalse(pcall(MenuVisual.visual, record), why)
  end

  rejected("/assets/generated/menu/frame.g4im", "an absolute image path fails")
  rejected("assets/generated/../../menu/frame.g4im", "a traversal segment in the image path fails")
  rejected("../menu/frame.g4im", "a leading traversal segment in the image path fails")
  rejected("assets/./menu/frame.g4im", "a dot segment in the image path fails")
  rejected("assets//menu/frame.g4im", "an empty segment in the image path fails")
  rejected("assets/menu/frame.g4im/", "a trailing empty segment in the image path fails")
  rejected("assets\\menu\\frame.g4im", "a backslash separator in the image path fails")
  rejected("assets/menu/frame\t.g4im", "a control character in the image path fails")

  local single = visualRecord("frame", 0, 0)
  single.image = "frame.g4im"
  Assert.equal(MenuVisual.visual(single).image, "frame.g4im", "a single-segment canonical image path passes")
end

function T.forward_once_and_loop_sampling_hit_exact_boundaries_with_a_nonzero_loop_start()
  local MenuVisual = menuVisualModule()
  -- Durations 2/3/5 (total 10); the loop suffix is frames 2..3 (3+5 ticks).
  local once = MenuVisual.prepareClip(clipSpec({ 2, 3, 5 }, 2, "forward", "once"))
  Assert.equal(sampledFrame(once, 0), 1, "forward once starts on frame 1")
  Assert.equal(sampledFrame(once, 1), 1, "forward once holds frame 1 through tick 1")
  Assert.equal(sampledFrame(once, 2), 2, "forward once enters frame 2 at its first tick")
  Assert.equal(sampledFrame(once, 4), 2, "forward once holds frame 2 through tick 4")
  Assert.equal(sampledFrame(once, 5), 3, "forward once enters frame 3 at tick 5")
  Assert.equal(sampledFrame(once, 9), 3, "forward once holds frame 3 through the final tick")
  Assert.equal(sampledFrame(once, 10), 3, "forward once clamps on its terminal frame")
  Assert.equal(sampledFrame(once, 9999), 3, "forward once stays clamped at a large tick")

  local loop = MenuVisual.prepareClip(clipSpec({ 2, 3, 5 }, 2, "forward", "loop"))
  Assert.equal(sampledFrame(loop, 0), 1, "forward loop plays the whole first pass from frame 1")
  Assert.equal(sampledFrame(loop, 5), 3, "forward loop reaches frame 3 in its first pass")
  Assert.equal(sampledFrame(loop, 10), 2, "forward loop re-enters at the suffix start, never the prefix")
  Assert.equal(sampledFrame(loop, 12), 2, "forward loop holds the suffix start for its duration")
  Assert.equal(sampledFrame(loop, 13), 3, "forward loop advances through the suffix in array order")
  Assert.equal(sampledFrame(loop, 18), 2, "forward loop wraps the suffix again")
  Assert.equal(sampledFrame(loop, 10002), 2, "forward loop stays on the suffix at a large tick")

  local _, firstVisual = sampledFrame(loop, 2)
  Assert.deepEqual(firstVisual, visualRecord("frame-2", 2, -2), "sampling returns the frame's canonical signed visual")
end

function T.reverse_once_and_reverse_loop_walk_the_suffix_in_reverse_order()
  local MenuVisual = menuVisualModule()
  -- Reversed first pass over 2/3/5: frame 3 (ticks 0..4), frame 2 (5..7),
  -- frame 1 (8..9). The suffix for loopFrom 2 is frames 3 then 2; for
  -- loopFrom 1 the whole reversed sequence repeats.
  local once = MenuVisual.prepareClip(clipSpec({ 2, 3, 5 }, 2, "reverse", "once"))
  Assert.equal(sampledFrame(once, 0), 3, "reverse once starts on the last frame")
  Assert.equal(sampledFrame(once, 4), 3, "reverse once holds the last frame for its duration")
  Assert.equal(sampledFrame(once, 5), 2, "reverse once walks backwards at tick 5")
  Assert.equal(sampledFrame(once, 8), 1, "reverse once ends its pass on frame 1")
  Assert.equal(sampledFrame(once, 9999), 1, "reverse once clamps on frame 1")

  local suffixLoop = MenuVisual.prepareClip(clipSpec({ 2, 3, 5 }, 2, "reverse", "loop"))
  Assert.equal(sampledFrame(suffixLoop, 9), 1, "reverse loop still plays the whole first pass")
  Assert.equal(sampledFrame(suffixLoop, 10), 3, "reverse loop re-enters the suffix from its end")
  Assert.equal(sampledFrame(suffixLoop, 14), 3, "reverse loop holds the suffix end for its duration")
  Assert.equal(sampledFrame(suffixLoop, 15), 2, "reverse loop walks the suffix backwards")
  Assert.equal(sampledFrame(suffixLoop, 17), 2, "reverse loop holds the suffix start")
  Assert.equal(sampledFrame(suffixLoop, 18), 3, "reverse loop wraps the reversed suffix")

  local wholeLoop = MenuVisual.prepareClip(clipSpec({ 2, 3, 5 }, 1, "reverse", "loop"))
  Assert.equal(sampledFrame(wholeLoop, 10), 3, "a whole-sequence reverse loop restarts from the last frame")
  Assert.equal(sampledFrame(wholeLoop, 15), 2, "a whole-sequence reverse loop walks backwards")
  Assert.equal(sampledFrame(wholeLoop, 18), 1, "a whole-sequence reverse loop reaches frame 1 before wrapping")
  Assert.equal(sampledFrame(wholeLoop, 20), 3, "a whole-sequence reverse loop wraps to the last frame")
end

function T.one_frame_clips_are_stable_and_transparent_frames_keep_their_timing_slot()
  local MenuVisual = menuVisualModule()
  -- One-frame clips are stable in every direction and playback policy, so a
  -- static sprite needs no separate playback vocabulary.
  for _, direction in ipairs({ "forward", "reverse" }) do
    for _, playback in ipairs({ "once", "loop" }) do
      local clip = MenuVisual.prepareClip(clipSpec({ 4 }, 1, direction, playback))
      Assert.equal(sampledFrame(clip, 0), 1, direction .. " " .. playback .. " one-frame clip starts on its frame")
      Assert.equal(sampledFrame(clip, 9999), 1, direction .. " " .. playback .. " one-frame clip never drifts")
    end
  end

  -- A transparent frame is an ordinary timed frame: the sampler neither
  -- drops it nor collapses its slot out of the sequence.
  local spec = clipSpec({ 2, 3, 5 }, 1, "forward", "loop")
  spec.frames[2].visual = {
    image = "assets/generated/menu/empty.g4im",
    width = 1,
    height = 1,
    offsetX = 0,
    offsetY = 0,
  }
  local clip = MenuVisual.prepareClip(spec)
  local index, visual = sampledFrame(clip, 2)
  Assert.equal(index, 2, "the transparent frame keeps its timing slot")
  Assert.equal(visual.image, "assets/generated/menu/empty.g4im", "the transparent frame samples as itself")
  Assert.equal(select(1, sampledFrame(clip, 5)), 3, "the frame after the transparent slot follows on time")
end

function T.prepared_clip_detaches_from_input_mutation_once()
  local MenuVisual = menuVisualModule()
  local spec = clipSpec({ 2, 3, 5 }, 2, "forward", "loop")
  local clip = MenuVisual.prepareClip(spec)

  spec.frames[1].visual.image = "assets/generated/menu/mutated.g4im"
  spec.frames[1].visual.offsetX = 99
  spec.frames[2].durationTicks = 99
  spec.loopFrom = 1

  local index, visual = sampledFrame(clip, 0)
  Assert.equal(index, 1, "input mutation after preparation never changes the first frame")
  Assert.equal(visual.image, "assets/generated/menu/frame-1.g4im", "prepared visuals survive input mutation")
  Assert.equal(visual.offsetX, 1, "prepared offsets survive input mutation")
  Assert.equal(select(1, sampledFrame(clip, 10)), 2, "prepared durations and loop start survive input mutation")

  local againIndex, againVisual = sampledFrame(clip, 0)
  Assert.equal(againIndex, 1, "resampling the same tick is stable")
  Assert.isTrue(againVisual == visual, "sampling borrows the prepared visual instead of allocating a copy")
end

function T.clip_preparation_and_sampling_reject_malformed_timing_and_indices()
  local MenuVisual = menuVisualModule()
  local function rejected(spec, why)
    Assert.isFalse(pcall(MenuVisual.prepareClip, spec), why)
  end

  rejected(clipSpec({}, 1, "forward", "once"), "a clip without frames fails preparation")
  rejected(clipSpec({ 0 }, 1, "forward", "once"), "a clip with a zero duration fails preparation")
  rejected(clipSpec({ -2 }, 1, "forward", "once"), "a clip with a negative duration fails preparation")
  rejected(clipSpec({ 1.5 }, 1, "forward", "once"), "a clip with a fractional duration fails preparation")
  rejected(clipSpec({ 2, 3 }, 0, "forward", "loop"), "a clip with a zero loop start fails preparation")
  rejected(clipSpec({ 2, 3 }, 3, "forward", "loop"), "a clip with a loop start past its frames fails preparation")
  rejected(clipSpec({ 2, 3 }, 1.5, "forward", "loop"), "a clip with a fractional loop start fails preparation")
  rejected(clipSpec({ 2, 3 }, 1, "sideways", "loop"), "a clip with an unknown direction fails preparation")
  rejected(clipSpec({ 2, 3 }, 1, "forward", "bounce"), "a clip with an unknown playback policy fails preparation")
  rejected(
    { frames = { { durationTicks = 2 } }, direction = "forward", playback = "once", loopFrom = 1 },
    "a clip frame without a visual fails preparation"
  )

  local clip = MenuVisual.prepareClip(clipSpec({ 2, 3 }, 1, "forward", "loop"))
  Assert.isFalse(pcall(MenuVisual.sample, clip, -1), "sampling before tick zero fails")
  Assert.isFalse(pcall(MenuVisual.sample, clip, 1.5), "sampling at a fractional tick fails")
  Assert.isFalse(pcall(MenuVisual.sample, clip, nil), "sampling without a tick fails")
  Assert.isFalse(pcall(MenuVisual.sample, nil, 0), "sampling without a prepared clip fails")
end

return { tests = T }
