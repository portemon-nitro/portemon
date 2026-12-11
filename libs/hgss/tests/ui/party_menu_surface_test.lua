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
  return partyMenuSurface().resolve(partyMenuSurface().prepare(manifest), spec)
end

-- The row-major paint triple for one entry: fill at the text window,
-- frame image at the frame origin, then the label in its text box. Ops
-- are collected through the public painter boundary.
local function allOps(plan)
  local ops = {}
  MenuSurface.draw(plan, {
    fill = function(op)
      ops[#ops + 1] = op
    end,
    image = function(op)
      ops[#ops + 1] = op
    end,
    text = function(op)
      ops[#ops + 1] = op
    end,
  })
  return ops
end

local function rowOps(plan, index)
  local ops = allOps(plan)
  local base = (index - 1) * 3
  return ops[base + 1], ops[base + 2], ops[base + 3]
end

local function targetFor(plan, id)
  for _, target in ipairs(MenuSurface.targets(plan)) do
    if target.id == id then
      return target
    end
  end
  return nil
end

local function hitIndex(plan, x, y)
  local target = MenuSurface.hitTest(plan, x, y)
  if target == nil then
    return nil
  end
  return target.action.index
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
      local targets = MenuSurface.targets(plan)
      Assert.equal(#targets, count, section.name .. " count " .. count .. " hits one target per row")
      Assert.equal(#allOps(plan), count * 3, section.name .. " count " .. count .. " paints three ops per row")
      for index = 1, count do
        local source = manifest.contextMenu[section.name][count][index]
        local id = "entry:" .. index
        Assert.equal(targets[index].id, id, section.name .. " row " .. index .. " keeps declaration order")
        local control = assert(targetFor(plan, id), section.name .. " row " .. index .. " resolves a control")
        Assert.notNil(MenuSurface.focusGraph(plan)[id], section.name .. " row " .. index .. " joins the focus graph")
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
          { text.placement.box.x, text.placement.box.y, text.placement.box.width, text.placement.box.height },
          { source.textRect.x, source.textRect.y, source.textRect.width, source.textRect.height },
          section.name .. " row " .. index .. " keeps the generated text box"
        )
        Assert.equal(
          text.placement.box.alignment,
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
    hitIndex(plan, 80, rows[1].frameRect.y + 2),
    1,
    "the touch-only strip beyond the frame still hits its row"
  )
  Assert.isNil(
    MenuSurface.hitTest(plan, 100, rows[2].frameRect.y + 2),
    "frame paint beyond the touch target never hits"
  )
  Assert.equal(
    hitIndex(plan, 10, rows[2].touch.top + 2),
    1,
    "the first declared overlapping touch target wins its shared strip"
  )
  Assert.isNil(MenuSurface.hitTest(plan, 250, 180), "empty pane space hits no menu row")
end

function T.directional_links_preserve_source_moves_self_links_and_absent_links()
  local manifest = syntheticManifest()
  local top = resolveWith(manifest, {})
  local topGraph = MenuSurface.focusGraph(top)
  Assert.deepEqual(topGraph["entry:1"].left, { "entry:1" }, "the first top-level row keeps its lateral self-link")
  Assert.deepEqual(topGraph["entry:1"].right, { "entry:1" }, "the first top-level row keeps its right self-link")
  Assert.equal(FocusGraph.move(topGraph, "entry:1", "left"), "entry:1", "a self-link never moves focus")
  Assert.equal(FocusGraph.move(topGraph, "entry:1", "down"), "entry:2", "down follows the generated link")
  Assert.equal(FocusGraph.move(topGraph, "entry:1", "up"), "entry:3", "up wraps through the generated link")

  local sub = resolveWith(manifest, { kind = "subcontext" })
  local subGraph = MenuSurface.focusGraph(sub)
  Assert.deepEqual(subGraph["entry:1"].left, {}, "subcontext rows carry no lateral candidates")
  Assert.deepEqual(subGraph["entry:1"].right, {}, "subcontext rows carry no lateral candidates")
  Assert.equal(FocusGraph.move(subGraph, "entry:1", "left"), "entry:1", "absent lateral links never move focus")
  Assert.equal(FocusGraph.move(subGraph, "entry:1", "right"), "entry:1", "absent lateral links never move focus")
  Assert.equal(FocusGraph.move(subGraph, "entry:1", "down"), "entry:2", "subcontext down follows the generated link")
  Assert.equal(FocusGraph.move(subGraph, "entry:1", "up"), "entry:3", "subcontext up wraps through the generated link")
end

function T.row_identity_tracks_action_kind_slot_and_revision_but_not_focus()
  local manifest = syntheticManifest()
  local base = resolveWith(manifest, {})
  local baseIdentity = assert(targetFor(base, "entry:1").identity, "rows carry a semantic identity")
  Assert.isTrue(type(baseIdentity) == "string" and baseIdentity ~= "", "row identity is a nonempty string")

  local refocused = resolveWith(manifest, { focused = 2 })
  Assert.equal(targetFor(refocused, "entry:1").identity, baseIdentity, "moving focus alone never changes a row identity")
  local repainted = resolveWith(manifest, {})
  Assert.equal(
    targetFor(repainted, "entry:1").identity,
    baseIdentity,
    "an unchanged menu repaints with the same identity"
  )

  local changedKind = liveEntries(3)
  changedKind[1] = { kind = "switch", label = "ROW_1" }
  local afterKind = resolveWith(manifest, { entries = changedKind })
  Assert.isTrue(
    targetFor(afterKind, "entry:1").identity ~= baseIdentity,
    "replacing the row action changes its identity on identical geometry"
  )

  local afterSlot = resolveWith(manifest, { slot = 1 })
  Assert.isTrue(targetFor(afterSlot, "entry:1").identity ~= baseIdentity, "another slot changes the row identity")

  local afterRevision = resolveWith(manifest, { revision = 8 })
  Assert.isTrue(
    targetFor(afterRevision, "entry:1").identity ~= baseIdentity,
    "a party revision change changes the row identity"
  )
end

function T.unsupported_counts_and_missing_generated_pieces_fail_loudly()
  local PartyMenuSurface = partyMenuSurface()
  Assert.notNil(PartyMenuSurface.prepare, "the party menu projection prepares recipes")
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
  Assert.equal(firstCaption.placement.box.textX, 0, "ordinary captions offset zero from the box origin")
  Assert.equal(firstCaption.placement.box.textY, 0, "ordinary captions carry no vertical adjustment")
  Assert.equal(firstCaption.placement.box.x, 8, "the caption box origin stays the generated text rect origin")
  local _, _, cancelCaption = rowOps(plan, 3)
  Assert.equal(cancelCaption.placement.box.textX, 0, "cancel captions offset zero from the box origin")
  Assert.equal(cancelCaption.placement.box.textY, 4, "cancel captions keep the source four-pixel label adjustment")
  Assert.equal(cancelCaption.placement.box.alignment, "center")
end

-- The spec key is a pure fingerprint of the facts a surface is built
-- from: absent scope keys to nil, equal specs key equally, focus or
-- revision changes rekey, and building a second candidate never
-- disturbs a plan built earlier.
function T.spec_keys_are_pure_and_candidate_builds_do_not_disturb_built_plans()
  local surface = partyMenuSurface()
  Assert.isTrue(type(surface.key) == "function", "the spec fingerprint is exposed as a pure key")
  Assert.isNil(surface.key(nil), "an absent menu scope keys to nil")
  local spec = {
    kind = "topLevel",
    entries = liveEntries(3),
    focused = 1,
    pressed = nil,
    slot = 0,
    revision = 7,
  }
  local key = surface.key(spec)
  Assert.isTrue(type(key) == "string", "a present spec keys to a fingerprint")
  Assert.equal(surface.key(spec), key, "equal specs key equally")
  local refocused = { kind = "topLevel", entries = liveEntries(3), focused = 2, pressed = nil, slot = 0, revision = 7 }
  Assert.isTrue(surface.key(refocused) ~= key, "a focus change rekeys the spec")
  local revised = { kind = "topLevel", entries = liveEntries(3), focused = 1, pressed = nil, slot = 0, revision = 8 }
  Assert.isTrue(surface.key(revised) ~= key, "a revision change rekeys the spec")
  local prepared = surface.prepare(syntheticManifest())
  local first = surface.resolve(prepared, spec)
  Assert.isTrue(MenuSurface.isPlan(first), "candidate building admits a genuine plan")
  local firstIdentity = targetFor(first, "entry:1").identity
  local second = surface.resolve(prepared, refocused)
  Assert.isTrue(MenuSurface.isPlan(second), "the second candidate is also a genuine plan")
  Assert.equal(targetFor(first, "entry:1").identity, firstIdentity, "building another candidate leaves the first plan intact")
  Assert.equal(#MenuSurface.targets(first), 3, "the first plan keeps every row after later builds")
end

-- The shared binding carries the stage-independent payload shape:
-- a geometry-only control missing its entry index or kind rejects
-- at preparation, while live index/entry correspondence stays with
-- the per-plan validator and the domain owner.
function T.shared_binding_rejects_geometry_controls_missing_index_or_kind()
  local PartyMenuSurface = partyMenuSurface()
  local MenuInteraction = require("libs.ui.src.MenuInteraction")
  local commands = PartyMenuSurface.commandSpecs({ chooseEntry = function() end })
  local interaction = MenuInteraction.new({ commands = commands })
  local function geometryPlan(action)
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "a",
          layer = "rows",
          rect = { x = 0, y = 0, width = 40, height = 20 },
          focusable = true,
          action = action,
        }),
      },
    }))
  end
  local valid = geometryPlan({ kind = "chooseEntry", index = 1, entryKind = "summary" })
  interaction:publish(valid)
  Assert.isFalse(pcall(function()
    interaction:preparePublish(geometryPlan({ kind = "chooseEntry", entryKind = "summary" }))
  end), "a geometry control missing its index rejects at preparation")
  Assert.isFalse(pcall(function()
    interaction:preparePublish(geometryPlan({ kind = "chooseEntry", index = 1 }))
  end), "a geometry control missing its entry kind rejects at preparation")
  Assert.equal(interaction:plan(), valid, "rejected party geometry preparations retain the admitted plan")
end

return { tests = T }
