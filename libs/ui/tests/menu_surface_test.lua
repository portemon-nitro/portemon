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
    clip = { x = 0, y = 0, width = 60, height = 40 },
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
    action = { kind = "a" },
  }))
  Assert.isNil(MenuSurface.hitTest(whollyCut, 5, 10), "a wholly clipped row hits nowhere")
  local target = MenuSurface.targetById(whollyCut, "a")
  Assert.notNil(target, "a wholly clipped row stays queryable by id without focusability")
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

function T.admission_rejects_unsupported_shared_gesture_policies()
  local MenuSurface = menuSurfaceModule()
  local function controlWith(props)
    return MenuSurface.control(props)
  end
  local base = { id = "a", layer = "rows", rect = rect(0, 0, 40, 20), action = { kind = "a" } }
  local function with(extra)
    local props = {}
    for key, value in pairs(base) do
      props[key] = value
    end
    for key, value in pairs(extra) do
      props[key] = value
    end
    return props
  end
  -- Raw tolerance/region forwarding is not a shared control policy:
  -- it rejects at construction, never at the first press.
  Assert.isFalse(
    pcall(controlWith, with({ gesture = "releaseWithinTolerance", gestureParams = { toleranceX = 4, toleranceY = 6 } })),
    "the raw tolerance policy is not a shared control policy"
  )
  Assert.isFalse(pcall(controlWith, with({ scope = "region" })), "shared controls carry no scope field")
  Assert.isFalse(
    pcall(controlWith, with({ gesture = "drag", gestureParams = { toleranceX = 1, toleranceY = 1 } })),
    "shared controls carry no gesture params"
  )
  Assert.isFalse(pcall(controlWith, with({ gesture = "hover" })), "unknown policies fail")
  -- Raw hand-assembled records never reach admission: only
  -- constructor-produced nodes compile.
  Assert.isFalse(pcall(MenuSurface.build, { "rows" }, {
    kind = "control",
    id = "a",
    layer = "rows",
    rect = rect(0, 0, 40, 20),
    action = { kind = "a" },
    gesture = "drag",
  }), "build rejects raw hand-assembled nodes")
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = { controlWith(with({ gesture = "drag" })) },
  }))
  local target = MenuSurface.targetById(plan, "a")
  Assert.notNil(target)
  Assert.equal(target.gesture, "drag")
  Assert.isNil(target.gestureParams)
  Assert.isNil(target.scope)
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

function T.declaration_admission_survives_props_token_and_child_list_mutation()
  local MenuSurface = menuSurfaceModule()
  local bounds = rect(0, 0, 40, 20)
  local action = { kind = "move", from = 1 }
  local originalChild = MenuSurface.fill({ layer = "rows", rect = rect(0, 0, 40, 20), color = INK })
  local childList = { originalChild }
  local source = MenuSurface.control({
    id = "src",
    layer = "rows",
    rect = bounds,
    action = action,
    gesture = "drag",
    children = childList,
  })
  local groupChildren = { source }
  local component = MenuSurface.group({ children = groupChildren })

  -- Invalid declarations still fail at construction, and raw fabricated
  -- records still fail at build, before any publication.
  Assert.isFalse(pcall(MenuSurface.control, {
    id = "bad",
    layer = "rows",
    rect = rect(0, 0, 10, 10),
    action = { kind = "bad" },
    gesture = "hover",
  }), "an unknown gesture policy fails at construction")
  Assert.isFalse(pcall(MenuSurface.control, {
    id = "bad",
    layer = "rows",
    rect = rect(0, 0, 10, 10),
    action = {},
  }), "an empty action fails at construction")
  Assert.isFalse(pcall(MenuSurface.build, { "rows" }, {
    kind = "control",
    id = "raw",
    layer = "rows",
    rect = rect(0, 0, 10, 10),
    action = { kind = "raw" },
  }), "build rejects a raw fabricated node")

  -- Every author-held alias is rewritten after admission: the original
  -- props, the child lists handed to the constructors, and the returned
  -- token table itself.
  bounds.x = 500
  action.kind = "bogus"
  action.from = 99
  childList[1] = MenuSurface.fill({ layer = "rows", rect = rect(200, 0, 40, 20), color = INK })
  groupChildren[1] = MenuSurface.fill({ layer = "rows", rect = rect(0, 200, 40, 20), color = INK })
  source.kind = "hover"
  source.gesture = "hover"
  source.action = {}
  source.rect = rect(500, 0, 40, 20)

  local plan = MenuSurface.build({ "rows" }, component)
  local hit = MenuSurface.hitTest(plan, 10, 10)
  Assert.notNil(hit, "the admitted control still hits at its declared rect")
  Assert.equal(hit.id, "src")
  Assert.deepEqual(hit.action, { kind = "move", from = 1 }, "the admitted action keeps its declared facts")
  Assert.deepEqual(hit.hitRect, rect(0, 0, 40, 20), "the admitted rect keeps its declared geometry")
  Assert.equal(hit.gesture, "drag", "the admitted gesture policy survives token mutation")
  Assert.isNil(MenuSurface.hitTest(plan, 510, 10), "mutated geometry never becomes hittable")

  local calls = {}
  MenuSurface.draw(plan, recordingPainter(calls))
  Assert.equal(#calls, 1, "only the originally declared child paints")
  Assert.deepEqual(calls[1].rect, rect(0, 0, 40, 20), "the admitted child list keeps its declared child")

  -- Omitted conditional children compose through dense varargs lists,
  -- including nil at the first and last positions.
  local shown = MenuSurface.control({
    id = "shown",
    layer = "rows",
    rect = rect(0, 0, 10, 10),
    action = { kind = "shown" },
  })
  local listed = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = MenuSurface.list(nil, shown, nil),
  }))
  local targets = MenuSurface.targets(listed)
  Assert.equal(#targets, 1, "varargs omission drops nil entries at every position")
  Assert.equal(targets[1].id, "shown")
end

function T.reusable_local_viewport_moves_with_its_component()
  local MenuSurface = menuSurfaceModule()
  -- One component authored in local coordinates: the group sits at
  -- (20, 30) in its parent, its clip covers local (0, 0, 40, 20), and
  -- the control presses only inside its own local hitClip while its
  -- drop rect spans the whole local cell. Hand-derived expectations:
  -- enclosing offset (ox, oy) puts the origin at (ox + 20, oy + 30).
  local function viewportPlan(ox, oy)
    local cell = MenuSurface.control({
      id = "cell",
      layer = "rows",
      rect = rect(0, 0, 80, 80),
      hitClip = rect(0, 0, 10, 20),
      dropRect = rect(0, 0, 80, 80),
      action = { kind = "cell" },
      children = { MenuSurface.fill({ layer = "rows", rect = rect(0, 0, 80, 80), color = INK }) },
    })
    local outside = MenuSurface.control({
      id = "outside",
      layer = "rows",
      rect = rect(100, 0, 20, 20),
      action = { kind = "outside" },
      children = { MenuSurface.fill({ layer = "rows", rect = rect(100, 0, 20, 20), color = INK }) },
    })
    local component = MenuSurface.group({
      offset = { x = 20, y = 30 },
      clip = rect(0, 0, 40, 20),
      children = { cell, outside },
    })
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      offset = { x = ox, y = oy },
      children = { component },
    }))
  end

  local function assertViewport(plan, ox, oy)
    local originX, originY = ox + 20, oy + 30
    local tag = " at enclosing offset " .. ox .. "," .. oy
    local pressed = MenuSurface.hitTest(plan, originX + 5, originY + 10)
    Assert.notNil(pressed, "the source-equivalent local point presses" .. tag)
    Assert.equal(pressed.id, "cell")
    Assert.isNil(
      MenuSurface.hitTest(plan, originX + 25, originY + 10),
      "the control hitClip cuts press admission outside its local rect" .. tag
    )
    local dropped = MenuSurface.dropTest(plan, originX + 25, originY + 10)
    Assert.notNil(dropped, "the own hitClip never narrows the independent drop rect" .. tag)
    Assert.equal(dropped.id, "cell")
    Assert.deepEqual(dropped.dropRect, rect(originX, originY, 40, 20), "the drop rect ends at the local clip" .. tag)
    Assert.isNil(MenuSurface.hitTest(plan, originX + 110, originY + 10), "the disjoint child hits nowhere" .. tag)
    Assert.isNil(MenuSurface.dropTest(plan, originX + 110, originY + 10), "the disjoint child drops nowhere" .. tag)
    Assert.isNil(MenuSurface.hitTest(plan, 5, 5), "unmoved local coordinates never hit" .. tag)
    local calls = {}
    MenuSurface.draw(plan, recordingPainter(calls))
    Assert.equal(#calls, 1, "the disjoint child paints nothing" .. tag)
    Assert.deepEqual(calls[1].rect, rect(originX, originY, 80, 80), "paint rects translate with the component" .. tag)
    Assert.deepEqual(calls[1].clip, rect(originX, originY, 40, 20), "the local clip translates with the component" .. tag)
  end

  assertViewport(viewportPlan(10, 5), 10, 5)
  assertViewport(viewportPlan(-50, -20), -50, -20)
end

function T.input_priority_is_independent_of_parent_kind()
  local MenuSurface = menuSurfaceModule()
  local function cell(id, x)
    return MenuSurface.control({
      id = id,
      layer = "rows",
      rect = rect(x, 0, 40, 20),
      dropRect = rect(x, 0, 40, 20),
      action = { kind = id },
      children = { MenuSurface.fill({ layer = "rows", rect = rect(x, 0, 40, 20), color = INK }) },
    })
  end
  local function overGroup()
    return MenuSurface.group({ inputAbove = true, children = { cell("over", 10) } })
  end
  local function hiddenGroup()
    return MenuSurface.group({ inputAbove = true, visible = false, children = { cell("hidden", 10) } })
  end

  local variants = {
    rootList = MenuSurface.build({ "rows" }, { cell("under", 0), overGroup(), hiddenGroup() }),
    grouped = MenuSurface.build({ "rows" }, MenuSurface.group({
      children = { cell("under", 0), overGroup(), hiddenGroup() },
    })),
    controlled = MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "parent",
          layer = "rows",
          rect = rect(0, 100, 40, 20),
          action = { kind = "parent" },
          children = { cell("under", 0), overGroup(), hiddenGroup() },
        }),
      },
    })),
  }
  for name, plan in pairs(variants) do
    Assert.equal(MenuSurface.hitTest(plan, 20, 10).id, "over", name .. ": inputAbove wins the overlap")
    Assert.equal(MenuSurface.hitTest(plan, 5, 10).id, "under", name .. ": the ordinary sibling keeps its exclusive region")
    Assert.equal(MenuSurface.dropTest(plan, 20, 10).id, "over", name .. ": drop admission follows the same order")
    Assert.equal(MenuSurface.dropTest(plan, 5, 10).id, "under", name .. ": exclusive drop regions still resolve")
    local calls = {}
    MenuSurface.draw(plan, recordingPainter(calls))
    Assert.equal(#calls, 2, name .. ": the invisible group paints nothing and paint stays in declaration order")
    Assert.equal(calls[1].rect.x, 0, name .. ": ordinary paint emits first")
    Assert.equal(calls[2].rect.x, 10, name .. ": inputAbove paint does not jump the paint order")
  end
  Assert.equal(
    MenuSurface.hitTest(variants.controlled, 10, 110).id,
    "parent",
    "the parent control keeps its own non-overlapping hit area"
  )

  -- A nested child still precedes its parent control where they overlap.
  local nested = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "parent",
        layer = "rows",
        rect = rect(0, 0, 40, 20),
        action = { kind = "parent" },
        children = { cell("child", 10) },
      }),
    },
  }))
  Assert.equal(MenuSurface.hitTest(nested, 20, 10).id, "child", "a nested child beats its parent in the overlap")
  Assert.equal(MenuSurface.hitTest(nested, 5, 10).id, "parent", "the parent keeps its exclusive region")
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

-- Command binding admission: when a screen binds its command kinds at
-- build, an unbound or malformed action fails the candidate before it
-- can be published, instead of doing nothing on first touch.
function T.build_rejects_unbound_and_malformed_bound_commands()
  local MenuSurface = menuSurfaceModule()
  local function row(action, gesture)
    return MenuSurface.control({
      id = "row",
      layer = "rows",
      rect = rect(0, 0, 40, 20),
      gesture = gesture,
      action = action,
    })
  end
  local function validateChoose(action, id)
    assert(type(action.index) == "number", id .. " choose needs an index")
  end
  local commands = {
    choose = {
      gestures = { sameTargetRelease = true },
      validate = validateChoose,
      execute = function() end,
    },
    dragRow = { gestures = { drag = true }, execute = function() end },
  }
  local plan = MenuSurface.build({ "rows" }, row({ kind = "choose", index = 1 }), { commands = commands })
  Assert.notNil(MenuSurface.targetById(plan, "row"), "a bound, well-formed command admits")
  Assert.isFalse(pcall(function()
    MenuSurface.build({ "rows" }, row({ kind = "choose", index = 1 }), {
      commands = { choose = { validate = validateChoose } },
    })
  end), "a command definition without an executable handler fails admission")
  Assert.isFalse(pcall(function()
    MenuSurface.build({ "rows" }, row({ kind = "choose", index = 1 }), { commands = { choose = true } })
  end), "a validator-only command definition fails admission")
  Assert.isFalse(pcall(function()
    MenuSurface.build({ "rows" }, row({ kind = "choooose", index = 1 }), { commands = commands })
  end), "a misspelled command kind fails admission")
  Assert.isFalse(pcall(function()
    MenuSurface.build({ "rows" }, row({ kind = "choose" }), { commands = commands })
  end), "a malformed command payload fails admission")
  Assert.isFalse(pcall(function()
    MenuSurface.build({ "rows" }, row({ kind = "dragRow" }), { commands = commands })
  end), "a gesture the bound command does not support fails admission")
  local dragPlan = MenuSurface.build({ "rows" }, row({ kind = "dragRow" }, "drag"), { commands = commands })
  Assert.notNil(MenuSurface.targetById(dragPlan, "row"), "a supported drag binding admits")
end

-- Skin vocabulary admission: a build that names its text roles and
-- custom operations rejects unknown ones at admission, not at paint.
function T.build_rejects_unknown_skin_roles_and_custom_ops_when_bound()
  local MenuSurface = menuSurfaceModule()
  local opts = { textRoles = { ui = true }, customOps = { skinThing = true } }
  local function text(role)
    return MenuSurface.text({
      layer = "rows",
      placement = { mode = "point", at = { x = 0, y = 0 } },
      value = "x",
      role = role,
    })
  end
  local function custom(name)
    return MenuSurface.custom({ layer = "rows", name = name, rect = rect(0, 0, 4, 4) })
  end
  Assert.notNil(MenuSurface.build(
    { "rows" },
    MenuSurface.group({ children = { text("ui"), custom("skinThing") } }),
    opts
  ))
  Assert.isFalse(pcall(function()
    MenuSurface.build({ "rows" }, text("uis"), opts)
  end), "a misspelled text role fails admission")
  Assert.isFalse(pcall(function()
    MenuSurface.build({ "rows" }, custom("skinThign"), opts)
  end), "an unknown custom operation fails admission")
end

-- Exact duplicate press rectangles with different actions are an
-- authoring conflict the compiler names via `hitConflicts`; a strict
-- build refuses them, while declared precedence (partial overlap, or
-- an exact duplicate carrying the same action) stays admitted.
function T.hit_audit_flags_exact_duplicate_press_rects_with_different_actions()
  local MenuSurface = menuSurfaceModule()
  local function cell(id, kind, x)
    return MenuSurface.control({ id = id, layer = "rows", rect = rect(x, 0, 40, 20), action = { kind = kind } })
  end
  local function pair(bKind, x, opts)
    return MenuSurface.build(
      { "rows" },
      MenuSurface.group({ children = { cell("a", "one", 0), cell("b", bKind, x) } }),
      opts
    )
  end
  local conflicted = pair("two", 0)
  local conflicts = MenuSurface.hitConflicts(conflicted)
  Assert.equal(#conflicts, 1, "the exact duplicate is flagged")
  Assert.equal(conflicts[1].firstId, "a")
  Assert.equal(conflicts[1].secondId, "b")
  Assert.deepEqual(conflicts[1].rect, rect(0, 0, 40, 20))
  Assert.equal(MenuSurface.hitTest(conflicted, 5, 5).id, "a", "declared precedence still resolves the hit")
  Assert.isFalse(pcall(function()
    pair("two", 0, { strictHitRects = true })
  end), "a strict build refuses the conflicting pair at admission")
  Assert.equal(
    #MenuSurface.hitConflicts(pair("one", 0)),
    0,
    "an exact duplicate carrying the same action is no conflict"
  )
  Assert.equal(#MenuSurface.hitConflicts(pair("two", 10)), 0, "a partial source overlap is declared precedence")
end

-- Semantic lookup never silently picks the first of two distinct
-- controls sharing the queried action fields.
function T.target_for_action_rejects_ambiguous_matches()
  local MenuSurface = menuSurfaceModule()
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.control({
        id = "a",
        layer = "rows",
        rect = rect(0, 0, 40, 20),
        action = { kind = "pick", slot = 1, side = "a" },
      }),
      MenuSurface.control({
        id = "b",
        layer = "rows",
        rect = rect(0, 20, 40, 20),
        action = { kind = "pick", slot = 1, side = "b" },
      }),
    },
  }))
  Assert.isFalse(pcall(function()
    MenuSurface.targetForAction(plan, { kind = "pick", slot = 1 })
  end), "an ambiguous semantic lookup fails loudly")
  Assert.equal(
    MenuSurface.targetForAction(plan, { kind = "pick", side = "a" }).id,
    "a",
    "a unique semantic lookup still answers"
  )
end

-- Paint-only compilation is the lightweight admission path for transient
-- paint trees (groups and paint leaves, no controls): it produces the
-- same ops, layer ordering and composed clips as a full build while
-- admitting no input surface at all.
function T.paint_only_build_matches_full_build_ops_and_clips()
  local MenuSurface = menuSurfaceModule()
  local opts = {
    textRoles = { ui = true },
    customOps = { skinThing = true },
  }
  local function tree()
    return MenuSurface.group({
      offset = { x = 10, y = 20 },
      clip = rect(0, 0, 100, 60),
      children = {
        MenuSurface.image({ layer = "a", visual = "sprite", at = { x = 5, y = 6 } }),
        MenuSurface.fill({ layer = "b", rect = rect(0, 0, 40, 20), color = INK, clip = rect(2, 2, 20, 10) }),
        MenuSurface.text({
          layer = "b",
          value = "Label",
          role = "ui",
          placement = {
            mode = "box",
            box = {
              x = 4,
              y = 8,
              width = 50,
              height = 12,
              alignment = "center",
              textX = 1,
              textY = 2,
            },
          },
        }),
        MenuSurface.custom({
          layer = "a",
          name = "skinThing",
          rect = rect(10, 10, 12, 12),
          value = { tag = 1 },
        }),
        MenuSurface.group({
          offset = { x = 4, y = 4 },
          visible = false,
          children = { MenuSurface.fill({ layer = "a", rect = rect(0, 0, 4, 4), color = INK }) },
        }),
        MenuSurface.fill({ layer = "a", rect = rect(200, 0, 10, 10), color = INK }),
      },
    })
  end

  local full = MenuSurface.build({ "a", "b" }, tree(), opts)
  local paintOnly = MenuSurface.buildPaintOnly({ "a", "b" }, tree(), opts)
  Assert.isTrue(MenuSurface.isPlan(paintOnly), "paint-only build returns an opaque plan")
  for _, layer in ipairs({ "a", "b" }) do
    local fullOps, paintOps = {}, {}
    MenuSurface.emit(full, layer, recordingPainter(fullOps))
    MenuSurface.emitTrusted(paintOnly, layer, recordingPainter(paintOps))
    Assert.deepEqual(paintOps, fullOps, "paint-only build matches build ops on layer " .. layer)
  end

  local calls = {}
  MenuSurface.draw(paintOnly, recordingPainter(calls))
  Assert.equal(#calls, 4, "paint-only draw visits the same visible leaves")

  Assert.equal(#MenuSurface.targets(paintOnly), 0, "paint-only plan admits no targets")
  Assert.isNil(MenuSurface.targetById(paintOnly, "anything"), "paint-only plan has no target lookups")
  Assert.isNil(
    MenuSurface.targetForAction(paintOnly, { kind = "any" }),
    "paint-only plan has no semantic target lookup"
  )
  Assert.isNil(MenuSurface.hitTest(paintOnly, 15, 25), "paint-only plan hits nothing")
  Assert.isNil(MenuSurface.dropTest(paintOnly, 15, 25), "paint-only plan drops nowhere")
  Assert.equal(#MenuSurface.hitConflicts(paintOnly), 0, "paint-only plan records no hit conflicts")
  Assert.deepEqual(MenuSurface.focusGraph(paintOnly), {}, "paint-only plan resolves no focus graph")
  Assert.isNil(MenuSurface.commandContract(paintOnly), "paint-only plan binds no command contract")
end

-- Paint-only admission keeps layer, vocabulary and node-shape strictness
-- while refusing controls and input-only options it cannot admit.
function T.paint_only_build_rejects_controls_invalid_layers_and_input_options()
  local MenuSurface = menuSurfaceModule()
  local layers = { "rows" }
  local customSkin = MenuSurface.custom({
    layer = "rows",
    name = "skinThing",
    rect = rect(0, 0, 4, 4),
  })
  local control = MenuSurface.control({
    id = "row",
    layer = "rows",
    rect = rect(0, 0, 40, 20),
    action = { kind = "choose" },
  })

  Assert.isTrue(pcall(MenuSurface.buildPaintOnly, layers, customSkin, { customOps = { skinThing = true } }))
  Assert.isFalse(
    pcall(MenuSurface.buildPaintOnly, layers, MenuSurface.group({ children = { control } })),
    "paint-only build rejects controls"
  )
  Assert.isFalse(pcall(MenuSurface.buildPaintOnly, {}, MenuSurface.group({ children = {} })), "empty layers fail")
  Assert.isFalse(
    pcall(MenuSurface.buildPaintOnly, { "rows", "rows" }, MenuSurface.group({ children = {} })),
    "duplicate layers fail"
  )
  Assert.isFalse(
    pcall(MenuSurface.buildPaintOnly, layers, MenuSurface.fill({
      layer = "missing",
      rect = rect(0, 0, 4, 4),
      color = INK,
    })),
    "unknown layers fail"
  )
  Assert.isFalse(
    pcall(MenuSurface.buildPaintOnly, layers, customSkin, { customOps = { other = true } }),
    "unknown custom operations fail admission"
  )
  Assert.isFalse(
    pcall(MenuSurface.buildPaintOnly, layers, MenuSurface.text({
      layer = "rows",
      value = "x",
      role = "ui",
      placement = { mode = "point", at = { x = 0, y = 0 } },
    }), { textRoles = { other = true } }),
    "unknown text roles fail admission"
  )
  Assert.isFalse(
    pcall(MenuSurface.buildPaintOnly, layers, { kind = "fill" }),
    "raw hand-assembled nodes fail admission"
  )
  Assert.isFalse(
    pcall(MenuSurface.buildPaintOnly, layers, customSkin, {
      customOps = { skinThing = true },
      commands = {},
    }),
    "paint-only build rejects input command bindings"
  )
  Assert.isFalse(
    pcall(MenuSurface.buildPaintOnly, layers, customSkin, {
      customOps = { skinThing = true },
      focus = {},
    }),
    "paint-only build rejects focus graphs"
  )
  Assert.isFalse(
    pcall(MenuSurface.buildPaintOnly, layers, customSkin, {
      customOps = { skinThing = true },
      strictHitRects = true,
    }),
    "paint-only build rejects hit-audit options"
  )
end

-- Trusted emit skips per-op detachment for sinks that honour the
-- read-only contract, while the public emit path stays strict and copies.
function T.emit_trusted_reuses_plan_owned_ops_while_emit_detaches()
  local MenuSurface = menuSurfaceModule()
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = {
      MenuSurface.fill({ layer = "rows", rect = rect(0, 0, 4, 4), color = INK }),
      MenuSurface.image({ layer = "rows", visual = "v", at = { x = 1, y = 2 } }),
    },
  }))

  local first, second = {}, {}
  MenuSurface.emitTrusted(plan, "rows", recordingPainter(first))
  MenuSurface.emitTrusted(plan, "rows", recordingPainter(second))
  Assert.equal(#first, 2, "trusted emit visits every op on the layer")
  Assert.equal(first[1], second[1], "trusted emit hands the same plan-owned fill op each time")
  Assert.equal(first[2], second[2], "trusted emit hands the same plan-owned image op each time")

  local emittedA, emittedB = {}, {}
  MenuSurface.emit(plan, "rows", recordingPainter(emittedA))
  MenuSurface.emit(plan, "rows", recordingPainter(emittedB))
  Assert.deepEqual(first, emittedA, "trusted emit carries the same ops as public emit")
  Assert.isTrue(first[1] ~= emittedA[1], "public emit detaches its fill copy")
  Assert.isTrue(emittedA[1] ~= emittedB[1], "each public emit detaches its own copy")
  emittedA[1].rect = rect(99, 99, 99, 99)
  local after = {}
  MenuSurface.emit(plan, "rows", recordingPainter(after))
  Assert.deepEqual(after[1].rect, rect(0, 0, 4, 4), "rewriting an emitted copy never rewrites the plan")

  Assert.isFalse(
    pcall(MenuSurface.emitTrusted, plan, "missing", recordingPainter({})),
    "trusted emit rejects unknown layers"
  )
  Assert.isFalse(
    pcall(MenuSurface.emitTrusted, plan, "rows", {}),
    "trusted emit requires the layer kind handlers"
  )
  Assert.isFalse(pcall(MenuSurface.emitTrusted, plan, "rows", nil), "trusted emit requires a sink")
  Assert.isFalse(pcall(MenuSurface.emit, plan, "rows", nil), "public emit still requires a sink")
end

-- Focus links come only from explicit neighbors or the build's
-- focus graph: there is no spatial derivation option, and passing
-- one fails admission as an unknown build option.
function T.focus_links_are_explicit_only()
  local MenuSurface = menuSurfaceModule()
  local function cell(id, x, y)
    return MenuSurface.control({
      id = id,
      layer = "rows",
      rect = rect(x, y, 20, 20),
      focusable = true,
      action = { kind = "cell", id = id },
    })
  end
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({
    children = { cell("tl", 0, 0), cell("tr", 20, 0) },
  }))
  local graph = MenuSurface.focusGraph(plan)
  Assert.deepEqual(graph.tl.right, {}, "no explicit neighbors means no links")
  Assert.deepEqual(graph.tr.left, {})
  Assert.isFalse(pcall(function()
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = { cell("tl", 0, 0) },
    }), { spatialFocus = true })
  end), "the removed spatialFocus option fails admission")
end

return { tests = T }
