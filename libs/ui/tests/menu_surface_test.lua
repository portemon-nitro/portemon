-- Declarative menu surface resolution: resolved paint/hit/focus snapshots
-- from ordinary data tables and live bindings, drawn through a borrowed
-- painter. Fixtures are hand-written tables with fake payloads; nothing here
-- reads assets, graphics, or feature state.

local Assert = require("tests.support.Assert")
local FocusGraph = require("libs.ui.src.FocusGraph")

local T = {}

local function menuSurfaceModule()
  local ok, mod = pcall(require, "libs.ui.src.MenuSurface")
  Assert.isTrue(ok, "the menu surface module is missing: " .. tostring(mod))
  return mod
end

local function rect(x, y, width, height)
  return { x = x, y = y, width = width, height = height }
end

local function neighbors(up, down, left, right)
  return { up = up or {}, down = down or {}, left = left or {}, right = right or {} }
end

local function recordingPainter(calls)
  return {
    fill = function(fillRect, color)
      calls[#calls + 1] = { kind = "fill", rect = fillRect, color = color }
    end,
    image = function(visual, anchor)
      calls[#calls + 1] = { kind = "image", visual = visual, anchor = anchor }
    end,
    text = function(value, box, role)
      calls[#calls + 1] = { kind = "text", value = value, box = box, role = role }
    end,
  }
end

function T.draws_a_hand_authored_surface_in_control_major_order()
  local MenuSurface = menuSurfaceModule()
  local backdropVisual = { image = "paper-panel" }
  local frameVisual = { image = "cancel-frame" }
  local labelToken = { glyphs = "cancel" }

  local definition = {
    order = "byControl",
    passes = { "fill", "frame", "label" },
    controls = {
      {
        id = "backdrop",
        neighbors = neighbors(),
        parts = {
          { id = "wash", pass = "fill", kind = "fill", rect = rect(0, 0, 256, 192) },
          { id = "panel", pass = "frame", kind = "image", anchor = { x = 8, y = 8 } },
        },
      },
      {
        id = "cancel",
        hitRect = rect(176, 152, 80, 40),
        neighbors = neighbors({ "choice" }, {}, {}, {}),
        parts = {
          { id = "ink", pass = "fill", kind = "fill", rect = rect(184, 160, 64, 16) },
          { id = "frame", pass = "frame", kind = "image", anchor = { x = 176, y = 152 } },
          {
            id = "label",
            pass = "label",
            kind = "text",
            box = { x = 184, y = 160, width = 64, height = 16, alignment = "center", textX = 0, textY = 4 },
          },
        },
      },
      {
        id = "choice",
        hitRect = rect(16, 32, 144, 32),
        neighbors = neighbors({}, { "cancel" }, {}, {}),
        parts = {},
      },
    },
  }
  local bindings = {
    controls = {
      backdrop = {
        identity = "backdrop:static",
        visible = true,
        touchable = false,
        focusable = false,
        parts = {
          wash = { color = { r = 0.25, g = 0.5, b = 0.75, a = 1 } },
          panel = { visual = backdropVisual },
        },
      },
      cancel = {
        identity = "cancel:quit",
        visible = true,
        touchable = true,
        focusable = true,
        parts = {
          ink = { color = { r = 0, g = 0, b = 0, a = 1 } },
          frame = { visual = frameVisual },
          label = { value = labelToken, role = "menu-ink" },
        },
      },
      choice = {
        identity = "choice:summary",
        visible = true,
        touchable = true,
        focusable = true,
        parts = {},
      },
    },
  }

  local plan = MenuSurface.resolve(definition, bindings)

  Assert.equal(plan.controls.cancel.identity, "cancel:quit")
  Assert.equal(plan.controls.choice.identity, "choice:summary")
  Assert.equal(MenuSurface.hitTest(plan, 200, 170), "cancel")
  Assert.isNil(MenuSurface.hitTest(plan, 4, 4), "a decorative backdrop is never a hit target")

  local calls = {}
  MenuSurface.draw(plan, recordingPainter(calls))
  Assert.deepEqual(calls, {
    { kind = "fill", rect = rect(0, 0, 256, 192), color = { r = 0.25, g = 0.5, b = 0.75, a = 1 } },
    { kind = "image", visual = { image = "paper-panel" }, anchor = { x = 8, y = 8 } },
    { kind = "fill", rect = rect(184, 160, 64, 16), color = { r = 0, g = 0, b = 0, a = 1 } },
    { kind = "image", visual = { image = "cancel-frame" }, anchor = { x = 176, y = 152 } },
    {
      kind = "text",
      value = labelToken,
      box = { x = 184, y = 160, width = 64, height = 16, alignment = "center", textX = 0, textY = 4 },
      role = "menu-ink",
    },
  }, "paint follows control declaration order with the exact bound rects and payloads")
  Assert.equal(calls[2].visual, backdropVisual, "image payloads pass through by reference")
  Assert.equal(calls[5].value, labelToken, "opaque text tokens pass through by reference")
end

function T.draws_a_hand_authored_surface_in_pass_major_order()
  local MenuSurface = menuSurfaceModule()

  local function parts()
    return {
      {
        id = "label",
        pass = "label",
        kind = "text",
        box = { x = 0, y = 0, width = 40, height = 12, alignment = "left", textX = 1, textY = 2 },
      },
      { id = "frame", pass = "frame", kind = "image", anchor = { x = 0, y = 0 } },
      { id = "ink", pass = "fill", kind = "fill", rect = rect(0, 0, 40, 12) },
    }
  end

  local definition = {
    order = "byPass",
    passes = { "fill", "frame", "label" },
    controls = {
      { id = "alpha", neighbors = neighbors(), parts = parts() },
      { id = "beta", neighbors = neighbors(), parts = parts() },
    },
  }
  local function boundParts(prefix)
    return {
      ink = { color = { r = 1, g = 1, b = 1, a = 1 } },
      frame = { visual = { image = prefix .. "-frame" } },
      label = { value = prefix .. "-label", role = "menu-ink" },
    }
  end
  local bindings = {
    controls = {
      alpha = {
        identity = "alpha:target",
        visible = true,
        touchable = false,
        focusable = false,
        parts = boundParts("alpha"),
      },
      beta = {
        identity = "beta:target",
        visible = true,
        touchable = false,
        focusable = false,
        parts = boundParts("beta"),
      },
    },
  }

  local plan = MenuSurface.resolve(definition, bindings)
  local calls = {}
  MenuSurface.draw(plan, recordingPainter(calls))

  local sequence = {}
  for _, call in ipairs(calls) do
    if call.kind == "fill" then
      sequence[#sequence + 1] = "fill"
    elseif call.kind == "image" then
      sequence[#sequence + 1] = "image:" .. call.visual.image
    else
      sequence[#sequence + 1] = "text:" .. call.value
    end
  end
  Assert.deepEqual(sequence, {
    "fill",
    "fill",
    "image:alpha-frame",
    "image:beta-frame",
    "text:alpha-label",
    "text:beta-label",
  }, "pass-major order groups paint by pass, then control, then part")
end

function T.hit_areas_are_independent_of_paint_areas_and_first_declared_target_wins()
  local MenuSurface = menuSurfaceModule()

  local definition = {
    order = "byControl",
    passes = { "fill", "label" },
    controls = {
      {
        id = "alpha",
        hitRect = rect(0, 0, 100, 50),
        neighbors = neighbors({}, { "beta", "gamma" }, {}, {}),
        parts = {
          { id = "ink", pass = "fill", kind = "fill", rect = rect(0, 60, 10, 10) },
          {
            id = "label",
            pass = "label",
            kind = "text",
            box = { x = 20, y = 60, width = 30, height = 10, alignment = "left", textX = 0, textY = 0 },
          },
        },
      },
      {
        id = "beta",
        hitRect = rect(50, 0, 100, 50),
        neighbors = neighbors({}, {}, {}, {}),
        parts = {
          { id = "ink", pass = "fill", kind = "fill", rect = rect(50, 60, 10, 10) },
        },
      },
      {
        id = "gamma",
        hitRect = rect(75, 0, 100, 50),
        neighbors = neighbors({ "beta", "alpha" }, {}, {}, {}),
        parts = {
          { id = "ink", pass = "fill", kind = "fill", rect = rect(75, 60, 10, 10) },
        },
      },
    },
  }
  local function binding(id, visible)
    return {
      identity = id .. ":target",
      visible = visible,
      touchable = visible,
      focusable = visible,
      parts = visible and { ink = { color = { r = 1, g = 1, b = 1, a = 1 } } } or {},
    }
  end
  local bindings = {
    controls = {
      alpha = {
        identity = "alpha:target",
        visible = true,
        touchable = true,
        focusable = true,
        parts = {
          ink = { color = { r = 1, g = 1, b = 1, a = 1 } },
          label = { value = "ALPHA", role = "menu-ink" },
        },
      },
      beta = binding("beta", false),
      gamma = binding("gamma", true),
    },
  }

  local plan = MenuSurface.resolve(definition, bindings)

  Assert.equal(MenuSurface.hitTest(plan, 0, 0), "alpha", "the origin edge is inside a half-open hit rect")
  Assert.equal(MenuSurface.hitTest(plan, 80, 10), "alpha", "the first declared overlapping target wins")
  Assert.equal(
    MenuSurface.hitTest(plan, 100, 10),
    "gamma",
    "the far edge is outside alpha and the hidden middle target never wins"
  )
  Assert.equal(MenuSurface.hitTest(plan, 120, 10), "gamma")
  Assert.isNil(MenuSurface.hitTest(plan, 175, 10), "the far edge is outside every hit rect")
  Assert.isNil(MenuSurface.hitTest(plan, 5, 65), "paint geometry alone is not a hit target")
  Assert.equal(plan.controls.alpha.identity, "alpha:target")
  Assert.equal(plan.controls.gamma.identity, "gamma:target")

  Assert.isNil(plan.graph.beta, "a hidden control has no focus node")
  Assert.equal(FocusGraph.move(plan.graph, "alpha", "down"), "gamma", "navigation skips the absent middle candidate")
  Assert.equal(FocusGraph.move(plan.graph, "gamma", "up"), "alpha", "navigation skips back over the absent candidate")
  Assert.equal(
    FocusGraph.move(plan.graph, "gamma", "down"),
    "gamma",
    "navigation does not wrap or infer a nearest node"
  )
end

function T.visibility_gates_paint_hit_and_focus_independently()
  local MenuSurface = menuSurfaceModule()

  local definition = {
    order = "byControl",
    passes = { "fill" },
    controls = {
      {
        id = "decoration",
        hitRect = rect(0, 0, 20, 20),
        neighbors = neighbors(),
        parts = {
          { id = "ink", pass = "fill", kind = "fill", rect = rect(0, 0, 20, 20) },
        },
      },
      {
        id = "touchOnly",
        hitRect = rect(30, 0, 20, 20),
        neighbors = neighbors(),
        parts = {},
      },
      {
        id = "focusOnly",
        hitRect = rect(60, 0, 20, 20),
        neighbors = neighbors(),
        parts = {
          { id = "ink", pass = "fill", kind = "fill", rect = rect(60, 0, 20, 20) },
          { id = "wash", pass = "fill", kind = "fill", rect = rect(60, 30, 20, 20) },
        },
      },
      {
        id = "hidden",
        hitRect = rect(90, 0, 20, 20),
        neighbors = neighbors(),
        parts = {
          { id = "ink", pass = "fill", kind = "fill", rect = rect(90, 0, 20, 20) },
        },
      },
    },
  }
  local bindings = {
    controls = {
      decoration = {
        identity = "decoration:static",
        visible = true,
        touchable = false,
        focusable = false,
        parts = { ink = { color = { r = 1, g = 0, b = 0, a = 1 } } },
      },
      touchOnly = {
        identity = "touchOnly:target",
        visible = true,
        touchable = true,
        focusable = false,
        parts = {},
      },
      focusOnly = {
        identity = "focusOnly:target",
        visible = true,
        touchable = false,
        focusable = true,
        parts = {
          ink = { color = { r = 0, g = 1, b = 0, a = 1 } },
          wash = { skip = true },
        },
      },
      hidden = {
        identity = "hidden:empty",
        visible = false,
        touchable = false,
        focusable = false,
        parts = {},
      },
    },
  }

  local plan = MenuSurface.resolve(definition, bindings)

  Assert.isNil(MenuSurface.hitTest(plan, 10, 10), "a visible non-touchable decoration does not hit")
  Assert.equal(MenuSurface.hitTest(plan, 40, 10), "touchOnly")
  Assert.equal(plan.controls.touchOnly.identity, "touchOnly:target")
  Assert.isNil(MenuSurface.hitTest(plan, 70, 10), "focusability alone does not make a hit target")
  Assert.isNil(MenuSurface.hitTest(plan, 100, 10), "a hidden control does not hit")

  Assert.isNil(plan.graph.decoration)
  Assert.isNil(plan.graph.touchOnly)
  Assert.notNil(plan.graph.focusOnly)
  Assert.isNil(plan.graph.hidden)

  local calls = {}
  MenuSurface.draw(plan, recordingPainter(calls))
  Assert.deepEqual(calls, {
    { kind = "fill", rect = rect(0, 0, 20, 20), color = { r = 1, g = 0, b = 0, a = 1 } },
    { kind = "fill", rect = rect(60, 0, 20, 20), color = { r = 0, g = 1, b = 0, a = 1 } },
  }, "only visible non-skipped parts paint, in declaration order")
end

function T.resolved_plans_are_detached_snapshots_that_borrow_payloads()
  local MenuSurface = menuSurfaceModule()
  local released = 0
  local resource = {
    release = function()
      released = released + 1
    end,
  }
  local visual = { image = "choice-frame", resource = resource }
  local firstColor = { r = 1, g = 0, b = 0, a = 1 }

  local definition = {
    order = "byControl",
    passes = { "fill", "frame", "label" },
    controls = {
      {
        id = "choice",
        hitRect = rect(0, 0, 50, 20),
        neighbors = neighbors(),
        parts = {
          { id = "ink", pass = "fill", kind = "fill", rect = rect(0, 0, 50, 20) },
          { id = "frame", pass = "frame", kind = "image", anchor = { x = 0, y = 0 } },
          {
            id = "label",
            pass = "label",
            kind = "text",
            box = { x = 0, y = 0, width = 50, height = 20, alignment = "left", textX = 0, textY = 0 },
          },
        },
      },
    },
  }
  local bindings = {
    controls = {
      choice = {
        identity = "choice:first",
        visible = true,
        touchable = true,
        focusable = true,
        parts = {
          ink = { color = firstColor },
          frame = { visual = visual },
          label = { value = "ONE", role = "menu-ink" },
        },
      },
    },
  }

  local planA = MenuSurface.resolve(definition, bindings)
  Assert.equal(firstColor.r, 1, "resolution does not mutate a borrowed color record")
  Assert.equal(visual.image, "choice-frame", "resolution does not mutate a borrowed visual record")
  Assert.equal(definition.controls[1].hitRect.x, 0, "resolution does not mutate the definition")

  -- Rebind to a second snapshot: replace whole payload records and move the
  -- source geometry, leaving the first plan's borrowed records untouched.
  bindings.controls.choice.identity = "choice:second"
  bindings.controls.choice.parts.ink = { color = { r = 0, g = 0, b = 1, a = 1 } }
  bindings.controls.choice.parts.label = { value = "TWO", role = "menu-ink" }
  definition.controls[1].hitRect = rect(100, 0, 50, 20)
  definition.controls[1].parts[1].rect = rect(100, 0, 50, 20)

  local planB = MenuSurface.resolve(definition, bindings)

  Assert.equal(MenuSurface.hitTest(planA, 10, 10), "choice", "the earlier snapshot keeps its own hit geometry")
  Assert.isNil(MenuSurface.hitTest(planB, 10, 10), "the later snapshot uses the rebound geometry")
  Assert.equal(MenuSurface.hitTest(planB, 110, 10), "choice")
  Assert.equal(planA.controls.choice.identity, "choice:first")
  Assert.equal(planB.controls.choice.identity, "choice:second")

  local callsA = {}
  MenuSurface.draw(planA, recordingPainter(callsA))
  Assert.deepEqual(callsA, {
    { kind = "fill", rect = rect(0, 0, 50, 20), color = { r = 1, g = 0, b = 0, a = 1 } },
    { kind = "image", visual = { image = "choice-frame", resource = resource }, anchor = { x = 0, y = 0 } },
    {
      kind = "text",
      value = "ONE",
      box = { x = 0, y = 0, width = 50, height = 20, alignment = "left", textX = 0, textY = 0 },
      role = "menu-ink",
    },
  }, "the earlier snapshot still paints its original payloads and geometry")
  Assert.equal(callsA[1].color, firstColor, "fill payloads are borrowed by reference, not cloned")
  Assert.equal(callsA[2].visual, visual, "image payloads are borrowed by reference, not cloned")

  local callsB = {}
  MenuSurface.draw(planB, recordingPainter(callsB))
  Assert.equal(callsB[1].rect.x, 100, "the later snapshot paints the rebound geometry")
  Assert.equal(callsB[3].value, "TWO")

  Assert.equal(released, 0, "resolution, hit-testing and drawing never release borrowed resources")
end

local function baseDefinition()
  return {
    order = "byControl",
    passes = { "fill", "label" },
    controls = {
      {
        id = "choice",
        hitRect = rect(0, 0, 80, 32),
        neighbors = neighbors(),
        parts = {
          { id = "ink", pass = "fill", kind = "fill", rect = rect(4, 4, 72, 24) },
          {
            id = "label",
            pass = "label",
            kind = "text",
            box = { x = 4, y = 4, width = 72, height = 24, alignment = "center", textX = 0, textY = 2 },
          },
        },
      },
    },
  }
end

local function baseBindings()
  return {
    controls = {
      choice = {
        identity = "choice:first",
        visible = true,
        touchable = true,
        focusable = true,
        parts = {
          ink = { color = { r = 1, g = 0, b = 0, a = 1 } },
          label = { value = "ONE", role = "menu-ink" },
        },
      },
    },
  }
end

function T.rejects_malformed_definitions_and_bindings_without_fallback()
  local MenuSurface = menuSurfaceModule()
  local function rejects(definition, bindings, message)
    Assert.throws(function()
      MenuSurface.resolve(definition, bindings)
    end, message)
  end

  local extraBinding = baseBindings()
  extraBinding.controls.ghost = {
    identity = "ghost:target",
    visible = true,
    touchable = false,
    focusable = false,
    parts = {},
  }
  rejects(baseDefinition(), extraBinding, "an unknown binding id must fail loudly")

  local missingBinding = baseBindings()
  -- Deliberately omit a required binding through a loosely typed record.
  local missingControls = missingBinding.controls --[[@as table<string, unknown>]]
  missingControls["choice"] = nil
  rejects(baseDefinition(), missingBinding, "a missing binding for a defined control must fail loudly")

  local unknownBoundPart = baseBindings()
  unknownBoundPart.controls.choice.parts.ghost = { color = { r = 0, g = 0, b = 0, a = 1 } }
  rejects(baseDefinition(), unknownBoundPart, "an unknown bound part must fail loudly")

  local definitionUnknownPass = baseDefinition()
  definitionUnknownPass.controls[1].parts[1].pass = "bogus"
  rejects(definitionUnknownPass, baseBindings(), "an unknown pass name must fail loudly")

  local definitionBadKind = baseDefinition()
  definitionBadKind.controls[1].parts[1].kind = "sprite"
  rejects(definitionBadKind, baseBindings(), "an unsupported paint kind must fail loudly")

  local definitionBadOrder = baseDefinition()
  definitionBadOrder.order = "sideways"
  rejects(definitionBadOrder, baseBindings(), "an unknown ordering mode must fail loudly")

  local definitionBadDestination = baseDefinition()
  definitionBadDestination.controls[1].neighbors.down = { "ghost" }
  rejects(definitionBadDestination, baseBindings(), "an unknown graph destination must fail loudly")

  local missingFlag = baseBindings()
  -- Deliberately omit a required gating flag through a loosely typed record.
  local missingFlagRecord = missingFlag.controls.choice --[[@as table<string, unknown>]]
  missingFlagRecord["focusable"] = nil
  rejects(baseDefinition(), missingFlag, "a missing gating flag must fail loudly")

  local nonBooleanFlag = baseBindings()
  -- Deliberately supply a nonboolean flag through a loosely typed record.
  local nonBooleanRecord = nonBooleanFlag.controls.choice --[[@as table<string, unknown>]]
  nonBooleanRecord["visible"] = "yes"
  rejects(baseDefinition(), nonBooleanFlag, "a nonboolean gating flag must fail loudly")

  local missingPayload = baseBindings()
  missingPayload.controls.choice.parts.ink = {}
  rejects(baseDefinition(), missingPayload, "a visible part without its payload must fail loudly")

  local missingRole = baseBindings()
  -- Deliberately omit the text role through a loosely typed record.
  local missingRoleRecord = missingRole.controls.choice.parts.label --[[@as table<string, unknown>]]
  missingRoleRecord["role"] = nil
  rejects(baseDefinition(), missingRole, "a text payload without a role must fail loudly")

  local definitionDuplicateControl = baseDefinition()
  definitionDuplicateControl.controls[2] = definitionDuplicateControl.controls[1]
  rejects(definitionDuplicateControl, baseBindings(), "duplicate control ids must fail loudly")

  local definitionDuplicatePart = baseDefinition()
  definitionDuplicatePart.controls[1].parts[2] = definitionDuplicatePart.controls[1].parts[1]
  rejects(definitionDuplicatePart, baseBindings(), "duplicate part ids must fail loudly")

  local definitionDuplicatePass = baseDefinition()
  definitionDuplicatePass.passes = { "fill", "fill", "label" }
  rejects(definitionDuplicatePass, baseBindings(), "duplicate pass names must fail loudly")

  local definitionInfiniteRect = baseDefinition()
  definitionInfiniteRect.controls[1].hitRect.x = math.huge
  rejects(definitionInfiniteRect, baseBindings(), "a nonfinite rectangle must fail loudly")

  local definitionZeroRect = baseDefinition()
  definitionZeroRect.controls[1].hitRect.width = 0
  rejects(definitionZeroRect, baseBindings(), "a zero-size rectangle must fail loudly")

  local definitionSparsePasses = baseDefinition()
  local sparsePasses = { "fill" }
  sparsePasses[3] = "label"
  definitionSparsePasses.passes = sparsePasses
  rejects(definitionSparsePasses, baseBindings(), "a non-dense passes array must fail loudly")

  local definitionSparseControls = baseDefinition()
  definitionSparseControls.controls[3] = definitionSparseControls.controls[1]
  rejects(definitionSparseControls, baseBindings(), "a non-dense controls array must fail loudly")

  local definitionNoHitRect = baseDefinition()
  -- Deliberately remove the hit rectangle of a touchable control through a loosely typed record.
  local noHitRectRecord = definitionNoHitRect.controls[1] --[[@as table<string, unknown>]]
  noHitRectRecord["hitRect"] = nil
  rejects(definitionNoHitRect, baseBindings(), "a touchable control without a hit rect must fail loudly")

  local visibleButTouchable = baseBindings()
  visibleButTouchable.controls.choice.visible = false
  rejects(baseDefinition(), visibleButTouchable, "an invisible control cannot stay touchable")

  -- A missing painter operation fails loudly instead of painting a fallback.
  local plan = MenuSurface.resolve(baseDefinition(), baseBindings())
  Assert.throws(function()
    MenuSurface.draw(plan, {})
  end, "a painter missing a required operation must fail loudly")
end

function T.paint_only_controls_need_no_identity_navigation_or_binding()
  local MenuSurface = menuSurfaceModule()
  local prepared = MenuSurface.prepare({
    order = "byPass",
    passes = { "background", "label" },
    controls = {
      {
        id = "backdrop",
        parts = {
          { id = "art", pass = "background", kind = "image", anchor = { x = 0, y = 0 }, visual = { image = "paper" } },
          {
            id = "caption",
            pass = "label",
            kind = "text",
            box = { x = 8, y = 8, width = 80, height = 16, alignment = "left", textX = 2, textY = 1 },
            value = "STATIC",
            role = "menu-ink",
          },
        },
      },
      {
        id = "choice",
        hitRect = rect(0, 32, 80, 24),
        parts = {},
      },
    },
  })
  local function bindingsFor(identity)
    return {
      controls = {
        choice = { identity = identity, visible = true, touchable = true, focusable = false, parts = {} },
      },
    }
  end
  local planA = MenuSurface.resolve(prepared, bindingsFor("choice:first"))
  Assert.isNil(planA.controls.backdrop.identity, "paint-only controls carry no touch identity")
  Assert.isFalse(planA.controls.backdrop.touchable)
  Assert.isFalse(planA.controls.backdrop.focusable)
  Assert.isNil(MenuSurface.hitTest(planA, 4, 4), "static decoration is never a hit target")
  Assert.equal(MenuSurface.hitTest(planA, 4, 40), "choice")
  local callsA = {}
  MenuSurface.draw(planA, recordingPainter(callsA))
  Assert.deepEqual(callsA, {
    { kind = "image", visual = { image = "paper" }, anchor = { x = 0, y = 0 } },
    {
      kind = "text",
      value = "STATIC",
      box = { x = 8, y = 8, width = 80, height = 16, alignment = "left", textX = 2, textY = 1 },
      role = "menu-ink",
    },
  }, "static paint resolves without bindings")

  local planB = MenuSurface.resolve(prepared, bindingsFor("choice:second"))
  Assert.equal(planA.controls.choice.identity, "choice:first", "the earlier plan is not mutated by a later resolve")
  Assert.equal(planB.controls.choice.identity, "choice:second")
  Assert.isTrue(planA ~= planB, "each resolve publishes a fresh plan")
end

function T.prepared_definitions_are_detached_from_later_definition_mutation()
  local MenuSurface = menuSurfaceModule()
  local definition = baseDefinition()
  local prepared = MenuSurface.prepare(definition)
  definition.controls[1].hitRect = rect(100, 0, 80, 32)
  definition.controls[1].parts[1].rect = rect(100, 0, 72, 24)
  local plan = MenuSurface.resolve(prepared, baseBindings())
  Assert.equal(MenuSurface.hitTest(plan, 10, 10), "choice", "the prepared hit geometry ignores later definition edits")
  Assert.isNil(MenuSurface.hitTest(plan, 110, 10))
  local calls = {}
  MenuSurface.draw(plan, recordingPainter(calls))
  Assert.equal(calls[1].rect.x, 4, "the prepared paint geometry ignores later definition edits")
end

return { tests = T }
