-- Party context-menu surface projection: generated per-count menu records
-- plus the live row list resolve into one snapshot carrying independent
-- touch targets, directional links, and ordered fill/frame/label paint
-- operations. Fixtures are synthetic generated-shaped tables; nothing here
-- reads assets, graphics, or ROM-derived data.

local Assert = require("tests.support.Assert")
local FocusGraph = require("libs.ui.src.FocusGraph")
local MenuSurface = require("libs.ui.src.MenuSurface")

local T = {}

local function partyMenuSurface()
  local ok, surface = pcall(require, "libs.hgss.src.ui.PartyMenuSurface")
  Assert.isTrue(ok, "the party menu projection is missing: " .. tostring(surface))
  return surface
end

local function paletteRole(background)
  return {
    foreground = { r = 250, g = 250, b = 250 },
    shadow = { r = 80, g = 80, b = 80 },
    background = background,
  }
end

local function frameImage(shape, state)
  return {
    image = "assets/generated/party/menu-" .. shape .. "-" .. state .. ".g4im",
    width = 96,
    height = 24,
    offset = { x = 0, y = 0 },
    durationTicks = 1,
  }
end

-- One generated-shaped menu record per row: the text window sits inside
-- the frame rect, the touch target is wider than the frame on ordinary
-- rows, and the last row touches the pane edge (right 0). Lateral links
-- are self-links on the first top-level row and absent on subcontext
-- rows, mirroring the producer lowering.
local function menuEntries(count, topLevel)
  local entries = {}
  for index = 1, count do
    local frameY = 4 + (index - 1) * 24
    local entry = {
      textRect = { x = 8, y = frameY + 4, width = 80, height = 16 },
      frameRect = { x = 4, y = frameY, width = 60, height = 24 },
      frameShape = index == count and "cancel" or "standard",
      style = index == count and "cancel" or (index > 4 and "field" or "command"),
      touch = {
        top = frameY,
        bottom = frameY + 24,
        left = 0,
        right = index == count and 0 or 90,
      },
      up = ((index - 2) % count) + 1,
      down = (index % count) + 1,
    }
    if topLevel then
      local across = index == 1 and 1 or ((index % count) + 1)
      entry.left = across
      entry.right = across
    end
    entries[index] = entry
  end
  return entries
end

local function syntheticManifest()
  local topLevel = {}
  for count = 2, 8 do
    topLevel[count] = menuEntries(count, true)
  end
  local subcontext = {}
  for count = 2, 5 do
    subcontext[count] = menuEntries(count, false)
  end
  local frames = {}
  for _, shape in ipairs({ "standard", "cancel" }) do
    frames[shape] = {
      raised = frameImage(shape, "raised"),
      selected = frameImage(shape, "selected"),
      pressed = frameImage(shape, "pressed"),
    }
  end
  return {
    contextMenu = {
      topLevel = topLevel,
      subcontext = subcontext,
      frames = frames,
      textRoles = {
        command = {
          raised = paletteRole({ r = 64, g = 64, b = 64 }),
          depressed = paletteRole({ r = 16, g = 16, b = 16 }),
        },
        field = {
          raised = paletteRole({ r = 80, g = 72, b = 64 }),
          depressed = paletteRole({ r = 24, g = 24, b = 24 }),
        },
        cancel = {
          raised = paletteRole({ r = 96, g = 88, b = 80 }),
          depressed = paletteRole({ r = 32, g = 32, b = 32 }),
        },
      },
    },
  }
end

local ROW_KINDS = { "summary", "switch", "item", "mail", "field_move", "field_move", "field_move", "quit" }

local function liveEntries(count)
  local entries = {}
  for index = 1, count do
    entries[index] = { kind = ROW_KINDS[index], label = "ROW_" .. index }
  end
  return entries
end

local function resolveWith(manifest, overrides)
  local spec = {
    kind = "topLevel",
    entries = liveEntries(3),
    focused = 1,
    pressed = nil,
    slot = 0,
    revision = 7,
  }
  for key, value in pairs(overrides or {}) do
    spec[key] = value
  end
  return partyMenuSurface().resolve(manifest, spec)
end

-- The row-major paint triple for one entry: fill at the text window,
-- frame image at the frame origin, then the label in its text box.
local function rowOps(plan, index)
  local base = (index - 1) * 3
  return plan.drawOps[base + 1], plan.drawOps[base + 2], plan.drawOps[base + 3]
end

local function expectedFillColor(manifest, style, treatment)
  local background = manifest.contextMenu.textRoles[style][treatment].background
  return { r = background.r / 255, g = background.g / 255, b = background.b / 255, a = 1 }
end

function T.every_supported_count_resolves_independent_rects_and_row_major_paint()
  local manifest = syntheticManifest()
  for _, section in ipairs({ { name = "topLevel", first = 2, last = 8 }, { name = "subcontext", first = 2, last = 5 } }) do
    for count = section.first, section.last do
      local plan = resolveWith(manifest, {
        kind = section.name,
        entries = liveEntries(count),
        focused = 1,
      })
      Assert.equal(#plan.hitOrder, count, section.name .. " count " .. count .. " hits one target per row")
      Assert.equal(#plan.drawOps, count * 3, section.name .. " count " .. count .. " paints three ops per row")
      for index = 1, count do
        local source = manifest.contextMenu[section.name][count][index]
        local id = "entry:" .. index
        Assert.equal(plan.hitOrder[index], id, section.name .. " row " .. index .. " keeps declaration order")
        local control = assert(plan.controls[id], section.name .. " row " .. index .. " resolves a control")
        Assert.isTrue(control.visible, "every menu row is visible")
        Assert.isTrue(control.touchable, "every menu row is touchable")
        Assert.isTrue(control.focusable, "every menu row is focusable")
        Assert.notNil(plan.graph[id], section.name .. " row " .. index .. " joins the focus graph")
        local right = source.touch.right == 0 and 256 or source.touch.right
        Assert.deepEqual(control.hitRect, {
          x = source.touch.left,
          y = source.touch.top,
          width = right - source.touch.left,
          height = source.touch.bottom - source.touch.top,
        }, section.name .. " row " .. index .. " hit rect follows the generated touch target")
        local fill, image, text = rowOps(plan, index)
        Assert.equal(fill.kind, "fill", section.name .. " row " .. index .. " paints its fill first")
        Assert.deepEqual(fill.rect, source.textRect, section.name .. " row " .. index .. " fills only the text window")
        local treatment = index == 1 and "depressed" or "raised"
        Assert.deepEqual(
          fill.color,
          expectedFillColor(manifest, source.style, treatment),
          section.name .. " row " .. index .. " fill follows the " .. treatment .. " ink background"
        )
        Assert.equal(image.kind, "image", section.name .. " row " .. index .. " paints its frame second")
        local frameState = index == 1 and "selected" or "raised"
        Assert.equal(
          image.visual,
          manifest.contextMenu.frames[source.frameShape][frameState],
          section.name .. " row " .. index .. " borrows its " .. frameState .. " frame record"
        )
        Assert.deepEqual(
          image.anchor,
          { x = source.frameRect.x, y = source.frameRect.y },
          section.name .. " row " .. index .. " anchors the frame at its generated origin"
        )
        Assert.equal(text.kind, "text", section.name .. " row " .. index .. " paints its label last")
        Assert.equal(text.value, "ROW_" .. index, section.name .. " row " .. index .. " prints its live label")
        Assert.equal(
          text.role,
          source.style .. ":" .. treatment,
          section.name .. " row " .. index .. " names its style and treatment"
        )
        Assert.deepEqual(
          { text.box.x, text.box.y, text.box.width, text.box.height },
          { source.textRect.x, source.textRect.y, source.textRect.width, source.textRect.height },
          section.name .. " row " .. index .. " keeps the generated text box"
        )
        Assert.equal(
          text.box.alignment,
          source.style == "cancel" and "center" or "left",
          section.name .. " row " .. index .. " aligns like its generated style"
        )
      end
    end
  end
end

function T.focus_and_press_phases_choose_frame_and_treatment_independently()
  local manifest = syntheticManifest()
  local cases = {
    { name = "focused without a press", focused = 2, pressed = nil, frame = "selected", treatment = "depressed" },
    {
      name = "armed press",
      focused = 2,
      pressed = { index = 2, phase = "armed" },
      frame = "selected",
      treatment = "depressed",
    },
    {
      name = "pressed half",
      focused = 2,
      pressed = { index = 2, phase = "pressed" },
      frame = "pressed",
      treatment = "raised",
    },
    {
      name = "selected half",
      focused = 2,
      pressed = { index = 2, phase = "selected" },
      frame = "selected",
      treatment = "depressed",
    },
  }
  for _, case in ipairs(cases) do
    local plan = resolveWith(manifest, { focused = case.focused, pressed = case.pressed })
    local fill, image, text = rowOps(plan, 2)
    Assert.equal(
      image.visual,
      manifest.contextMenu.frames.standard[case.frame],
      case.name .. " draws the " .. case.frame .. " frame on the pressed row"
    )
    Assert.equal(text.role, "command:" .. case.treatment, case.name .. " inks the pressed row as " .. case.treatment)
    Assert.deepEqual(
      fill.color,
      expectedFillColor(manifest, "command", case.treatment),
      case.name .. " fills from the " .. case.treatment .. " ink background"
    )
    local otherFill, otherImage, otherText = rowOps(plan, 1)
    Assert.equal(
      otherImage.visual,
      manifest.contextMenu.frames.standard.raised,
      case.name .. " leaves unfocused rows raised"
    )
    Assert.equal(otherText.role, "command:raised", case.name .. " leaves unfocused rows with raised ink")
    Assert.deepEqual(
      otherFill.color,
      expectedFillColor(manifest, "command", "raised"),
      case.name .. " leaves unfocused fills raised"
    )
  end
end

function T.hit_testing_follows_touch_targets_not_paint_geometry()
  local manifest = syntheticManifest()
  -- Row 1 paints a narrow frame inside a wider touch target; row 2 paints
  -- a wide frame over a narrower touch target; row 1's touch target then
  -- overlaps row 2's so declaration order decides the shared strip.
  local rows = manifest.contextMenu.topLevel[3]
  rows[1].touch.bottom = rows[1].touch.bottom + 10
  rows[2].frameRect = { x = 4, y = rows[2].frameRect.y, width = 120, height = 24 }
  local plan = resolveWith(manifest, {})
  Assert.equal(
    MenuSurface.hitTest(plan, 80, rows[1].frameRect.y + 2),
    "entry:1",
    "the touch-only strip beyond the frame still hits its row"
  )
  Assert.isNil(
    MenuSurface.hitTest(plan, 100, rows[2].frameRect.y + 2),
    "frame paint beyond the touch target never hits"
  )
  Assert.equal(
    MenuSurface.hitTest(plan, 10, rows[2].touch.top + 2),
    "entry:1",
    "the first declared overlapping touch target wins its shared strip"
  )
  Assert.isNil(MenuSurface.hitTest(plan, 250, 180), "empty pane space hits no menu row")
end

function T.directional_links_preserve_source_moves_self_links_and_absent_links()
  local manifest = syntheticManifest()
  local top = resolveWith(manifest, {})
  Assert.deepEqual(top.graph["entry:1"].left, { "entry:1" }, "the first top-level row keeps its lateral self-link")
  Assert.deepEqual(top.graph["entry:1"].right, { "entry:1" }, "the first top-level row keeps its right self-link")
  Assert.equal(FocusGraph.move(top.graph, "entry:1", "left"), "entry:1", "a self-link never moves focus")
  Assert.equal(FocusGraph.move(top.graph, "entry:1", "down"), "entry:2", "down follows the generated link")
  Assert.equal(FocusGraph.move(top.graph, "entry:1", "up"), "entry:3", "up wraps through the generated link")

  local sub = resolveWith(manifest, { kind = "subcontext" })
  Assert.deepEqual(sub.graph["entry:1"].left, {}, "subcontext rows carry no lateral candidates")
  Assert.deepEqual(sub.graph["entry:1"].right, {}, "subcontext rows carry no lateral candidates")
  Assert.equal(FocusGraph.move(sub.graph, "entry:1", "left"), "entry:1", "absent lateral links never move focus")
  Assert.equal(FocusGraph.move(sub.graph, "entry:1", "right"), "entry:1", "absent lateral links never move focus")
  Assert.equal(FocusGraph.move(sub.graph, "entry:1", "down"), "entry:2", "subcontext down follows the generated link")
  Assert.equal(FocusGraph.move(sub.graph, "entry:1", "up"), "entry:3", "subcontext up wraps through the generated link")
end

function T.row_identity_tracks_action_kind_slot_and_revision_but_not_focus()
  local manifest = syntheticManifest()
  local base = resolveWith(manifest, {})
  local baseIdentity = assert(base.controls["entry:1"].identity, "rows carry a semantic identity")
  Assert.isTrue(type(baseIdentity) == "string" and baseIdentity ~= "", "row identity is a nonempty string")

  local refocused = resolveWith(manifest, { focused = 2 })
  Assert.equal(refocused.controls["entry:1"].identity, baseIdentity, "moving focus alone never changes a row identity")
  local repainted = resolveWith(manifest, {})
  Assert.equal(
    repainted.controls["entry:1"].identity,
    baseIdentity,
    "an unchanged menu repaints with the same identity"
  )

  local changedKind = liveEntries(3)
  changedKind[1] = { kind = "switch", label = "ROW_1" }
  local afterKind = resolveWith(manifest, { entries = changedKind })
  Assert.isTrue(
    afterKind.controls["entry:1"].identity ~= baseIdentity,
    "replacing the row action changes its identity on identical geometry"
  )

  local afterSlot = resolveWith(manifest, { slot = 1 })
  Assert.isTrue(afterSlot.controls["entry:1"].identity ~= baseIdentity, "another slot changes the row identity")

  local afterRevision = resolveWith(manifest, { revision = 8 })
  Assert.isTrue(
    afterRevision.controls["entry:1"].identity ~= baseIdentity,
    "a party revision change changes the row identity"
  )
end

function T.unsupported_counts_and_missing_generated_pieces_fail_loudly()
  local PartyMenuSurface = partyMenuSurface()
  Assert.notNil(PartyMenuSurface.resolve, "the party menu projection resolves surfaces")
  local manifest = syntheticManifest()
  Assert.throws(function()
    resolveWith(manifest, { entries = liveEntries(8), kind = "topLevel" })
    -- Eight top-level rows are supported; the failure below uses nine.
    resolveWith(manifest, { entries = liveEntries(8), kind = "subcontext" })
  end, "an eight-row subcontext menu has no generated layout")
  local nine = liveEntries(8)
  nine[9] = { kind = "quit", label = "ROW_9" }
  Assert.throws(function()
    resolveWith(manifest, { entries = nine })
  end, "a nine-row top-level menu has no generated layout")
  Assert.throws(function()
    resolveWith(manifest, { entries = { liveEntries(2)[1] } })
  end, "a one-row menu has no generated layout")

  local missingRole = syntheticManifest()
  -- Deliberately omit one generated ink treatment through a loosely typed record.
  local roles = missingRole.contextMenu.textRoles --[[@as table<string, unknown>]]
  local command = roles["command"] --[[@as table<string, unknown>]]
  command["depressed"] = nil
  Assert.throws(function()
    resolveWith(missingRole, {})
  end, "a missing depressed ink treatment fails instead of falling back")

  local missingFrame = syntheticManifest()
  local frames = missingFrame.contextMenu.frames --[[@as table<string, unknown>]]
  local standard = frames["standard"] --[[@as table<string, unknown>]]
  standard["pressed"] = nil
  Assert.throws(function()
    resolveWith(missingFrame, { pressed = { index = 1, phase = "pressed" } })
  end, "a missing pressed frame fails instead of falling back")

  local missingTouch = syntheticManifest()
  local row = missingTouch.contextMenu.topLevel[3][1] --[[@as table<string, unknown>]]
  row["touch"] = nil
  Assert.throws(function()
    resolveWith(missingTouch, {})
  end, "a row without its touch target fails instead of falling back")
end

function T.caption_boxes_carry_box_relative_text_offsets()
  local plan = resolveWith(syntheticManifest(), {})
  local _, _, firstCaption = rowOps(plan, 1)
  Assert.equal(firstCaption.box.textX, 0, "ordinary captions offset zero from the box origin")
  Assert.equal(firstCaption.box.textY, 0, "ordinary captions carry no vertical adjustment")
  Assert.equal(firstCaption.box.x, 8, "the caption box origin stays the generated text rect origin")
  local _, _, cancelCaption = rowOps(plan, 3)
  Assert.equal(cancelCaption.box.textX, 0, "cancel captions offset zero from the box origin")
  Assert.equal(cancelCaption.box.textY, 4, "cancel captions keep the source four-pixel label adjustment")
  Assert.equal(cancelCaption.box.alignment, "center")
end

return { tests = T }
