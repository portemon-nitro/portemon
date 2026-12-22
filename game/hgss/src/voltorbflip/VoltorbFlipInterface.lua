-- The pure two-pane card game presentation: native pair placements and
-- the inverse pointer mapping. The information pane is never
-- interactive; the board pane owns every touch. True dual surfaces use
-- fullscreen information on world and the board on auxiliary; wide
-- single displays place information left and the board right; tall and
-- nativeLike stack the pair. Every pane keeps its full 256x192 native
-- surface; only the below-1x leaf uses fractional scale. Draw and
-- pointer inverse share the identical plan. Pure geometry: no love, no
-- input capture, no state beyond the published placement.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuSurface = require("libs.ui.src.MenuSurface")
local VoltorbFlipMenuSurface = require("game.hgss.src.voltorbflip.VoltorbFlipMenuSurface")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class VoltorbFlipInterface
local VoltorbFlipInterface = {}

VoltorbFlipInterface.INFORMATION_NATIVE = { id = "information", width = 256, height = 192 }
VoltorbFlipInterface.CONTROLS_NATIVE = { id = "controls", width = 256, height = 192 }

-- The finite modal input key behind the per-open session: active only
-- while the committed bundle admits input.
VoltorbFlipInterface.INPUT_KEY = "voltorb-flip"
VoltorbFlipInterface.INACTIVE_INPUT_KEY = "voltorb-flip-inactive"

-- The admitted menu token for one screen status: the prepared host
-- plan carries it in content, and the screen publishes the identical
-- token into its MenuInteraction before either side adopts.
---@param view table<string, unknown>
---@param prepared VoltorbFlipMenuSurfacePrepared?
---@return table<string, unknown>? token
local function menuTokenFor(view, prepared)
  local inner = type(view.view) == "table" and view.view or nil
  if inner == nil or view.preparing == true then
    return nil
  end
  -- The screen marks panel-busy statuses inert before candidate
  -- resolution, so the one interface composition (overrides
  -- included) builds the paint-only token itself.
  return VoltorbFlipMenuSurface.build(inner, prepared, view.menuInert == true and { inert = true } or nil)
end

---@return table<string, unknown> a valid inactive plan: no panes, no admitted input
local function inactivePlan()
  return {
    panes = {},
    frames = {},
    content = {},
    inputKey = VoltorbFlipInterface.INACTIVE_INPUT_KEY,
    render = VoltorbFlipInterface.render,
    mapInput = VoltorbFlipInterface.mapInput,
  }
end

---@param geometry table<string, unknown>
---@param inputKey string
---@param view table<string, unknown>
---@param prepared VoltorbFlipMenuSurfacePrepared?
---@return table<string, unknown>
local function pairPlan(geometry, inputKey, view, prepared)
  local information =
    assert(geometry.placements[VoltorbFlipInterface.INFORMATION_NATIVE.id], "a pair places information")
  local controls = assert(geometry.placements[VoltorbFlipInterface.CONTROLS_NATIVE.id], "a pair places controls")
  return {
    panes = {
      { id = VoltorbFlipInterface.INFORMATION_NATIVE.id, placement = information, interactive = false },
      { id = VoltorbFlipInterface.CONTROLS_NATIVE.id, placement = controls, interactive = true },
    },
    frames = geometry.frames or {},
    content = { menuSurface = menuTokenFor(view, prepared) },
    inputKey = inputKey,
    render = VoltorbFlipInterface.render,
    mapInput = VoltorbFlipInterface.mapInput,
  }
end

---@param context table<string, unknown>
---@param horizontal boolean
---@param inputKey string
---@param view table<string, unknown>
---@param prepared VoltorbFlipMenuSurfacePrepared?
---@return table<string, unknown>
local function fractionalPair(context, horizontal, inputKey, view, prepared)
  local primary = assert(context.primary, "fractional pair resolution requires its primary surface")
  local usable = ApplicationLayout.usableBounds(primary.surface)
  if usable == nil then
    return inactivePlan()
  end
  local envelopeWidth = horizontal and 512 or 256
  local envelopeHeight = horizontal and 192 or 384
  local scale = math.min(usable.width / envelopeWidth, usable.height / envelopeHeight)
  assert(scale > 0, "fractional pair resolution requires drawable space")
  local originX = usable.x + (usable.width - envelopeWidth * scale) / 2
  local originY = usable.y + (usable.height - envelopeHeight * scale) / 2
  local function placement(x, y)
    local bounds = { x = originX + x * scale, y = originY + y * scale, width = 256 * scale, height = 192 * scale }
    return LayoutGeometry.centeredFit(bounds, 256, 192, { pixelRatio = 1 })
  end
  local controlsOffsetY = horizontal and 0 or 192
  local controlsOffsetX = horizontal and 256 or 0
  return {
    panes = {
      {
        id = VoltorbFlipInterface.INFORMATION_NATIVE.id,
        placement = placement(0, 0),
        interactive = false,
      },
      {
        id = VoltorbFlipInterface.CONTROLS_NATIVE.id,
        placement = placement(controlsOffsetX, controlsOffsetY),
        interactive = true,
      },
    },
    frames = {},
    content = { menuSurface = menuTokenFor(view, prepared) },
    inputKey = inputKey,
    render = VoltorbFlipInterface.render,
    mapInput = VoltorbFlipInterface.mapInput,
  }
end

---@param view table<string, unknown>
---@return string input key
local function inputKeyFor(view)
  if view.preparing == true then
    return VoltorbFlipInterface.INACTIVE_INPUT_KEY
  end
  return VoltorbFlipInterface.INPUT_KEY
end

---@param context table<string, unknown>
---@param view table<string, unknown>
---@param prepared VoltorbFlipMenuSurfacePrepared?
---@return table<string, unknown>
function VoltorbFlipInterface.dualDisplay(context, view, prepared)
  local inputKey = inputKeyFor(view)
  local geometry = ApplicationLayout.nativeDual(
    context,
    VoltorbFlipInterface.INFORMATION_NATIVE,
    VoltorbFlipInterface.CONTROLS_NATIVE,
    {}
  )
  if
    geometry == nil
    or geometry.placements == nil
    or geometry.placements[VoltorbFlipInterface.INFORMATION_NATIVE.id] == nil
  then
    return inactivePlan()
  end
  return pairPlan(geometry, inputKey, view, prepared)
end

---@param context table<string, unknown>
---@param view table<string, unknown>
---@param prepared VoltorbFlipMenuSurfacePrepared?
---@return table<string, unknown>
function VoltorbFlipInterface.wide(context, view, prepared)
  local inputKey = inputKeyFor(view)
  local geometry = ApplicationLayout.sideBySide(
    context,
    VoltorbFlipInterface.INFORMATION_NATIVE,
    VoltorbFlipInterface.CONTROLS_NATIVE,
    {}
  )
  if
    geometry == nil
    or geometry.placements == nil
    or geometry.placements[VoltorbFlipInterface.INFORMATION_NATIVE.id] == nil
  then
    return fractionalPair(context, true, inputKey, view, prepared)
  end
  return pairPlan(geometry, inputKey, view, prepared)
end

---@param context table<string, unknown>
---@param view table<string, unknown>
---@param prepared VoltorbFlipMenuSurfacePrepared?
---@return table<string, unknown>
function VoltorbFlipInterface.tall(context, view, prepared)
  local inputKey = inputKeyFor(view)
  local geometry = ApplicationLayout.stacked(
    context,
    VoltorbFlipInterface.INFORMATION_NATIVE,
    VoltorbFlipInterface.CONTROLS_NATIVE,
    {}
  )
  if
    geometry == nil
    or geometry.placements == nil
    or geometry.placements[VoltorbFlipInterface.INFORMATION_NATIVE.id] == nil
  then
    return fractionalPair(context, false, inputKey, view, prepared)
  end
  return pairPlan(geometry, inputKey, view, prepared)
end

---@param context table<string, unknown>
---@param view table<string, unknown>
---@param prepared VoltorbFlipMenuSurfacePrepared?
---@return table<string, unknown>
function VoltorbFlipInterface.nativeLike(context, view, prepared)
  return VoltorbFlipInterface.tall(context, view, prepared)
end

-- The production plan set: the screen's one bound command
-- specification is prepared once here and passed into every plan
-- build, so plans admit under executable bindings exactly like the
-- interaction that will publish them.
---@param commands table<string, MenuSurface.CommandSpec>? the screen's bound executable set
---@return table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>>
function VoltorbFlipInterface.defaults(commands)
  local prepared = VoltorbFlipMenuSurface.prepare(commands)
  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function dualDisplay(context, view)
    return VoltorbFlipInterface.dualDisplay(context, view, prepared)
  end
  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function nativeLike(context, view)
    return VoltorbFlipInterface.nativeLike(context, view, prepared)
  end
  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function wide(context, view)
    return VoltorbFlipInterface.wide(context, view, prepared)
  end
  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function tall(context, view)
    return VoltorbFlipInterface.tall(context, view, prepared)
  end
  return {
    dualDisplay = dualDisplay,
    nativeLike = nativeLike,
    wide = wide,
    tall = tall,
  }
end

-- Draws the committed whole bundle through the identical placements the
-- pointer inverse uses. Pending statuses draw black over their native
-- panes; nothing is acquired or updated here.
---@param resources table<string, unknown> host graphics plus prepared images
---@param view table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function VoltorbFlipInterface.render(resources, view, plan)
  local graphics = assert(resources.graphics, "card game rendering requires its host graphics namespace")
  local assets = view.assets
  local renderer = type(assets) == "table" and assets.renderer or nil
  assert(
    type(renderer) == "table" and type(renderer.drawPair) == "function",
    "card game rendering requires its committed renderer port"
  )
  renderer:drawPair(graphics, view, plan)
end

-- Maps one session-inverted pointer event into native board coordinates.
-- The application session already selected the topmost interactive pane
-- and inverted host units into native logical coordinates exactly once:
-- this leaf only honors events the session tagged with the controls pane
-- identity and forwards their native coordinates untouched. Any other
-- pane (including the never-interactive information pane), an outside
-- press, or an event without a pane identity maps to nil and never
-- starts a touch. Pointer-cancel bypasses this leaf in the session, so
-- no stale release can activate here.
---@param event table<string, unknown> session-inverted logical input
---@return table<string, unknown>? logical touch event, or nil when consumed
function VoltorbFlipInterface.mapInput(event, _, _)
  if event.outside == true then
    return nil
  end
  if event.paneId ~= VoltorbFlipInterface.CONTROLS_NATIVE.id then
    return nil
  end
  if type(event.x) ~= "number" or type(event.y) ~= "number" then
    return nil
  end
  local x, y = event.x, event.y
  if event.type == "pointer_down" then
    return { type = "touch", phase = "down", x = x, y = y, pane = "controls", pointerId = event.pointerId }
  elseif event.type == "pointer_move" then
    return { type = "touch", phase = "move", x = x, y = y, pane = "controls", pointerId = event.pointerId }
  elseif event.type == "pointer_up" then
    return { type = "touch", phase = "up", x = x, y = y, pane = "controls", pointerId = event.pointerId }
  end
  return nil
end

-- Draws one manifest image record at a native anchor inside a pane.
---@param graphics table<string, unknown>
---@param images table<string, unknown>
---@param record table<string, unknown>?
---@param frame table<string, unknown>
---@param scale number
---@param nativeX number
---@param nativeY number
local function drawRecord(graphics, images, record, frame, scale, nativeX, nativeY)
  assert(type(record) == "table" and type(record.path) == "string", "a card game paint record resolves")
  local lease = images[record.path]
  assert(
    type(lease) == "table" and type(lease.draw) == "function",
    "a card game paint record carries its borrowed lease"
  )
  local origin = type(record.origin) == "table" and record.origin or { x = 0, y = 0 }
  -- A raster image is cropped to the cell bounding box; origin is the
  -- box's signed top-left in cell-local coordinates, so the image lands
  -- at anchor + origin.
  lease:draw(
    graphics,
    frame.x + (nativeX + (origin.x or 0)) * scale,
    frame.y + (nativeY + (origin.y or 0)) * scale,
    0,
    scale,
    scale
  )
end

-- Source window templates in tiles: (left, top, width, height) on
-- the main message layer, the board labels, and the information
-- labels. The fifteen information windows ride the top screen; the
-- wide and small message windows ride the board message layer.
-- Each template names its source palette role and whether the source
-- draws window chrome in it: only the main and small message windows
-- are framed; every label window prints transparent text.
local WINDOW_TEMPLATES = {
  [0] = { x = 2, y = 19, w = 27, h = 4, palette = "main", framed = true },
  [1] = { x = 2, y = 21, w = 27, h = 2, palette = "main", framed = true },
  [2] = { x = 25, y = 4, w = 6, h = 6, palette = "boardLabel" },
  [3] = { x = 25, y = 21, w = 6, h = 2, palette = "boardLabel" },
  [4] = { x = 1, y = 1, w = 30, h = 2, palette = "title" },
  [5] = { x = 1, y = 3, w = 30, h = 2, palette = "title" },
  [6] = { x = 13, y = 6, w = 18, h = 3, palette = "title" },
  [7] = { x = 13, y = 10, w = 18, h = 3, palette = "title" },
  [8] = { x = 1, y = 14, w = 19, h = 4, palette = "subLabel" },
  [9] = { x = 1, y = 19, w = 19, h = 4, palette = "subLabel" },
  [10] = { x = 1, y = 15, w = 7, h = 2, palette = "boardLabel" },
  [11] = { x = 1, y = 5, w = 30, h = 6, palette = "subLabel" },
  [12] = { x = 10, y = 14, w = 21, h = 4, palette = "subLabel" },
  [13] = { x = 10, y = 19, w = 21, h = 4, palette = "subLabel" },
  [14] = { x = 1, y = 17, w = 30, h = 6, palette = "subLabel" },
  [15] = { x = 2, y = 7, w = 6, h = 6, palette = "boardLabel" },
  [16] = { x = 1, y = 15, w = 30, h = 8, palette = "subLabel" },
}

local ALN_CENTER = 0x0205
local ALN_RIGHT = 0x0206
local TRNAME_CONTROL = 0xF100
local LINE_HEIGHT = 16

-- The substitution text one token splices into a line, following the
-- same retail buffer semantics as the controller's printer count: the
-- buffer slot is the marker's first argument, field 3 is the player
-- name string, fields 50/53 are the integer buffers by slot.
-- Bindings are resolved per message role by the caller: the
-- persistent information labels bind slot 0 to the round's display
-- level, while the transient bottom message binds its own buffered
-- values. A missing binding fails loudly instead of borrowing
-- another message's substitution. Unsupported controls fail loudly.
---@param token table<string, unknown>
---@param inner table<string, unknown> controller view projection
---@param bindings table<string, unknown>? explicit slot bindings for this message role
---@return string
local function substitutionText(token, inner, bindings)
  local control = token.control
  assert(type(control) == "number", "a substitution token carries its control")
  local name = inner.playerName
  if control == TRNAME_CONTROL then
    assert(type(name) == "string", "the card game view carries the player name")
    return name
  end
  local family = math.floor(control / 256) * 256
  assert(family == 0x0100, "unsupported substitution control in a card game message")
  local field = control % 256
  if field == 3 then
    assert(type(name) == "string", "the card game view carries the player name")
    return name
  end
  assert(field == 50 or field == 53, "unsupported substitution field in a card game message")
  local args = token.args
  local slot = type(args) == "table" and args[1] or nil
  local bound = bindings ~= nil and (slot == 0 and bindings.substitution0 or slot == 1 and bindings.substitution1)
  local value = bound ~= nil and bound or slot == 0 and inner.substitution0 or slot == 1 and inner.substitution1 or nil
  assert(type(value) == "number", "a card game substitution names a buffered value")
  return tostring(math.floor(value --[[@as number]]))
end

-- Expands one message token stream: substitutions splice as glyph
-- tokens through the font charmap, alignment controls ride along for
-- the line splitter, and the stream ends at its terminator.
---@param tokens table<string, unknown>
---@param inner table<string, unknown>
---@param renderer table<string, unknown>? borrowed font renderer
---@param bindings table<string, unknown>? explicit slot bindings for this message role
---@return table<string, unknown>[] expanded
local function expandTokens(tokens, inner, renderer, bindings)
  local charmap = type(renderer) == "table" and type(renderer.fontDef) == "table" and renderer.fontDef.charmap or nil
  local expanded = {}
  for _, token in ipairs(tokens) do
    if token.kind == "eos" then
      break
    elseif token.kind == "substitution" then
      local text = substitutionText(token, inner, bindings)
      if text ~= nil then
        for char in Utf8Glyphs.iter(text) do
          expanded[#expanded + 1] = { kind = "glyph", code = charmap ~= nil and charmap[char] or 0, text = char }
        end
      end
    elseif token.control == ALN_CENTER or token.control == ALN_RIGHT then
      expanded[#expanded + 1] = token
    else
      expanded[#expanded + 1] = token
    end
  end
  return expanded
end

-- Splits an expanded stream into lines at its break controls,
-- carrying each line's alignment control.
---@param tokens table<string, unknown>[]
---@return table<string, unknown>[] lines { tokens, align }
local function splitLines(tokens)
  local lines = { { tokens = {}, align = "left" } }
  for _, token in ipairs(tokens) do
    if token.kind == "line_break" or token.kind == "page_break" or token.kind == "prompt_break" then
      lines[#lines + 1] = { tokens = {}, align = "left" }
    elseif token.control == ALN_CENTER then
      lines[#lines].align = "center"
    elseif token.control == ALN_RIGHT then
      lines[#lines].align = "right"
    else
      local line = lines[#lines]
      line.tokens[#line.tokens + 1] = token
    end
  end
  return lines
end

-- Cuts lines to the revealed glyph budget: glyphs beyond the budget
-- and the lines they empty drop away; nil reveals everything.
---@param lines table<string, unknown>[]
---@param revealed integer?
---@return table<string, unknown>[] visible
local function sliceLines(lines, revealed)
  if revealed == nil then
    return lines
  end
  local budget = revealed
  local visible = {}
  for _, line in ipairs(lines) do
    if budget <= 0 then
      break
    end
    local tokens = {}
    for _, token in ipairs(line.tokens) do
      if token.kind == "glyph" then
        if budget <= 0 then
          break
        end
        budget = budget - 1
      end
      tokens[#tokens + 1] = token
    end
    if #tokens > 0 then
      visible[#visible + 1] = { tokens = tokens, align = line.align }
    end
  end
  return visible
end

-- Splits an expanded token stream into printer pages at its
-- prompt/page breaks, mirroring the controller's page boundaries.
-- The break ending each page rides along: a prompt break clears
-- the window on continuation, a page break scrolls it (the field
-- dialogue's retained-line semantics).
---@param tokens table<string, unknown>[]
---@return table<string, unknown>[][] pages
---@return string[] breaks break kind ending each page except the last
local function splitPages(tokens)
  local pages = { {} }
  local breaks = {}
  for _, token in ipairs(tokens) do
    if token.kind == "prompt_break" or token.kind == "page_break" then
      breaks[#pages] = token.kind
      pages[#pages + 1] = {}
    else
      local page = pages[#pages]
      page[#page + 1] = token
    end
  end
  if #pages > 1 and #pages[#pages] == 0 then
    pages[#pages] = nil
    breaks[#pages] = nil
  end
  return pages, breaks
end

-- Draws one source window: framed chrome only where the source
-- template carries it (the main and small message windows), then
-- transparent text through the borrowed font renderer at LINE_HEIGHT
-- pitch in the template's source palette role. The main window is
-- printer-paced: only the current page's revealed glyphs stand.
-- Mandatory collaborators are asserted, never silently skipped.
---@param assets table<string, unknown>
---@param inner table<string, unknown>
---@param template table<string, unknown>
---@param tokens table<string, unknown>?
---@param fontField string assets field naming the font renderer
---@param revealed integer?
---@param yOffset integer? native pixel inset at the top inside the window (reduces its height)
---@param bindings table<string, unknown>? explicit slot bindings for this message role
---@param xOffset integer? native pixel inset at the left inside the window
---@param translateX integer? whole-window native translation (relocation; capacity unchanged)
---@param translateY integer? whole-window native translation (relocation; capacity unchanged)
---@param graphics table<string, unknown>? borrowed graphics namespace, required only to clip a scrolling window
local function drawWindowText(
  assets,
  inner,
  template,
  tokens,
  fontField,
  revealed,
  yOffset,
  bindings,
  xOffset,
  translateX,
  translateY,
  graphics
)
  if type(tokens) ~= "table" or #tokens == 0 then
    return
  end
  local manifest = assets.manifest
  assert(type(manifest) == "table", "card game paint requires its manifest")
  local palettes = manifest.palette
  local role = template.palette
  local palette = type(palettes) == "table" and type(role) == "string" and palettes[role] or nil
  assert(
    type(palette) == "table"
      and type(palette.foreground) == "table"
      and type(palette.shadow) == "table"
      and type(palette.background) == "table",
    "card game paint requires its palette role: " .. tostring(role)
  )
  local renderer = assets[fontField]
  assert(
    type(renderer) == "table" and type(renderer.drawLineWithPalette) == "function",
    "card game paint requires its font renderer: " .. fontField
  )
  local window = assets.window
  local framed = template.framed == true
  if framed then
    assert(
      type(window) == "table" and type(window.drawWindow) == "function",
      "card game framed windows require the window renderer"
    )
  end
  local boxX = template.x * 8 + (xOffset or 0) + (translateX or 0)
  local boxY = template.y * 8 + (yOffset or 0) + (translateY or 0)
  local boxW, boxH = template.w * 8, template.h * 8 - (yOffset or 0)
  local expanded = expandTokens(tokens, inner, renderer, bindings)
  local maxLines = math.max(1, math.floor(boxH / LINE_HEIGHT))
  -- The visible lines of one printer page at a glyph budget: a page
  -- reached by a page break keeps the previous page's last line
  -- retained above its own first lines (the tail cap scrolls it
  -- away as the page fills); a prompt break clears instead.
  local function pageLines(pages, breaks, pageIndex, glyphs)
    local pageVisible = sliceLines(splitLines(pages[pageIndex] or {}), glyphs)
    if pageIndex > 1 and breaks[pageIndex - 1] == "page_break" and pages[pageIndex - 1] ~= nil then
      local retained = splitLines(pages[pageIndex - 1])
      local lastRetained = retained[#retained]
      if lastRetained ~= nil and #lastRetained.tokens > 0 then
        table.insert(pageVisible, 1, lastRetained)
      end
    end
    if #pageVisible > maxLines then
      local tail = {}
      for index = #pageVisible - maxLines + 1, #pageVisible do
        tail[#tail + 1] = pageVisible[index]
      end
      pageVisible = tail
    end
    return pageVisible
  end
  local lines
  local scrollTraveled = 0
  local scrolling = false
  if revealed ~= nil then
    local pageIndex = (type(inner.printerPage) == "number" and inner.printerPage or 0) + 1
    local pages, breaks = splitPages(expanded)
    if inner.printerScrolling == true and pageIndex > 1 then
      -- Mid-scroll the whole outgoing window stands: the previous
      -- page's complete visible lines (with any line that page
      -- itself retained) translated up by the traveled pixels and
      -- clipped to the window, exactly as the source scrolls its
      -- window buffer. No new-page glyph is admitted yet.
      scrolling = true
      lines = pageLines(pages, breaks, pageIndex - 1, nil)
      if type(inner.printerScrollOffset) == "number" then
        scrollTraveled = inner.printerScrollOffset --[[@as integer]]
      end
    else
      lines = pageLines(pages, breaks, pageIndex, revealed)
    end
  else
    lines = splitLines(expanded)
  end
  -- Label windows print transparent in the source (pixel index 0):
  -- only framed windows paint the role's background color, through
  -- both the window fill and the text palette's background class.
  local textPalette = palette
  if not framed then
    local bg = palette.background
    textPalette = {
      foreground = palette.foreground,
      shadow = palette.shadow,
      background = { r = bg.r, g = bg.g, b = bg.b, a = 0 },
    }
  end
  -- Every caller already runs inside the pane's one LogicalSurface
  -- boundary at native unit scale, so window paint speaks native
  -- coordinates directly with no second transform.
  if framed then
    local bg = palette.background
    window:drawWindow(
      { x = boxX, y = boxY, width = boxW, height = boxH },
      type(inner.frameIndex) == "number" and inner.frameIndex or 0,
      { (bg.r or 0) / 255, (bg.g or 0) / 255, (bg.b or 0) / 255, 1 }
    )
  end
  local function drawLines()
    for index, line in ipairs(lines) do
      local width = 0
      if type(renderer.lineWidth) == "function" then
        width = renderer:lineWidth(line.tokens)
      end
      local x = boxX
      if line.align == "center" then
        x = boxX + math.floor((boxW - width) / 2)
      elseif line.align == "right" then
        x = boxX + boxW - width
      end
      renderer:drawLineWithPalette(line.tokens, x, boxY + (index - 1) * LINE_HEIGHT - scrollTraveled, textPalette)
    end
  end
  if scrolling then
    assert(type(graphics) == "table", "scrolling window paint requires its graphics namespace")
    LogicalSurface.clip(graphics, { x = boxX, y = boxY, width = boxW, height = boxH }, drawLines)
  else
    drawLines()
  end
end

-- The touchscreen list frame (touchscreen_list_menu.c DrawButtons):
-- the retail character offset 31 is a destination VRAM base the
-- loader fills from source tile 0, so frame roles are the relative
-- source tiles used here: top 0, side 3, separator 6, bottom 9,
-- highlighted variants twelve tiles later, and the below-selection
-- separator eighteen later. The cursor row's frame highlights;
-- its fill and text ride the selected palette (blinking to the
-- normal palette during the press feedback), every other row the
-- normal palette.
local LIST_TOP, LIST_SIDE, LIST_SEPARATOR, LIST_BOTTOM = 0, 3, 6, 9
local LIST_HIGHLIGHT, LIST_SEPARATOR_BELOW = 12, 18

---@param graphics table<string, unknown>
---@param images table<string, unknown>
---@param tiles table<integer, table<string, unknown>>
---@param base integer first tile of the group
---@param tileX integer left frame tile column
---@param tileY integer frame tile row in pixels
---@param widthTiles integer middle tiles
local function drawListFrameRow(graphics, images, tiles, base, tileX, tileY, widthTiles)
  local zeroFrame = { x = 0, y = 0 }
  drawRecord(graphics, images, tiles[base], zeroFrame, 1, tileX, tileY)
  for column = 1, widthTiles do
    drawRecord(graphics, images, tiles[base + 1], zeroFrame, 1, tileX + column * 8, tileY)
  end
  drawRecord(graphics, images, tiles[base + 2], zeroFrame, 1, tileX + (widthTiles + 1) * 8, tileY)
end

-- Draws one admitted list row: its frame share, fill, and centered
-- label all resolve from the row control's own rectangle, so a
-- relocated row paints where it is hit.
---@param graphics table<string, unknown>
---@param assets table<string, unknown>
---@param inner table<string, unknown>
---@param op table<string, unknown> admitted listRow custom op
local function drawListRow(graphics, assets, inner, op)
  local manifest = assets.manifest
  local images = assets.images
  local options = inner.options
  local messages = type(manifest) == "table" and type(manifest.messages) == "table" and manifest.messages or nil
  local renderer = assets.text4
  if type(options) ~= "table" or #options == 0 or messages == nil then
    return
  end
  assert(
    type(renderer) == "table" and type(renderer.drawLineWithPalette) == "function",
    "card game list paint requires its font renderer"
  )
  local value = assert(op.value, "a list row paint op carries its row") --[[@as table<string, unknown>]]
  local index = value.index --[[@as integer]]
  local count = #options
  local rect = assert(op.rect, "a list row paint op carries its admitted rect") --[[@as table<string, unknown>]]
  local rectX, rectY, rectW = rect.x, rect.y, rect.width
  local widthTiles = rectW / 8
  local frameTileX = rectX / 8 - 1
  local frameTopTile = rectY / 8 - 1 - 3 * index
  local cursor = type(inner.menuCursor) == "number" and inner.menuCursor or 0
  local feedback = type(inner.listFeedback) == "table" and inner.listFeedback or nil
  if feedback ~= nil and type(feedback.index) == "number" then
    cursor = feedback.index --[[@as integer]]
  end
  local lastIndex = count - 1
  local tiles = assert(
    type(manifest.list) == "table" and type(manifest.list.tiles) == "table" and manifest.list.tiles or nil,
    "card game list paint requires its frame tiles"
  )
  local zeroFrame = { x = 0, y = 0 }
  if index == 0 then
    local base = LIST_TOP + (cursor == 0 and LIST_HIGHLIGHT or 0)
    drawListFrameRow(graphics, images, tiles, base, frameTileX * 8, frameTopTile * 8, widthTiles)
  end
  local sideBase = LIST_SIDE + (cursor == index and LIST_HIGHLIGHT or 0)
  for line = 1, 2 do
    drawRecord(graphics, images, tiles[sideBase], zeroFrame, 1, frameTileX * 8, (frameTopTile + 3 * index + line) * 8)
    drawRecord(
      graphics,
      images,
      tiles[sideBase + 2],
      zeroFrame,
      1,
      (frameTileX + widthTiles + 1) * 8,
      (frameTopTile + 3 * index + line) * 8
    )
  end
  local blinkOff = feedback ~= nil and feedback.index == index and feedback.selected == false
  local selected = cursor == index and not blinkOff
  local role = selected and "listSelected" or "listNormal"
  local palette = assert(manifest.palette[role], "card game list paint requires its " .. role .. " palette role")
  assert(
    type(graphics.setColor) == "function" and type(graphics.rectangle) == "function",
    "card game list paint requires its fill"
  )
  local bg = palette.background
  graphics.setColor((bg.r or 0) / 255, (bg.g or 0) / 255, (bg.b or 0) / 255, 1)
  graphics.rectangle("fill", rectX, rectY, rectW, 16)
  graphics.setColor(1, 1, 1, 1)
  local tokens = messages[options[index + 1]]
  if type(tokens) == "table" then
    local line = splitLines(expandTokens(tokens, inner, renderer))[1]
    if line ~= nil then
      local width = 0
      if type(renderer.lineWidth) == "function" then
        width = renderer:lineWidth(line.tokens)
      end
      renderer:drawLineWithPalette(line.tokens, rectX + math.floor((rectW - width) / 2), rectY, palette)
    end
  end
  if index < lastIndex then
    local separator = LIST_SEPARATOR
    if cursor == index then
      separator = separator + LIST_HIGHLIGHT
    elseif cursor == index + 1 then
      separator = separator + LIST_SEPARATOR_BELOW
    end
    drawListFrameRow(graphics, images, tiles, separator, frameTileX * 8, (frameTopTile + 3 * index + 3) * 8, widthTiles)
  else
    local base = LIST_BOTTOM + (cursor == lastIndex and LIST_HIGHLIGHT or 0)
    drawListFrameRow(graphics, images, tiles, base, frameTileX * 8, (frameTopTile + 3 * lastIndex + 3) * 8, widthTiles)
  end
end

-- Samples one manifest sequence at an elapsed tick count: forward
-- and reverse passes, once clamping on the terminal frame, loops
-- wrapping over the suffix from the loop origin. Pure arithmetic;
-- the caller owns the clock.
---@param sequence table<string, unknown>
---@param ticks integer
---@return table<string, unknown>? frame record
---@return integer totalTicks
---@return boolean once
local function frameAt(sequence, ticks)
  local frames = sequence.frames
  local count = #frames
  local reverse = sequence.playMode == "reverse" or sequence.playMode == "reverse_loop"
  local loop = sequence.playMode == "forward_loop" or sequence.playMode == "reverse_loop"
  local loopFrom = (type(sequence.loopStartFrameIdx) == "number" and sequence.loopStartFrameIdx or 0) + 1
  if loopFrom < 1 or loopFrom > count then
    loopFrom = 1
  end
  local total, suffix = 0, 0
  for index = 1, count do
    local duration = frames[index].duration or 1
    total = total + duration
    if index >= loopFrom then
      suffix = suffix + duration
    end
  end
  local elapsed = ticks
  if loop and elapsed >= total and suffix > 0 then
    elapsed = (elapsed - total) % suffix
    if reverse then
      for index = count, loopFrom, -1 do
        local duration = frames[index].duration or 1
        if elapsed < duration then
          return frames[index], total, false
        end
        elapsed = elapsed - duration
      end
      return frames[loopFrom], total, false
    end
    for index = loopFrom, count do
      local duration = frames[index].duration or 1
      if elapsed < duration then
        return frames[index], total, false
      end
      elapsed = elapsed - duration
    end
    return frames[count], total, false
  end
  if reverse then
    if elapsed >= total then
      return frames[1], total, not loop
    end
    for index = count, 1, -1 do
      local duration = frames[index].duration or 1
      if elapsed < duration then
        return frames[index], total, not loop
      end
      elapsed = elapsed - duration
    end
    return frames[1], total, not loop
  end
  if elapsed >= total then
    return frames[count], total, not loop
  end
  for index = 1, count do
    local duration = frames[index].duration or 1
    if elapsed < duration then
      return frames[index], total, not loop
    end
    elapsed = elapsed - duration
  end
  return frames[count], total, not loop
end

-- Draws one sequence frame at its sprite anchor; a finished
-- once-only sequence that hides after its pass draws nothing.
---@param graphics table<string, unknown>
---@param images table<string, unknown>
---@param sequence table<string, unknown>?
---@param ticks integer
---@param frame table<string, unknown>
---@param scale number
---@param x number anchor native x
---@param y number anchor native y
---@param hideAfterEnd boolean?
local function drawSprite(graphics, images, sequence, ticks, frame, scale, x, y, hideAfterEnd)
  if type(sequence) ~= "table" or type(sequence.frames) ~= "table" or #sequence.frames == 0 then
    return
  end
  local record, total, once = frameAt(sequence, ticks)
  if hideAfterEnd == true and once and ticks >= total then
    return
  end
  drawRecord(graphics, images, record, frame, scale, x, y)
end

---@param manifest table<string, unknown>
---@param sequenceId integer
---@return table<string, unknown>?
local function mainSequence(manifest, sequenceId)
  local animations = manifest.animations
  local main = type(animations) == "table" and animations.main or nil
  return type(main) == "table" and main[sequenceId] or nil
end

---@param manifest table<string, unknown>
---@param bank integer
---@param sequenceId integer
---@return table<string, unknown>?
local function cursorSequence(manifest, bank, sequenceId)
  local animations = manifest.animations
  local cursor = type(animations) == "table" and animations.cursor or nil
  local byBank = type(cursor) == "table" and cursor[bank] or nil
  local sequence = type(byBank) == "table" and byBank[sequenceId] or nil
  return sequence or mainSequence(manifest, sequenceId)
end

-- Draws the wedge wipe cover for one pane at the given blackness
-- (0..16): the visible region is the wedge centred at x=128 whose
-- half-width per scanline is tan(angle) * y (ScreenFade_FillMulTan),
-- with the angle sweeping a quadrant over the fade steps. Black
-- paints outside the wedge on each native scanline.
---@param graphics table<string, unknown>
---@param frame table<string, unknown>
---@param blackness integer 0..16
local function drawWedge(graphics, frame, blackness)
  if type(blackness) ~= "number" or blackness <= 0 then
    return
  end
  if type(graphics.setColor) ~= "function" or type(graphics.rectangle) ~= "function" then
    return
  end
  graphics.setColor(0, 0, 0, 1)
  if blackness >= 16 then
    graphics.rectangle("fill", frame.x, frame.y, frame.width, frame.height)
    graphics.setColor(1, 1, 1, 1)
    return
  end
  local visible = 1 - blackness / 16
  local tangent = math.tan(visible * (math.pi / 2) * 0.999)
  local rowHeight = frame.height / 192
  for nativeY = 0, 191 do
    local halfWidth = math.min(128, tangent * nativeY)
    local physY = frame.y + nativeY * rowHeight
    local physLeft = frame.x + (128 - halfWidth) * (frame.width / 256)
    local physRight = frame.x + (128 + halfWidth) * (frame.width / 256)
    if physLeft > frame.x then
      graphics.rectangle("fill", frame.x, physY, physLeft - frame.x, rowHeight + 0.5)
    end
    if physRight < frame.x + frame.width then
      graphics.rectangle("fill", physRight, physY, frame.x + frame.width - physRight, rowHeight + 0.5)
    end
  end
  graphics.setColor(1, 1, 1, 1)
end

-- Draws one source brightness layer as a translucent cover over the
-- pane: brightness -8 covers half the light, -6 three eighths. The
-- cover draws between layers, never over the message layer.
---@param graphics table<string, unknown>
---@param frame table<string, unknown>
---@param brightness integer?
local function drawDim(graphics, frame, brightness)
  if type(brightness) ~= "number" or brightness >= 0 then
    return
  end
  if type(graphics.setColor) ~= "function" or type(graphics.rectangle) ~= "function" then
    return
  end
  local alpha = math.min(1, -brightness / 16)
  graphics.setColor(0, 0, 0, alpha)
  graphics.rectangle("fill", frame.x, frame.y, frame.width, frame.height)
  graphics.setColor(1, 1, 1, 1)
end

-- Draws the prepared continuation cursor on a waiting main message
-- window: the phase follows the wait age the controller publishes
-- at the cursor's own tick cadence, in the player's selected frame
-- style, at the manifest placement. Preparation owns the quads and
-- the pooled atlas borrow; paint only reads them.
---@param graphics table<string, unknown>
---@param assets table<string, unknown>
---@param inner table<string, unknown>
local function drawContinuationCursor(graphics, assets, inner)
  if inner.printerWaiting ~= true then
    return
  end
  local waitTicks = inner.printerWaitTicks
  assert(type(waitTicks) == "number" and waitTicks >= 0, "a waiting card game page carries its wait age")
  local cursor = assets.continuationCursor
  assert(type(cursor) == "table", "card game paint requires its prepared continuation cursor")
  local cycle = cursor.cycle
  local ticksPerPhase = cursor.framePrinterTicks
  assert(
    type(cycle) == "table" and #cycle > 0 and type(ticksPerPhase) == "number" and ticksPerPhase > 0,
    "card game paint requires the continuation cursor cycle and timing"
  )
  local style = type(inner.frameIndex) == "number" and inner.frameIndex or 0
  local phase = cycle[math.floor(waitTicks / ticksPerPhase) % #cycle + 1]
  local byStyle = cursor.quads
  local phases = type(byStyle) == "table" and byStyle[style] or nil
  local quad = type(phases) == "table" and phase ~= nil and phases[phase] or nil
  assert(quad ~= nil, "card game paint requires its continuation cursor quad")
  local placement = cursor.placement
  assert(
    type(placement) == "table" and type(placement.x) == "number" and type(placement.y) == "number",
    "card game paint requires the continuation cursor placement"
  )
  local images = assets.images
  local lease = type(images) == "table" and type(cursor.path) == "string" and images[cursor.path] or nil
  assert(
    type(lease) == "table" and type(lease.drawQuad) == "function",
    "card game paint requires its borrowed continuation cursor lease"
  )
  graphics.setColor(1, 1, 1, 1)
  lease:drawQuad(graphics, quad, placement.x, placement.y)
end

-- Paints the committed manifest over both native panes: the
-- information screen on the information pane, and the board screen,
-- card faces, memo marks, focus, and prompt on the board pane. Text and
-- digits ride the same placements through the borrowed renderers the
-- bundle carries. Pure paint: no state advances here.
---@param graphics table<string, unknown> host graphics namespace
---@param assets table<string, unknown> committed manifest, images, and prompt
---@param view table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function VoltorbFlipInterface.paint(graphics, assets, view, plan)
  local manifest = assets.manifest
  local images = assets.images
  if type(manifest) ~= "table" or type(images) ~= "table" then
    return
  end
  local panes = plan.panes or {}
  local infoPane, boardPane = nil, nil
  for _, pane in ipairs(panes) do
    if pane.id == VoltorbFlipInterface.INFORMATION_NATIVE.id then
      infoPane = pane
    elseif pane.id == VoltorbFlipInterface.CONTROLS_NATIVE.id then
      boardPane = pane
    end
  end
  -- A deliberately inactive plan (no placement could fit) is a valid
  -- committed layout result, not a malformed token: it paints
  -- nothing and admits no input. Only a plan that places panes must
  -- carry the genuine admitted token asserted below.
  if infoPane == nil and boardPane == nil then
    return
  end
  local screens = type(manifest.screens) == "table" and manifest.screens or {}
  local inner = type(view.view) == "table" and view.view or view
  -- The admitted plan the host published: paint emits its
  -- operations and hit admission reads the same token, so visible
  -- geometry and accepted input cannot disagree. A committed pane
  -- always carries its genuine plan; there is no paint-side
  -- composition fallback.
  local token = assert(
    type(plan.content) == "table" and plan.content.menuSurface or nil,
    "card game paint requires an admitted menu surface in its plan"
  ) --[[@as MenuSurface.Plan]]
  assert(MenuSurface.isPlan(token), "card game paint requires an admitted menu surface in its plan")
  -- One native coordinate boundary per pane through the shared
  -- logical surface: every draw below speaks native (0,0)-(256,192)
  -- coordinates under the pane's single published transform.
  local function nativePlacement(placement)
    local frame = placement.frame
    return {
      frame = frame,
      origin = placement.origin or frame,
      clipRect = placement.clipRect or frame,
      scale = placement.scale or frame.width / 256,
      logicalWidth = 256,
      logicalHeight = 192,
    }
  end
  local NATIVE_FRAME = { x = 0, y = 0, width = 256, height = 192 }
  if infoPane ~= nil then
    LogicalSurface.draw(graphics, nativePlacement(infoPane.placement), function()
      local frame = NATIVE_FRAME
      local scale = 1
      local role = type(inner.screenRole) == "string" and inner.screenRole or "coins"
      local screenRecord = assert(screens[role], "card game paint requires its information screen: " .. role)
      drawRecord(graphics, images, screenRecord, frame, scale, 0, 0)
      -- The wallet and payout counts ride the coins screen as five
      -- zero-padded 16x32 digits each: wallet at tile row 14, payout at
      -- tile row 19, both starting at tile column 21.
      if role == "coins" and type(manifest.coinDigits) == "table" then
        local function drawCount(value, tileY)
          if type(value) ~= "number" then
            return
          end
          for position = 0, 4 do
            local digit = math.floor(value / (10 ^ (4 - position))) % 10
            drawRecord(graphics, images, manifest.coinDigits[digit], frame, scale, (21 + 2 * position) * 8, tileY * 8)
          end
        end
        drawCount(inner.totalDisplay, 14)
        drawCount(inner.payoutDisplay, 19)
      end
      -- The information labels ride their source windows: the coin
      -- totals labels on the coins screen, each tutorial's own set on
      -- its screen. All are instant prints through their source fonts.
      local messages = type(manifest.messages) == "table" and manifest.messages or {}
      local subLabels = {
        coins = {
          { 4, 0, "text0", 0 },
          { 5, 1, "text0", 0 },
          { 6, 2, "text0", 4 },
          { 7, 3, "text0", 4 },
          { 8, 4, "text0", 0 },
          { 9, 5, "text0", 0 },
        },
        howToPlay = {
          { 10, 8, "text4", 0 },
          { 11, 11, "text0", 0 },
          { 12, 12, "text0", 0 },
          { 13, 13, "text0", 0 },
        },
        hint = { { 14, 9, "text0", 0 } },
        memoTutorial = {
          { 15, 6, "text4", 0 },
          { 16, 10, "text0", 0 },
        },
      }
      -- Persistent labels bind their own substitutions: slot 0 is
      -- the round's display level, never the transient bottom
      -- message's buffered face or payout.
      local labelBindings = { substitution0 = inner.levelDisplay }
      for _, label in ipairs(assert(subLabels[role], "card game paint requires its label set: " .. role)) do
        drawWindowText(
          assets,
          inner,
          WINDOW_TEMPLATES[label[1]],
          messages[label[2]],
          label[3],
          nil,
          label[4],
          labelBindings,
          nil,
          nil,
          nil,
          graphics
        )
      end
      if role == "memoTutorial" and type(inner.sprites) == "table" and type(inner.sprites.subSprites) == "table" then
        local subSequence
        if type(manifest.animations) == "table" and type(manifest.animations.sub) == "table" then
          subSequence = manifest.animations.sub[0]
        end
        for _, sprite in ipairs(inner.sprites.subSprites) do
          drawSprite(graphics, images, subSequence, sprite.ticks or 0, frame, scale, sprite.x, sprite.y, false)
        end
      end
      -- A tutorial transition wipes only this pane, at its peak
      -- exactly when the screen swap happens.
      drawWedge(graphics, frame, type(inner.subBrightness) == "number" and inner.subBrightness or 0)
    end)
  end
  if boardPane ~= nil then
    LogicalSurface.draw(graphics, nativePlacement(boardPane.placement), function()
      local frame = NATIVE_FRAME
      local scale = 1
      drawRecord(graphics, images, screens.board, frame, scale, 0, 0)
      local cards = type(inner.cards) == "table" and inner.cards or {}
      local cardManifest = type(manifest.cards) == "table" and manifest.cards or {}
      local shared = type(cardManifest.shared) == "table" and cardManifest.shared or {}
      local faces = type(cardManifest.faces) == "table" and cardManifest.faces or {}
      local memoManifest = type(manifest.memo) == "table" and manifest.memo or {}
      -- Cards paint through their admitted controls: each card op
      -- carries the control's rectangle, and the art anchors there
      -- under the op's exact clip. Sprite ops on the side/flag/exit
      -- plates register their control as anchors for the sprite and
      -- label paint below, so relocated plates move their visuals
      -- and omitted plates hide them.
      local anchors = {}
      -- Memo marks ride the layer above the board backdrop: the
      -- selector dim covers BG0 alone, so marks collect during the
      -- card pass and paint after that dim.
      local memoMarks = {}
      ---@param op table<string, unknown>
      ---@param draw fun()
      local function withOpClip(op, draw)
        if op.clip ~= nil then
          LogicalSurface.clip(graphics, op.clip, draw)
        else
          draw()
        end
      end
      ---@param op table<string, unknown>
      local function drawCardOp(op)
        if op.name == "sprite" then
          local value = assert(op.value, "a sprite paint op carries its plate") --[[@as table<string, unknown>]]
          local key = value.role == "flag" and "flag:" .. tostring(value.index) or tostring(value.role)
          anchors[key] = op
          return
        end
        if op.name ~= "card" then
          return
        end
        local opValue = assert(op.value, "a card paint op carries its card") --[[@as table<string, unknown>]]
        local cardId = opValue.cardId --[[@as integer]]
        anchors["card:" .. cardId] = op
        local card = cards[cardId + 1]
        if type(card) ~= "table" then
          return
        end
        local opRect = assert(op.rect, "a card paint op carries its admitted rect") --[[@as table<string, unknown>]]
        local x, y = opRect.x, opRect.y
        withOpClip(op, function()
          local art = card.art
          if art == "backAngle" then
            drawRecord(graphics, images, shared.backAngle, frame, scale, x, y)
          elseif art == "edge" then
            drawRecord(graphics, images, shared.edge, frame, scale, x, y)
          elseif art == "faceAngle" and type(card.face) == "number" and faces[card.face] ~= nil then
            drawRecord(graphics, images, faces[card.face].angle, frame, scale, x, y)
          elseif art == "front" and type(card.face) == "number" and faces[card.face] ~= nil then
            drawRecord(graphics, images, faces[card.face].front, frame, scale, x, y)
          elseif art ~= "front" then
            drawRecord(graphics, images, shared.back, frame, scale, x, y)
          end
          if type(card.memo) == "table" and inner.exiting ~= true then
            local flags = { "voltorb", "one", "two", "three" }
            local offsets = { { 0, 0 }, { 16, 0 }, { 0, 16 }, { 16, 16 } }
            for index, flag in ipairs(flags) do
              if card.memo[flag] == true then
                memoMarks[#memoMarks + 1] = {
                  record = memoManifest[flag],
                  x = x + offsets[index][1],
                  y = y + offsets[index][2],
                  clip = op.clip,
                }
              end
            end
          end
        end)
      end
      MenuSurface.emit(token, "board", { custom = drawCardOp })
      -- The memo selector dims the board backdrop alone; memo marks,
      -- hints, sprites, and text stay lit. The board labels ride
      -- the text layer.
      drawDim(graphics, frame, inner.dimBG0)
      for _, mark in ipairs(memoMarks) do
        if mark.clip ~= nil then
          LogicalSurface.clip(graphics, mark.clip, function()
            drawRecord(graphics, images, mark.record, frame, scale, mark.x, mark.y)
          end)
        else
          drawRecord(graphics, images, mark.record, frame, scale, mark.x, mark.y)
        end
      end
      local messages = type(manifest.messages) == "table" and manifest.messages or {}
      -- The memo/quit button labels ride their side plates: each
      -- label window translates whole with its admitted plate (the
      -- plate's native origin is the translation baseline), under
      -- the plate's exact clip like its sprite, and a plate the
      -- plan omits hides its label. Translation never changes the
      -- label's text capacity; only a window-internal inset does.
      local function sideLabel(template, messageId, plateId, nativeX, nativeY)
        local plate = anchors[plateId]
        if plate == nil then
          return
        end
        local rect = assert(plate.rect, "a side plate op carries its admitted rect") --[[@as table<string, unknown>]]
        withOpClip(plate, function()
          drawWindowText(
            assets,
            inner,
            template,
            messages[messageId],
            "text4",
            nil,
            0,
            nil,
            0,
            rect.x - nativeX,
            rect.y - nativeY,
            graphics
          )
        end)
      end
      -- The hint totals ride the board screen outside the card grid: two
      -- points digits and one voltorb digit per row and column, at the
      -- source tile anchors. They draw whenever the view carries hint
      -- totals, including the zeroed totals printed at creation (the
      -- entry wallet-full gate shows them before any round exists).
      local hint = type(manifest.hint) == "table" and manifest.hint or {}
      local pointsDigits = type(hint.pointsDigits) == "table" and hint.pointsDigits or {}
      local voltorbDigits = type(hint.voltorbDigits) == "table" and hint.voltorbDigits or {}
      if type(inner.rows) == "table" or type(inner.cols) == "table" then
        local function drawPoints(value, tileX, tileY)
          if type(value) ~= "number" then
            return
          end
          drawRecord(graphics, images, pointsDigits[math.floor(value / 10)], frame, scale, tileX * 8, tileY * 8)
          drawRecord(graphics, images, pointsDigits[value % 10], frame, scale, (tileX + 1) * 8, tileY * 8)
        end
        local function drawVoltorbs(value, tileX, tileY)
          if type(value) == "number" then
            drawRecord(graphics, images, voltorbDigits[value], frame, scale, tileX * 8, tileY * 8)
          end
        end
        if type(inner.rows) == "table" then
          for row = 0, 4 do
            local info = inner.rows[row + 1]
            if type(info) == "table" then
              drawPoints(info.points, 22, 1 + 4 * row)
              drawVoltorbs(info.voltorbs, 23, 2 + 4 * row)
            end
          end
        end
        if type(inner.cols) == "table" then
          for col = 0, 4 do
            local info = inner.cols[col + 1]
            if type(info) == "table" then
              drawPoints(info.points, 2 + 4 * col, 21)
              drawVoltorbs(info.voltorbs, 3 + 4 * col, 22)
            end
          end
        end
      end
      -- Manifest sprites in source priority order: the memo panel, its
      -- flag faces and exit, the side icons, the flip effect, then the
      -- cursors on top. Every clock arrives from the controller view.
      local sprites = type(inner.sprites) == "table" and inner.sprites or {}
      -- The panel stays drawn on its final open frame after the opening
      -- sequence finishes and hides only once the closing sequence has;
      -- flag faces and the exit stand only once the panel has settled.
      local panelSettled = true
      if type(sprites.panel) == "table" then
        local panelSequence = mainSequence(manifest, sprites.panel.seq)
        if sprites.panel.seq == 20 and panelSequence ~= nil then
          local _, total = frameAt(panelSequence, sprites.panel.ticks or 0)
          panelSettled = (sprites.panel.ticks or 0) >= total
        end
        drawSprite(
          graphics,
          images,
          panelSequence,
          sprites.panel.ticks or 0,
          frame,
          scale,
          sprites.panel.x,
          sprites.panel.y,
          sprites.panel.seq == 21
        )
      end
      -- Control-associated sprites anchor to their admitted paint
      -- ops through the semantic target the controller projects on
      -- every such sprite: a sprite whose target control the plan
      -- omits does not draw at all, and a relocated control moves
      -- its sprite (and its clip). The memo panel above is the one
      -- independent source sprite and keeps its native anchor.
      ---@param sprite table<string, unknown>
      ---@param centered boolean
      ---@param offsetX number
      ---@param offsetY number
      ---@return number?, number?, table<string, unknown>?
      local function spriteAnchor(sprite, centered, offsetX, offsetY)
        local target = assert(sprite.target, "a control-associated sprite names its target") --[[@as string]]
        local op = anchors[target]
        if op == nil then
          return nil, nil, nil
        end
        local rect = assert(op.rect, "an anchored sprite op carries its admitted rect") --[[@as table<string, unknown>]]
        if centered then
          return rect.x + rect.width / 2 + offsetX, rect.y + rect.height / 2 + offsetY, op
        end
        return rect.x + offsetX, rect.y + offsetY, op
      end
      ---@param sprite table<string, unknown>
      ---@param sequence table<string, unknown>?
      ---@param centered boolean
      ---@param offsetX number
      ---@param offsetY number
      ---@param hideAfterEnd boolean?
      local function drawAnchoredSprite(sprite, sequence, centered, offsetX, offsetY, hideAfterEnd)
        local x, y, op = spriteAnchor(sprite, centered, offsetX, offsetY)
        if x == nil or y == nil or op == nil then
          return
        end
        withOpClip(op, function()
          drawSprite(graphics, images, sequence, sprite.ticks or 0, frame, scale, x, y, hideAfterEnd)
        end)
      end
      if panelSettled and type(sprites.flags) == "table" then
        for _, flag in ipairs(sprites.flags) do
          drawAnchoredSprite(flag, mainSequence(manifest, flag.seq), false, 0, 0, false)
        end
      end
      if panelSettled and type(sprites.exitSprite) == "table" then
        drawAnchoredSprite(sprites.exitSprite, mainSequence(manifest, sprites.exitSprite.seq), false, 0, 0, false)
      end
      if type(sprites.memoIcon) == "table" then
        drawAnchoredSprite(sprites.memoIcon, mainSequence(manifest, sprites.memoIcon.seq), true, 0, 0, false)
      end
      if type(sprites.quitIcon) == "table" then
        drawAnchoredSprite(sprites.quitIcon, mainSequence(manifest, sprites.quitIcon.seq), true, 0, 0, false)
      end
      -- The button labels are BG text over the OBJ button plates; paint
      -- them after the plates so the opaque plate art never hides them.
      sideLabel(WINDOW_TEMPLATES[2], inner.memoOpen == true and 7 or 6, "memoSide", 192, 8)
      sideLabel(WINDOW_TEMPLATES[3], 8, "quitSide", 192, 160)
      if type(sprites.flipEffect) == "table" then
        local effect = sprites.flipEffect
        local effectSequence = mainSequence(manifest, effect.seq)
        if spriteAnchor(effect, false, 12, 12) ~= nil then
          drawAnchoredSprite(effect, effectSequence, false, 12, 12, false)
        elseif type(effect.x) == "number" and type(effect.y) == "number" then
          -- The effect sprite is never cleared by the source, so it
          -- outlives the board controls that anchor it (reveal,
          -- clear, and menu phases): fall back to its native anchor.
          drawSprite(graphics, images, effectSequence, effect.ticks or 0, frame, scale, effect.x, effect.y, false)
        end
      end
      if type(sprites.cursor) == "table" then
        local cursor = sprites.cursor
        local centered = cursor.target == "memoSide" or cursor.target == "quitSide"
        drawAnchoredSprite(cursor, cursorSequence(manifest, cursor.bank, cursor.seq), centered, 0, 0, false)
      end
      -- The selector cursor appears once the selector is effective
      -- (its draw flag sets at the memo-buttons setup, not the press).
      if type(sprites.memoCursor) == "table" then
        local memoCursor = sprites.memoCursor
        drawAnchoredSprite(memoCursor, cursorSequence(manifest, memoCursor.bank, memoCursor.seq), false, 0, 0, false)
      end
      -- The menu and confirm dim covers every board layer except the
      -- message layer, which draws over it.
      drawDim(graphics, frame, inner.dimMain)
      local messageId = inner.messageId
      if type(messageId) == "number" and messages[messageId] ~= nil then
        if messageId >= 29 and messageId <= 32 then
          drawWindowText(
            assets,
            inner,
            WINDOW_TEMPLATES[1],
            messages[messageId],
            "text1",
            nil,
            0,
            nil,
            nil,
            nil,
            nil,
            graphics
          )
        elseif messageId >= 14 then
          drawWindowText(
            assets,
            inner,
            WINDOW_TEMPLATES[0],
            messages[messageId],
            "text1",
            inner.printerRevealed,
            0,
            nil,
            nil,
            nil,
            nil,
            graphics
          )
          drawContinuationCursor(graphics, assets, inner)
        end
      end
      ---@param op table<string, unknown>
      local function drawListOp(op)
        if op.name == "listRow" then
          withOpClip(op, function()
            drawListRow(graphics, assets, inner, op)
          end)
        end
      end
      MenuSurface.emit(token, "list", { custom = drawListOp })
      if type(inner.prompt) == "table" and inner.prompt.active == true then
        assert(
          type(assets.prompt) == "table" and type(assets.prompt.draw) == "function",
          "an active quit prompt requires its prepared renderer"
        )
        -- The prompt paints in native board coordinates inside this
        -- pane's one logical-surface transform, the same placement the
        -- pointer inversion uses.
        assets.prompt:draw(inner.prompt)
      end
    end)
  end
  -- The application-owned entry/exit brightness cover paints last,
  -- over both native panes, distinct from the field's retained fade
  -- underneath (which the field draws before this application).
  local brightness = type(view.brightness) == "number" and view.brightness or inner.brightness
  if type(brightness) == "number" and brightness > 0 then
    for _, pane in ipairs(panes) do
      drawWedge(graphics, pane.placement.frame, brightness)
    end
  end
end

return VoltorbFlipInterface
