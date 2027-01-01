-- Shared application display policy: actual host surfaces classify into one
-- of four configurations before any application geometry is fitted. A
-- genuine world/auxiliary pair is dual; a near-4:3 single surface stays a
-- fullscreen native surface across decorations (enter within 12 logical
-- pixels per edge, retain within 14); anything else is a wide or tall
-- surface that frames the application in a static centered box. The band and
-- its hysteresis are one shared contract, not per-application heuristics.

local Assert = require("tests.support.Assert")
local FieldDialogueTheme = require("libs.hgss.src.ui.FieldDialogueTheme")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = { tests = {} }

local function surface(id, width, height, opts)
  opts = opts or {}
  return {
    id = id,
    rect = { x = 0, y = 0, width = width, height = height },
    role = opts.role or "world",
    touch = opts.touch == true,
  }
end

local function singleSurface(width, height, opts)
  return ScreenTopology.oneDisplay(surface("main", width, height, opts))
end

local function worldAuxiliaryPair()
  return ScreenTopology.dualDisplay(
    surface("upper", 256, 192, { role = "world" }),
    surface("lower", 256, 192, { role = "auxiliary", touch = true })
  )
end

-- The shared policy module owns classification; the per-application gutter
-- heuristics it replaces cannot answer it.
local function sharedPolicy()
  local ok, module = pcall(require, "libs.ui.src.ApplicationLayout")
  Assert.isTrue(ok, "one shared policy must classify actual host surfaces into display configurations")
  return module
end

local function measure(topology, width, height, pixelRatio)
  return {
    width = width,
    height = height,
    topology = topology,
    pixelRatio = pixelRatio or 1,
  }
end

function T.tests.near_native_single_surfaces_stay_fullscreen_instead_of_framing()
  local policy = sharedPolicy()
  for _, size in ipairs({
    { width = 640, height = 480 },
    { width = 640, height = 456 },
    { width = 750, height = 560 },
  }) do
    local configuration = policy.classify(measure(singleSurface(size.width, size.height), size.width, size.height))
    Assert.equal(configuration, "nativeLike", size.width .. "x" .. size.height .. " stays a fullscreen native surface")
  end
end

function T.tests.far_surfaces_fall_to_wide_or_tall_by_aspect()
  local policy = sharedPolicy()
  local wide = policy.classify(measure(singleSurface(1920, 1080), 1920, 1080))
  Assert.equal(wide, "wide", "a 16:9 host frames the application in a static box")
  for _, size in ipairs({
    { width = 390, height = 844 },
    { width = 512, height = 512 },
  }) do
    local configuration = policy.classify(measure(singleSurface(size.width, size.height), size.width, size.height))
    Assert.equal(configuration, "tall", size.width .. "x" .. size.height .. " frames the application in a static box")
  end
end

function T.tests.a_genuine_world_auxiliary_pair_is_dual()
  local policy = sharedPolicy()
  Assert.equal(
    policy.classify(measure(worldAuxiliaryPair(), 256, 384)),
    "dualDisplay",
    "a world/auxiliary role pair classifies before any aspect heuristic"
  )
end

function T.tests.application_frame_insets_are_fresh_shared_geometry()
  local policy = sharedPolicy()
  local insets = policy.applicationFrameInsets()
  Assert.deepEqual(insets, { left = 8, top = 7, right = 8, bottom = 7 })
  Assert.isTrue(insets ~= policy.applicationFrameInsets(), "insets are fresh records")
end

function T.tests.native_classification_has_stable_hysteresis()
  local policy = sharedPolicy()
  -- Aspect errors just inside the entry band hold the native surface, just
  -- past the retain band leave it, and re-entry needs the entry band again.
  local held = policy.classify(measure(singleSurface(640, 480), 640, 480))
  Assert.equal(held, "nativeLike", "the reference surface starts native")
  local function classifyAt(width, height, previous)
    return policy.classify(measure(singleSurface(width, height), width, height), previous)
  end
  -- 640x458 is a ~6.1 error: inside both bands, so it stays native.
  Assert.equal(classifyAt(640, 458, held), "nativeLike", "an error inside the entry band stays native")
  -- 640x436 is a ~12.9 error: past entry, inside retain, so it stays native.
  Assert.equal(classifyAt(640, 436, held), "nativeLike", "an error inside the retain band stays native")
  -- 640x430 is a ~14.9 error: past retain, so it leaves native for a static frame.
  local framed = classifyAt(640, 430, held)
  Assert.isTrue(framed == "wide" or framed == "tall", "an error past the retain band leaves native")
  -- Back at a ~12.9 error without native history, the entry band refuses it.
  Assert.equal(classifyAt(640, 436, framed), framed, "re-entry into native needs the entry band again")
end

local function selectionFor(topology, width, height, pixelRatio)
  local policy = sharedPolicy()
  return policy.selectSurfaces(measure(topology, width, height, pixelRatio))
end

local function layoutContext(measurement, configuration, nativeLikeInterface)
  local policy = sharedPolicy()
  local selection = policy.selectSurfaces(measurement)
  return {
    measurement = measurement,
    configuration = configuration,
    primary = selection.primary,
    secondary = selection.secondary,
    nativeLikeInterface = nativeLikeInterface,
  }
end

function T.tests.two_arbitrary_surfaces_without_an_auxiliary_role_are_not_dual()
  local policy = sharedPolicy()
  local topology = ScreenTopology.new({
    surfaces = {
      surface("left", 1920, 1080, { role = "world" }),
      surface("right", 1920, 1080, { role = "world" }),
    },
  })
  Assert.equal(
    policy.classify(measure(topology, 3840, 1080)),
    "wide",
    "two world surfaces classify by aspect, never as a DS pair"
  )
end

function T.tests.dual_pairing_ignores_touch_flags()
  local policy = sharedPolicy()
  local topology = ScreenTopology.dualDisplay(
    surface("upper", 256, 192, { role = "world", touch = false }),
    surface("lower", 256, 192, { role = "auxiliary", touch = false })
  )
  Assert.equal(
    policy.classify(measure(topology, 256, 384)),
    "dualDisplay",
    "world/auxiliary roles pair with or without touch"
  )
end

function T.tests.usable_bounds_exclude_reservations_and_prefer_the_largest_free_region()
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 640, height = 480 },
    role = "world",
    touch = false,
    occupiedRegions = { { x = 0, y = 400, width = 640, height = 80 } },
  })
  local selection = selectionFor(topology, 640, 480)
  local usable = assert(selection.primary.usableBounds, "a reserved surface keeps its free region")
  Assert.deepEqual(
    usable,
    { x = 0, y = 0, width = 640, height = 400 },
    "the keyboard reservation leaves the largest free rectangle"
  )
end

function T.tests.a_fully_occupied_surface_is_temporarily_not_presentable()
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 100, height = 100 },
    role = "world",
    touch = false,
    occupiedRegions = { { x = 0, y = 0, width = 100, height = 100 } },
  })
  local selection = selectionFor(topology, 100, 100)
  Assert.isNil(selection.primary.usableBounds, "total occlusion retains state with no pointer target")
end

function T.tests.fullscreen_fits_from_ui_bounds_with_integer_pixels()
  local policy = sharedPolicy()
  local measurement = measure(singleSurface(640, 480), 640, 480)
  local context = layoutContext(measurement, "nativeLike")
  local geometry = policy.fullscreen(context, { id = "content", width = 256, height = 192 })
  local placement = assert(geometry.placements["content"], "the native pane places")
  Assert.equal(placement.pixelScale, 2, "640x480 fits the native surface at 2x")
  Assert.equal(placement.logicalWidth, 256, "the logical surface stays canonical")
  Assert.equal(placement.logicalHeight, 192, "the logical surface stays canonical")
  local untyped = geometry --[[@as table<string, unknown>]]
  Assert.isNil(untyped.fadeCoverage, "fullscreen names no transition region")
  Assert.deepEqual(geometry.frames, {}, "fullscreen carries no frame")
end

function T.tests.fullscreen_without_drawable_space_returns_an_empty_geometry()
  local policy = sharedPolicy()
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 100, height = 100 },
    role = "world",
    touch = false,
    occupiedRegions = { { x = 0, y = 0, width = 100, height = 100 } },
  })
  local context = layoutContext(measure(topology, 100, 100), "nativeLike")
  local geometry = policy.fullscreen(context, { id = "content", width = 256, height = 192 })
  Assert.deepEqual(geometry.placements, {}, "occlusion publishes no panes")
  local untyped = geometry --[[@as table<string, unknown>]]
  Assert.isNil(untyped.fadeCoverage, "occlusion publishes no transition coverage")
end

function T.tests.framed_static_box_carries_the_complete_outer_frame()
  local policy = sharedPolicy()
  local measurement = measure(singleSurface(1280, 720), 1280, 720)
  local context = layoutContext(measurement, "wide")
  local geometry =
    assert(policy.framed(context, { id = "content", width = 256, height = 192 }), "a 720p host frames the content")
  local frame = assert(geometry.frames, "wide carries its frame list")[1]
  local insets = FieldDialogueTheme.applicationFrameInsets()
  Assert.notNil(frame, "one outer frame decorates the pane")
  Assert.equal(
    frame.placement.logicalWidth,
    256 + insets.left + insets.right,
    "the outer frame adds left and right room"
  )
  Assert.equal(frame.placement.logicalHeight, 192 + insets.top + insets.bottom, "the outer frame adds the cap rows")
  Assert.deepEqual(
    frame.contentBox,
    { x = insets.left, y = insets.top, width = 256, height = 192 },
    "the body starts inside the exterior insets"
  )
  local untyped = geometry --[[@as table<string, unknown>]]
  Assert.isNil(untyped.fadeCoverage, "a static frame owns no transition region")
  local body = assert(geometry.placements["content"], "the framed pane places")
  Assert.deepEqual(
    { body.logicalWidth, body.logicalHeight },
    { 256, 192 },
    "the body keeps canonical content dimensions"
  )
  Assert.near(
    (body.origin.x - frame.placement.origin.x) / frame.placement.scale,
    insets.left,
    1e-9,
    "the body starts inside the left frame edge"
  )
  Assert.near(
    (body.origin.y - frame.placement.origin.y) / frame.placement.scale,
    insets.top,
    1e-9,
    "the body starts below the top frame edge"
  )
  Assert.deepEqual(
    body.crop or { left = 0, right = 0, top = 0, bottom = 0 },
    { left = 0, right = 0, top = 0, bottom = 0 },
    "a visible frame never coexists with body crop"
  )
end

function T.tests.framed_selects_physical_integer_scale_through_the_framebuffer_ratio()
  local policy = sharedPolicy()
  for _, case in ipairs({ { pixelRatio = 2 }, { pixelRatio = 1.25 } }) do
    local measurement = measure(singleSurface(1280, 720), 1280, 720, case.pixelRatio)
    local context = layoutContext(measurement, "wide")
    local geometry =
      assert(policy.framed(context, { id = "content", width = 256, height = 192 }), "a 720p host frames the content")
    local frame = assert(geometry.frames, "wide carries its frame list")[1]
    local outer = assert(frame and frame.placement, "the outer frame places")
    Assert.isTrue(
      outer.pixelScale ~= nil and outer.pixelScale >= 1 and outer.pixelScale % 1 == 0,
      "ratio " .. case.pixelRatio .. " fits the complete frame at an integer physical scale"
    )
    Assert.near(
      outer.scale,
      outer.pixelScale / case.pixelRatio,
      1e-9,
      "the host scale is the physical scale over the framebuffer ratio"
    )
    local insets = FieldDialogueTheme.applicationFrameInsets()
    Assert.equal(outer.logicalWidth, 256 + insets.left + insets.right, "the outer frame keeps its exterior width")
    Assert.equal(outer.logicalHeight, 192 + insets.top + insets.bottom, "the outer frame keeps its exterior height")
  end
end

function T.tests.framed_falls_back_when_no_integer_frame_fits()
  local policy = sharedPolicy()
  local measurement = measure(singleSurface(200, 150), 200, 150)
  local context = layoutContext(measurement, "wide")
  Assert.isNil(
    policy.framed(context, { id = "content", width = 256, height = 192 }),
    "a tiny host needs the nativeLike fallback"
  )
end

function T.tests.native_dual_fits_each_surface_independently()
  local policy = sharedPolicy()
  local measurement = measure(worldAuxiliaryPair(), 256, 384)
  local context = layoutContext(measurement, "dualDisplay")
  local geometry = policy.nativeDual(
    context,
    { id = "upper", width = 256, height = 192 },
    { id = "lower", width = 256, height = 192 }
  )
  Assert.notNil(geometry.placements["upper"], "the world pane places")
  Assert.notNil(geometry.placements["lower"], "the auxiliary pane places")
  local untyped = geometry --[[@as table<string, unknown>]]
  Assert.isNil(untyped.fadeCoverage, "dual geometry names no transition region")
end

function T.tests.side_by_side_shares_one_scale_with_no_gap()
  local policy = sharedPolicy()
  local measurement = measure(singleSurface(1280, 720), 1280, 720)
  local context = layoutContext(measurement, "wide")
  local geometry = assert(
    policy.sideBySide(context, { id = "upper", width = 256, height = 192 }, { id = "lower", width = 256, height = 192 }),
    "a 720p host pairs two native panes"
  )
  local upper = assert(geometry.placements["upper"], "the upper pane places")
  local lower = assert(geometry.placements["lower"], "the lower pane places")
  Assert.equal(upper.pixelScale, lower.pixelScale, "a pair never fits its panes independently")
  local untyped = geometry --[[@as table<string, unknown>]]
  Assert.isNil(untyped.fadeCoverage, "a composed pair names no transition region")
end

function T.tests.stacked_returns_nil_when_the_envelope_cannot_fit()
  local policy = sharedPolicy()
  local measurement = measure(singleSurface(300, 200), 300, 200)
  local context = layoutContext(measurement, "tall")
  Assert.isNil(
    policy.stacked(context, { id = "upper", width = 256, height = 192 }, { id = "lower", width = 256, height = 192 }),
    "an unfittable envelope needs the nativeLike fallback"
  )
end

-- Static single-pane boxes fit the complete outer frame (content plus the
-- published exterior insets around the body) centered at integer scale
-- with no remembered position
function T.tests.framed_single_pane_centers_the_complete_outer_frame()
  local policy = sharedPolicy()
  for _, size in ipairs({ { width = 1280, height = 720 }, { width = 390, height = 844 } }) do
    local measurement = measure(singleSurface(size.width, size.height), size.width, size.height)
    local configuration = policy.classify(measurement)
    local context = layoutContext(measurement, configuration)
    local geometry =
      assert(policy.framed(context, { id = "content", width = 256, height = 192 }), "a host frames the content")
    local placement = assert(geometry.placements["content"], "the framed pane places")
    Assert.equal(placement.logicalWidth, 256, "the framed body keeps its canonical width")
    Assert.equal(placement.logicalHeight, 192, "the framed body keeps its canonical height")
    Assert.isTrue(
      placement.pixelScale ~= nil and placement.pixelScale >= 1,
      "the framed body keeps an integer scale at or above 1x"
    )
    local frame = assert(geometry.frames, "framed geometry carries its frame list")[1]
    local insets = FieldDialogueTheme.applicationFrameInsets()
    Assert.notNil(frame, "one outer frame decorates the pane")
    Assert.deepEqual(
      frame.contentBox,
      { x = insets.left, y = insets.top, width = 256, height = 192 },
      "the content box sits inside the exterior insets"
    )
    local bodyPlacement = assert(geometry.placements["content"], "the framed pane places")
    local crop = bodyPlacement.crop or { left = 0, right = 0, top = 0, bottom = 0 }
    Assert.deepEqual(crop, { left = 0, right = 0, top = 0, bottom = 0 }, "decorated bodies never crop")
    Assert.deepEqual(
      bodyPlacement.visibleLogicalRect,
      { x = 0, y = 0, width = 256, height = 192 },
      "decorated bodies keep every source pixel visible"
    )
    local untyped = geometry --[[@as table<string, unknown>]]
    Assert.isNil(untyped.window, "static frames carry no window state")
    local first = geometry.placements["content"].frame
    local second =
      assert(policy.framed(context, { id = "content", width = 256, height = 192 }), "a second resolve places")
    Assert.deepEqual(second.placements["content"].frame, first, "repeated resolves stay centered")
  end
end

function T.tests.framed_returns_nil_when_no_complete_frame_fits()
  local policy = sharedPolicy()
  local measurement = measure(singleSurface(200, 150), 200, 150)
  local context = layoutContext(measurement, "wide")
  Assert.isNil(
    policy.framed(context, { id = "content", width = 256, height = 192 }),
    "a tiny host needs the nativeLike fallback"
  )
end

-- Same-display pairs frame their common envelope once: one exterior inset
-- ring around the combined envelope, never once per pane.
function T.tests.same_display_pair_frames_its_envelope_once()
  local policy = sharedPolicy()
  local wide = layoutContext(measure(singleSurface(1280, 720), 1280, 720), "wide")
  local side = assert(
    policy.sideBySide(wide, { id = "upper", width = 256, height = 192 }, { id = "lower", width = 256, height = 192 }),
    "a 720p host pairs two native panes"
  )
  local frame = assert(side.frames, "the pair carries its frame list")[1]
  local insets = FieldDialogueTheme.applicationFrameInsets()
  Assert.notNil(frame, "one outer frame decorates the pair envelope")
  Assert.equal(frame.placement.logicalWidth, 512 + insets.left + insets.right, "the pair frame adds side room once")
  Assert.equal(frame.placement.logicalHeight, 192 + insets.top + insets.bottom, "the pair frame adds caps once")
  Assert.deepEqual(
    frame.contentBox,
    { x = insets.left, y = insets.top, width = 512, height = 192 },
    "the pair envelope starts inside the full exterior frame"
  )
  local tall = layoutContext(measure(singleSurface(390, 844), 390, 844), "tall")
  local stacked = assert(
    policy.stacked(tall, { id = "upper", width = 256, height = 192 }, { id = "lower", width = 256, height = 192 }),
    "a tall host stacks two native panes"
  )
  local vertical = assert(stacked.frames, "the stack carries its frame list")[1]
  Assert.notNil(vertical, "one outer frame decorates the stacked envelope")
  Assert.equal(
    vertical.placement.logicalWidth,
    256 + insets.left + insets.right,
    "the stacked frame adds side room once"
  )
  Assert.equal(vertical.placement.logicalHeight, 384 + insets.top + insets.bottom, "the stacked frame adds caps once")
  Assert.deepEqual(
    vertical.contentBox,
    { x = insets.left, y = insets.top, width = 256, height = 384 },
    "the stacked envelope starts inside the full exterior frame"
  )
end

-- Undecorated centering keeps canonical content at integer scale with no
-- frame record for surfaces that publish no outer decoration.
function T.tests.centered_pane_carries_no_decoration()
  local policy = sharedPolicy()
  local measurement = measure(singleSurface(1280, 720), 1280, 720)
  local context = layoutContext(measurement, "wide")
  local geometry =
    assert(policy.centered(context, { id = "content", width = 256, height = 192 }), "a host centers the content")
  local placement = assert(geometry.placements["content"], "the centered pane places")
  Assert.equal(placement.logicalWidth, 256, "the centered body keeps its canonical width")
  Assert.equal(placement.logicalHeight, 192, "the centered body keeps its canonical height")
  Assert.deepEqual(geometry.frames or {}, {}, "centered geometry carries no frame")
end

-- Cover-or-frame never pairs crop with chrome: a placement whose visible
-- clip already fills its target publishes with no frame, an underfilled
-- target refits as a complete zero-crop decorated box, and a host below
-- any complete frame keeps its constrained candidate instead of a clipped
-- border.
function T.tests.cover_or_frame_prefers_full_coverage_then_decoration()
  local policy = sharedPolicy()
  local native = { id = "content", width = 256, height = 192 }
  local exact = layoutContext(measure(singleSurface(512, 384), 512, 384), "nativeLike")
  local covered = policy.coverOrFrame(exact, native, {})
  Assert.deepEqual(covered.frames, {}, "full target coverage publishes no frame")
  local wide = layoutContext(measure(singleSurface(750, 560), 750, 560), "nativeLike")
  local decorated = policy.coverOrFrame(wide, native, {})
  local body = assert(decorated.placements["content"], "the underfilled pane refits")
  Assert.deepEqual(
    body.crop or { left = 0, right = 0, top = 0, bottom = 0 },
    { left = 0, right = 0, top = 0, bottom = 0 },
    "a visible frame never coexists with body crop"
  )
  local frame = assert(decorated.frames, "the refit owns its frame list")[1]
  local insets = FieldDialogueTheme.applicationFrameInsets()
  Assert.notNil(frame, "one outer frame decorates the refit pane")
  Assert.equal(frame.placement.logicalWidth, 256 + insets.left + insets.right, "the refit frame adds side room")
  Assert.equal(
    frame.placement.logicalHeight,
    192 + insets.top + insets.bottom,
    "the refit frame reserves the top and bottom"
  )
  Assert.deepEqual(
    frame.contentBox,
    { x = insets.left, y = insets.top, width = 256, height = 192 },
    "the refit body starts inside the exterior insets"
  )
  local tiny = layoutContext(measure(singleSurface(200, 150), 200, 150), "nativeLike")
  local constrained = policy.coverOrFrame(tiny, native, {})
  Assert.deepEqual(constrained.frames, {}, "a host below any frame keeps no clipped chrome")
  Assert.isNil(constrained.placements["content"], "a fixed source surface with no safe integer fit is unavailable")
end

function T.tests.emergency_body_keeps_a_chosen_final_body_operable()
  local policy = sharedPolicy()
  local measurement = measure(singleSurface(200, 150), 200, 150)
  local context = layoutContext(measurement, "nativeLike")
  Assert.isNil(
    policy.fullscreen(context, { id = "content", width = 256, height = 192 }).placements["content"],
    "the shared query preserves the failure signal"
  )
  local geometry = policy.emergencyBody(context, { id = "content", width = 256, height = 192 })
  local placement = assert(geometry.placements["content"], "the explicit emergency body places")
  Assert.isTrue(placement.scale < 1, "the emergency body fits below 1x")
  Assert.deepEqual(
    placement.visibleLogicalRect or { x = 0, y = 0, width = 256, height = 192 },
    { x = 0, y = 0, width = 256, height = 192 },
    "the emergency body hides nothing instead of going blank"
  )
end

-- Same-display pairs share one integer scale with no synthetic gap: the
-- lower pane starts exactly where the upper pane ends, and the common
-- envelope spans both panes with no gap.
function T.tests.paired_panes_are_edge_adjacent_with_a_common_envelope()
  local policy = sharedPolicy()
  local wide = layoutContext(measure(singleSurface(1280, 720), 1280, 720), "wide")
  local side = assert(
    policy.sideBySide(wide, { id = "upper", width = 256, height = 192 }, { id = "lower", width = 256, height = 192 }),
    "a 720p host pairs two native panes"
  )
  local upper = assert(side.placements["upper"], "the upper pane places")
  local lower = assert(side.placements["lower"], "the lower pane places")
  Assert.near(upper.frame.x + upper.frame.width, lower.frame.x, 1e-6, "horizontal panes touch with no gap")
  local wideEnvelope = assert(side.envelope, "the pair publishes its common envelope")
  Assert.equal(
    wideEnvelope.logicalWidth,
    upper.logicalWidth + lower.logicalWidth,
    "the horizontal envelope spans both panes"
  )
  Assert.equal(wideEnvelope.logicalHeight, upper.logicalHeight, "the horizontal envelope keeps pane height")
  local tall = layoutContext(measure(singleSurface(390, 844), 390, 844), "tall")
  local stacked = assert(
    policy.stacked(tall, { id = "upper", width = 256, height = 192 }, { id = "lower", width = 256, height = 192 }),
    "a tall host stacks two native panes"
  )
  local top = assert(stacked.placements["upper"], "the top pane places")
  local bottom = assert(stacked.placements["lower"], "the bottom pane places")
  Assert.near(top.frame.y + top.frame.height, bottom.frame.y, 1e-6, "vertical panes touch with no gap")
  local tallEnvelope = assert(stacked.envelope, "the stack publishes its common envelope")
  Assert.equal(tallEnvelope.logicalWidth, top.logicalWidth, "the vertical envelope keeps pane width")
  Assert.equal(
    tallEnvelope.logicalHeight,
    top.logicalHeight + bottom.logicalHeight,
    "the vertical envelope spans both panes"
  )
end

function T.tests.unequal_pair_subplacements_align_to_hidpi_pixels_at_odd_bounds()
  local policy = sharedPolicy()
  local ratio = 1.25
  local measurement = measure(singleSurface(1281, 721), 1281, 721, ratio)
  local context = layoutContext(measurement, "wide")
  local geometry = assert(
    policy.sideBySide(context, { id = "upper", width = 256, height = 192 }, { id = "lower", width = 240, height = 160 }),
    "the odd wide host fits an unequal pane pair"
  )
  local upper = assert(geometry.placements["upper"])
  local lower = assert(geometry.placements["lower"])
  Assert.equal(upper.pixelScale, lower.pixelScale, "paired panes keep one shared physical scale")
  for _, placement in ipairs({ upper, lower }) do
    Assert.near(placement.scale * ratio, placement.pixelScale, 1e-9, "host scale resolves to integer pixels")
    Assert.near(placement.origin.x * ratio, math.floor(placement.origin.x * ratio + 0.5), 1e-9)
    Assert.near(placement.origin.y * ratio, math.floor(placement.origin.y * ratio + 0.5), 1e-9)
  end
end

-- Explicit fractional fitting across host shapes through the shared
-- placement owner: a width-limited phone and a height-limited host each
-- spend their assigned rectangle without cropping, integer-only preference
-- caps never narrow the fit, genuine dual surfaces keep independent scales,
-- and a reserved touch pad only shrinks the fitting region.
function T.tests.fit_spends_the_assigned_rectangle_on_constrained_and_dual_hosts()
  local policy = sharedPolicy()
  local function fitMeasure(topology, width, height, ratio)
    local measured = measure(topology, width, height, ratio)
    measured.menuScaleMode = "fit"
    measured.signature = "fit-matrix:" .. width .. "x" .. height
    return measured
  end
  local tall = policy.fullscreen(
    layoutContext(fitMeasure(singleSurface(360, 800, { touch = true }), 360, 800, 2), "tall"),
    { id = "content", width = 256, height = 192 }
  )
  local tallPane = assert(tall.placements["content"], "a tall phone fits its fixed pane")
  Assert.near(tallPane.scale, 360 / 256, 1e-9, "a tall phone spends its full width")
  Assert.equal(tallPane.pixelMode, "fit", "the width-limited fit carries the explicit marker")
  Assert.near(tallPane.pixelScale, 2.8125, 1e-9, "a 720-physical-pixel width magnifies 2.8125x")
  Assert.deepEqual(
    tallPane.visibleLogicalRect,
    { x = 0, y = 0, width = 256, height = 192 },
    "the width-limited fit hides nothing"
  )
  local short = policy.fullscreen(
    layoutContext(fitMeasure(singleSurface(800, 300), 800, 300, 1.25), "wide"),
    { id = "content", width = 256, height = 192 },
    { preferredScale = 1 }
  )
  local shortPane = assert(short.placements["content"], "a short wide host fits its fixed pane")
  Assert.near(shortPane.scale, 300 / 192, 1e-9, "a short host fits its height instead of cropping")
  Assert.isTrue(shortPane.scale > 1, "an integer-only preference cap never narrows the fit")
  Assert.near(shortPane.pixelScale, 300 / 192 * 1.25, 1e-9, "host scale times ratio is physical")
  local pair = policy.nativeDual(
    layoutContext(
      fitMeasure(
        ScreenTopology.dualDisplay(
          surface("upper", 400, 300, { role = "world" }),
          surface("lower", 200, 150, { role = "auxiliary", touch = true })
        ),
        400,
        300,
        1
      ),
      "dualDisplay"
    ),
    { id = "upper", width = 256, height = 192 },
    { id = "lower", width = 256, height = 192 }
  )
  local upperPane = assert(pair.placements["upper"], "the world surface fits its own pane")
  local lowerPane = assert(pair.placements["lower"], "the auxiliary surface fits its own pane")
  Assert.near(upperPane.scale, 400 / 256, 1e-9, "the larger surface spends its own width")
  Assert.near(lowerPane.scale, 200 / 256, 1e-9, "the smaller surface fits below 1x on its own")
  Assert.isTrue(upperPane.scale ~= lowerPane.scale, "real dual surfaces never share one scale")
  local padded = policy.fullscreen(
    layoutContext(
      fitMeasure(
        ScreenTopology.oneDisplay({
          id = "main",
          rect = { x = 0, y = 0, width = 360, height = 800 },
          role = "world",
          touch = true,
          occupiedRegions = { { x = 0, y = 700, width = 360, height = 100 } },
        }),
        360,
        800,
        2
      ),
      "tall"
    ),
    { id = "content", width = 256, height = 192 }
  )
  local paddedPane = assert(padded.placements["content"], "a pad-reserved phone fits its fixed pane")
  Assert.near(paddedPane.frame.width, 360, 1e-9, "the reserved pad leaves the full width spendable")
  Assert.isTrue(paddedPane.frame.y + paddedPane.frame.height <= 700, "the fit stays clear of the reserved pad")
end

-- Geometry names no transition coverage and never a settled background
-- contract: placement and frames are the whole geometry record.
function T.tests.geometry_names_no_transition_coverage_and_no_settled_background()
  local policy = sharedPolicy()
  local measurement = measure(singleSurface(640, 480), 640, 480)
  local geometry =
    policy.fullscreen(layoutContext(measurement, "nativeLike"), { id = "content", width = 256, height = 192 })
  local untyped = geometry --[[@as table<string, unknown>]]
  Assert.isNil(untyped.fadeCoverage, "geometry carries no transition coverage")
  Assert.isNil(untyped.backgroundColor, "geometry carries no settled background color")
end

-- The fractional pair spends one shared magnification of the combined
-- envelope, centered in the primary usable bounds: side by side the
-- lower pane starts where the upper ends, stacked the upper ends where
-- the lower starts, and neither placement carries integer-lane fields.
function T.tests.fractional_pair_centers_one_shared_scale_in_the_usable_bounds()
  local policy = sharedPolicy()
  local upperNative = { id = "upper", width = 256, height = 192 }
  local lowerNative = { id = "lower", width = 256, height = 192 }
  local wide = layoutContext(measure(singleSurface(1000, 300), 1000, 300), "wide")
  local side = assert(policy.fractionalPair(wide, upperNative, lowerNative, true), "a wide host fits the pair")
  local sideUpper = assert(side.placements["upper"], "the upper pane places")
  local sideLower = assert(side.placements["lower"], "the lower pane places")
  Assert.deepEqual(side.frames, {}, "a fractional pair carries no frame")
  Assert.near(sideUpper.scale, 300 / 192, 1e-9, "the height limits the shared scale")
  Assert.near(sideLower.scale, sideUpper.scale, 1e-9, "both panes share one scale")
  Assert.deepEqual(
    sideUpper.frame,
    { x = 100, y = 0, width = 400, height = 300 },
    "the envelope centers horizontally in the usable bounds"
  )
  Assert.deepEqual(sideUpper.origin, { x = 100, y = 0 }, "the upper origin is its frame origin")
  Assert.deepEqual(
    sideLower.frame,
    { x = 500, y = 0, width = 400, height = 300 },
    "the lower pane starts where the upper ends"
  )
  Assert.deepEqual(sideLower.origin, { x = 500, y = 0 }, "the lower origin is its frame origin")
  Assert.equal(sideUpper.logicalWidth, 256, "the upper pane keeps its logical width")
  Assert.equal(sideUpper.logicalHeight, 192, "the upper pane keeps its logical height")
  Assert.equal(sideLower.logicalWidth, 256, "the lower pane keeps its logical width")
  Assert.equal(sideLower.logicalHeight, 192, "the lower pane keeps its logical height")
  local tall = layoutContext(measure(singleSurface(300, 1000), 300, 1000), "tall")
  local stacked = assert(policy.fractionalPair(tall, upperNative, lowerNative, false), "a tall host fits the pair")
  local stackUpper = assert(stacked.placements["upper"], "the upper pane places")
  local stackLower = assert(stacked.placements["lower"], "the lower pane places")
  Assert.deepEqual(stacked.frames, {}, "a stacked fractional pair carries no frame")
  Assert.near(stackUpper.scale, 300 / 256, 1e-9, "the width limits the shared scale")
  Assert.deepEqual(
    stackUpper.frame,
    { x = 0, y = 275, width = 300, height = 225 },
    "the envelope centers vertically in the usable bounds"
  )
  Assert.deepEqual(stackUpper.origin, { x = 0, y = 275 }, "the upper origin is its frame origin")
  Assert.deepEqual(
    stackLower.frame,
    { x = 0, y = 500, width = 300, height = 225 },
    "the lower pane starts where the upper ends"
  )
  Assert.deepEqual(stackLower.origin, { x = 0, y = 500 }, "the lower origin is its frame origin")
end

function T.tests.fractional_pair_fits_the_usable_bounds_left_by_reservations()
  local policy = sharedPolicy()
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 1000, height = 300 },
    role = "world",
    touch = false,
    occupiedRegions = { { x = 0, y = 200, width = 1000, height = 100 } },
  })
  local context = layoutContext(measure(topology, 1000, 300), "wide")
  local geometry = assert(
    policy.fractionalPair(
      context,
      { id = "upper", width = 256, height = 192 },
      { id = "lower", width = 256, height = 192 },
      true
    ),
    "the free region fits the pair"
  )
  local upper = assert(geometry.placements["upper"], "the upper pane places")
  Assert.near(upper.scale, 200 / 192, 1e-9, "the reservation shrinks the fitting region")
  Assert.isTrue(upper.frame.y + upper.frame.height <= 200, "the pair stays clear of the reservation")
end

function T.tests.fractional_pair_returns_nil_without_usable_space()
  local policy = sharedPolicy()
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 100, height = 100 },
    role = "world",
    touch = false,
    occupiedRegions = { { x = 0, y = 0, width = 100, height = 100 } },
  })
  local context = layoutContext(measure(topology, 100, 100), "wide")
  Assert.isNil(
    policy.fractionalPair(
      context,
      { id = "upper", width = 256, height = 192 },
      { id = "lower", width = 256, height = 192 },
      true
    ),
    "a fully occupied surface leaves no pair to place"
  )
end

local function assertFrameNear(placement, x, y, width, height, what)
  local frame = assert(placement.frame, what .. " carries its frame")
  Assert.near(frame.x, x, 1e-9, what .. " frame x")
  Assert.near(frame.y, y, 1e-9, what .. " frame y")
  Assert.near(frame.width, width, 1e-9, what .. " frame width")
  Assert.near(frame.height, height, 1e-9, what .. " frame height")
end

-- Unequal panes derive the envelope from the native sizes (496x192
-- side by side, 256x352 stacked here) and center each pane along the
-- cross axis inside it, while main-axis offsets stay edge-adjacent.
function T.tests.fractional_pair_scales_the_derived_envelope_for_unequal_panes()
  local policy = sharedPolicy()
  local upperNative = { id = "upper", width = 256, height = 192 }
  local lowerNative = { id = "lower", width = 240, height = 160 }
  local wide = layoutContext(measure(singleSurface(1000, 300), 1000, 300), "wide")
  local side = assert(policy.fractionalPair(wide, upperNative, lowerNative, true), "a wide host fits the pair")
  local sideUpper = assert(side.placements["upper"], "the upper pane places")
  local sideLower = assert(side.placements["lower"], "the lower pane places")
  -- Envelope 496x192 in 1000x300: scale 300/192, origin x (1000-775)/2.
  Assert.near(sideUpper.scale, 300 / 192, 1e-9, "the derived envelope height limits the shared scale")
  Assert.near(sideLower.scale, sideUpper.scale, 1e-9, "both panes share one scale")
  assertFrameNear(sideUpper, 112.5, 0, 400, 300, "the upper pane")
  assertFrameNear(sideLower, 512.5, 25, 375, 250, "the lower pane centered in the envelope height")
  Assert.near(sideLower.frame.x, sideUpper.frame.x + sideUpper.frame.width, 1e-9, "horizontal panes touch")
  local tallLowerNative = { id = "lower", width = 200, height = 160 }
  local tall = layoutContext(measure(singleSurface(300, 1000), 300, 1000), "tall")
  local stacked = assert(policy.fractionalPair(tall, upperNative, tallLowerNative, false), "a tall host fits")
  local stackUpper = assert(stacked.placements["upper"], "the upper pane places")
  local stackLower = assert(stacked.placements["lower"], "the lower pane places")
  -- Envelope 256x352 in 300x1000: scale 300/256, origin y (1000-412.5)/2.
  Assert.near(stackUpper.scale, 300 / 256, 1e-9, "the derived envelope width limits the shared scale")
  assertFrameNear(stackUpper, 0, 293.75, 300, 225, "the upper pane")
  assertFrameNear(stackLower, 32.8125, 518.75, 234.375, 187.5, "the lower pane centered in the envelope width")
  Assert.near(stackLower.frame.y, stackUpper.frame.y + stackUpper.frame.height, 1e-9, "vertical panes touch")
  -- An odd cross-axis difference still centers exactly: (192-161)/2 logical
  -- pixels at the shared scale, never snapped to a whole logical pixel.
  local oddSide = assert(
    policy.fractionalPair(wide, upperNative, { id = "lower", width = 240, height = 161 }, true),
    "a wide host fits the odd pair"
  )
  local oddLower = assert(oddSide.placements["lower"], "the odd lower pane places")
  assertFrameNear(oddLower, 512.5, 15.5 * (300 / 192), 375, 161 * (300 / 192), "the exactly centered lower pane")
end

local function recordingBuildPlan(calls)
  return function(context, geometry, view)
    calls[#calls + 1] = { context = context, geometry = geometry, view = view }
    local plan = { recordedGeometry = geometry }
    return plan --[[@as ApplicationPlan]]
  end
end

function T.tests.pair_defaults_routes_each_case_geometry_to_the_builder()
  local policy = sharedPolicy()
  local upperNative = { id = "upper", width = 256, height = 192 }
  local lowerNative = { id = "lower", width = 256, height = 192 }
  local calls = {}
  local defaults = policy.pairDefaults(upperNative, lowerNative, recordingBuildPlan(calls))
  Assert.keySet(defaults, "dualDisplay,nativeLike,tall,wide", "pair defaults carry exactly the four cases")
  for _, key in ipairs({ "dualDisplay", "nativeLike", "wide", "tall" }) do
    Assert.equal(type(defaults[key]), "function", key .. " is a resolver")
  end
  local view = { marker = "view" }
  local wideContext = layoutContext(measure(singleSurface(1280, 720), 1280, 720), "wide")
  defaults.wide(wideContext, view)
  local wideCall = calls[#calls]
  Assert.isTrue(wideCall.context == wideContext, "the builder receives the context")
  Assert.isTrue(wideCall.view == view, "the builder receives the view")
  local wideGeometry = assert(wideCall.geometry, "a wide display routes its pair geometry")
  Assert.notNil(wideGeometry.placements["upper"], "side-by-side places the upper pane")
  Assert.notNil(wideGeometry.placements["lower"], "side-by-side places the lower pane")
  Assert.notNil(wideGeometry.envelope, "side-by-side geometry, not the fractional fallback, reaches the builder")
  local tallContext = layoutContext(measure(singleSurface(390, 844), 390, 844), "tall")
  defaults.tall(tallContext, view)
  local tallGeometry = assert(calls[#calls].geometry, "a tall display routes its pair geometry")
  Assert.notNil(tallGeometry.envelope, "stacked geometry reaches the builder on a tall display")
  local dualContext = layoutContext(measure(worldAuxiliaryPair(), 256, 384), "dualDisplay")
  defaults.dualDisplay(dualContext, view)
  local dualGeometry = assert(calls[#calls].geometry, "a dual display routes its pair geometry")
  Assert.notNil(dualGeometry.placements["upper"], "native dual places the upper pane")
  Assert.notNil(dualGeometry.placements["lower"], "native dual places the lower pane")
end

function T.tests.pair_defaults_falls_back_to_the_fractional_pair_when_the_integer_pair_cannot_fit()
  local policy = sharedPolicy()
  local upperNative = { id = "upper", width = 256, height = 192 }
  local lowerNative = { id = "lower", width = 256, height = 192 }
  local calls = {}
  local defaults = policy.pairDefaults(upperNative, lowerNative, recordingBuildPlan(calls))
  local view = {}
  -- 600x200 fits the bare 512x192 envelope at 1x but no complete integer
  -- frame around it, so the wide case falls back to the fractional pair.
  local wideContext = layoutContext(measure(singleSurface(600, 200), 600, 200), "wide")
  defaults.wide(wideContext, view)
  local wideGeometry = assert(calls[#calls].geometry, "the fractional fallback still routes geometry")
  local upper = assert(wideGeometry.placements["upper"], "the fractional upper pane places")
  Assert.notNil(wideGeometry.placements["lower"], "the fractional lower pane places")
  Assert.isNil(wideGeometry.envelope, "the fractional fallback carries no composed envelope")
  Assert.isNil(upper.pixelScale, "the fractional fallback is not an integer placement")
  Assert.near(upper.scale, 200 / 192, 1e-9, "the tiny height limits the fractional scale")
  local direct = assert(policy.pairGeometry(wideContext, upperNative, lowerNative, "wide"), "pair geometry resolves")
  Assert.isNil(direct.envelope, "pair geometry returns the same fractional fallback")
  local narrowTall = layoutContext(measure(singleSurface(200, 600), 200, 600), "tall")
  local tallGeometry = assert(policy.pairGeometry(narrowTall, upperNative, lowerNative, "tall"), "tall resolves")
  Assert.isNil(tallGeometry.envelope, "the tall fallback is fractional on a narrow host")
  Assert.notNil(tallGeometry.placements["lower"], "the tall fractional pair places both panes")
end

function T.tests.pair_defaults_passes_nil_geometry_when_no_space_remains()
  local policy = sharedPolicy()
  local upperNative = { id = "upper", width = 256, height = 192 }
  local lowerNative = { id = "lower", width = 256, height = 192 }
  local calls = {}
  local defaults = policy.pairDefaults(upperNative, lowerNative, recordingBuildPlan(calls))
  local view = {}
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 100, height = 100 },
    role = "world",
    touch = false,
    occupiedRegions = { { x = 0, y = 0, width = 100, height = 100 } },
  })
  local context = layoutContext(measure(topology, 100, 100), "wide")
  defaults.wide(context, view)
  Assert.isNil(calls[#calls].geometry, "no usable space reaches the builder as nil geometry")
  defaults.tall(context, view)
  Assert.isNil(calls[#calls].geometry, "the tall case also reaches the builder as nil geometry")
  Assert.isNil(policy.pairGeometry(context, upperNative, lowerNative, "wide"), "pair geometry is nil without space")
  Assert.isNil(policy.pairGeometry(context, upperNative, lowerNative, "tall"), "pair geometry is nil without space")
  local zeroDual = ScreenTopology.dualDisplay({
    id = "upper",
    rect = { x = 0, y = 0, width = 256, height = 192 },
    role = "world",
    touch = false,
    occupiedRegions = { { x = 0, y = 0, width = 256, height = 192 } },
  }, {
    id = "lower",
    rect = { x = 0, y = 192, width = 256, height = 192 },
    role = "auxiliary",
    touch = true,
    occupiedRegions = { { x = 0, y = 192, width = 256, height = 192 } },
  })
  local dualContext = layoutContext(measure(zeroDual, 256, 384), "dualDisplay")
  defaults.dualDisplay(dualContext, view)
  Assert.isNil(calls[#calls].geometry, "an occluded dual display reaches the builder as nil geometry")
end

function T.tests.pair_defaults_native_like_case_defaults_to_tall_and_accepts_an_override()
  local policy = sharedPolicy()
  local upperNative = { id = "upper", width = 256, height = 192 }
  local lowerNative = { id = "lower", width = 256, height = 192 }
  local calls = {}
  local defaults = policy.pairDefaults(upperNative, lowerNative, recordingBuildPlan(calls))
  Assert.equal(defaults.nativeLike, defaults.tall, "nativeLike reuses the tall resolver by default")
  local customPlan = { custom = true }
  local custom = function(_, _)
    return customPlan --[[@as ApplicationPlan]]
  end
  local overridden = policy.pairDefaults(upperNative, lowerNative, recordingBuildPlan(calls), { nativeLikeCase = custom })
  Assert.equal(overridden.nativeLike, custom, "the override replaces the nativeLike resolver")
  local context = layoutContext(measure(singleSurface(640, 480), 640, 480), "nativeLike")
  local plan = overridden.nativeLike(context, {})
  Assert.isTrue(plan == customPlan, "the override resolver serves the nativeLike case")
  Assert.equal(#calls, 0, "the override never reaches the pair builder")
end

function T.tests.pair_defaults_and_pair_geometry_reject_invalid_inputs()
  local policy = sharedPolicy()
  local upperNative = { id = "upper", width = 256, height = 192 }
  local lowerNative = { id = "lower", width = 256, height = 192 }
  local buildPlan = recordingBuildPlan({})
  local context = layoutContext(measure(singleSurface(1280, 720), 1280, 720), "wide")
  Assert.throws(function()
    return policy.pairDefaults(upperNative, { id = "upper", width = 256, height = 192 }, buildPlan)
  end, "a pair needs distinct pane ids")
  Assert.throws(function()
    return policy.pairDefaults(upperNative, lowerNative, nil)
  end, "the plan builder is required")
  Assert.throws(function()
    return policy.pairDefaults(upperNative, lowerNative, "builder")
  end, "the plan builder must be a function")
  Assert.throws(function()
    return policy.pairDefaults(upperNative, lowerNative, buildPlan, { bogus = true })
  end, "unknown pair options fail")
  Assert.throws(function()
    return policy.pairDefaults(upperNative, lowerNative, buildPlan, { nativeLikeCase = "tall" })
  end, "nativeLikeCase must be a resolver")
  Assert.throws(function()
    return policy.pairDefaults(upperNative, lowerNative, buildPlan, { pairOptions = 1 })
  end, "pairOptions must be a record")
  Assert.throws(function()
    return policy.pairDefaults(upperNative, lowerNative, buildPlan, "options")
  end, "pair options must be a record")
  Assert.throws(function()
    return policy.pairGeometry(context, upperNative, lowerNative, "nativeLike")
  end, "pair geometry has no nativeLike case")
  Assert.throws(function()
    return policy.pairGeometry(context, upperNative, lowerNative, "bogus")
  end, "pair geometry rejects unknown cases")
  Assert.throws(function()
    return policy.pairGeometry(context, upperNative, upperNative, "wide")
  end, "pair geometry needs distinct pane ids")
  Assert.throws(function()
    return policy.pairGeometry(context, upperNative, lowerNative, "wide", { bogus = true })
  end, "pair geometry rejects unknown options")
end

return T
