-- The Unown Report book surface: the two-pane presentation plan
-- (SUB carries the left book page, MAIN the right page and every
-- touch control), its MenuSurface controls at the retail hitboxes,
-- and the native renderer over prepared borrows. The left page is
-- the SUB pane and the right page the MAIN pane exactly as the
-- retail display selection lays the spread out; wide displays
-- place SUB left and MAIN right, tall/nativeLike stack SUB above
-- MAIN. Draw and pointer inverse share the identical plan. The
-- entry and exit brightness fades paint as black overlays, and a
-- page turn paints the retail vertical line shutters: MAIN closes
-- upward and reopens downward, SUB closes downward and reopens
-- upward. Renderer draws only already-prepared borrows: no
-- acquisition or allocation happens in paint.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class UnownReportSurface
local UnownReportSurface = {}

UnownReportSurface.MAIN_NATIVE = { id = "main", width = 256, height = 192 }
UnownReportSurface.SUB_NATIVE = { id = "sub", width = 256, height = 192 }
UnownReportSurface.INPUT_KEY = "unown-report"
UnownReportSurface.INACTIVE_INPUT_KEY = "unown-report-inactive"

local LAYER = "controls"

-- Native geometry from the retail task (window tiles are 8px):
-- previous arrow hitbox x220..243 y16..36, next x220..243
-- y120..140, close (book) x192..255 y160..191 -- the retail touch
-- helper reads the close hitbox's right byte 0 as the pane edge.
-- Text windows: title tile (25,21) 6x2, left page tile (2,3) 24x20,
-- right page tile (2,1) 24x20, footer tile (28,9) 3x2.
UnownReportSurface.PREV_RECT = { x = 220, y = 16, width = 24, height = 21 }
UnownReportSurface.NEXT_RECT = { x = 220, y = 120, width = 24, height = 21 }
UnownReportSurface.CLOSE_RECT = { x = 192, y = 160, width = 64, height = 32 }
UnownReportSurface.BOOK_ANCHOR = { x = 224, y = 176 }
UnownReportSurface.PREV_ANCHOR = { x = 236, y = 28 }
UnownReportSurface.NEXT_ANCHOR = { x = 236, y = 132 }
UnownReportSurface.ICON_X = 40
UnownReportSurface.LEFT_WINDOW = { x = 16, y = 24 }
UnownReportSurface.RIGHT_WINDOW = { x = 16, y = 8 }
UnownReportSurface.TITLE_WINDOW = { x = 200, y = 168, width = 48 }
UnownReportSurface.FOOTER_WINDOW = { x = 224, y = 72 }

---@param view table<string, unknown> report view
---@return table<string, string[]> stage kind allowlist
function UnownReportSurface.stageKinds(view)
  if view.phase == "input" then
    return { "previous", "next", "close", "boundary" }
  end
  return {}
end

-- Builds the MAIN-pane control surface for the input stage: the
-- three retail hitboxes. A boundary arrow (previous on the cover,
-- next on the last spread) still declares its hitbox under the
-- boundary command so the touch counts as consumed exactly as the
-- retail task marks it, without turning a page. Every other stage
-- admits no controls.
---@param view table<string, unknown> report view
---@param commands table<string, unknown> the screen's one executable command binding
---@return MenuSurface.Plan
function UnownReportSurface.buildSurface(view, commands)
  local controls = {}
  if view.phase == "input" then
    local page = assert(view.page, "report surfaces read the displayed spread")
    local total = assert(view.total, "report surfaces read the spread count")
    local previousKind = page > 0 and total > 1 and "previous" or "boundary"
    local nextKind = page < total - 1 and "next" or "boundary"
    controls[#controls + 1] = MenuSurface.control({
      id = "previous",
      layer = LAYER,
      gesture = "activateOnDown",
      rect = UnownReportSurface.PREV_RECT,
      hitRect = UnownReportSurface.PREV_RECT,
      action = { kind = previousKind },
      children = MenuSurface.list({}),
    })
    controls[#controls + 1] = MenuSurface.control({
      id = "next",
      layer = LAYER,
      gesture = "activateOnDown",
      rect = UnownReportSurface.NEXT_RECT,
      hitRect = UnownReportSurface.NEXT_RECT,
      action = { kind = nextKind },
      children = MenuSurface.list({}),
    })
    controls[#controls + 1] = MenuSurface.control({
      id = "close",
      layer = LAYER,
      gesture = "activateOnDown",
      rect = UnownReportSurface.CLOSE_RECT,
      hitRect = UnownReportSurface.CLOSE_RECT,
      action = { kind = "close" },
      children = MenuSurface.list({}),
    })
  end
  local subset = {}
  for _, kind in ipairs(UnownReportSurface.stageKinds(view)) do
    subset[kind] = assert(commands[kind], "report command binding needs its " .. kind .. " definition")
  end
  return MenuSurface.build({ LAYER }, MenuSurface.group({ children = MenuSurface.list(controls) }), {
    commands = subset,
  })
end

---@param inputKey string
---@return table<string, unknown> inactive plan: no panes, dismissal still deliverable
local function inactivePlan(inputKey)
  return {
    panes = {},
    frames = {},
    content = {},
    inputKey = inputKey,
    render = UnownReportSurface.render,
    mapInput = UnownReportSurface.mapInput,
  }
end

---@param geometry table<string, unknown>
---@param inputKey string
---@param view table<string, unknown> committed screen status
---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, unknown>
local function pairPlan(geometry, inputKey, view, commands)
  local main = assert(geometry.placements[UnownReportSurface.MAIN_NATIVE.id], "a pair places main")
  local sub = assert(geometry.placements[UnownReportSurface.SUB_NATIVE.id], "a pair places sub")
  local reportView = assert(view.view, "report plans resolve from the report view")
  return {
    panes = {
      { id = UnownReportSurface.MAIN_NATIVE.id, placement = main, interactive = true },
      { id = UnownReportSurface.SUB_NATIVE.id, placement = sub, interactive = false },
    },
    frames = geometry.frames or {},
    content = { menuSurface = UnownReportSurface.buildSurface(reportView, commands) },
    inputKey = inputKey,
    render = UnownReportSurface.render,
    mapInput = UnownReportSurface.mapInput,
  }
end

---@param context table<string, unknown>
---@param horizontal boolean
---@param inputKey string
---@param view table<string, unknown> committed screen status
---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, unknown>
local function fractionalPair(context, horizontal, inputKey, view, commands)
  local primary = assert(context.primary, "fractional pair resolution requires its primary surface")
  local usable = ApplicationLayout.usableBounds(primary.surface)
  if usable == nil then
    return inactivePlan(inputKey)
  end
  local envelopeWidth = horizontal and 512 or 256
  local envelopeHeight = horizontal and 192 or 384
  local scale = math.min(usable.width / envelopeWidth, usable.height / envelopeHeight)
  assert(scale > 0, "fractional pair resolution requires drawable space")
  local originX = usable.x + (usable.width - envelopeWidth * scale) / 2
  local originY = usable.y + (usable.height - envelopeHeight * scale) / 2
  local function placement(rect)
    return {
      frame = {
        x = originX + rect.x * scale,
        y = originY + rect.y * scale,
        width = rect.width * scale,
        height = rect.height * scale,
      },
      origin = { x = originX + rect.x * scale, y = originY + rect.y * scale },
      scale = scale,
      logicalWidth = rect.width,
      logicalHeight = rect.height,
    }
  end
  local subRect = { x = 0, y = 0, width = 256, height = 192 }
  local mainRect
  if horizontal then
    mainRect = { x = 256, y = 0, width = 256, height = 192 }
  else
    mainRect = { x = 0, y = 192, width = 256, height = 192 }
  end
  return pairPlan({
    placements = {
      [UnownReportSurface.MAIN_NATIVE.id] = placement(mainRect),
      [UnownReportSurface.SUB_NATIVE.id] = placement(subRect),
    },
    frames = {},
  }, inputKey, view, commands)
end

---@param view table<string, unknown> committed screen status
---@return string input key
local function inputKeyFor(view)
  if view.preparing == true then
    return UnownReportSurface.INACTIVE_INPUT_KEY
  end
  return UnownReportSurface.INPUT_KEY
end

---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>>
function UnownReportSurface.defaults(commands)
  assert(type(commands) == "table", "the report interface binds its command set")

  local function dualDisplay(context, view)
    local geometry =
      ApplicationLayout.nativeDual(context, UnownReportSurface.SUB_NATIVE, UnownReportSurface.MAIN_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[UnownReportSurface.MAIN_NATIVE.id] == nil
    then
      return inactivePlan(inputKeyFor(view))
    end
    return pairPlan(geometry, inputKeyFor(view), view, commands)
  end

  local function wide(context, view)
    local geometry =
      ApplicationLayout.sideBySide(context, UnownReportSurface.SUB_NATIVE, UnownReportSurface.MAIN_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[UnownReportSurface.MAIN_NATIVE.id] == nil
    then
      return fractionalPair(context, true, inputKeyFor(view), view, commands)
    end
    return pairPlan(geometry, inputKeyFor(view), view, commands)
  end

  local function tall(context, view)
    local geometry = ApplicationLayout.stacked(context, UnownReportSurface.SUB_NATIVE, UnownReportSurface.MAIN_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[UnownReportSurface.MAIN_NATIVE.id] == nil
    then
      return fractionalPair(context, false, inputKeyFor(view), view, commands)
    end
    return pairPlan(geometry, inputKeyFor(view), view, commands)
  end

  return { dualDisplay = dualDisplay, nativeLike = tall, wide = wide, tall = tall }
end

-- Draws the committed whole bundle through the identical placements
-- the pointer inverse uses.
---@param resources table<string, unknown> host graphics plus prepared images
---@param view table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function UnownReportSurface.render(resources, view, plan)
  local graphics = assert(resources.graphics, "report rendering requires its host graphics namespace")
  local assets = view.assets
  local renderer = type(assets) == "table" and assets.renderer or nil
  assert(
    type(renderer) == "table" and type(renderer.drawPair) == "function",
    "report rendering requires its committed renderer port"
  )
  renderer:drawPair(graphics, view, plan)
end

-- Maps one session-inverted pointer event into native MAIN-pane
-- coordinates; the session already selected the interactive pane and
-- inverted host units exactly once.
---@param event table<string, unknown> session-inverted logical input
---@return table<string, unknown>? logical touch event, or nil when consumed
function UnownReportSurface.mapInput(event, _, _)
  if event.outside == true then
    return nil
  end
  if event.paneId ~= UnownReportSurface.MAIN_NATIVE.id then
    return nil
  end
  if type(event.x) ~= "number" or type(event.y) ~= "number" then
    return nil
  end
  local x, y = event.x, event.y
  if event.type == "pointer_down" then
    return { type = "touch", phase = "down", x = x, y = y, pane = "main", pointerId = event.pointerId }
  elseif event.type == "pointer_move" then
    return { type = "touch", phase = "move", x = x, y = y, pane = "main", pointerId = event.pointerId }
  elseif event.type == "pointer_up" then
    return { type = "touch", phase = "up", x = x, y = y, pane = "main", pointerId = event.pointerId }
  end
  return nil
end

-- Splices one compiled message's substitution tokens with the glyph
-- codes of the given display strings, in source order -- the same
-- expansion the retail message-format placeholder pass performs.
-- The template and bindings stay owned by callers.
---@param tokens table<string, unknown> compiled message tokens
---@param values string[] substitution display strings in slot order
---@param fontDef table<string, unknown> the printing font's definition
---@return table<string, unknown> expanded token line
function UnownReportSurface.formatTemplate(tokens, values, fontDef)
  assert(type(tokens) == "table", "report templates carry their tokens")
  assert(type(values) == "table", "report templates need their display values")
  local charmap = assert(fontDef.charmap, "report templates resolve glyphs through the printing font")
  local slot = 0
  local expanded = {}
  for _, token in ipairs(tokens) do
    if token.kind == "substitution" then
      slot = slot + 1
      local value = assert(values[slot], "report template substitution " .. slot .. " has a display value")
      for char in Utf8Glyphs.iter(value) do
        expanded[#expanded + 1] = { kind = "glyph", code = charmap[char] or 0 }
      end
    else
      expanded[#expanded + 1] = token
    end
  end
  return expanded
end

-- Glyph tokens for one plain display string (the signed cover name)
-- through the printing font's charmap.
---@param text string
---@param fontDef table<string, unknown>
---@return table<string, unknown> token line
function UnownReportSurface.glyphTokens(text, fontDef)
  assert(type(text) == "string", "report glyph lines carry their text")
  local charmap = assert(fontDef.charmap, "report glyph lines resolve through the printing font")
  local tokens = {}
  for char in Utf8Glyphs.iter(text) do
    tokens[#tokens + 1] = { kind = "glyph", code = charmap[char] or 0 }
  end
  return tokens
end

---@class UnownReportSurface.Renderer
---@field private _manifest table<string, unknown> borrowed semantic manifest
---@field private _prepared table<string, unknown> prepared records by image path
---@field private _texts table<string, unknown> prepared positioned lines by role
---@field private _clips table<string, unknown> prepared MenuVisual clips by group and sequence
---@field private _text0 table<string, unknown> borrowed Font0 renderer
---@field private _text3 table<string, unknown> borrowed Font3 renderer
---@field private _text4 table<string, unknown> borrowed Font4 renderer
---@field private _bodyPalette table<string, unknown> FontPal1 body palette triple from the manifest text colors
---@field private _inscriptionPalette table<string, unknown> FontPal1 inscription palette triple from the manifest text colors
---@field private _titlePalette table<string, unknown> FontPal1 title palette triple from the manifest text colors
---@field private _footerPalette table<string, unknown> FontPal1 footer palette triple from the manifest text colors
---@field private _released boolean
local Renderer = {}
Renderer.__index = Renderer

-- One manifest FontPal1 text-color triple as a draw palette:
-- every Report window resolves its slots against the loaded
-- member-8 palette (never the generic font palette), with the
-- retail transparent index 0 as background.
---@param colors table<string, unknown> { foreground, shadow, background } semantic colors
---@return table<string, unknown> palette triple
local function paletteTriple(colors)
  local function copy(color)
    assert(type(color) == "table", "report text colors carry their components")
    return {
      r = assert(color.r, "report text colors carry red"),
      g = assert(color.g, "report text colors carry green"),
      b = assert(color.b, "report text colors carry blue"),
    }
  end
  local background = copy(assert(colors.background, "report text colors carry their background"))
  background.a = 0
  return {
    foreground = copy(assert(colors.foreground, "report text colors carry their foreground")),
    shadow = copy(assert(colors.shadow, "report text colors carry their shadow")),
    background = background,
  }
end

---@param opts table<string, unknown> { manifest, prepared, texts, clips, text0, text3, text4 }
---@return UnownReportSurface.Renderer
local function newRenderer(opts)
  assert(type(opts) == "table", "report renderer requires its options")
  assert(type(opts.manifest) == "table", "report renderer borrows its manifest")
  assert(type(opts.prepared) == "table", "report renderer borrows its prepared records")
  assert(type(opts.texts) == "table", "report renderer borrows its prepared positioned lines")
  assert(type(opts.clips) == "table", "report renderer borrows its prepared clips")
  assert(type(opts.text0) == "table", "report renderer borrows its Font0 renderer")
  assert(type(opts.text3) == "table", "report renderer borrows its Font3 renderer")
  assert(type(opts.text4) == "table", "report renderer borrows its Font4 renderer")
  local textColors = assert(opts.manifest.textColors, "report renderer borrows its FontPal1 text colors")
  assert(type(textColors) == "table", "report text colors are a record")
  for _, role in ipairs({ "body", "inscription", "title", "footer" }) do
    assert(type(textColors[role]) == "table", "the manifest publishes the " .. role .. " text colors")
  end
  return setmetatable({
    _manifest = opts.manifest,
    _prepared = opts.prepared,
    _texts = opts.texts,
    _clips = opts.clips,
    _text0 = opts.text0,
    _text3 = opts.text3,
    _text4 = opts.text4,
    _bodyPalette = paletteTriple(textColors.body),
    _inscriptionPalette = paletteTriple(textColors.inscription),
    _titlePalette = paletteTriple(textColors.title),
    _footerPalette = paletteTriple(textColors.footer),
    _released = false,
  }, Renderer)
end

---@param self UnownReportSurface.Renderer
---@param graphics love.graphics
---@param record table<string, unknown> prepared background record
---@param x number
---@param y number
function Renderer:_drawPrepared(graphics, record, x, y)
  local prepared = assert(self._prepared[record.image], "the renderer prepared every manifest image")
  PreparedMenuVisual.drawPrepared(graphics, prepared, { x = x, y = y })
end

-- Draws one sprite clip frame at its retail anchor, sampled from
-- the prepared clip at the elapsed ticks since the screen selected
-- its sequence: playback policy, direction, and loop start ride the
-- prepared clip, and the frame's origin rides the anchor once.
---@param self UnownReportSurface.Renderer
---@param graphics love.graphics
---@param clip table<string, unknown> prepared MenuVisual clip
---@param anchorX number
---@param anchorY number
---@param elapsed integer ticks since the sequence was selected
function Renderer:_drawClip(graphics, clip, anchorX, anchorY, elapsed)
  local visual = MenuVisual.sample(clip, elapsed)
  local prepared = self._prepared[visual.image]
  assert(prepared ~= nil, "the renderer prepared every clip frame")
  PreparedMenuVisual.drawPrepared(graphics, prepared, {
    x = anchorX + visual.offsetX,
    y = anchorY + visual.offsetY,
  })
end

---@param self UnownReportSurface.Renderer
---@param graphics love.graphics
---@param formId integer
---@param anchorX number
---@param anchorY number
function Renderer:_drawIcon(graphics, formId, anchorX, anchorY)
  local record = assert(self._manifest.icons[formId], "report icons publish every form")
  local prepared = assert(self._prepared[record.image], "the renderer prepared every form icon")
  PreparedMenuVisual.drawPrepared(graphics, prepared, {
    x = anchorX + (record.offsetX or 0),
    y = anchorY + (record.offsetY or 0),
  })
end

-- Draws prepared window-local positioned lines through one font and
-- palette at a window origin: each line's own x/y (alignment, cursor
-- pins, and authored breaks already resolved at preparation) ride
-- the origin exactly once.
---@param self UnownReportSurface.Renderer
---@param lines table<string, unknown>[] prepared positioned lines
---@param text table<string, unknown> borrowed font renderer
---@param palette table<string, unknown> palette triple
---@param originX number window origin x on the pane
---@param originY number window origin y on the pane
---@param extraY number? additional row offset inside the window
function Renderer:_drawLines(lines, text, palette, originX, originY, extraY)
  local lift = extraY or 0
  for _, line in ipairs(lines) do
    text:drawLineWithPalette(line.tokens, originX + line.x, originY + line.y + lift, palette)
  end
end

---@param self UnownReportSurface.Renderer
---@param graphics love.graphics
---@param status table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function Renderer:drawPair(graphics, status, plan)
  assert(not self._released, "a released report renderer draws nothing")
  local view = assert(status.view, "the report renderer reads the report view")
  local manifest = self._manifest
  local backgrounds = assert(manifest.backgrounds, "the report manifest carries its panes")
  local texts = self._texts
  local descriptor = assert(view.descriptor, "the report view carries its spread")
  local kind = assert(descriptor.kind, "report spreads carry their kind")
  local page = assert(view.page, "the report view carries its spread index")
  local overlayRole = kind == "cover" and "Cover" or kind == "forms" and "Forms" or "Info"
  local bodyPalette = self._bodyPalette

  local function drawTextSide(paneId)
    if paneId == "sub" then
      local origin = UnownReportSurface.LEFT_WINDOW
      if kind == "cover" then
        self:_drawLines(texts.coverGreeting, self._text0, bodyPalette, origin.x, origin.y)
        self:_drawLines(texts.coverName, self._text0, bodyPalette, origin.x, origin.y)
      elseif kind == "forms" then
        for _, row in ipairs(assert(descriptor.rows, "form spreads carry their rows")) do
          if row.side == "left" then
            self:_drawLines(
              assert(texts.formNames[row.messageId], "form names publish"),
              self._text0,
              bodyPalette,
              origin.x,
              origin.y,
              24 * row.row
            )
          end
        end
      else
        local left = assert(descriptor.left, "research spreads carry their left side")
        if left.unlocked then
          for offset = 0, left.count - 1 do
            local entry = assert(texts.info[left.firstMessage + offset], "research text publishes")
            if entry.font3 then
              self:_drawLines(entry.lines, self._text3, self._inscriptionPalette, origin.x, origin.y)
            else
              self:_drawLines(entry.lines, self._text0, bodyPalette, origin.x, origin.y)
            end
          end
        end
      end
    else
      local origin = UnownReportSurface.RIGHT_WINDOW
      if kind == "cover" then
        self:_drawLines(texts.coverCountLabel, self._text0, bodyPalette, origin.x, origin.y)
        self:_drawLines(texts.coverCount, self._text0, bodyPalette, origin.x, origin.y)
      elseif kind == "forms" then
        for _, row in ipairs(assert(descriptor.rows, "form spreads carry their rows")) do
          if row.side == "right" then
            self:_drawLines(
              assert(texts.formNames[row.messageId], "form names publish"),
              self._text0,
              bodyPalette,
              origin.x,
              origin.y,
              24 * row.row
            )
          end
        end
      else
        local right = assert(descriptor.right, "research spreads carry their right side")
        if right.unlocked then
          for offset = 0, right.count - 1 do
            local entry = assert(texts.info[right.firstMessage + offset], "research text publishes")
            self:_drawLines(entry.lines, self._text0, bodyPalette, origin.x, origin.y)
          end
        end
      end
      -- Title and footer ride the MAIN pane on every spread.
      self:_drawLines(
        texts.title,
        self._text4,
        self._titlePalette,
        UnownReportSurface.TITLE_WINDOW.x,
        UnownReportSurface.TITLE_WINDOW.y
      )
      self:_drawLines(
        assert(texts.footerByPage[page], "the page footer publishes"),
        self._text0,
        self._footerPalette,
        UnownReportSurface.FOOTER_WINDOW.x,
        UnownReportSurface.FOOTER_WINDOW.y
      )
    end
  end

  local function drawIcons(paneId)
    if kind ~= "forms" then
      return
    end
    for _, row in ipairs(assert(descriptor.rows, "form spreads carry their rows")) do
      if paneId == "sub" and row.side == "left" then
        self:_drawIcon(graphics, row.formId, UnownReportSurface.ICON_X, 29 + 24 * row.row)
      elseif paneId == "main" and row.side == "right" then
        self:_drawIcon(graphics, row.formId, UnownReportSurface.ICON_X, 13 + 24 * row.row)
      end
    end
  end

  -- Coverage is phase-driven, never raw progress: turn-out covers
  -- 0..1 as its ticks run, and the spread swap lands under completed
  -- coverage, so turn-in begins fully covered and reveals 1..0. The
  -- first turn-in frame is therefore still black, never the bare new
  -- spread the retail fade-in draw holds under its completed fade.
  local function drawMask(paneId, phase)
    local ticks = view.turnTicks or 0
    local progress = math.min(1, math.max(0, ticks / 6))
    local coverage = phase == "turnOut" and progress or 1 - progress
    if coverage <= 0 then
      return
    end
    graphics.setColor(0, 0, 0, 1)
    if phase == "turnOut" then
      -- MAIN closes upward from the bottom edge, SUB downward from
      -- the top edge.
      if paneId == "main" then
        local height = 192 * coverage
        graphics.rectangle("fill", 0, 192 - height, 256, height)
      else
        graphics.rectangle("fill", 0, 0, 256, 192 * coverage)
      end
    else
      -- MAIN reopens downward from the top edge, SUB upward from
      -- the bottom edge; the unrevealed remainder stays black.
      if paneId == "main" then
        local y = 192 * progress
        graphics.rectangle("fill", 0, y, 256, 192 - y)
      else
        graphics.rectangle("fill", 0, 0, 256, 192 * coverage)
      end
    end
    graphics.setColor(1, 1, 1, 1)
  end

  for _, pane in ipairs(assert(plan.panes, "the report plan carries its panes")) do
    if pane.id == "sub" then
      LogicalSurface.draw(graphics, pane.placement, function()
        self:_drawPrepared(graphics, assert(backgrounds.sub, "the sub pane publishes"), 0, 0)
        self:_drawPrepared(graphics, assert(backgrounds["sub" .. overlayRole], "sub overlays publish"), 0, 0)
        drawIcons("sub")
        drawTextSide("sub")
        local phase = view.phase
        if phase == "turnOut" or phase == "turnIn" then
          drawMask("sub", phase)
        end
        local brightness = view.brightness or 0
        if brightness > 0 then
          graphics.setColor(0, 0, 0, brightness / 16)
          graphics.rectangle("fill", 0, 0, 256, 192)
          graphics.setColor(1, 1, 1, 1)
        end
      end)
    elseif pane.id == "main" then
      LogicalSurface.draw(graphics, pane.placement, function()
        self:_drawPrepared(graphics, assert(backgrounds.main, "the main pane publishes"), 0, 0)
        self:_drawPrepared(graphics, assert(backgrounds["main" .. overlayRole], "main overlays publish"), 0, 0)
        drawIcons("main")
        drawTextSide("main")
        local clips = self._clips
        self:_drawClip(
          graphics,
          assert(clips.book[assert(view.bookSeq, "the view carries its book sequence")], "book clips publish"),
          UnownReportSurface.BOOK_ANCHOR.x,
          UnownReportSurface.BOOK_ANCHOR.y,
          assert(view.bookElapsed, "the view carries its book clip clock")
        )
        self:_drawClip(
          graphics,
          assert(
            clips.previous[assert(view.prevSeq, "the view carries its previous sequence")],
            "previous clips publish"
          ),
          UnownReportSurface.PREV_ANCHOR.x,
          UnownReportSurface.PREV_ANCHOR.y,
          assert(view.prevElapsed, "the view carries its previous clip clock")
        )
        self:_drawClip(
          graphics,
          assert(clips.next[assert(view.nextSeq, "the view carries its next sequence")], "next clips publish"),
          UnownReportSurface.NEXT_ANCHOR.x,
          UnownReportSurface.NEXT_ANCHOR.y,
          assert(view.nextElapsed, "the view carries its next clip clock")
        )
        local phase = view.phase
        if phase == "turnOut" or phase == "turnIn" then
          drawMask("main", phase)
        end
        local brightness = view.brightness or 0
        if brightness > 0 then
          graphics.setColor(0, 0, 0, brightness / 16)
          graphics.rectangle("fill", 0, 0, 256, 192)
          graphics.setColor(1, 1, 1, 1)
        end
      end)
    end
  end
end

function Renderer:release()
  self._released = true
end

UnownReportSurface.newRenderer = newRenderer

return UnownReportSurface
