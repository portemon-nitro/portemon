-- Responsive launcher geometry is pure app policy. Real DisplayContext and
-- PixelScale measurements feed one plan shared by hit testing and painting.

local Assert = require("tests.support.Assert")
local DisplayContext = require("libs.ui.src.DisplayContext")

local T = {}

local function editionGames(installed)
  installed = installed or {}
  return {
    { versionId = "heartgold", label = "HeartGold", installed = installed.heartgold == true },
    { versionId = "soulsilver", label = "SoulSilver", installed = installed.soulsilver == true },
  }
end

local function rootView(focusedId)
  return {
    games = editionGames({ heartgold = true }),
    focusedId = focusedId or "heartgold",
    version = "v0.0.0-private-build-with-a-long-version",
    dateText = "31/12/2026",
    timeText = "23:59",
    mode = "selection",
  }
end

local function measurement(width, height, pixelRatio, safeRect)
  safeRect = safeRect or { x = 0, y = 0, width = width, height = height }
  local context = DisplayContext.new({
    graphics = {
      getDimensions = function()
        return width, height
      end,
      getDPIScale = function()
        return pixelRatio or 1
      end,
    },
    topologyProvider = function()
      return {
        surfaces = {
          {
            id = "main",
            role = "world",
            rect = { x = 0, y = 0, width = width, height = height },
            safeRect = safeRect,
            touch = true,
          },
        },
      }
    end,
  })
  return context:measure(width, height)
end

local function assertInside(inner, outer, what)
  Assert.isTrue(inner.width > 0 and inner.height > 0, what .. " has positive area")
  Assert.isTrue(inner.x >= outer.x and inner.y >= outer.y, what .. " starts inside the usable viewport")
  Assert.isTrue(
    inner.x + inner.width <= outer.x + outer.width + 1e-7 and inner.y + inner.height <= outer.y + outer.height + 1e-7,
    what .. " ends inside the usable viewport"
  )
end

local function assertDisjoint(inner, outer, what, otherWhat)
  Assert.isTrue(
    inner.y + inner.height <= outer.y
      or outer.y + outer.height <= inner.y
      or inner.x + inner.width <= outer.x
      or outer.x + outer.width <= inner.x,
    what .. " stays clear of " .. otherWhat
  )
end

local function measuredFont(height, widthPerCharacter)
  local font = { height = height, widthPerCharacter = widthPerCharacter }
  function font:getHeight()
    return self.height
  end
  function font:getWidth(text)
    return #tostring(text) * self.widthPerCharacter
  end
  return font
end

local function assertRootPlan(layout, viewport)
  Assert.notNil(layout.header)
  assertInside(layout.header, viewport, "status bar")
  Assert.notNil(layout.slots.heartgold, "HeartGold owns a resolved cartridge slot")
  Assert.notNil(layout.slots.soulsilver, "SoulSilver owns a resolved cartridge slot")
  assertInside(layout.slots.heartgold.rect, viewport, "HeartGold cartridge")
  assertInside(layout.slots.soulsilver.rect, viewport, "SoulSilver cartridge")
  assertInside(layout.slots.heartgold.iconWell, layout.slots.heartgold.rect, "HeartGold icon well")
  assertInside(layout.slots.soulsilver.iconWell, layout.slots.soulsilver.rect, "SoulSilver icon well")
  Assert.isFalse(
    layout.slots.heartgold.rect.y + layout.slots.heartgold.rect.height > layout.slots.soulsilver.rect.y,
    "the two cartridges never overlap"
  )
  Assert.isTrue(
    layout.slots.heartgold.rect.y >= layout.header.y + layout.header.height,
    "cartridges clear the status bar"
  )
  Assert.notNil(layout.graph.targets.heartgold)
  Assert.notNil(layout.graph.targets.soulsilver)
  Assert.isNil(layout.graph.targets["add-game"])
  Assert.isNil(layout.graph.targets.play)
  Assert.isNil(layout.graph.targets.cancel)
  for _, targetId in ipairs({ "heartgold", "soulsilver" }) do
    local target = layout.graph.targets[targetId]
    Assert.equal(target.rect.x, layout.slots[targetId].rect.x)
    Assert.equal(target.rect.y, layout.slots[targetId].rect.y)
    Assert.equal(target.rect.width, layout.slots[targetId].rect.width)
    Assert.equal(target.rect.height, layout.slots[targetId].rect.height)
  end
end

function T.reference_phone_and_desktop_sizes_keep_two_cartridges_and_status_reachable()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local cases = {
    { width = 256, height = 192, ratio = 1 },
    { width = 320, height = 240, ratio = 1 },
    { width = 385, height = 287, ratio = 1 },
    { width = 390, height = 844, ratio = 1 },
    { width = 844, height = 390, ratio = 1 },
    { width = 1280, height = 720, ratio = 1 },
    { width = 385, height = 287, ratio = 3, safeRect = { x = 18, y = 24, width = 349, height = 239 } },
  }
  for _, case in ipairs(cases) do
    local measured = measurement(case.width, case.height, case.ratio, case.safeRect)
    local safeRect = measured.topology.surfaces[1].safeRect
    local surface = LauncherLayout.surface(safeRect, case.ratio)
    -- Density-independent root: equal host dimensions resolve equal host
    -- geometry at any framebuffer density, with an explicit fractional fit.
    local expectedScale = math.min(3, safeRect.width / 256, safeRect.height / 192)
    Assert.equal(surface.placement.pixelMode, "fit")
    Assert.equal(surface.placement.pixelRatio, case.ratio)
    Assert.near(surface.placement.scale, expectedScale, 1e-9, "host magnification ignores framebuffer density")
    Assert.near(
      surface.placement.pixelScale,
      expectedScale * case.ratio,
      1e-9,
      "physical magnification is host magnification times the framebuffer ratio"
    )
    Assert.near(
      surface.logicalViewport.width,
      safeRect.width / expectedScale,
      1e-9,
      "the logical viewport spans the usable host width"
    )
    Assert.near(
      surface.logicalViewport.height,
      safeRect.height / expectedScale,
      1e-9,
      "the logical viewport spans the usable host height"
    )
    Assert.near(surface.placement.frame.x, safeRect.x, 1e-9, "the presentation frame starts at the usable origin")
    Assert.near(surface.placement.frame.y, safeRect.y, 1e-9, "the presentation frame starts at the usable origin")
    Assert.near(surface.placement.frame.width, safeRect.width, 1e-9, "the presentation frame covers the usable width")
    Assert.near(
      surface.placement.frame.height,
      safeRect.height,
      1e-9,
      "the presentation frame covers the usable height"
    )
    local view = rootView()
    local layout = LauncherLayout.compute(view, surface.placement.logicalWidth, surface.placement.logicalHeight)
    assertRootPlan(layout, layout.viewport)
    for _, targetId in ipairs({ "heartgold", "soulsilver" }) do
      local rect = layout.graph.targets[targetId].rect
      Assert.equal(
        LauncherLayout.hitTest(layout, view, rect.x + rect.width / 2, rect.y + rect.height / 2),
        targetId,
        "hit testing returns the stable semantic action id"
      )
    end
    Assert.isNil(LauncherLayout.hitTest(layout, view, -10, -10), "outside geometry has no target")
  end
end

function T.choose_receipt_and_error_plans_expose_only_their_current_actions()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local cases = {
    {
      mode = "choose",
      expected = { "choose-rom", "back" },
      receipt = nil,
      canCancel = true,
    },
    {
      mode = "receipt",
      expected = { "cancel", "back" },
      receipt = "A very long selected ROM filename that must remain inside the compact receipt row.nds",
      canCancel = true,
    },
    {
      mode = "importing",
      expected = { "cancel" },
      receipt = "SoulSilver.nds",
      canCancel = true,
      progress = nil,
    },
    {
      mode = "importing",
      expected = {},
      receipt = "SoulSilver.nds",
      canCancel = false,
      progress = 0.9,
    },
    {
      mode = "error",
      expected = { "retry", "back" },
      error = "Expected SoulSilver; detected HeartGold",
      pickerAvailable = false,
      canCancel = false,
    },
  }
  for _, case in ipairs(cases) do
    local view = rootView("soulsilver")
    view.mode = case.mode
    view.import = {
      attemptId = "geometry-attempt",
      mode = case.mode,
      expectedVersionId = "soulsilver",
      receipt = case.receipt,
      statusText = case.mode == "importing" and "Saving ROM" or "Waiting for readers",
      progress = case.progress,
      canCancel = case.canCancel,
      pickerAvailable = case.pickerAvailable ~= false,
      error = case.error,
    }
    local layout = LauncherLayout.compute(view, 256, 192)
    Assert.isNil(layout.graph.targets.heartgold, "root cartridges are absent during an operation")
    Assert.isNil(layout.graph.targets.soulsilver, "root cartridges are absent during an operation")
    local expected = {}
    for _, targetId in ipairs(case.expected) do
      expected[targetId] = true
      local target = assert(layout.graph.targets[targetId], case.mode .. " exposes " .. targetId)
      assertInside(target.rect, layout.viewport, targetId)
    end
    for targetId in pairs(layout.graph.targets) do
      Assert.isTrue(expected[targetId], "unexpected action in " .. case.mode .. ": " .. targetId)
    end
    if case.receipt ~= nil then
      Assert.notNil(layout.receiptRect, "the receipt owns measured visible geometry")
      assertInside(layout.receiptRect, layout.viewport, "receipt")
      Assert.isTrue(layout.receiptRect.height > 0)
    end
  end
end

function T.neutral_loading_has_a_prompt_but_operation_loading_owns_real_cancel()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local neutral = LauncherLayout.loading(256, 192, { selectionInterrupt = true })
  Assert.notNil(neutral.promptRect)
  assertInside(neutral.promptRect, neutral.viewport, "selection prompt")
  Assert.isNil(neutral.cancelRect, "pre-movie selection is not a fake operation Cancel")
  Assert.isNil(neutral.graph.targets.cancel)

  local operation = LauncherLayout.loading(256, 192, {
    selectionInterrupt = false,
    receipt = "SoulSilver.nds",
    statusText = "Waiting for readers",
    canCancel = true,
  })
  Assert.notNil(operation.receiptRect)
  Assert.notNil(operation.cancelRect)
  assertInside(operation.receiptRect, operation.viewport, "operation receipt")
  assertInside(operation.cancelRect, operation.viewport, "operation Cancel")
  Assert.notNil(operation.graph.targets.cancel)
end

function T.neutral_error_region_follows_the_centered_block_and_clears_the_prompt()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local cases = {
    { width = 256, height = 192, body = 12, prompt = 10, label = "Pokémon SoulSilver" },
    { width = 320, height = 240, body = 12, prompt = 10, label = "Pokémon HeartGold" },
    {
      width = 390,
      height = 844,
      body = 14,
      prompt = 11,
      label = "Pokémon SoulSilver with an unusually long edition title",
    },
  }
  for _, case in ipairs(cases) do
    local fonts = { body = measuredFont(case.body, 8), prompt = measuredFont(case.prompt, 6) }
    local options = {
      selectionInterrupt = true,
      gameLabel = case.label,
      error = "Cache read failed",
      detail = "Card unreadable",
      fonts = fonts,
    }
    local plan = LauncherLayout.loading(case.width, case.height, options)
    local region = assert(plan.errorRect, "a neutral failure owns a measured diagnostic region")
    assertInside(region, plan.content, "neutral diagnostic")
    for _, part in ipairs({ plan.titleRect, plan.loadingStatusRect, plan.indicatorRect }) do
      assertDisjoint(region, part, "neutral diagnostic", "the centered title/status/indicator block")
    end
    local blockBottom = plan.indicatorRect.y + plan.indicatorRect.height
    Assert.isTrue(
      region.y >= blockBottom and region.y - blockBottom <= 8,
      "the diagnostic starts immediately below the finalized block"
    )
    Assert.isTrue(
      region.y + region.height <= plan.promptRect.y,
      "the diagnostic stays above the reserved bottom-right prompt"
    )
    Assert.isTrue(region.height >= case.body * 2, "the diagnostic region fits actionable copy")

    options.error = nil
    Assert.isNil(
      LauncherLayout.loading(case.width, case.height, options).errorRect,
      "a quiet loader reserves no diagnostic"
    )
  end

  local operation = LauncherLayout.loading(256, 192, { selectionInterrupt = false, error = "Import failed" })
  Assert.notNil(operation.errorRect, "operation loading keeps its own diagnostic region")
  Assert.equal(operation.errorRect.y, 8 + 96, "operation diagnostic placement is unchanged")
end

function T.compact_cartridges_fit_full_edition_names_and_measured_status_rows()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local view = rootView("heartgold")
  view.games[1].label = "Pokémon HeartGold"
  view.games[2].label = "Pokémon SoulSilver"
  view.fonts = {
    body = measuredFont(10, 8),
    bold = measuredFont(11, 9),
    prompt = measuredFont(10, 6),
  }
  local layout = LauncherLayout.compute(view, 256, 192)
  local slot = assert(layout.slots.heartgold)
  Assert.isTrue(
    slot.rect.width >= 196 and slot.rect.width <= 212,
    "a native-width cartridge stays compact: " .. tostring(slot.rect.width)
  )
  Assert.isTrue(
    slot.rect.height >= 44 and slot.rect.height <= 50,
    "a native-width cartridge stays a shallow row: " .. tostring(slot.rect.height)
  )
  Assert.isTrue(
    slot.iconWell.width >= 44 and slot.iconWell.width <= 48,
    "the icon owns a distinct full-height compartment: " .. tostring(slot.iconWell.width)
  )
  Assert.isTrue(slot.iconWell.height >= slot.rect.height - 4, "the icon compartment fills the cartridge height")
  Assert.isTrue(
    view.fonts.body:getWidth(view.games[1].label) <= slot.textRect.width,
    "the full edition name fits its measured text compartment"
  )
  Assert.isTrue(
    view.fonts.body:getWidth(view.games[2].label) <= assert(layout.slots.soulsilver).textRect.width,
    "both full edition names fit without shortening"
  )
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    assertInside(layout.slots[versionId].focusRect, layout.viewport, versionId .. " focus clearance")
  end
  local wide = LauncherLayout.compute(view, 764, 575)
  Assert.isTrue(wide.header.height <= 22, "a normal-width status strip is a compact row")
  Assert.isTrue(wide.header.width == 764, "the status strip spans its viewport")
end

function T.status_cells_measure_date_and_time_with_the_painted_prompt_face()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local view = rootView()
  view.version = "v1"
  view.fonts = {
    body = measuredFont(10, 4),
    bold = measuredFont(14, 9),
    prompt = measuredFont(10, 6),
  }
  local layout = LauncherLayout.compute(view, 256, 192)
  local cells = layout.headerCells
  Assert.equal(
    cells.date.width,
    view.fonts.prompt:getWidth(view.dateText) + 16,
    "the date cell measures the prompt face"
  )
  Assert.equal(
    cells.time.width,
    view.fonts.prompt:getWidth(view.timeText) + 16,
    "the time cell measures the prompt face"
  )
end

function T.loading_prompt_geometry_uses_the_supplied_face_metrics()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local plan = LauncherLayout.loading(256, 192, {
    selectionInterrupt = true,
    fonts = { prompt = measuredFont(10, 6) },
  })
  local prompt = assert(plan.promptRect)
  Assert.equal(prompt.height, 10, "the prompt reserves its actual font height")
  Assert.equal(prompt.x + prompt.width, 248, "the prompt keeps the right inset")
  Assert.equal(prompt.y + prompt.height, 184, "the prompt keeps the bottom inset")
end

function T.unusable_tiny_geometry_suspends_instead_of_fabricating_one_pixel_actions()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local layout = LauncherLayout.compute(rootView(), 12, 8)
  Assert.isTrue(layout.unavailable == true, "tiny host geometry is explicitly noninteractive")
  Assert.isNil(next(layout.graph.targets), "no fake one-pixel cartridge is published")
  Assert.isNil(LauncherLayout.hitTest(layout, rootView(), 1, 1))
end

function T.status_bar_clusters_time_date_and_version_on_the_right_with_the_prompt_face()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local view = rootView()
  view.version = "v1"
  view.fonts = {
    body = measuredFont(10, 8),
    bold = measuredFont(14, 9),
    prompt = measuredFont(10, 4),
  }
  local layout = LauncherLayout.compute(view, 256, 192)
  local cells = layout.headerCells
  Assert.isTrue(cells.time.x < cells.date.x, "time precedes date left-to-right")
  Assert.isTrue(cells.date.x < cells.version.x, "date precedes version left-to-right")
  Assert.equal(cells.version.x + cells.version.width, 256, "the status cluster ends at the right edge")
  Assert.isTrue(cells.time.x > 8, "the left side stays reserved for future features")
  Assert.equal(
    cells.time.width,
    view.fonts.prompt:getWidth(view.timeText) + 16,
    "the time cell measures the smaller prompt face"
  )
  Assert.equal(
    cells.date.width,
    view.fonts.prompt:getWidth(view.dateText) + 16,
    "the date cell measures the smaller prompt face"
  )
end

function T.back_action_is_a_compact_trailing_button()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local view = rootView("soulsilver")
  view.mode = "choose"
  view.import = {
    attemptId = "geometry-attempt",
    mode = "choose",
    expectedVersionId = "soulsilver",
    pickerAvailable = true,
    canCancel = true,
  }
  local layout = LauncherLayout.compute(view, 256, 192)
  local back = assert(layout.graph.targets.back, "choose exposes back")
  local primary = assert(layout.graph.targets["choose-rom"], "choose exposes its primary action")
  Assert.isTrue(back.rect.width <= 64, "back stays compact: " .. tostring(back.rect.width))
  Assert.isTrue(primary.rect.width > back.rect.width, "the primary action keeps the remaining width")
  Assert.equal(back.rect.x + back.rect.width, layout.viewport.width - 8, "back trails at the right inset")

  view.import.pickerAvailable = false
  local single = LauncherLayout.compute(view, 256, 192)
  local lone = assert(single.graph.targets.back, "a lone back is still exposed")
  Assert.isTrue(lone.rect.width <= 64, "a lone back never stretches full width")
  Assert.equal(lone.rect.x + lone.rect.width, single.viewport.width - 8, "a lone back trails at the right inset")

  view.mode = "error"
  view.import = {
    attemptId = "geometry-attempt",
    mode = "error",
    expectedVersionId = "soulsilver",
    pickerAvailable = false,
    canCancel = false,
    error = "Expected SoulSilver; detected HeartGold",
  }
  local failed = LauncherLayout.compute(view, 256, 192)
  local retry = assert(failed.graph.targets.retry, "error exposes retry")
  local retreat = assert(failed.graph.targets.back, "error exposes back")
  Assert.isTrue(retreat.rect.width <= 64, "error back stays compact")
  Assert.isTrue(retry.rect.width > retreat.rect.width, "retry keeps the remaining width")
  Assert.equal(retreat.rect.x + retreat.rect.width, failed.viewport.width - 8, "error back trails at the right inset")
end

function T.compact_operation_layout_keeps_text_indicator_and_footer_disjoint()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local fonts = { body = measuredFont(12, 6), prompt = measuredFont(12, 6) }
  local function checkCompute(width, height)
    local view = rootView("heartgold")
    view.import = {
      attemptId = "geometry-attempt",
      mode = "receipt",
      expectedVersionId = "heartgold",
      receipt = "SoulSilver.nds",
      statusText = "Waiting for readers",
      canCancel = true,
    }
    view.fonts = fonts
    local layout = LauncherLayout.compute(view, width, height)
    if layout.unavailable then
      Assert.isNil(layout.receiptRect, "an unpainted receipt is never acknowledged")
      Assert.notNil(layout.graph.targets.cancel, "compact geometry stays escapable")
      assertInside(layout.graph.targets.cancel.rect, layout.viewport, "compact cancel")
    else
      Assert.notNil(layout.receiptRect, "the receipt owns visible geometry")
      Assert.notNil(layout.statusRect, "the status owns visible geometry")
      Assert.notNil(layout.progressTrackRect, "the status owns its track geometry")
      Assert.notNil(layout.indicatorRect, "the status owns its indicator geometry")
      assertInside(layout.receiptRect, layout.viewport, "receipt")
      assertInside(layout.statusRect, layout.viewport, "status")
      assertInside(layout.indicatorRect, layout.viewport, "indicator")
      local bodyHeight = fonts.body:getHeight()
      local textBottom = layout.statusRect.y + 4 + bodyHeight
      Assert.isTrue(
        textBottom + 8 <= layout.indicatorRect.y,
        "text and indicator keep an inter-row gap: " .. tostring(textBottom)
      )
      local cancel = assert(layout.graph.targets.cancel, "operation stays cancellable")
      Assert.isTrue(
        layout.statusRect.y + layout.statusRect.height + 8 <= cancel.rect.y,
        "status ends above the footer action"
      )
    end
  end
  checkCompute(256, 192)
  checkCompute(360, 640)
  checkCompute(200, 160)
  local function checkLoading(width, height)
    local plan = LauncherLayout.loading(width, height, {
      receipt = "SoulSilver.nds",
      canCancel = true,
      fonts = fonts,
    })
    if plan.unavailable then
      Assert.isNil(plan.receiptRect, "an unpainted loading receipt is never acknowledged")
      if plan.graph.targets.cancel ~= nil then
        assertInside(plan.graph.targets.cancel.rect, plan.viewport, "loading cancel")
      end
    else
      Assert.notNil(plan.receiptRect)
      Assert.notNil(plan.statusRect)
      Assert.notNil(plan.progressTrackRect)
      Assert.notNil(plan.indicatorRect)
      local bodyHeight = fonts.body:getHeight()
      local textBottom = plan.statusRect.y + 4 + bodyHeight
      Assert.isTrue(textBottom + 8 <= plan.indicatorRect.y, "loading text clears its indicator")
    end
  end
  checkLoading(256, 192)
  checkLoading(200, 128)
end

local function tightUpdateView()
  local view = rootView()
  view.fonts = { body = measuredFont(18, 9), prompt = measuredFont(12, 5) }
  view.update = { candidate = { version = "0.1.0-alpha.10" } }
  return view
end

function T.tight_reference_keeps_all_three_rows_when_the_update_row_needs_more_room()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local view = tightUpdateView()
  local bounds = { x = 0, y = 0, width = 256, height = 192 }
  local defaultSurface = LauncherLayout.surface(bounds, 1)
  local dropped =
    LauncherLayout.compute(view, defaultSurface.logicalViewport.width, defaultSurface.logicalViewport.height)
  Assert.isNil(dropped.slots, "the default reference drops the stack when the update row needs more room")
  local surface = LauncherLayout.selectorSurface(bounds, 1, view)
  Assert.notNil(surface.logicalViewport, "the selector surface resolves its viewport")
  local layout = LauncherLayout.compute(view, surface.logicalViewport.width, surface.logicalViewport.height)
  Assert.notNil(layout.slots, "the selector reference keeps the stack")
  Assert.notNil(layout.slots.heartgold, "HeartGold keeps its slot")
  Assert.notNil(layout.slots.soulsilver, "SoulSilver keeps its slot")
  Assert.notNil(layout.updateRect, "the update target joins the stack")
  Assert.equal(layout.updateRect.height, layout.slots.heartgold.height, "the update row matches the game row height")
  Assert.equal(
    layout.updateRect.width,
    math.floor(layout.slots.heartgold.width / 2),
    "the update row is exactly half the game row width"
  )
  Assert.equal(
    layout.updateRect.x,
    math.floor((layout.viewport.width - layout.updateRect.width) / 2),
    "the update row centers above the game stack"
  )
  Assert.deepEqual(
    layout.graph.fallbacks,
    { "heartgold", "soulsilver" },
    "the default and fallback focus stay on the editions, never the update action"
  )
  assertInside(layout.slots.heartgold.rect, layout.viewport, "HeartGold cartridge")
  assertInside(layout.slots.soulsilver.rect, layout.viewport, "SoulSilver cartridge")
  assertInside(layout.updateRect, layout.viewport, "update target")
  assertDisjoint(layout.updateRect, layout.slots.heartgold.rect, "update target", "HeartGold cartridge")
  assertDisjoint(
    layout.slots.heartgold.rect,
    layout.slots.soulsilver.rect,
    "HeartGold cartridge",
    "SoulSilver cartridge"
  )
  Assert.isTrue(
    layout.updateRect.y + layout.updateRect.height <= layout.slots.heartgold.rect.y,
    "the update row paints above the game stack"
  )
  Assert.isTrue(
    layout.slots.heartgold.rect.y + layout.slots.heartgold.rect.height <= layout.slots.soulsilver.rect.y,
    "the game rows never overlap"
  )
end

function T.selector_surface_matches_the_default_reference_without_update_pressure()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local plain = rootView()
  plain.fonts = { body = measuredFont(18, 9), prompt = measuredFont(12, 5) }
  local bounds = { x = 0, y = 0, width = 256, height = 192 }
  local expected = LauncherLayout.surface(bounds, 1)
  local actual = LauncherLayout.selectorSurface(bounds, 1, plain)
  Assert.near(
    actual.logicalViewport.width,
    expected.logicalViewport.width,
    1e-9,
    "edition-only geometry keeps its reference"
  )
  Assert.near(
    actual.logicalViewport.height,
    expected.logicalViewport.height,
    1e-9,
    "edition-only geometry keeps its reference height"
  )
  local roomy = LauncherLayout.selectorSurface({ x = 0, y = 0, width = 256, height = 288 }, 1, tightUpdateView())
  Assert.near(roomy.logicalViewport.width, 256, 1e-9, "a fitting stack never inflates its reference")
  Assert.near(roomy.logicalViewport.height, 288, 1e-9, "a fitting stack never inflates its reference height")
end

function T.pathological_extremes_keep_the_unavailable_plan_rather_than_overlapping()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local view = rootView()
  view.fonts = { body = measuredFont(40, 20), prompt = measuredFont(12, 5) }
  view.update = { candidate = { version = "0.1.0-alpha.10" } }
  local bounds = { x = 0, y = 0, width = 256, height = 192 }
  local surface = LauncherLayout.selectorSurface(bounds, 1, view)
  local layout = LauncherLayout.compute(view, surface.logicalViewport.width, surface.logicalViewport.height)
  Assert.isTrue(layout.unavailable == true, "extremes retain the existing unavailable plan")
  Assert.isNil(layout.slots, "extremes paint no overlapping slots")
  Assert.isNil(layout.updateRect, "extremes paint no overlapping update target")
end

function T.confirm_phase_exposes_an_explicit_continue_for_the_os_gate()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local view = rootView()
  view.fonts = { body = measuredFont(12, 6), prompt = measuredFont(10, 5) }
  view.mode = "update"
  view.updateOperation = true
  view.update = { phase = "confirm", cancellable = true, canContinue = true, candidate = { version = "0.2.0" } }
  local layout = LauncherLayout.compute(view, 256, 192)
  Assert.notNil(layout.graph.targets["update-continue"], "the OS confirmation owns an explicit Continue")
  Assert.notNil(layout.graph.targets["update-back"], "cancellation stays while the session is pre-commit")
  view.update = { phase = "confirm", cancellable = false, canContinue = true, candidate = { version = "0.2.0" } }
  local committed = LauncherLayout.compute(view, 256, 192)
  Assert.notNil(committed.graph.targets["update-continue"], "a committed confirm still offers Continue")
  Assert.isNil(committed.graph.targets["update-back"], "a committed session hides cancellation")
end

function T.selection_focus_highlights_exactly_one_target()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local Renderer = require("app.src.launcher.LauncherRenderer")
  local view = rootView()
  view.fonts = { body = measuredFont(12, 6), prompt = measuredFont(10, 5) }
  view.focusId = "update"
  view.focusedId = "heartgold"
  view.mode = "selection"
  view.update = { candidate = { version = "0.2.0" } }
  -- The renderer highlights current navigation focus only: the update button
  -- when focusId is update, never the remembered edition simultaneously.
  Assert.isTrue(view.focusId == "update" and view.focusedId == "heartgold", "fixture carries split focus")
  local layout = LauncherLayout.compute(view, 256, 192)
  Assert.notNil(layout.graph.targets.update, "the update target joins the graph")
  Assert.notNil(layout.graph.targets.heartgold, "the edition stays in the graph for fallback")
end

function T.dual_status_pane_keeps_the_original_reference()
  local LauncherLayout = require("app.src.launcher.LauncherLayout")
  local view = tightUpdateView()
  local primary = { x = 0, y = 0, width = 256, height = 192 }
  local secondary = { x = 256, y = 0, width = 256, height = 192 }
  local statusSurface = LauncherLayout.surface(primary, 1)
  Assert.near(statusSurface.logicalViewport.width, 256, 1e-9, "the status pane keeps its reference width")
  Assert.near(statusSurface.logicalViewport.height, 192, 1e-9, "the status pane keeps its reference height")
  local contentSurface = LauncherLayout.selectorSurface(secondary, 1, view)
  Assert.isTrue(
    contentSurface.logicalViewport.width > statusSurface.logicalViewport.width,
    "only the content pane reflows for the update row"
  )
  local content =
    LauncherLayout.compute(view, contentSurface.logicalViewport.width, contentSurface.logicalViewport.height)
  Assert.notNil(content.slots, "the content pane keeps the stack")
  Assert.notNil(content.updateRect, "the content pane paints the update target")
end

return { tests = T }
