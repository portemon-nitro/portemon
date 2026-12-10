-- Typed menu composition: component functions return nodes, `build`
-- compiles the whole tree once into an opaque plan. Exercised here: local
-- composition (nested groups, keyed repetition, interactive children),
-- scoped input order (inputAbove), group offset/clip algebra,
-- touch/drop admission, detachment, and admission failures -- including
-- present-payload companion validation and gesture-parameter validation
-- at construction, never at first touch. Fake payloads only; no assets.

local Assert = require("tests.support.Assert")

local T = {}

local function menuSurfaceModule()
  local ok, mod = pcall(require, "libs.ui.src.MenuSurface")
  Assert.isTrue(ok, "the menu surface module is missing: " .. tostring(mod))
  return mod
end

local function rect(x, y, width, height)
  return { x = x, y = y, width = width, height = height }
end

local function recordingPainter(calls)
  return {
    clip = function(_, draw)
      draw()
    end,
    fill = function(op)
      calls[#calls + 1] = op
    end,
    image = function(op)
      calls[#calls + 1] = op
    end,
    text = function(op)
      calls[#calls + 1] = op
    end,
    custom = function(op)
      calls[#calls + 1] = op
    end,
  }
end

local INK = { r = 0.1, g = 0.1, b = 0.1, a = 1 }

-- A reusable row component: lexical props in, one control node out.
local function Row(MenuSurface, props)
  return MenuSurface.control({
    id = props.id,
    identity = props.identity,
    layer = "rows",
    rect = props.rect,
    action = { kind = "choose", index = props.index },
    children = {
      MenuSurface.fill({ layer = "rows", rect = props.rect, color = INK }),
      MenuSurface.text({
        layer = "rows",
        placement = { mode = "box", box = props.rect, alignment = "center" },
        value = props.label,
        role = "ui",
      }),
    },
  })
end

function T.component_menu_hits_paints_and_focuses()
  local MenuSurface = menuSurfaceModule()
  local plan = MenuSurface.build({ "background", "rows" }, MenuSurface.group({
    children = {
      MenuSurface.image({ layer = "background", at = { x = 0, y = 0 }, visual = "bg" }),
      Row(MenuSurface, { id = "resume", index = 1, label = "Resume", rect = rect(40, 32, 176, 28) }),
      Row(MenuSurface, { id = "close", index = 2, label = "Close", rect = rect(40, 68, 176, 28) }),
    },
  }), {
    focus = {
      resume = { down = { "close" } },
      close = { up = { "resume" } },
    },
  })

  local resume = MenuSurface.hitTest(plan, 100, 40)
  Assert.notNil(resume)
  Assert.equal(resume.action.kind, "choose")
  Assert.equal(resume.identity, "resume", "identity defaults to the control id")
  local close = MenuSurface.hitTest(plan, 100, 80)
  Assert.notNil(close)
  Assert.equal(close.action.index, 2)
  Assert.isNil(MenuSurface.hitTest(plan, 100, 62), "the gap between rows hits nothing")

  local calls = {}
  MenuSurface.draw(plan, recordingPainter(calls))
  Assert.equal(#calls, 5, "background image plus fill and label per row")
  Assert.equal(calls[1].kind, "image")
  Assert.equal(calls[2].kind, "fill")
  Assert.equal(calls[3].value, "Resume")
  Assert.equal(calls[5].value, "Close")

  local graph = MenuSurface.focusGraph(plan)
  Assert.equal(graph.resume.down[1], "close")
  Assert.equal(graph.close.up[1], "resume")
end

function T.keyed_repetition_and_nested_interactive_children()
  local MenuSurface = menuSurfaceModule()
  local items = { { label = "a" }, { label = "b" }, { label = "c" } }
  local function Slot(item, index)
    return MenuSurface.control({
      id = "slot:" .. index,
      layer = "slots",
      rect = rect(0, (index - 1) * 20, 40, 20),
      action = { kind = "slot", index = index },
      children = {
        -- An interactive child inside a control: composed, not flattened.
        MenuSurface.control({
          id = "slot:" .. index .. ":mark",
          layer = "slots",
          rect = rect(30, (index - 1) * 20, 10, 20),
          action = { kind = "mark", index = index },
        }),
      },
    })
  end
  local plan = MenuSurface.build(
    { "slots" },
    MenuSurface.group({ children = MenuSurface.each(items, Slot) })
  )
  local targets = MenuSurface.targets(plan)
  Assert.equal(#targets, 6, "three slots plus their nested mark controls")
  local mark = MenuSurface.hitTest(plan, 35, 25)
  Assert.notNil(mark)
  Assert.equal(mark.action.kind, "mark", "the nested child wins its own region")
  local slot = MenuSurface.hitTest(plan, 10, 25)
  Assert.notNil(slot)
  Assert.equal(slot.action.kind, "slot")
  Assert.equal(slot.action.index, 2)
end

function T.list_and_when_omit_structurally()
  local MenuSurface = menuSurfaceModule()
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = MenuSurface.list(
      MenuSurface.when(false, MenuSurface.control({
        id = "hidden",
        layer = "rows",
        rect = rect(0, 0, 10, 10),
        action = { kind = "hidden" },
      })),
      MenuSurface.list({
        MenuSurface.control({
          id = "shown",
          layer = "rows",
          rect = rect(0, 0, 10, 10),
          action = { kind = "shown" },
        }),
      })
    ),
  }))
  local targets = MenuSurface.targets(plan)
  Assert.equal(#targets, 1)
  Assert.equal(targets[1].id, "shown")
end

function T.group_offset_and_clip_move_paint_and_hits_together()
  local MenuSurface = menuSurfaceModule()
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    offset = { x = 100, y = 50 },
    clip = { x = 100, y = 50, width = 60, height = 40 },
    children = {
      MenuSurface.control({
        id = "cell",
        layer = "rows",
        rect = rect(0, 0, 80, 80),
        action = { kind = "cell" },
        children = {
          MenuSurface.fill({ layer = "rows", rect = rect(0, 0, 80, 80), color = INK }),
        },
      }),
    },
  }))
  local inside = MenuSurface.hitTest(plan, 120, 70)
  Assert.notNil(inside, "offset descendants hit at their moved position")
  Assert.isNil(MenuSurface.hitTest(plan, 170, 70), "the group clip cuts hits outside it")
  Assert.isNil(MenuSurface.hitTest(plan, 20, 20), "unmoved positions no longer hit")

  local calls = {}
  MenuSurface.draw(plan, recordingPainter(calls))
  Assert.equal(#calls, 1)
  Assert.equal(calls[1].rect.x, 100, "paint rects move with the group offset")
  Assert.equal(calls[1].clip.x, 100, "paint carries the composed group clip")
end

function T.paint_clip_never_cuts_hitbox_but_hitclip_does()
  local MenuSurface = menuSurfaceModule()
  local function planWith(control)
    return MenuSurface.build({ "rows" }, MenuSurface.group({ children = { control } }))
  end
  local painted = planWith(MenuSurface.control({
    id = "a",
    layer = "rows",
    rect = rect(0, 0, 40, 20),
    clip = rect(0, 0, 10, 20),
    action = { kind = "a" },
  }))
  Assert.notNil(MenuSurface.hitTest(painted, 30, 10), "own clip is paint-only")

  local cut = planWith(MenuSurface.control({
    id = "a",
    layer = "rows",
    rect = rect(0, 0, 40, 20),
    hitClip = rect(0, 0, 10, 20),
    action = { kind = "a" },
  }))
  Assert.notNil(MenuSurface.hitTest(cut, 5, 10))
  Assert.isNil(MenuSurface.hitTest(cut, 30, 10), "hitClip cuts admission past it")
  Assert.isTrue(MenuSurface.targetById(cut, "a").touchable, "a partially clipped row stays touchable")

  local whollyCut = planWith(MenuSurface.control({
    id = "a",
    layer = "rows",
    rect = rect(0, 0, 40, 20),
    hitClip = rect(100, 0, 10, 20),
    focusable = true,
    action = { kind = "a" },
  }))
  Assert.isNil(MenuSurface.hitTest(whollyCut, 5, 10), "a wholly clipped row hits nowhere")
  local target = MenuSurface.targetById(whollyCut, "a")
  Assert.notNil(target, "a focusable wholly clipped row stays queryable as focus-only")
  Assert.isFalse(target.touchable)
  Assert.isNil(target.hitRect)
end

function T.input_above_scope_hit_admission()
  local MenuSurface = menuSurfaceModule()
  local function cell(id, x)
    return MenuSurface.control({
      id = id,
      layer = "rows",
      rect = rect(x, 0, 40, 20),
      action = { kind = id },
    })
  end
  local plain = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = { cell("under", 0), cell("over", 10) },
  }))
  Assert.equal(MenuSurface.hitTest(plain, 20, 10).id, "under", "declaration order is the default priority")

  local above = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      cell("under", 0),
      MenuSurface.group({ inputAbove = true, children = { cell("over", 10) } }),
    },
  }))
  Assert.equal(MenuSurface.hitTest(above, 20, 10).id, "over", "inputAbove wins the overlap")
  Assert.equal(MenuSurface.hitTest(above, 5, 10).id, "under", "non-overlapped regions still hit below")
  -- Query paths agree with hit admission: both targets stay queryable,
  -- and the overlapped target's touchable admission matches the hit
  -- outcome at a point only it covers.
  local under = assert(MenuSurface.targetById(above, "under"))
  Assert.isTrue(under.touchable)
  Assert.notNil(under.hitRect)
  Assert.equal(MenuSurface.hitTest(above, 5, 10).id, "under")
end

function T.drop_rects_are_independent_of_press_rects()
  local MenuSurface = menuSurfaceModule()
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    offset = { x = 10, y = 0 },
    children = {
      MenuSurface.control({
        id = "slot",
        layer = "rows",
        rect = rect(0, 0, 24, 24),
        hitRect = rect(2, 2, 20, 20),
        dropRect = rect(0, 0, 32, 23),
        action = { kind = "slot" },
      }),
    },
  }))
  Assert.isNil(MenuSurface.hitTest(plan, 43, 5), "outside the press rect (offset applied)")
  local dropped = MenuSurface.dropTest(plan, 41, 5)
  Assert.notNil(dropped, "inside the offset drop rect")
  Assert.equal(dropped.id, "slot")
  Assert.deepEqual(dropped.dropRect, rect(10, 0, 32, 23))
end

function T.admission_rejects_present_payloads_missing_companions()
  local MenuSurface = menuSurfaceModule()
  -- Text with a value but no role: fails at construction and at build.
  Assert.isFalse(pcall(MenuSurface.text, {
    value = "Move",
    placement = { mode = "box", box = rect(0, 0, 40, 20) },
  }), "text without a role fails construction")
  Assert.isFalse(pcall(MenuSurface.text, {
    value = "Move",
    role = "ui",
  }), "text without a placement fails construction")
  Assert.isFalse(pcall(MenuSurface.image, { visual = "x" }), "image without an anchor fails")
  Assert.isFalse(pcall(MenuSurface.fill, { rect = rect(0, 0, 4, 4) }), "fill without a color fails")
  Assert.isFalse(pcall(MenuSurface.custom, { rect = rect(0, 0, 4, 4) }), "custom without a name fails")
end

function T.admission_rejects_invalid_gesture_params_before_publication()
  local MenuSurface = menuSurfaceModule()
  local function controlWith(gesture, params)
    return MenuSurface.control({
      id = "a",
      layer = "rows",
      rect = rect(0, 0, 40, 20),
      action = { kind = "a" },
      gesture = gesture,
      gestureParams = params,
    })
  end
  Assert.isFalse(
    pcall(controlWith, "releaseWithinTolerance", nil),
    "tolerance policy without params fails at declaration"
  )
  Assert.isFalse(
    pcall(controlWith, "releaseWithinTolerance", { toleranceX = 4 }),
    "partial tolerance params fail"
  )
  Assert.isFalse(pcall(controlWith, "drag", { toleranceX = 1, toleranceY = 1 }), "non-tolerance policies carry no params")
  Assert.isFalse(pcall(controlWith, "hover", nil), "unknown policies fail")
  -- Raw hand-assembled records never reach the shared validator: only
  -- constructor-produced nodes compile.
  Assert.isFalse(pcall(MenuSurface.build, { "rows" }, {
    kind = "control",
    id = "a",
    layer = "rows",
    rect = rect(0, 0, 40, 20),
    action = { kind = "a" },
    gesture = "releaseWithinTolerance",
  }), "build rejects raw hand-assembled nodes")
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = { controlWith("releaseWithinTolerance", { toleranceX = 4, toleranceY = 6 }) },
  }))
  local target = MenuSurface.targetById(plan, "a")
  Assert.deepEqual(target.gestureParams, { toleranceX = 4, toleranceY = 6 })
end

function T.admission_rejects_duplicates_unknown_layers_and_bad_focus()
  local MenuSurface = menuSurfaceModule()
  local function cell(id)
    return MenuSurface.control({
      id = id,
      layer = "rows",
      rect = rect(0, 0, 10, 10),
      action = { kind = "x" },
    })
  end
  Assert.isFalse(pcall(MenuSurface.build, { "rows" }, MenuSurface.group({
    children = { cell("dup"), cell("dup") },
  })), "duplicate ids fail")
  Assert.isFalse(pcall(MenuSurface.build, { "rows" }, MenuSurface.group({
    children = { MenuSurface.control({
      id = "a",
      layer = "nope",
      rect = rect(0, 0, 10, 10),
      action = { kind = "x" },
    }) },
  })), "unknown layers fail")
  Assert.isFalse(
    pcall(MenuSurface.build, { "rows" }, MenuSurface.group({ children = { cell("a") } }), {
      focus = { a = { down = { "ghost" } } },
    }),
    "focus links to unknown elements fail"
  )
  Assert.isFalse(pcall(MenuSurface.control, {
    id = "a",
    layer = "rows",
    rect = rect(0, 0, 10, 10),
    action = { kind = "x" },
    touchble = true,
  }), "misspelled control fields fail instead of defaulting")
  Assert.isFalse(pcall(MenuSurface.build, {}, MenuSurface.group({ children = {} })), "empty layer sets fail")
end

function T.author_tables_cannot_mutate_admitted_plans()
  local MenuSurface = menuSurfaceModule()
  local bounds = rect(0, 0, 40, 20)
  local action = { kind = "choose", index = 1 }
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "a",
        layer = "rows",
        rect = bounds,
        action = action,
        children = { MenuSurface.fill({ layer = "rows", rect = bounds, color = INK }) },
      }),
    },
  }))
  bounds.x = 500
  action.index = 99
  local target = MenuSurface.hitTest(plan, 10, 10)
  Assert.notNil(target, "the admitted rect does not follow later mutation")
  Assert.equal(target.action.index, 1)
  target.action.index = 42
  target.hitRect.x = 500
  local again = MenuSurface.hitTest(plan, 10, 10)
  Assert.notNil(again, "returned targets are detached copies")
  Assert.equal(again.action.index, 1)
  Assert.equal(again.hitRect.x, 0)
end

function T.invisible_and_untouchable_controls_separate_paint_from_input()
  local MenuSurface = menuSurfaceModule()
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "ghost",
        layer = "rows",
        rect = rect(0, 0, 40, 20),
        visible = false,
        action = { kind = "ghost" },
        children = { MenuSurface.fill({ layer = "rows", rect = rect(0, 0, 40, 20), color = INK }) },
      }),
      MenuSurface.control({
        id = "inert",
        layer = "rows",
        rect = rect(0, 30, 40, 20),
        touchable = false,
        focusable = true,
        action = { kind = "inert" },
        children = { MenuSurface.fill({ layer = "rows", rect = rect(0, 30, 40, 20), color = INK }) },
      }),
    },
  }))
  Assert.isNil(MenuSurface.hitTest(plan, 10, 10), "invisible controls do not hit")
  Assert.isNil(MenuSurface.targetById(plan, "ghost"), "invisible controls admit no target")
  Assert.isNil(MenuSurface.hitTest(plan, 10, 40), "untouchable controls do not hit")
  local inert = MenuSurface.targetById(plan, "inert")
  Assert.notNil(inert, "an untouchable focusable control stays queryable")
  Assert.isNil(inert.hitRect)
  local calls = {}
  MenuSurface.draw(plan, recordingPainter(calls))
  Assert.equal(#calls, 1, "only the mounted inert control paints")
  Assert.notNil(MenuSurface.focusGraph(plan).inert)
end

function T.emit_and_draw_clip_contracts()
  local MenuSurface = menuSurfaceModule()
  local plan = MenuSurface.build({ "a", "b" }, MenuSurface.group({
    children = {
      MenuSurface.fill({ layer = "b", rect = rect(0, 0, 4, 4), color = INK }),
      MenuSurface.fill({ layer = "a", rect = rect(0, 0, 4, 4), color = INK, clip = rect(0, 0, 2, 2) }),
    },
  }))
  local aCalls = {}
  MenuSurface.emit(plan, "a", recordingPainter(aCalls))
  Assert.equal(#aCalls, 1)
  Assert.deepEqual(aCalls[1].clip, rect(0, 0, 2, 2), "emit hands the exact effective clip")
  Assert.isFalse(pcall(MenuSurface.draw, plan, { fill = function() end }), "draw without clip support fails loudly")
  Assert.isFalse(pcall(MenuSurface.emit, plan, "missing", recordingPainter({})), "unknown emit layers fail")
end

function T.neighbors_make_controls_focusable_without_a_graph_option()
  local MenuSurface = menuSurfaceModule()
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "a",
        layer = "rows",
        rect = rect(0, 0, 10, 10),
        neighbors = { down = { "b" } },
        action = { kind = "a" },
      }),
      MenuSurface.control({
        id = "b",
        layer = "rows",
        rect = rect(0, 20, 10, 10),
        neighbors = { up = { "a" } },
        action = { kind = "b" },
      }),
    },
  }))
  local graph = MenuSurface.focusGraph(plan)
  Assert.equal(graph.a.down[1], "b")
  Assert.equal(graph.b.up[1], "a")
  Assert.deepEqual(graph.a.left, {})
end

function T.aligned_text_origin_is_exact_and_snappable()
  local MenuSurface = menuSurfaceModule()
  local point = { mode = "point", at = { x = 100, y = 0 }, alignment = "center" }
  Assert.near(MenuSurface.alignedTextX(point, 30), 85, 0)
  Assert.near(MenuSurface.alignedTextX(point, 30, math.floor), 85, 0)
  local box = {
    mode = "box",
    alignment = "right",
    box = { x = 10, y = 0, width = 100, height = 10, alignment = "right", textX = 5, textY = 0 },
  }
  Assert.near(MenuSurface.alignedTextX(box, 40), 75, 0)
  Assert.isFalse(pcall(MenuSurface.alignedTextX, point, -1))
end

function T.build_requires_admitted_layers_and_nodes()
  local MenuSurface = menuSurfaceModule()
  Assert.isFalse(pcall(MenuSurface.build, { "rows" }, nil))
  Assert.isFalse(pcall(MenuSurface.build, { "rows" }, { kind = "mystery" }))
  Assert.isFalse(pcall(MenuSurface.build, { "rows", "rows" }, MenuSurface.group({ children = {} })))
  local plan = MenuSurface.build({ "rows" }, MenuSurface.custom({ layer = "rows", name = "only" }))
  local calls = {}
  MenuSurface.draw(plan, recordingPainter(calls))
  Assert.equal(#calls, 1)
  Assert.equal(calls[1].name, "only")
end

return { tests = T }
