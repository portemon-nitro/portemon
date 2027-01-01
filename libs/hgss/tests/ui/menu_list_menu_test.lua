-- Bundle-native list menu: row geometry, wrapped focus controls, and the
-- prepared-tile frame (top/side/separator/bottom groups with the focused
-- row's +12 highlight and the +18 separator-below variant) painted over
-- 1-based prepared leaves, with the caller's label callback owning fill.

local Assert = require("tests.support.Assert")
local MenuListMenu = require("libs.hgss.src.ui.MenuListMenu")
local MenuSurface = require("libs.ui.src.MenuSurface")

local T = {}

-- One recorded paint event: a tile draw or a caller label call, in order.
local function tile(index, x, y)
  return { kind = "tile", index = index, x = x, y = y }
end

local function label(rowIndex, rect, focused, selected)
  return {
    kind = "label",
    rowIndex = rowIndex,
    rect = rect,
    focused = focused,
    selected = selected,
  }
end

-- Prepared leaves 1..27: index = decomp tile + 1. The separator-below
-- variant reaches tile 27, the highlighted bottom border tile 24.
local function fakeTiles(count, log)
  local tiles = {}
  for index = 1, count or 27 do
    tiles[index] = {
      index = index,
      draw = function(self, _graphics, x, y)
        log[#log + 1] = tile(self.index, x, y)
      end,
    }
  end
  return tiles
end

local GRAPHICS = {}

local function draw(log, spec)
  spec.tiles = spec.tiles or fakeTiles(27, log)
  spec.drawLabel = spec.drawLabel
    or function(_graphics, rowIndex, rect, state)
      log[#log + 1] = label(rowIndex, rect, state.focused, state.selected)
    end
  return MenuListMenu.draw(GRAPHICS, spec)
end

local function rowRect(index)
  return { x = 128, y = 88 + 24 * index, width = 16, height = 16 }
end

function T.tile_group_constants_are_one_based_leaf_indexes()
  Assert.equal(MenuListMenu.TOP, 1)
  Assert.equal(MenuListMenu.SIDE, 4)
  Assert.equal(MenuListMenu.SEPARATOR, 7)
  Assert.equal(MenuListMenu.BOTTOM, 10)
  Assert.equal(MenuListMenu.HIGHLIGHT, 12)
  Assert.equal(MenuListMenu.SEPARATOR_BELOW, 18)
end

function T.row_rects_apply_defaults_on_a_24_pitch_below_one_border_tile()
  local rects = MenuListMenu.rowRects({ x = 128, topY = 80, width = 112, rowCount = 3 })
  Assert.deepEqual(rects, {
    { x = 128, y = 88, width = 112, height = 16 },
    { x = 128, y = 112, width = 112, height = 16 },
    { x = 128, y = 136, width = 112, height = 16 },
  })
end

function T.row_rects_geometry_is_fixed_not_customizable()
  -- One geometry contract serves rects, controls, and paint:
  -- customization fields are refused instead of being honored by
  -- half the widget.
  Assert.throws(function()
    MenuListMenu.rowRects({ x = 16, topY = 40, width = 64, rowCount = 2, pitch = 20 })
  end, "a custom pitch must fail")
  Assert.throws(function()
    MenuListMenu.rowRects({ x = 16, topY = 40, width = 64, rowCount = 2, rowHeight = 12 })
  end, "a custom row height must fail")
  Assert.throws(function()
    MenuListMenu.rowRects({ x = 16, topY = 40, width = 64, rowCount = 2, firstRowOffset = 4 })
  end, "a custom first-row offset must fail")
end

function T.row_rects_reject_malformed_specs()
  local base = { x = 0, topY = 0, width = 8, rowCount = 1 }
  local function with(patch)
    local spec = { x = base.x, topY = base.topY, width = base.width, rowCount = base.rowCount }
    for key, value in pairs(patch) do
      spec[key] = value
    end
    return spec
  end
  Assert.throws(function()
    MenuListMenu.rowRects(with({ rowCount = 0 }))
  end)
  Assert.throws(function()
    MenuListMenu.rowRects(with({ rowCount = 1.5 }))
  end)
  Assert.throws(function()
    MenuListMenu.rowRects(with({ width = 0 }))
  end)
  Assert.throws(function()
    MenuListMenu.rowRects(with({ bogus = 1 }))
  end, "an unknown geometry field must fail")
  Assert.throws(function()
    MenuListMenu.rowRects(with({ x = math.huge }))
  end)
  Assert.throws(function()
    local spec = with({})
    spec.topY = nil
    MenuListMenu.rowRects(spec)
  end)
  Assert.throws(function()
    MenuListMenu.rowRects(nil)
  end)
end

-- Two rows (outer x120/topY80, two middle tiles), first row focused:
-- highlighted top border, highlighted sides, separator below the focused
-- row at +12, plain bottom border.
function T.two_rows_focused_first_paints_highlighted_top_and_separator_below()
  local log = {}
  local result = draw(log, { x = 120, topY = 80, widthTiles = 2, rowCount = 2, focused = 0 })
  Assert.isNil(result)
  Assert.deepEqual(log, {
    tile(13, 120, 80),
    tile(14, 128, 80),
    tile(14, 136, 80),
    tile(15, 144, 80),
    tile(16, 120, 88),
    tile(18, 144, 88),
    tile(16, 120, 96),
    tile(18, 144, 96),
    label(0, rowRect(0), true, true),
    tile(19, 120, 104),
    tile(20, 128, 104),
    tile(20, 136, 104),
    tile(21, 144, 104),
    tile(4, 120, 112),
    tile(6, 144, 112),
    tile(4, 120, 120),
    tile(6, 144, 120),
    label(1, { x = 128, y = 112, width = 16, height = 16 }, false, false),
    tile(10, 120, 128),
    tile(11, 128, 128),
    tile(11, 136, 128),
    tile(12, 144, 128),
  })
end

-- Two rows, last row focused: plain top border, separator above the
-- focused row at +18 (SEPARATOR_BELOW), highlighted bottom border.
function T.two_rows_focused_last_paints_separator_below_variant_and_bottom()
  local log = {}
  draw(log, { x = 120, topY = 80, widthTiles = 2, rowCount = 2, focused = 1 })
  Assert.deepEqual(log, {
    tile(1, 120, 80),
    tile(2, 128, 80),
    tile(2, 136, 80),
    tile(3, 144, 80),
    tile(4, 120, 88),
    tile(6, 144, 88),
    tile(4, 120, 96),
    tile(6, 144, 96),
    label(0, rowRect(0), false, false),
    tile(25, 120, 104),
    tile(26, 128, 104),
    tile(26, 136, 104),
    tile(27, 144, 104),
    tile(16, 120, 112),
    tile(18, 144, 112),
    tile(16, 120, 120),
    tile(18, 144, 120),
    label(1, { x = 128, y = 112, width = 16, height = 16 }, true, true),
    tile(22, 120, 128),
    tile(23, 128, 128),
    tile(23, 136, 128),
    tile(24, 144, 128),
  })
end

-- Three rows, middle focused: plain top, +18 separator above the focused
-- row, +12 separator below it, plain bottom.
function T.three_rows_focused_middle_paints_both_separator_variants()
  local log = {}
  draw(log, { x = 120, topY = 56, widthTiles = 2, rowCount = 3, focused = 1 })
  local function rect(y)
    return { x = 128, y = y, width = 16, height = 16 }
  end
  Assert.deepEqual(log, {
    tile(1, 120, 56),
    tile(2, 128, 56),
    tile(2, 136, 56),
    tile(3, 144, 56),
    tile(4, 120, 64),
    tile(6, 144, 64),
    tile(4, 120, 72),
    tile(6, 144, 72),
    label(0, rect(64), false, false),
    tile(25, 120, 80),
    tile(26, 128, 80),
    tile(26, 136, 80),
    tile(27, 144, 80),
    tile(16, 120, 88),
    tile(18, 144, 88),
    tile(16, 120, 96),
    tile(18, 144, 96),
    label(1, rect(88), true, true),
    tile(19, 120, 104),
    tile(20, 128, 104),
    tile(20, 136, 104),
    tile(21, 144, 104),
    tile(4, 120, 112),
    tile(6, 144, 112),
    tile(4, 120, 120),
    tile(6, 144, 120),
    label(2, rect(112), false, false),
    tile(10, 120, 128),
    tile(11, 128, 128),
    tile(11, 136, 128),
    tile(12, 144, 128),
  })
end

-- Three rows, first focused: the separator under row 1 is plain, proving
-- only the focused row's own separator takes the highlight.
function T.three_rows_focused_first_leaves_the_lower_separator_plain()
  local log = {}
  draw(log, { x = 120, topY = 56, widthTiles = 1, rowCount = 3, focused = 0 })
  local separators = {}
  for _, event in ipairs(log) do
    if event.kind == "tile" and event.y == 104 then
      separators[#separators + 1] = event.index
    end
  end
  Assert.deepEqual(separators, { 7, 8, 9 })
end

-- Three rows, last focused: highlighted bottom border, +18 separator
-- above the last row, plain separator under the first row.
function T.three_rows_focused_last_paints_highlighted_bottom_border()
  local log = {}
  draw(log, { x = 120, topY = 56, widthTiles = 1, rowCount = 3, focused = 2 })
  local atTop, atFirstSep, atSecondSep, atBottom = {}, {}, {}, {}
  for _, event in ipairs(log) do
    if event.kind == "tile" then
      local bucket = event.y == 56 and atTop
        or event.y == 80 and atFirstSep
        or event.y == 104 and atSecondSep
        or event.y == 128 and atBottom
        or nil
      if bucket ~= nil then
        bucket[#bucket + 1] = event.index
      end
    end
  end
  Assert.deepEqual(atTop, { 1, 2, 3 })
  Assert.deepEqual(atFirstSep, { 7, 8, 9 })
  Assert.deepEqual(atSecondSep, { 25, 26, 27 })
  Assert.deepEqual(atBottom, { 22, 23, 24 })
end

-- The blink belongs to the caller: with blinkSelected=false the focused
-- frame highlight stays but the label state reports selected=false.
function T.blink_off_keeps_frame_highlight_but_unselects_the_label()
  local log = {}
  draw(log, { x = 120, topY = 80, widthTiles = 1, rowCount = 1, focused = 0, blinkSelected = false })
  Assert.deepEqual(log, {
    tile(13, 120, 80),
    tile(14, 128, 80),
    tile(15, 136, 80),
    tile(16, 120, 88),
    tile(18, 136, 88),
    tile(16, 120, 96),
    tile(18, 136, 96),
    label(0, { x = 128, y = 88, width = 8, height = 16 }, true, false),
    tile(22, 120, 104),
    tile(23, 128, 104),
    tile(24, 136, 104),
  })
end

function T.draw_rejects_out_of_range_focus_and_missing_tiles()
  local log = {}
  local base = { x = 120, topY = 80, widthTiles = 2, rowCount = 2, focused = 0 }
  local function with(patch)
    local spec = { x = base.x, topY = base.topY, widthTiles = base.widthTiles, rowCount = base.rowCount, focused = base.focused }
    for key, value in pairs(patch) do
      spec[key] = value
    end
    return spec
  end
  Assert.throws(function()
    draw(log, with({ focused = 2 }))
  end)
  Assert.throws(function()
    draw(log, with({ focused = -1 }))
  end)
  Assert.throws(function()
    draw(log, with({ focused = 0.5 }))
  end)
  Assert.throws(function()
    draw(log, with({ rowCount = 0 }))
  end)
  Assert.throws(function()
    draw(log, with({ widthTiles = 1.5 }))
  end)
  Assert.throws(function()
    draw(log, with({ widthTiles = -1 }))
  end)
  Assert.throws(function()
    draw(log, with({ blinkSelected = "yes" }))
  end)
  Assert.throws(function()
    draw(log, with({ tiles = fakeTiles(17, log) }))
  end)
  Assert.throws(function()
    draw(log, with({ tiles = fakeTiles(20, log) }))
  end, "a focused first row needs the highlighted separator tiles")
  local beforeShort = #log
  Assert.throws(function()
    draw(log, with({ tiles = fakeTiles(26, log) }))
  end, "twenty-six tiles cannot cover the separator-above group")
  Assert.equal(#log, beforeShort, "an under-supplied tile set fails before any tile paints")
  Assert.throws(function()
    local spec = with({ tiles = fakeTiles(27, log) })
    MenuListMenu.draw(GRAPHICS, spec)
  end)
  Assert.throws(function()
    MenuListMenu.draw(nil, with({ tiles = fakeTiles(27, log) }))
  end)
end

local function buildPlan(controls)
  return MenuSurface.build({ "controls" }, MenuSurface.group({ children = MenuSurface.list(controls) }), {
    commands = {
      row = {
        execute = function() end,
      },
    },
  })
end

function T.controls_wrap_neighbors_and_carry_kind_index_and_role_actions()
  local rects = MenuListMenu.rowRects({ x = 128, topY = 80, width = 112, rowCount = 3 })
  local controls = MenuListMenu.controls({
    layer = "controls",
    rects = rects,
    roles = { "water", "check", "leave" },
    actionKind = "row",
  })
  Assert.equal(#controls, 3)
  local plan = buildPlan(controls)
  local targets = MenuSurface.targets(plan)
  Assert.equal(#targets, 3)
  local roles = { "water", "check", "leave" }
  for index = 0, 2 do
    local target = targets[index + 1]
    Assert.equal(target.id, "listrow" .. index)
    Assert.deepEqual(target.action, { kind = "row", index = index, role = roles[index + 1] })
    Assert.deepEqual(target.hitRect, rects[index + 1])
    Assert.equal(target.gesture, "activateOnDown")
    Assert.isTrue(target.focusable)
  end
  local graph = MenuSurface.focusGraph(plan)
  Assert.deepEqual(graph.listrow0.up, { "listrow2" })
  Assert.deepEqual(graph.listrow0.down, { "listrow1" })
  Assert.deepEqual(graph.listrow1.up, { "listrow0" })
  Assert.deepEqual(graph.listrow1.down, { "listrow2" })
  Assert.deepEqual(graph.listrow2.up, { "listrow1" })
  Assert.deepEqual(graph.listrow2.down, { "listrow0" })
end

function T.controls_honor_id_prefix_and_gesture_overrides()
  local rects = MenuListMenu.rowRects({ x = 0, topY = 0, width = 8, rowCount = 2 })
  local controls = MenuListMenu.controls({
    layer = "controls",
    rects = rects,
    roles = { "yes", "no" },
    actionKind = "row",
    idPrefix = "choice",
    gesture = "sameTargetRelease",
  })
  local plan = buildPlan(controls)
  local targets = MenuSurface.targets(plan)
  Assert.equal(targets[1].id, "choice0")
  Assert.equal(targets[2].id, "choice1")
  Assert.equal(targets[1].gesture, "sameTargetRelease")
  local graph = MenuSurface.focusGraph(plan)
  Assert.deepEqual(graph.choice0.down, { "choice1" })
  Assert.deepEqual(graph.choice1.down, { "choice0" })
end

function T.controls_omit_role_from_actions_when_include_role_is_false()
  local rects = MenuListMenu.rowRects({ x = 128, topY = 80, width = 112, rowCount = 2 })
  local controls = MenuListMenu.controls({
    layer = "controls",
    rects = rects,
    roles = { "water", "leave" },
    actionKind = "row",
    includeRole = false,
  })
  local plan = buildPlan(controls)
  local targets = MenuSurface.targets(plan)
  Assert.equal(#targets, 2)
  for index = 0, 1 do
    Assert.deepEqual(targets[index + 1].action, { kind = "row", index = index })
  end
end

function T.controls_reject_mismatched_or_empty_roles()
  local rects = MenuListMenu.rowRects({ x = 0, topY = 0, width = 8, rowCount = 2 })
  local function with(patch)
    local spec = {
      layer = "controls",
      rects = rects,
      roles = { "yes", "no" },
      actionKind = "row",
    }
    for key, value in pairs(patch) do
      spec[key] = value
    end
    return spec
  end
  Assert.throws(function()
    MenuListMenu.controls(with({ roles = { "yes" } }))
  end)
  Assert.throws(function()
    MenuListMenu.controls(with({ roles = { "yes", "" } }))
  end)
  Assert.throws(function()
    MenuListMenu.controls(with({ roles = { "yes", 3 } }))
  end)
  Assert.throws(function()
    MenuListMenu.controls(with({ roles = {} }))
  end)
  Assert.throws(function()
    MenuListMenu.controls(with({ rects = {} }))
  end)
  Assert.throws(function()
    MenuListMenu.controls(with({ actionKind = "" }))
  end)
  Assert.throws(function()
    MenuListMenu.controls(with({ layer = "" }))
  end)
  Assert.throws(function()
    MenuListMenu.controls(with({ idPrefix = "" }))
  end)
  Assert.throws(function()
    MenuListMenu.controls(with({ gesture = 3 }))
  end)
  Assert.throws(function()
    MenuListMenu.controls(with({ includeRole = "no" }))
  end)
  Assert.throws(function()
    MenuListMenu.controls(nil)
  end)
end

return { tests = T }
