-- Shared geometry and input mapping for the scrolling Options menu. This
-- module places the eleven setting rows, the fixed footer, and the preview
-- region inside one published layout per display case and maps one logical
-- event batch to the semantic actions the screen state owns. It retains no
-- draft, resources, or selection history: every resolver is a pure function
-- of its context and view.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local NativeDisplay = require("libs.ui.src.NativeDisplay")
local OptionsRows = require("game.hgss.src.options.OptionsRows")
local OptionsWidgets = require("game.hgss.src.ui.OptionsWidgets")
local ScrollViewport = require("libs.ui.src.ScrollViewport")
local Slider = require("libs.ui.src.Slider")

---@class OptionsInterface
local OptionsInterface = {}

OptionsInterface.ROW_IDS = OptionsRows.ROW_IDS
OptionsInterface.FOOTER_IDS = { "return_to_title", "confirm", "quit" }
OptionsInterface.ROW_HEIGHT = 24
OptionsInterface.HEADER_HEIGHT = 24
OptionsInterface.FOOTER_HEIGHT = 24
OptionsInterface.LABEL_X = 12
OptionsInterface.CONTROL_LEFT = 112
OptionsInterface.CONTROL_RIGHT = 248
-- Layout-driven divider: one pixel left of the control rect, clearing the
-- selected pill's left overhang so relocated controls carry their
-- separator along. Ink per band matches the audited native divider tiles
-- on the controls screen (odd mid tile 14 carries palette-2 index 3, even
-- mid tile 40 carries index 5); the ROM audit pins both against the
-- decoded palette in romdump/tests/options_assets_test.lua.
OptionsInterface.DIVIDER_GAP = 9
OptionsInterface.DIVIDER_INK = {
  odd = { r = 0x42, g = 0x9C, b = 0xE6 },
  even = { r = 0x3A, g = 0x84, b = 0xC5 },
}
OptionsInterface.INPUT_KEY = "options"

local CONTENT_NATIVE = { id = "content", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
local ZERO_CROP = { left = 0, right = 0, top = 0, bottom = 0 }
-- The knob travel matches the half-size slider thumb draw: 16 wide, so
-- the usable track spans the rail minus half a thumb at each end.
local KNOB_EXTENT = 16

---@alias OptionsInterface.Rect { x: number, y: number, width: number, height: number }
---@alias OptionsInterface.Point { x: number, y: number }
---@class OptionsInterface.SliderControl
---@field kind "slider"
---@field rect OptionsInterface.Rect
---@field valueWindow OptionsInterface.Rect reserved numeric-label window left of the rail
---@field slider Slider.Resolved
---@class OptionsInterface.ChoiceStop
---@field hitRect OptionsInterface.Rect touch region for this stop
---@field chromeAnchor OptionsInterface.Point sprite origin for this stop
---@field textCenterX number glyph center for this stop
---@field labelWindow OptionsInterface.Rect clip window for this stop
---@class OptionsInterface.ChoiceControl
---@field kind "choice"
---@field rect OptionsInterface.Rect
---@field chromeKind string "small"|"wide"
---@field choices OptionsInterface.ChoiceStop[]
---@class OptionsInterface.ArrowControl
---@field hitRect OptionsInterface.Rect touch region
---@field chromeAnchor OptionsInterface.Point sprite origin
---@class OptionsInterface.CycleValue
---@field hitRect OptionsInterface.Rect touch region
---@field textCenterX number glyph center
---@field labelWindow OptionsInterface.Rect clip window
---@class OptionsInterface.CycleControl
---@field kind "cycle"
---@field rect OptionsInterface.Rect
---@field leftArrow OptionsInterface.ArrowControl
---@field rightArrow OptionsInterface.ArrowControl
---@field value OptionsInterface.CycleValue
---@alias OptionsInterface.ControlGeometry OptionsInterface.SliderControl|OptionsInterface.ChoiceControl|OptionsInterface.CycleControl
---@class OptionsInterface.RowLayout
---@field id string
---@field position integer
---@field rect OptionsInterface.Rect
---@field labelAnchor OptionsInterface.Point
---@field control OptionsInterface.ControlGeometry
---@field previewRect OptionsInterface.Rect? live sample window in content coordinates, frame row only
---@field clipped boolean
---@class OptionsInterface.FooterAction
---@field hitRect OptionsInterface.Rect touch region
---@field chromeAnchor OptionsInterface.Point sprite origin
---@field width number painted action width
---@field labelWindow OptionsInterface.Rect label clip window
---@class OptionsInterface.FooterLayout
---@field x number
---@field y number
---@field width number
---@field height number
---@field confirmRect OptionsInterface.Rect touch region alias of confirm.hitRect
---@field quitRect OptionsInterface.Rect touch region alias of quit.hitRect
---@field returnToTitleRect OptionsInterface.Rect touch region alias of returnToTitle.hitRect
---@field confirm OptionsInterface.FooterAction
---@field quit OptionsInterface.FooterAction
---@field returnToTitle OptionsInterface.FooterAction
---@class OptionsInterface.ContentGeometry
---@field rows OptionsInterface.RowLayout[]
---@field listViewport OptionsInterface.Rect
---@field totalHeight number summed content height in logical pixels
---@field scrollOffset number
---@field scrollMax number
---@field footer OptionsInterface.FooterLayout
---@class OptionsInterface.Hit
---@field target string rowId, "confirm", "quit", or "return_to_title"
---@field control "value"|"left"|"right"|"thumb"|"footer"
---@field index integer?

-- The deterministic focus graph: rows walk the catalogue order, the two
-- footer actions sit past the last row, and footer left/right clamp. Row
-- left/right never moves focus; only up/down and footer left/right do.
-- Derived from the row order so the catalogue stays the single authority.
local FOCUS_DOWN = {}
local FOCUS_UP = {}
do
  local ids = OptionsInterface.ROW_IDS
  for position, rowId in ipairs(ids) do
    FOCUS_DOWN[rowId] = ids[position + 1] or "confirm"
    FOCUS_UP[rowId] = ids[position - 1] or "quit"
  end
  FOCUS_DOWN.confirm = ids[1]
  FOCUS_DOWN.quit = ids[1]
  FOCUS_DOWN.return_to_title = ids[1]
  FOCUS_UP.confirm = ids[#ids]
  FOCUS_UP.quit = ids[#ids]
  FOCUS_UP.return_to_title = ids[#ids]
end

---@param currentId string
---@param direction string "up"|"down"|"left"|"right"
---@return string the focused id after the move
function OptionsInterface.focusNext(currentId, direction)
  if direction == "down" then
    return assert(FOCUS_DOWN[currentId], "options focus needs a known id")
  elseif direction == "up" then
    return assert(FOCUS_UP[currentId], "options focus needs a known id")
  elseif direction == "left" then
    if currentId == "quit" then
      return "confirm"
    elseif currentId == "confirm" then
      return "return_to_title"
    end
    return currentId
  elseif direction == "right" then
    if currentId == "return_to_title" then
      return "confirm"
    elseif currentId == "confirm" then
      return "quit"
    end
    return currentId
  end
  error("unknown options focus direction " .. tostring(direction), 0)
end

-- The one variable-height content list: eleven 24px setting rows plus the
-- 72px frame item (24px selector band, 32px sample window inset
-- 32px below the item top, 8px bottom margin). Cumulative content offsets
-- are the single source of row geometry; nothing recomputes y from an
-- index.
OptionsInterface.FRAME_ITEM_HEIGHT = 72

---@param rowId string
---@return integer row height in logical pixels
local function rowHeight(rowId)
  if rowId == "textFrame" then
    return OptionsInterface.FRAME_ITEM_HEIGHT
  end
  return OptionsInterface.ROW_HEIGHT
end

---@return integer summed content height in logical pixels
function OptionsInterface.totalHeight()
  local total = 0
  for _, rowId in ipairs(OptionsInterface.ROW_IDS) do
    total = total + rowHeight(rowId)
  end
  return total
end

---@param offset number current scroll offset
---@param rowId string focused row
---@param extent integer visible list height
---@return number scroll offset revealing the whole row interval
function OptionsInterface.revealRow(offset, rowId, extent)
  local y = 0
  for _, id in ipairs(OptionsInterface.ROW_IDS) do
    local height = rowHeight(id)
    if id == rowId then
      return ScrollViewport.reveal(offset, extent, y, height)
    end
    y = y + height
  end
  error("unknown options row " .. tostring(rowId), 0)
end

---@param rowId string
---@return boolean
function OptionsInterface.isRow(rowId)
  for _, id in ipairs(OptionsInterface.ROW_IDS) do
    if id == rowId then
      return true
    end
  end
  return false
end

---@param rowId string
---@return string "choice"|"cycle"|"slider"
function OptionsInterface.rowKind(rowId)
  return OptionsRows.rowKind(rowId)
end

---@param rowId string
---@return integer the published value stop count
function OptionsInterface.valueCount(rowId)
  return OptionsRows.valueCount(rowId)
end

-- Native per-row control geometry: explicit source sprite anchors and
-- touch regions per row. Choice chrome is row-specific, never inferred
-- from the stop count: Text Speed and Battle Scene wear the narrow pill,
-- Battle Style and Sound wear the wide pill. Each stop's glyph center
-- derives from its own touch band, so one rectangle owns face, glyph, and
-- hit and no independent center can drift from the band.
local CHOICE_GEOMETRY = {
  textSpeed = {
    anchors = { 112, 160, 208 },
    hits = { { 112, 152 }, { 160, 201 }, { 208, 249 } },
  },
  battleScene = {
    anchors = { 112, 160 },
    hits = { { 112, 152 }, { 160, 201 } },
  },
  battleStyle = {
    anchors = { 112, 192 },
    hits = { { 112, 168 }, { 192, 248 } },
  },
  soundMode = {
    anchors = { 112, 192 },
    hits = { { 112, 168 }, { 192, 248 } },
  },
  touchMode = {
    anchors = { 112, 192 },
    hits = { { 112, 168 }, { 192, 248 } },
  },
  shortcuts = {
    anchors = { 112, 160, 208 },
    hits = { { 112, 152 }, { 160, 201 }, { 208, 249 } },
  },
  vibration = {
    anchors = { 112, 192 },
    hits = { { 112, 168 }, { 192, 248 } },
  },
  gamepadLayout = {
    anchors = { 112, 160, 208 },
    hits = { { 112, 152 }, { 160, 201 }, { 208, 249 } },
  },
  performanceOverlay = {
    anchors = { 112, 160, 208 },
    hits = { { 112, 152 }, { 160, 201 }, { 208, 249 } },
  },
  uiScaling = {
    anchors = { 112, 160, 208 },
    hits = { { 112, 152 }, { 160, 201 }, { 208, 249 } },
  },
}

-- Lays one row's concrete control geometry inside the 256-wide logical
-- row: discrete choices use their row-specific source anchors, the frame
-- row keeps its arrow pair with a centered value, and sliders resolve
-- their track and thumb with Slider. All origins snap to whole logical
-- pixels.
---@param rowId string
---@param rowRect OptionsInterface.Rect logical row rectangle
---@param index integer the current 1-based value stop
---@return OptionsInterface.ControlGeometry control geometry for hit testing and painting
local function layoutControl(rowId, rowRect, index)
  local controlRect = {
    x = OptionsInterface.CONTROL_LEFT,
    y = rowRect.y,
    width = OptionsInterface.CONTROL_RIGHT - OptionsInterface.CONTROL_LEFT,
    height = rowRect.height,
  }
  local kind = OptionsInterface.rowKind(rowId)
  if kind == "slider" then
    -- The numeric value owns x112..155; the rail owns x160..247 with a
    -- 4px gap between the regions. Both rects share the row's content
    -- coordinates; input resolves through the same Slider geometry.
    local resolved = Slider.resolve({
      rect = { x = 160, y = controlRect.y + 6, width = 88, height = 12 },
      count = OptionsInterface.valueCount(rowId),
      index = index,
      knobExtent = KNOB_EXTENT,
    })
    local valueWindow = { x = 112, y = rowRect.y + 5, width = 44, height = 18 }
    return { kind = kind, rect = controlRect, valueWindow = valueWindow, slider = resolved }
  end
  if kind == "cycle" then
    -- The frame row keeps 32px source arrows at x115/x213 with the value
    -- centered about x180. Touch bands are row-local.
    local arrowY = rowRect.y + 2
    return {
      kind = kind,
      rect = controlRect,
      leftArrow = {
        hitRect = { x = 110, y = arrowY, width = 40, height = 20 },
        chromeAnchor = { x = 115, y = rowRect.y },
      },
      rightArrow = {
        hitRect = { x = 208, y = arrowY, width = 45, height = 20 },
        chromeAnchor = { x = 213, y = rowRect.y },
      },
      value = {
        hitRect = { x = 150, y = arrowY, width = 58, height = 20 },
        textCenterX = 180,
        labelWindow = { x = 150, y = arrowY, width = 58, height = 20 },
      },
    }
  end
  local geometry = assert(CHOICE_GEOMETRY[rowId], "choice rows carry their source geometry")
  local chromeKind = assert(OptionsRows.chromeKind(rowId), "choice rows carry their source chrome kind")
  local choices = {}
  for stop, anchorX in ipairs(geometry.anchors) do
    local hit = geometry.hits[stop]
    local hitWidth = hit[2] - hit[1]
    local hitRect = { x = hit[1], y = rowRect.y + 2, width = hitWidth, height = 20 }
    choices[stop] = {
      hitRect = hitRect,
      chromeAnchor = { x = anchorX, y = rowRect.y },
      textCenterX = hit[1] + math.floor(hitWidth / 2),
      labelWindow = hitRect,
    }
  end
  return { kind = kind, rect = controlRect, chromeKind = chromeKind, choices = choices }
end

-- Builds the row rectangles and footer placement for one 256x192 logical
-- body: a fixed header, the scrolling list region, and a footer pinned
-- below the list. Rows stack cumulatively from content y=0; only the
-- 72px frame item carries a child sample rect inset 32px below its own
-- top.
---@param listY integer list top within the body
---@param listHeight integer visible list height within the body
---@param footerY integer footer top within the body
---@param view table<string, unknown> the screen semantic snapshot
---@return OptionsInterface.ContentGeometry content geometry for paint and hit testing
local function buildContent(listY, listHeight, footerY, view)
  local rows = {}
  local y = 0
  for position, rowId in ipairs(OptionsInterface.ROW_IDS) do
    local height = rowHeight(rowId)
    local rect = { x = 0, y = y, width = 256, height = height }
    local rowView = nil
    if type(view.rows) == "table" then
      for _, entry in ipairs(view.rows) do
        if entry.id == rowId then
          rowView = entry
          break
        end
      end
    end
    local index = (rowView ~= nil and rowView.valueIndex) or 1
    rows[#rows + 1] = {
      id = rowId,
      position = position,
      rect = rect,
      labelAnchor = { x = OptionsInterface.LABEL_X, y = y + 5 },
      control = layoutControl(rowId, rect, index),
      previewRect = rowId == "textFrame" and { x = 16, y = y + 32, width = 216, height = 32 } or nil,
      clipped = false,
    }
    y = y + height
  end
  local scrollOffset = 0
  if type(view.scrollOffset) == "number" then
    scrollOffset = view.scrollOffset
  end
  local totalHeight = y
  scrollOffset = ScrollViewport.clamp(scrollOffset, totalHeight, listHeight)
  local viewportEnd = scrollOffset + listHeight
  for _, row in ipairs(rows) do
    row.clipped = not (row.rect.y < viewportEnd and row.rect.y + row.rect.height > scrollOffset)
  end
  local returnToTitleHit = { x = 4, y = footerY + 4, width = 104, height = 20 }
  local confirmHit = { x = 116, y = footerY + 4, width = 64, height = 20 }
  local quitHit = { x = 188, y = footerY + 4, width = 64, height = 20 }
  return {
    rows = rows,
    listViewport = { x = 0, y = listY, width = 256, height = listHeight },
    totalHeight = totalHeight,
    scrollOffset = scrollOffset,
    scrollMax = math.max(0, totalHeight - listHeight),
    footer = {
      x = 0,
      y = footerY,
      width = 256,
      height = OptionsInterface.FOOTER_HEIGHT,
      confirmRect = confirmHit,
      quitRect = quitHit,
      returnToTitleRect = returnToTitleHit,
      returnToTitle = {
        hitRect = returnToTitleHit,
        chromeAnchor = { x = 4, y = footerY + 2 },
        width = 104,
        labelWindow = { x = 8, y = footerY, width = 96, height = 24 },
      },
      confirm = {
        hitRect = confirmHit,
        chromeAnchor = { x = 116, y = footerY + 2 },
        width = 64,
        labelWindow = { x = 120, y = footerY, width = 56, height = 24 },
      },
      quit = {
        hitRect = quitHit,
        chromeAnchor = { x = 188, y = footerY + 2 },
        width = 64,
        labelWindow = { x = 192, y = footerY, width = 56, height = 24 },
      },
    },
  }
end

---@param content OptionsInterface.ContentGeometry resolved options content
---@param x number logical x
---@param y number logical y
---@return OptionsInterface.Hit? { target = rowId|"confirm"|"quit"|"return_to_title", control = "value"|"left"|"right"|"thumb"|"footer", index = integer? }
function OptionsInterface.hitTest(content, x, y)
  if type(x) ~= "number" or type(y) ~= "number" then
    return nil
  end
  local footer = assert(content.footer, "options content carries its footer")
  if y >= footer.y and y < footer.y + footer.height then
    local returnToTitle = footer.returnToTitleRect
    if returnToTitle ~= nil and x >= returnToTitle.x and x < returnToTitle.x + returnToTitle.width then
      return { target = "return_to_title", control = "footer" }
    end
    local confirm = footer.confirmRect
    if x >= confirm.x and x < confirm.x + confirm.width then
      return { target = "confirm", control = "footer" }
    end
    local quit = footer.quitRect
    if x >= quit.x and x < quit.x + quit.width then
      return { target = "quit", control = "footer" }
    end
    return nil
  end
  local viewport = assert(content.listViewport, "options content carries its list viewport")
  if y < viewport.y or y >= viewport.y + viewport.height then
    return nil
  end
  local offset = assert(content.scrollOffset, "options content carries its scroll offset")
  for _, row in ipairs(assert(content.rows, "options content carries its rows")) do
    local rect = row.rect
    local top = viewport.y + (rect.y - offset)
    if y >= top and y < top + rect.height and x >= 0 and x < 256 then
      if row.clipped then
        return nil
      end
      -- The frame row answers only inside its 24px selector band: the
      -- child sample and its margins stay passive so a press there may
      -- start a list drag instead of cycling the frame.
      if row.previewRect ~= nil then
        local contentY = y - viewport.y + offset
        if contentY >= rect.y + OptionsInterface.ROW_HEIGHT then
          return nil
        end
      end
      local control = row.control
      if control.kind == "slider" then
        -- Only the resolved rail/cursor answers: the numeric window and
        -- the gap between the regions never arm a stop.
        local resolved = assert(control.slider, "slider rows carry resolved geometry")
        local contentY = y - viewport.y + offset
        local rail = assert(resolved.rect, "resolved sliders carry their rail rect")
        local insideRail = x >= rail.x
          and x < rail.x + rail.width
          and contentY >= rail.y
          and contentY < rail.y + rail.height
        if not insideRail then
          -- The fallback box covers the drawn half-size thumb: 16 wide
          -- around the stop center with its tip in the bar, mirroring
          -- the painted thumb extent.
          local thumb = assert(resolved.thumbRect, "resolved sliders carry their thumb rect")
          local thumbCenterX = thumb.x + thumb.width / 2
          local halfWidth = OptionsWidgets.SLIDER_THUMB_HALF_WIDTH
          local drawnHeight = OptionsWidgets.SLIDER_THUMB_HALF_HEIGHT * 2
          local thumbTop = resolved.centerY - drawnHeight + 1
          local insideThumb = x >= thumbCenterX - halfWidth
            and x < thumbCenterX + halfWidth
            and contentY >= thumbTop
            and contentY < thumbTop + drawnHeight
          if not insideThumb then
            return nil
          end
        end
        return { target = row.id, control = "thumb", index = Slider.indexAt(resolved, x) }
      end
      if control.kind == "cycle" then
        local left = assert(control.leftArrow, "cycle rows carry their left arrow")
        local leftHit = assert(left.hitRect, "cycle arrows carry their touch region")
        if x >= leftHit.x and x < leftHit.x + leftHit.width then
          return { target = row.id, control = "left" }
        end
        local right = assert(control.rightArrow, "cycle rows carry their right arrow")
        local rightHit = assert(right.hitRect, "cycle arrows carry their touch region")
        if x >= rightHit.x and x < rightHit.x + rightHit.width then
          return { target = row.id, control = "right" }
        end
        return { target = row.id, control = "value" }
      end
      for choiceIndex, choice in ipairs(assert(control.choices, "choice rows carry choice rects")) do
        local hitRect = assert(choice.hitRect, "choice stops carry their touch region")
        if x >= hitRect.x and x < hitRect.x + hitRect.width then
          return { target = row.id, control = "value", index = choiceIndex }
        end
      end
      return nil
    end
  end
  return nil
end

---@param content OptionsInterface.ContentGeometry resolved options content
---@param x number logical x
---@param y number logical y
---@return boolean inside the scroll list but on no control
function OptionsInterface.inList(content, x, y)
  local viewport = content.listViewport
  if viewport == nil or type(x) ~= "number" or type(y) ~= "number" then
    return false
  end
  if y < viewport.y or y >= viewport.y + viewport.height then
    return false
  end
  if x < viewport.x or x >= viewport.x + viewport.width then
    return false
  end
  return OptionsInterface.hitTest(content, x, y) == nil
end

local function noopRender(_, _, _) end

---@return nil
local function noopMap(_, _, _)
  return nil
end

---@return ApplicationPlan a valid inactive plan: no panes, no targets
local function inactivePlan()
  return {
    panes = {},
    frames = {},
    content = { rows = {}, footer = nil },
    inputKey = "options-inactive",
    render = noopRender,
    mapInput = noopMap,
  }
end

-- Unused-gap assistance stays leaf-local and conservative: an exact authored
-- hit always wins; only a real touch or mouse press landing in a small unused
-- gap between authored stops may arm the unique nearer stop. The gap distance
-- measures to the stop rectangle edge in host units through the published
-- pane scale; at most 4 host units reach, and a near tie (under 1 host
-- unit apart) stays a miss so dense pills never steal from each other.
-- Footer actions share the rule.
local GAP_REACH_HOST = 4
local GAP_TIE_HOST = 1

---@param event table<string, unknown>?
---@return boolean true for a real touch or mouse press
local function isAssistedPress(event)
  local id = type(event) == "table" and event.pointerId or nil
  return type(id) == "string" and (id:sub(1, 6) == "touch:" or id:sub(1, 6) == "mouse:")
end

---@param plan table<string, unknown> the resolved plan carrying the published pane
---@return number the published content pane host scale, 1 without one
local function contentPaneScale(plan)
  if type(plan) == "table" and type(plan.panes) == "table" then
    for _, pane in ipairs(plan.panes) do
      if
        type(pane) == "table"
        and pane.interactive == true
        and type(pane.placement) == "table"
        and type(pane.placement.scale) == "number"
      then
        return pane.placement.scale
      end
    end
  end
  return 1
end

---@param rect OptionsInterface.Rect authored stop rectangle in row-local logical pixels
---@param x number probe x in the same space
---@param y number probe y in the same space
---@return number edge distance in logical pixels
local function gapDistance(rect, x, y)
  local dx = 0
  if x < rect.x then
    dx = rect.x - x
  elseif x > rect.x + rect.width then
    dx = x - (rect.x + rect.width)
  end
  local dy = 0
  if y < rect.y then
    dy = rect.y - y
  elseif y > rect.y + rect.height then
    dy = y - (rect.y + rect.height)
  end
  return math.sqrt(dx * dx + dy * dy)
end

-- Resolves a unique nearby stop for a touch press that hit no exact authored
-- target: choice pills of the single row under the probe, or the two footer
-- actions inside the footer band. Clipped, scrolled-away, and header/sample
-- regions stay misses. Returns nil without exactly one winner in reach.
---@param content OptionsInterface.ContentGeometry resolved options content
---@param x number logical probe x
---@param y number logical probe y
---@param scale number published content pane host scale
---@return OptionsInterface.Hit? the assisted hit
local function assistHit(content, x, y, scale)
  if type(x) ~= "number" or type(y) ~= "number" or type(scale) ~= "number" or scale <= 0 then
    return nil
  end
  local reach = GAP_REACH_HOST / scale
  local tie = GAP_TIE_HOST / scale
  local candidates = {} ---@type { hit: OptionsInterface.Hit, distance: number }[]
  local footer = content.footer
  if footer ~= nil and y >= footer.y and y < footer.y + footer.height then
    local footerRects = {
      return_to_title = footer.returnToTitleRect,
      confirm = footer.confirmRect,
      quit = footer.quitRect,
    }
    for _, id in ipairs({ "return_to_title", "confirm", "quit" }) do
      local rect = footerRects[id]
      if rect ~= nil then
        candidates[#candidates + 1] = { hit = { target = id, control = "footer" }, distance = gapDistance(rect, x, y) }
      end
    end
  else
    local viewport = content.listViewport
    if viewport == nil or y < viewport.y or y >= viewport.y + viewport.height or x < 0 or x >= 256 then
      return nil
    end
    local offset = content.scrollOffset or 0
    for _, row in ipairs(content.rows or {}) do
      local rect = row.rect
      local top = viewport.y + (rect.y - offset)
      if y >= top and y < top + rect.height then
        if row.clipped then
          return nil
        end
        if row.previewRect ~= nil then
          local contentY = y - viewport.y + offset
          if contentY >= rect.y + OptionsInterface.ROW_HEIGHT then
            return nil
          end
        end
        local control = row.control
        if control == nil or control.kind ~= "choice" then
          return nil
        end
        local contentY = y - viewport.y + offset
        local rowY = contentY - rect.y
        for choiceIndex, choice in ipairs(control.choices or {}) do
          local hitRect = choice.hitRect
          local localRect = { x = hitRect.x, y = hitRect.y - rect.y, width = hitRect.width, height = hitRect.height }
          candidates[#candidates + 1] = {
            hit = { target = row.id, control = "value", index = choiceIndex },
            distance = gapDistance(localRect, x, rowY),
          }
        end
        break
      end
    end
  end
  if #candidates == 0 then
    return nil
  end
  table.sort(candidates, function(a, b)
    return a.distance < b.distance
  end)
  local best = candidates[1]
  if best.distance > reach then
    return nil
  end
  if candidates[2] ~= nil and (candidates[2].distance - best.distance) < tie then
    return nil
  end
  return best.hit
end

-- Maps one session-inverted logical event to the semantic action the
-- screen owns. Pointer scroll drives the list; a true outside down ends
-- the whole draft; footer presses arm footer actions; row presses arm
-- value edits; wheel input during a slider capture is forwarded and the
-- state drops it while captured. A touch or mouse press in a genuinely empty
-- gap may arm the unique nearer stop through the leaf assist rule above.
---@param event table<string, unknown> session-inverted logical input
---@param view table<string, unknown> the screen semantic snapshot
---@param plan table<string, unknown> the resolved plan
---@return table<string, unknown>? the semantic app event
local function mapOptionsInput(event, view, plan)
  local _ = view
  if type(event) ~= "table" then
    return nil
  end
  if event.type == "pointer_scroll" then
    local dy = event.dy
    assert(type(dy) == "number" and dy == dy and dy ~= math.huge and dy ~= -math.huge, "field wheel has dy")
    local mapped = { type = "scroll", delta = -dy * 24 }
    if event.pointerId ~= nil then
      mapped.pointerId = event.pointerId
    end
    return mapped
  end
  if event.type == "pointer_down" and event.outside == true then
    return { type = "dismiss" }
  end
  if event.type == "pointer_down" or event.type == "pointer_move" or event.type == "pointer_up" then
    local content = assert(plan.content, "the options plan carries its content")
    local hit = OptionsInterface.hitTest(content, event.x, event.y)
    if hit == nil and isAssistedPress(event) then
      hit = assistHit(content, event.x, event.y, contentPaneScale(plan))
    end
    event.hit = hit
    return event
  end
  if event.type == "pointer_cancel" then
    return event
  end
  return event
end

---@param resources table<string, unknown> borrowed application collaborators
---@param view table<string, unknown> the wrapper semantic snapshot
---@param plan table<string, unknown>
local function renderOptions(resources, view, plan)
  local renderer = assert(resources.optionsRenderer, "the options plan borrows its renderer")
  renderer:draw(view, plan)
end

-- Single-pane 256x192 body over the owned target region: header, the one
-- tall scrolling list, and a pinned footer. The frame sample scrolls with
-- its own closing row inside the list, never as a fixed copy below it.
---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan plan
local function compactPlan(context, view)
  local geometry = ApplicationLayout.coverOrFrame(context, CONTENT_NATIVE, { maxOverdraw = ZERO_CROP })
  local placement = geometry.placements[CONTENT_NATIVE.id]
  if placement == nil then
    return inactivePlan()
  end
  local content = buildContent(24, 144, 168, view)
  return {
    panes = { { id = CONTENT_NATIVE.id, placement = placement, interactive = true } },
    frames = geometry.frames or {},
    content = content,
    inputKey = OptionsInterface.INPUT_KEY,
    render = renderOptions,
    mapInput = mapOptionsInput,
  }
end

---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan plan
function OptionsInterface.fullscreen(context, view)
  return compactPlan(context, view)
end

---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan plan
function OptionsInterface.framed(context, view)
  local geometry = ApplicationLayout.framed(context, CONTENT_NATIVE, {})
  if geometry == nil then
    return OptionsInterface.fullscreen(context, view)
  end
  local placement = geometry.placements[CONTENT_NATIVE.id]
  if placement == nil then
    return inactivePlan()
  end
  local content = buildContent(24, 144, 168, view)
  return {
    panes = { { id = CONTENT_NATIVE.id, placement = placement, interactive = true } },
    frames = geometry.frames or {},
    content = content,
    inputKey = OptionsInterface.INPUT_KEY,
    render = renderOptions,
    mapInput = mapOptionsInput,
  }
end

-- Dual-display arrangement: the controls own the auxiliary 256x192 body
-- while the upper world surface keeps only its decorative source
-- backdrop. The list region fills the whole controls allocation below
-- the header.
---@param context ApplicationLayout.Context
---@param view table<string, unknown>
---@return ApplicationPlan plan
function OptionsInterface.dual(context, view)
  local upper = { id = "preview", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
  local lower = { id = "controls", width = NativeDisplay.WIDTH, height = NativeDisplay.HEIGHT }
  local ok, geometry = pcall(ApplicationLayout.nativeDual, context, upper, lower, {})
  if not ok or geometry == nil then
    return OptionsInterface.fullscreen(context, view)
  end
  local placement = geometry.placements and geometry.placements[lower.id] or nil
  if placement == nil then
    return OptionsInterface.fullscreen(context, view)
  end
  local panes = {}
  if geometry.placements[upper.id] ~= nil then
    panes[#panes + 1] = { id = upper.id, placement = geometry.placements[upper.id], interactive = false }
  end
  panes[#panes + 1] = { id = lower.id, placement = placement, interactive = true }
  local content = buildContent(24, 144, 168, view)
  return {
    panes = panes,
    frames = geometry.frames or {},
    content = content,
    inputKey = OptionsInterface.INPUT_KEY,
    render = renderOptions,
    mapInput = mapOptionsInput,
  }
end

OptionsInterface.dualDisplay = OptionsInterface.dual
OptionsInterface.nativeLike = OptionsInterface.fullscreen
OptionsInterface.wide = OptionsInterface.framed
OptionsInterface.tall = OptionsInterface.framed

---@return table<string, fun(context: ApplicationLayout.Context, view: table<string, unknown>): ApplicationPlan>
function OptionsInterface.defaults()
  return {
    dualDisplay = OptionsInterface.dual,
    nativeLike = OptionsInterface.fullscreen,
    wide = OptionsInterface.framed,
    tall = OptionsInterface.framed,
  }
end

return OptionsInterface
