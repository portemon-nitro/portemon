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

function T.elapsed_scale_multiplies_caller_frames_onto_canonical_clip_ticks()
  local MenuVisual = menuVisualModule()
  local spec = clipSpec({ 2, 3, 5 }, 2, "forward", "loop")
  spec.elapsedScale = 2
  local clip = MenuVisual.prepareClip(spec)
  Assert.equal(clip.elapsedScale, 2, "the prepared clip stores its elapsed scale")
  Assert.equal(clip.totalTicks, 10, "total ticks stay in canonical clip ticks")
  Assert.equal(clip.suffixTicks, 8, "suffix ticks stay in canonical clip ticks")
  -- Caller elapsed frames 0.. map to canonical ticks 0, 2, 4, 6, ...: the
  -- first frame lasts one caller frame, and the loop re-enters at caller
  -- frame 5 (canonical tick 10) exactly as unscaled tick 10 does.
  Assert.equal(sampledFrame(clip, 0), 1, "elapsed frame 0 samples canonical tick 0")
  Assert.equal(sampledFrame(clip, 1), 2, "elapsed frame 1 samples canonical tick 2")
  Assert.equal(sampledFrame(clip, 2), 2, "elapsed frame 2 samples canonical tick 4")
  Assert.equal(sampledFrame(clip, 3), 3, "elapsed frame 3 samples canonical tick 6")
  Assert.equal(sampledFrame(clip, 4), 3, "elapsed frame 4 samples canonical tick 8")
  Assert.equal(sampledFrame(clip, 5), 2, "elapsed frame 5 crosses the loop boundary to the suffix start")
  Assert.equal(sampledFrame(clip, 6), 2, "elapsed frame 6 samples canonical tick 12 in the suffix")
  Assert.equal(sampledFrame(clip, 7), 3, "elapsed frame 7 samples canonical tick 14 in the suffix")
  Assert.equal(sampledFrame(clip, 9), 2, "elapsed frame 9 wraps the scaled suffix again")

  local unscaled = MenuVisual.prepareClip(clipSpec({ 2, 3, 5 }, 2, "forward", "loop"))
  Assert.equal(unscaled.elapsedScale, 1, "an omitted elapsed scale defaults to one on the prepared clip")
  Assert.equal(sampledFrame(unscaled, 1), 1, "a default-scale clip samples caller frames unchanged")

  local function rejected(scale, why)
    local badSpec = clipSpec({ 2 }, 1, "forward", "once")
    badSpec.elapsedScale = scale
    Assert.isFalse(pcall(MenuVisual.prepareClip, badSpec), why)
  end
  rejected(0, "a zero elapsed scale fails preparation")
  rejected(-2, "a negative elapsed scale fails preparation")
  rejected(1.5, "a fractional elapsed scale fails preparation")
  rejected("2", "a non-numeric elapsed scale fails preparation")

  local corrupted = MenuVisual.prepareClip(clipSpec({ 2, 3 }, 1, "forward", "loop"))
  corrupted.elapsedScale = 0
  Assert.isFalse(pcall(MenuVisual.sample, corrupted, 0), "sampling a clip with a non-positive elapsed scale fails")
end

function T.manifest_visual_accepts_the_published_offset_spellings_and_rejects_mixed_ones()
  local MenuVisual = menuVisualModule()
  local flat = MenuVisual.manifestVisual(visualRecord("flat", -2, 3), "background top")
  Assert.deepEqual(flat, visualRecord("flat", -2, 3), "a flat offsetX/offsetY record canonicalizes unchanged")

  local nested = MenuVisual.manifestVisual({
    image = "assets/generated/menu/nested.g4im",
    width = 8,
    height = 8,
    offset = { x = 4, y = -5 },
  }, "party frame")
  Assert.deepEqual(
    nested,
    visualRecord("nested", 4, -5),
    "a nested offset canonicalizes to the flat signed offsets"
  )

  local bare = MenuVisual.manifestVisual({
    image = "assets/generated/menu/bare.g4im",
    width = 8,
    height = 8,
  }, "party frame")
  Assert.deepEqual(bare, visualRecord("bare", 0, 0), "an absent offset rides the documented zero origin")

  local region = MenuVisual.manifestVisual({
    image = "assets/generated/menu/atlas.g4im",
    width = 8,
    height = 8,
    offset = { x = 1, y = 1 },
    region = { x = 16, y = 0, width = 8, height = 8 },
  }, "atlas frame")
  Assert.deepEqual(region.region, { x = 16, y = 0, width = 8, height = 8 }, "a manifest region rides through")

  local function rejected(record, why, label)
    local ok, failure = pcall(MenuVisual.manifestVisual, record, label or "background top")
    Assert.isFalse(ok, why)
    Assert.isTrue(
      tostring(failure):find(label or "background top", 1, true) ~= nil,
      why .. " names its context: " .. tostring(failure)
    )
  end
  rejected({
    image = "assets/generated/menu/mix.g4im",
    width = 8,
    height = 8,
    offsetX = 1,
    offset = { x = 1, y = 2 },
  }, "mixing nested and flat offset spellings fails")
  rejected({
    image = "assets/generated/menu/half.g4im",
    width = 8,
    height = 8,
    offsetX = 1,
  }, "half a flat offset pair fails")
  rejected({
    image = "assets/generated/menu/extra.g4im",
    width = 8,
    height = 8,
    offsetX = 0,
    offsetY = 0,
    ticks = 2,
  }, "a frame duration field on an image record fails")
  rejected(nil, "a missing manifest visual fails", "plant clip oran stage ripe")
  Assert.isFalse(pcall(MenuVisual.manifestVisual, visualRecord("x", 0, 0), nil), "a contextless manifest visual fails")
  Assert.isFalse(pcall(MenuVisual.manifestVisual, visualRecord("x", 0, 0), ""), "an empty context fails")
end

---@param name string
---@param ticks integer
---@return table<string, unknown>
local function berryFrame(name, ticks)
  local frame = visualRecord(name, 1, -1)
  frame.ticks = ticks
  return frame
end

function T.manifest_clip_accepts_the_berry_pots_party_and_easy_chat_shapes()
  local MenuVisual = menuVisualModule()

  -- Berry Pots: flat frames with ticks, playback loop/once/static, a
  -- one-based loopFrom, and a published totalTicks that must agree.
  local soil = MenuVisual.manifestClip({
    frames = { berryFrame("soil-1", 2), berryFrame("soil-2", 3) },
    playback = "loop",
    loopFrom = 2,
    totalTicks = 5,
  }, "common clip soil")
  Assert.equal(soil.totalTicks, 5, "the Berry Pots total ticks survive")
  Assert.equal(soil.suffixTicks, 3, "the loop suffix is frame 2 only")
  Assert.equal(soil.loopFrom, 2, "the one-based loop start survives")
  Assert.equal(select(1, sampledFrame(soil, 5)), 2, "Berry Pots loop re-enters at loopFrom")
  Assert.equal(select(1, sampledFrame(soil, 2)), 2, "Berry Pots frame durations come from ticks")

  local static = MenuVisual.manifestClip({
    frames = { berryFrame("seed", 4) },
    playback = "static",
    loopFrom = 1,
    totalTicks = 4,
  }, "common clip seed")
  Assert.equal(static.playback, "once", "static normalizes to one-frame once")
  Assert.equal(select(1, sampledFrame(static, 9999)), 1, "a normalized static clip never drifts")

  -- Party: nested offsets, durationTicks, playback, one-based loopFrom.
  local party = MenuVisual.manifestClip({
    frames = {
      { image = "assets/generated/party/a.g4im", width = 8, height = 8, offset = { x = 2, y = 0 }, durationTicks = 2 },
      { image = "assets/generated/party/b.g4im", width = 8, height = 8, durationTicks = 3 },
    },
    playback = "once",
    loopFrom = 1,
  }, "party cursor")
  Assert.equal(party.totalTicks, 5, "Party durations come from durationTicks")
  local _, secondVisual = sampledFrame(party, 2)
  Assert.equal(secondVisual.offsetX, 0, "an absent Party offset rides the zero origin")
  local _, firstVisual = sampledFrame(party, 0)
  Assert.deepEqual({ firstVisual.offsetX, firstVisual.offsetY }, { 2, 0 }, "the nested Party offset applies")

  -- Easy Chat: duration, source playMode, zero-based loopStartFrameIdx.
  local modes = {
    forward = { "forward", "once", 1, 3 },
    forward_loop = { "forward", "loop", 1, 3 },
    reverse = { "reverse", "once", 3, 1 },
    reverse_loop = { "reverse", "loop", 3, 1 },
  }
  for playMode, expected in pairs(modes) do
    local frames = {}
    for index = 1, 3 do
      local frame = visualRecord("seq-" .. index, index, 0)
      frame.duration = index
      frames[index] = frame
    end
    local clip = MenuVisual.manifestClip({
      frames = frames,
      playMode = playMode,
      loopStartFrameIdx = 0,
    }, "sprite sequence cursor")
    Assert.equal(clip.direction, expected[1], playMode .. " maps its direction")
    Assert.equal(clip.playback, expected[2], playMode .. " maps its playback")
    Assert.equal(clip.loopFrom, 1, playMode .. " converts the zero-based loop index")
    Assert.equal(clip.totalTicks, 6, playMode .. " sums the source durations")
    Assert.equal(select(1, sampledFrame(clip, 0)), expected[3], playMode .. " starts on its first-pass frame")
    Assert.equal(select(1, sampledFrame(clip, 5)), expected[4], playMode .. " ends its first pass on its terminal frame")
  end

  -- A nonzero zero-based loop index shifts by exactly one.
  local shifted = MenuVisual.manifestClip({
    frames = { berryFrame("a", 2), berryFrame("b", 2) },
    playMode = "forward_loop",
    loopStartFrameIdx = 1,
  }, "sprite sequence arrow")
  Assert.equal(shifted.loopFrom, 2, "loopStartFrameIdx 1 addresses frame 2")
  Assert.equal(select(1, sampledFrame(shifted, 4)), 2, "the shifted loop re-enters at frame 2")
end

function T.manifest_clip_accepts_canonical_direction_with_playback_and_samples_it()
  local MenuVisual = menuVisualModule()
  local function canonicalFrame(name, durationTicks)
    local frame = visualRecord(name, 1, -1)
    frame.durationTicks = durationTicks
    return frame
  end

  -- Canonical forward loop: direction forward beside playback loop,
  -- one-based loopFrom, durationTicks frames. Durations 2/3/5, suffix 2..3.
  local forwardLoop = MenuVisual.manifestClip({
    frames = { canonicalFrame("f-1", 2), canonicalFrame("f-2", 3), canonicalFrame("f-3", 5) },
    direction = "forward",
    playback = "loop",
    loopFrom = 2,
  }, "sprite sequence cursor")
  Assert.equal(forwardLoop.direction, "forward", "canonical forward direction reaches the prepared clip")
  Assert.equal(forwardLoop.playback, "loop", "canonical playback reaches the prepared clip")
  Assert.equal(select(1, sampledFrame(forwardLoop, 0)), 1, "canonical forward loop starts on frame 1")
  Assert.equal(select(1, sampledFrame(forwardLoop, 10)), 2, "canonical forward loop re-enters at the suffix start")
  Assert.equal(select(1, sampledFrame(forwardLoop, 13)), 3, "canonical forward loop advances through the suffix")

  -- Canonical reverse loop walks the whole pass and suffix backwards.
  local reverseLoop = MenuVisual.manifestClip({
    frames = { canonicalFrame("r-1", 2), canonicalFrame("r-2", 3), canonicalFrame("r-3", 5) },
    direction = "reverse",
    playback = "loop",
    loopFrom = 2,
  }, "sprite sequence cursor")
  Assert.equal(reverseLoop.direction, "reverse", "canonical reverse direction reaches the prepared clip")
  Assert.equal(reverseLoop.playback, "loop", "canonical reverse playback reaches the prepared clip")
  Assert.equal(select(1, sampledFrame(reverseLoop, 0)), 3, "canonical reverse loop starts on the last frame")
  Assert.equal(select(1, sampledFrame(reverseLoop, 5)), 2, "canonical reverse loop walks backwards")
  Assert.equal(select(1, sampledFrame(reverseLoop, 10)), 3, "canonical reverse loop re-enters the suffix from its end")
  Assert.equal(select(1, sampledFrame(reverseLoop, 15)), 2, "canonical reverse loop walks the suffix backwards")

  -- Canonical reverse once clamps on frame 1, matching the legacy
  -- reverse playMode mapping.
  local reverseOnce = MenuVisual.manifestClip({
    frames = { canonicalFrame("o-1", 2), canonicalFrame("o-2", 3), canonicalFrame("o-3", 5) },
    direction = "reverse",
    playback = "once",
    loopFrom = 1,
  }, "sprite sequence cursor")
  Assert.equal(select(1, sampledFrame(reverseOnce, 0)), 3, "canonical reverse once starts on the last frame")
  Assert.equal(select(1, sampledFrame(reverseOnce, 9999)), 1, "canonical reverse once clamps on frame 1")
  local legacyReverse = MenuVisual.manifestClip({
    frames = {
      { image = "assets/generated/menu/o-1.g4im", width = 8, height = 8, offsetX = 1, offsetY = -1, duration = 2 },
      { image = "assets/generated/menu/o-2.g4im", width = 8, height = 8, offsetX = 1, offsetY = -1, duration = 3 },
      { image = "assets/generated/menu/o-3.g4im", width = 8, height = 8, offsetX = 1, offsetY = -1, duration = 5 },
    },
    playMode = "reverse",
    loopStartFrameIdx = 0,
  }, "sprite sequence cursor")
  for _, tick in ipairs({ 0, 4, 5, 8, 9999 }) do
    Assert.equal(
      select(1, sampledFrame(reverseOnce, tick)),
      select(1, sampledFrame(legacyReverse, tick)),
      "canonical reverse sampling matches the legacy reverse playMode at tick " .. tick
    )
  end

  -- Static with direction forward keeps the one-frame rule.
  local staticForward = MenuVisual.manifestClip({
    frames = { canonicalFrame("s-1", 4) },
    direction = "forward",
    playback = "static",
    loopFrom = 1,
  }, "sprite sequence cursor")
  Assert.equal(staticForward.direction, "forward", "static forward keeps its direction")
  Assert.equal(staticForward.playback, "once", "static forward normalizes to one-frame once")
  Assert.equal(select(1, sampledFrame(staticForward, 9999)), 1, "static forward never drifts")
end

function T.manifest_clip_rejects_unsupported_combinations_with_its_context()
  local MenuVisual = menuVisualModule()
  local function rejected(record, why)
    local ok, failure = pcall(MenuVisual.manifestClip, record, "common clip soil")
    Assert.isFalse(ok, why)
    Assert.isTrue(
      tostring(failure):find("common clip soil", 1, true) ~= nil,
      why .. " names its context: " .. tostring(failure)
    )
  end

  rejected({
    frames = { berryFrame("a", 2), berryFrame("b", 2) },
    playback = "static",
    loopFrom = 1,
  }, "a static clip with more than one frame fails")
  rejected({
    frames = { berryFrame("a", 2) },
    playback = "loop",
    loopFrom = 1,
    totalTicks = 99,
  }, "a totalTicks that disagrees with its frames fails")
  rejected({
    frames = { berryFrame("a", 2) },
    playback = "bounce",
    loopFrom = 1,
  }, "an unknown playback fails")
  rejected({
    frames = { berryFrame("a", 2) },
    playMode = "sideways",
    loopStartFrameIdx = 0,
  }, "an unknown playMode fails")
  rejected({
    frames = { berryFrame("a", 2) },
    playback = "loop",
    playMode = "forward_loop",
    loopFrom = 1,
  }, "carrying both playback spellings fails")
  rejected({
    frames = { berryFrame("a", 2) },
    playMode = "forward_loop",
    loopFrom = 1,
  }, "a one-based loopFrom beside playMode fails")
  rejected({
    frames = { berryFrame("a", 2) },
    playback = "loop",
    loopStartFrameIdx = 0,
  }, "a zero-based loop index beside playback fails")
  rejected({
    frames = { berryFrame("a", 2) },
    playback = "loop",
    loopFrom = 1,
    hideAtFrame = 1,
  }, "hideAtFrame fails instead of being silently dropped")
  rejected({
    frames = { berryFrame("a", 2) },
    playback = "loop",
    loopFrom = 1,
    direction = "sideways",
  }, "an unknown canonical direction fails")
  rejected({
    frames = { berryFrame("a", 2) },
    direction = "forward",
    playMode = "forward_loop",
    loopStartFrameIdx = 0,
  }, "a canonical direction beside playMode fails")
  rejected({
    frames = { berryFrame("a", 2) },
    playback = "static",
    loopFrom = 1,
    direction = "reverse",
  }, "a static clip with the reverse direction fails")
  rejected({
    frames = { berryFrame("a", 2) },
    loopFrom = 1,
  }, "a clip with neither playback spelling fails")
  rejected({
    frames = { [2] = berryFrame("b", 2) },
    playback = "loop",
    loopFrom = 1,
  }, "sparse manifest frames fail")

  local twoDurations = berryFrame("a", 2)
  twoDurations.durationTicks = 2
  rejected({
    frames = { twoDurations },
    playback = "once",
    loopFrom = 1,
  }, "a frame with two duration spellings fails")
  local noDuration = visualRecord("a", 0, 0)
  rejected({
    frames = { noDuration },
    playback = "once",
    loopFrom = 1,
  }, "a frame without any duration spelling fails")
  local indirection = { visual = "syn-lookup", durationTicks = 2 }
  rejected({
    frames = { indirection },
    playback = "once",
    loopFrom = 1,
  }, "a frame naming its visual indirectly fails instead of guessing a lookup")

  Assert.isFalse(pcall(MenuVisual.manifestClip, { frames = { berryFrame("a", 1) } }, nil), "a contextless manifest clip fails")
end

function T.manifest_clip_elapsed_scale_record_and_option_agree_or_fail_with_context()
  local MenuVisual = menuVisualModule()
  local function record(elapsedScale)
    local result = {
      frames = { berryFrame("soil-1", 2), berryFrame("soil-2", 3) },
      playback = "loop",
      loopFrom = 2,
    }
    if elapsedScale ~= nil then
      result.elapsedScale = elapsedScale
    end
    return result
  end

  local fromRecord = MenuVisual.manifestClip(record(2), "common clip soil")
  Assert.equal(fromRecord.elapsedScale, 2, "a record elapsed scale reaches the prepared clip")
  Assert.equal(select(1, sampledFrame(fromRecord, 3)), 2, "a record scale of two advances two canonical ticks per caller frame")

  local agreeing = MenuVisual.manifestClip(record(2), "common clip soil", { elapsedScale = 2 })
  Assert.equal(agreeing.elapsedScale, 2, "an option agreeing with the record is accepted")

  local fromOption = MenuVisual.manifestClip(record(nil), "common clip soil", { elapsedScale = 3 })
  Assert.equal(fromOption.elapsedScale, 3, "an option-only elapsed scale reaches the prepared clip")

  local defaulted = MenuVisual.manifestClip(record(nil), "common clip soil")
  Assert.equal(defaulted.elapsedScale, 1, "neither record nor option keeps the default scale of one")

  local function rejected(candidate, opts, why)
    local ok, failure = pcall(MenuVisual.manifestClip, candidate, "common clip soil", opts)
    Assert.isFalse(ok, why)
    Assert.isTrue(
      tostring(failure):find("common clip soil", 1, true) ~= nil,
      why .. " names its context: " .. tostring(failure)
    )
  end
  rejected(record(2), { elapsedScale = 3 }, "a record/option elapsed scale conflict fails")
  rejected(record(0), nil, "a zero record elapsed scale fails")
  rejected(record(nil), { elapsedScale = 0 }, "a zero option elapsed scale fails")
  rejected(record(nil), { elapsedScale = 1.5 }, "a fractional option elapsed scale fails")
  rejected(record(nil), { bogus = 2 }, "an unknown manifest clip option fails")
end

return { tests = T }
