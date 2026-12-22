-- Framed scrollable list geometry: bounded visible windows, shared text and
-- marker rects, and measured preferred width.

local Assert = require("tests.support.Assert")
local List = require("libs.ui.src.ListSurface")

local T = { tests = {} }

function T.tests.resolves_bounded_row_major_windows_inside_the_surface()
  for _, bounds in ipairs({
    { x = 0, y = 0, width = 256, height = 192 },
    { x = 0, y = 0, width = 800, height = 600 },
  }) do
    local list = List.resolve({
      bounds = bounds,
      rowCount = 12,
      rowHeight = 24,
      gap = 2,
      maxWidth = 480,
    })
    Assert.isTrue(list.surface.x >= bounds.x)
    Assert.isTrue(list.surface.x + list.surface.width <= bounds.x + bounds.width)
    Assert.equal(list.surface.width, math.min(bounds.width, 480), "the list width clamps to its maximum")
    Assert.equal(
      list.surface.x,
      bounds.x + (bounds.width - list.surface.width) / 2,
      "the list is horizontally centered"
    )
    Assert.isTrue(
      list.content.x >= list.surface.x and list.content.x + list.content.width <= list.surface.x + list.surface.width
    )
    Assert.equal(list.contentHeight, 12 * 24 + 11 * 2, "the total extent still covers every logical row")
    Assert.isTrue(list.firstIndex >= 1 and list.lastIndex <= 12, "the window stays within the logical rows")
    Assert.isTrue(#list.rows <= 12, "only the visible window materializes row geometry")
    Assert.equal(#list.rows, list.lastIndex - list.firstIndex + 1, "the window is densely packed")
    for position, row in ipairs(list.rows) do
      Assert.equal(row.index, list.firstIndex + position - 1, "visible rows keep their logical identity")
      Assert.isTrue(row.hitRect.width > 0 and row.hitRect.height > 0)
      Assert.isTrue(row.rect.y >= list.content.y)
      if position > 1 then
        Assert.isTrue(row.rect.y >= list.rows[position - 1].rect.y + list.rows[position - 1].rect.height + 2)
      end
    end

    local scrolled = List.resolve({
      bounds = bounds,
      rowCount = 12,
      rowHeight = 24,
      gap = 2,
      maxWidth = 480,
      scrollOffset = 12 * (24 + 2),
    })
    Assert.equal(scrolled.contentHeight, list.contentHeight, "scrolling never changes the total extent")
    Assert.equal(#scrolled.rows, scrolled.lastIndex - scrolled.firstIndex + 1, "a scrolled window stays densely packed")
    for position, row in ipairs(scrolled.rows) do
      Assert.equal(row.index, scrolled.firstIndex + position - 1)
    end
    if list.contentHeight > list.content.height then
      Assert.isTrue(scrolled.firstIndex > 1, "a scrolled window starts past the first logical row")
      Assert.isTrue(#scrolled.rows < 12, "a scrolled window still materializes a bounded subset")
    else
      Assert.equal(scrolled.firstIndex, 1, "a fitting list keeps its first row under scroll pressure")
    end
  end

  Assert.throws(function()
    List.resolve({
      bounds = { x = 0, y = 0, width = 0, height = 192 },
      rowCount = 1,
      rowHeight = 24,
      gap = 0,
      maxWidth = 300,
    })
  end, "invalid list bounds fail loudly")
end

function T.tests.explicit_padding_overrides_the_default_surface_inset()
  local spec = {
    bounds = { x = 0, y = 0, width = 256, height = 192 },
    rowCount = 3,
    rowHeight = 24,
    gap = 0,
    maxWidth = 480,
  }
  local padded = List.resolve(spec)
  Assert.equal(padded.content.x - padded.surface.x, List.PADDING, "the default keeps the padded surface inset")
  Assert.equal(padded.content.y - padded.surface.y, List.PADDING, "the default keeps the padded surface inset")

  local tight =
    List.resolve({ bounds = spec.bounds, rowCount = 3, rowHeight = 24, gap = 0, maxWidth = 480, padding = 0 })
  Assert.equal(tight.content.x, tight.surface.x, "zero padding starts the content at the surface edge")
  Assert.equal(tight.content.y, tight.surface.y, "zero padding starts the content at the surface edge")
  Assert.equal(tight.content.width, tight.surface.width, "zero padding gives the content the full surface width")
  Assert.equal(tight.rows[1].rect.x, tight.surface.x, "rows start at the surface edge under zero padding")

  Assert.throws(function()
    List.resolve({ bounds = spec.bounds, rowCount = 3, rowHeight = 24, gap = 0, maxWidth = 480, padding = -1 })
  end, "negative padding fails loudly")
end

function T.tests.preferred_width_measures_a_bounded_stable_sample()
  local List = require("libs.ui.src.ListSurface")
  local measuredRows = {}
  local labels = { "short", "a much longer flag label", "later catalog row" }
  local preferred = List.preferredWidth({
    bounds = { x = 0, y = 0, width = 180, height = 72 },
    rowCount = 10000,
    rowHeight = 18,
    gap = 0,
    hasTrailingValue = true,
    trailingValueWidth = 18,
    font = {
      lineHeight = 16,
      measure = function(text)
        return #text * 6
      end,
    },
    rowAt = function(index)
      measuredRows[#measuredRows + 1] = index
      return { label = labels[index] or "later catalog row" }
    end,
  })

  Assert.equal(
    preferred,
    math.ceil(math.min(24 * 6, #labels[2] * 6) + 10 + 18 + 4 + 10),
    "the measured row and value fit their C02 gutters"
  )
  Assert.equal(#measuredRows, 8, "measurement visits at most two viewport windows")
  Assert.deepEqual(measuredRows, { 1, 2, 3, 4, 5, 6, 7, 8 }, "the intrinsic sample is stable from the projection head")
end

function T.tests.trailing_value_gap_moves_the_label_inset_without_moving_the_value_edge()
  local function resolve(gap, valueWidth)
    return List.resolve({
      bounds = { x = 0, y = 0, width = 120, height = 80 },
      rowCount = 1,
      rowHeight = 24,
      gap = 0,
      maxWidth = 120,
      padding = 0,
      hasTrailingValue = true,
      trailingValueWidth = valueWidth or 24,
      trailingValueGap = gap,
      font = {
        lineHeight = 16,
        measure = function(text)
          return #text * 6
        end,
      },
    })
  end
  local defaultRow = assert(resolve(nil).rows[1])
  local wideRow = assert(resolve(8).rows[1])
  local rightEdge = defaultRow.valueRect.x + defaultRow.valueRect.width
  Assert.equal(defaultRow.valueRect.x, wideRow.valueRect.x, "the value cell keeps its right edge")
  Assert.equal(wideRow.valueRect.x + wideRow.valueRect.width, rightEdge, "the value cell keeps its right edge")
  Assert.equal(defaultRow.labelRect.width - wideRow.labelRect.width, 4, "the explicit gap shrinks the label cell by the extra padding")
  Assert.equal(defaultRow.valueRect.x - (defaultRow.labelRect.x + defaultRow.labelRect.width), 4, "the default gap stays one 4px gutter")
  Assert.equal(wideRow.valueRect.x - (wideRow.labelRect.x + wideRow.labelRect.width), 8, "the explicit gap separates label and value cells")

  local oversized = assert(resolve(8, 90).rows[1])
  Assert.equal(oversized.valueRect.width, math.min(90, oversized.valueRect.x + oversized.valueRect.width - oversized.labelRect.x - 8))
  Assert.isTrue(oversized.labelRect.width >= 0)

  local function preferred(gap)
    return (List.preferredWidth({
      bounds = { x = 0, y = 0, width = 240, height = 80 },
      rowCount = 1,
      rowHeight = 24,
      gap = 0,
      padding = 0,
      hasTrailingValue = true,
      trailingValueWidth = 36,
      trailingValueGap = gap,
      font = {
        lineHeight = 16,
        measure = function(text)
          return #text * 6
        end,
      },
      rowAt = function()
        return { label = "HELLO", value = "VALUE!" }
      end,
    }))
  end
  Assert.equal(preferred(8) - preferred(nil), 4, "preferred width includes the extra trailing value gap")
  Assert.throws(function()
    resolve(-1)
  end, "negative trailing value gaps fail loudly")
end

function T.tests.marker_outline_restores_line_width_and_leaves_the_requested_color()
  local state = { lineWidth = 3 }
  local calls = {}
  local graphics = {
    getLineWidth = function()
      return state.lineWidth
    end,
    setLineWidth = function(width)
      state.lineWidth = width
    end,
    setColor = function(r, g, b, a)
      state.color = { r, g, b, a }
    end,
    rectangle = function(mode, x, y, width, height, rx, ry)
      calls[#calls + 1] = { mode, x, y, width, height, rx, ry, state.lineWidth }
    end,
  }

  List.drawMarker(graphics, { x = 10, y = 20, width = 100, height = 6 }, 4, { 1, 0, 0, 1 })

  Assert.deepEqual(calls, { { "line", 11, 21, 98, 4, 3, 3, 2 } }, "the radius clamps to half the marker height")
  Assert.equal(state.lineWidth, 3)
  Assert.deepEqual(state.color, { 1, 0, 0, 1 })
end

return T
