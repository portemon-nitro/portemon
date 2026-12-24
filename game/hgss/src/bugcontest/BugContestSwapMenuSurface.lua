-- Source geometry and presentation for the native catch comparison
-- application: both native panes (engine MAIN is the physical lower
-- touch screen under GX_DISP_SELECT_SUB_MAIN, engine SUB the upper),
-- the panel windows and sprite layers at their source positions, the
-- choice prompt rows, and the message window. Pure geometry and
-- paint over the committed bundle: no state, no acquisition, no love
-- allocation while drawing. Draw and pointer inverse share the one
-- published plan.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class BugContestSwapMenuSurface
local BugContestSwapMenuSurface = {}

BugContestSwapMenuSurface.MAIN_NATIVE = { id = "main", width = 256, height = 192 }
BugContestSwapMenuSurface.SUB_NATIVE = { id = "sub", width = 256, height = 192 }

-- The finite modal input key behind the per-open session: active only
-- while the committed bundle admits input.
BugContestSwapMenuSurface.INPUT_KEY = "bug-contest-swap"
BugContestSwapMenuSurface.INACTIVE_INPUT_KEY = "bug-contest-swap-inactive"

local LAYER = "controls"
local LINE_HEIGHT = 16
local PANEL_X = 128

-- The native choice prompt on engine MAIN (template tile (25,10) at
-- 48x32 per row, Yes above No).
local YES_RECT = { x = 200, y = 80, width = 48, height = 32 }
local NO_RECT = { x = 200, y = 112, width = 48, height = 32 }
-- The acknowledgement touch covers the whole main pane: any fresh
-- touch acknowledges once the message has printed.
local ACK_RECT = { x = 0, y = 0, width = 256, height = 192 }
-- The workflow message window (tile (2,19) at 27x4).
local MESSAGE_BOX = { x = 16, y = 152, width = 216, height = 32 }

BugContestSwapMenuSurface.YES_RECT = YES_RECT
BugContestSwapMenuSurface.NO_RECT = NO_RECT
BugContestSwapMenuSurface.MESSAGE_BOX = MESSAGE_BOX

-- Panel window templates in source enum order: tile offsets relative
-- to the panel center tile and window sizes in tiles.
local PANEL_WINDOW_TEMPLATES = {
  { role = "name", x = -2, y = -2, width = 8, height = 2 },
  { role = "gender", x = 6, y = -2, width = 1, height = 2 },
  { role = "level", x = -8, y = 1, width = 5, height = 1 },
  { role = "hp", x = -2, y = 1, width = 3, height = 1 },
  { role = "maxHp", x = 1, y = 1, width = 5, height = 1 },
  { role = "hpBar", x = 0, y = 0, width = 6, height = 1 },
}
local PANEL_WINDOW_BY_ROLE = {}
for _, template in ipairs(PANEL_WINDOW_TEMPLATES) do
  PANEL_WINDOW_BY_ROLE[template.role] = template
end

---@param id string
---@param rect table<string, integer>
---@param action table<string, unknown>
---@return table<string, unknown> control node
local function touchControl(id, rect, action)
  return MenuSurface.control({
    id = id,
    layer = LAYER,
    gesture = "activateOnDown",
    rect = rect,
    hitRect = rect,
    action = action,
    children = MenuSurface.list({}),
  })
end

-- The command kinds the current controller view admits: the prompt
-- rows while the choice is open, the acknowledgement control while a
-- workflow message shows, and nothing during fades or the scroll.
---@param view table<string, unknown> controller view
---@return string[] stage kind allowlist
function BugContestSwapMenuSurface.stageKinds(view)
  if type(view) ~= "table" then
    return {}
  end
  if view.prompt ~= nil then
    return { "yes", "no" }
  end
  local phase = view.phase
  if phase == "show_caught" or phase == "choose" or phase == "acknowledge" then
    return { "acknowledge" }
  end
  return {}
end

-- Builds the MAIN-pane touch surface for one semantic view. Prompt
-- rows activate on touch-down inside the row, like the native
-- hitbox; the acknowledgement control covers the pane while a
-- message shows.
---@param view table<string, unknown> controller view
---@param commands table<string, unknown> the screen's one executable command binding
---@return MenuSurface.Plan
function BugContestSwapMenuSurface.buildSurface(view, commands)
  local kinds = BugContestSwapMenuSurface.stageKinds(view)
  local controls = {}
  for _, kind in ipairs(kinds) do
    if kind == "yes" then
      controls[#controls + 1] = touchControl("yes", YES_RECT, { kind = "yes" })
    elseif kind == "no" then
      controls[#controls + 1] = touchControl("no", NO_RECT, { kind = "no" })
    elseif kind == "acknowledge" then
      controls[#controls + 1] = touchControl("acknowledge", ACK_RECT, { kind = "acknowledge" })
    end
  end
  local subset = {}
  for _, kind in ipairs(kinds) do
    subset[kind] = assert(commands[kind], "catch comparison command binding needs its " .. kind .. " definition")
  end
  local root = MenuSurface.group({ children = MenuSurface.list(controls) })
  if #controls == 0 then
    return MenuSurface.build({ LAYER }, root)
  end
  return MenuSurface.build({ LAYER }, root, { commands = subset })
end

---@param inputKey string
---@return table<string, unknown> a valid inactive plan: no panes, dismissal still possible
local function inactivePlan(inputKey)
  return {
    panes = {},
    frames = {},
    content = {},
    inputKey = inputKey,
    render = BugContestSwapMenuSurface.render,
    mapInput = BugContestSwapMenuSurface.mapInput,
  }
end

---@param geometry table<string, unknown>
---@param inputKey string
---@param view table<string, unknown> committed screen status
---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, unknown>
local function pairPlan(geometry, inputKey, view, commands)
  local main = assert(geometry.placements[BugContestSwapMenuSurface.MAIN_NATIVE.id], "a pair places main")
  local sub = assert(geometry.placements[BugContestSwapMenuSurface.SUB_NATIVE.id], "a pair places sub")
  local controllerView = view.view
  if type(controllerView) ~= "table" then
    controllerView = { phase = "entering", panels = {}, prompt = nil }
  end
  return {
    panes = {
      { id = BugContestSwapMenuSurface.MAIN_NATIVE.id, placement = main, interactive = true },
      { id = BugContestSwapMenuSurface.SUB_NATIVE.id, placement = sub, interactive = false },
    },
    frames = geometry.frames or {},
    content = {
      menuSurface = BugContestSwapMenuSurface.buildSurface(controllerView, commands),
    },
    inputKey = inputKey,
    render = BugContestSwapMenuSurface.render,
    mapInput = BugContestSwapMenuSurface.mapInput,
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
  -- SUB is the physical upper/left pane; MAIN (touch) is lower/right.
  local subRect = { x = 0, y = 0, width = 256, height = 192 }
  local mainRect
  if horizontal then
    mainRect = { x = 256, y = 0, width = 256, height = 192 }
  else
    mainRect = { x = 0, y = 192, width = 256, height = 192 }
  end
  local plan = pairPlan({
    placements = {
      [BugContestSwapMenuSurface.MAIN_NATIVE.id] = placement(mainRect),
      [BugContestSwapMenuSurface.SUB_NATIVE.id] = placement(subRect),
    },
    frames = {},
  }, inputKey, view, commands)
  return plan
end

---@param view table<string, unknown> committed screen status
---@return string input key
local function inputKeyFor(view)
  if view.preparing == true then
    return BugContestSwapMenuSurface.INACTIVE_INPUT_KEY
  end
  return BugContestSwapMenuSurface.INPUT_KEY
end

---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>>
function BugContestSwapMenuSurface.defaults(commands)
  assert(type(commands) == "table", "the catch comparison interface binds its command set")

  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function dualDisplay(context, view)
    local inputKey = inputKeyFor(view)
    -- Upper argument is SUB, lower is MAIN (GX_DISP_SELECT_SUB_MAIN).
    local geometry =
      ApplicationLayout.nativeDual(context, BugContestSwapMenuSurface.SUB_NATIVE, BugContestSwapMenuSurface.MAIN_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[BugContestSwapMenuSurface.MAIN_NATIVE.id] == nil
    then
      return inactivePlan(inputKey)
    end
    return pairPlan(geometry, inputKey, view, commands)
  end

  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function wide(context, view)
    local inputKey = inputKeyFor(view)
    local geometry =
      ApplicationLayout.sideBySide(context, BugContestSwapMenuSurface.SUB_NATIVE, BugContestSwapMenuSurface.MAIN_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[BugContestSwapMenuSurface.MAIN_NATIVE.id] == nil
    then
      return fractionalPair(context, true, inputKey, view, commands)
    end
    return pairPlan(geometry, inputKey, view, commands)
  end

  ---@param context table<string, unknown>
  ---@param view table<string, unknown>
  ---@return table<string, unknown>
  local function tall(context, view)
    local inputKey = inputKeyFor(view)
    local geometry =
      ApplicationLayout.stacked(context, BugContestSwapMenuSurface.SUB_NATIVE, BugContestSwapMenuSurface.MAIN_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[BugContestSwapMenuSurface.MAIN_NATIVE.id] == nil
    then
      return fractionalPair(context, false, inputKey, view, commands)
    end
    return pairPlan(geometry, inputKey, view, commands)
  end

  return {
    dualDisplay = dualDisplay,
    nativeLike = tall,
    wide = wide,
    tall = tall,
  }
end

-- Expands one message token stream: buffered substitutions splice as
-- glyph tokens through the font charmap (slot 0 is the new catch,
-- slot 1 the previous catch), alignment controls ride along for the
-- line splitter, and the stream ends at its terminator.
---@param tokens table<string, unknown>
---@param names table<integer, string> buffered species names by slot
---@param renderer table<string, unknown>? borrowed font renderer
---@return table<string, unknown>[] expanded
function BugContestSwapMenuSurface.expandTokens(tokens, names, renderer)
  local charmap = type(renderer) == "table" and type(renderer.fontDef) == "table" and renderer.fontDef.charmap or nil
  local expanded = {}
  for _, token in ipairs(tokens) do
    if type(token) ~= "table" then
      -- Skip malformed entries rather than failing the whole paint.
    elseif token.kind == "eos" then
      break
    elseif token.kind == "substitution" then
      local args = token.args
      local slot = type(args) == "table" and args[1] or token.slot or token.buffer or 0
      local value = names[slot]
      if type(value) == "number" then
        value = tostring(math.floor(value))
      end
      if type(value) == "string" then
        for char in Utf8Glyphs.iter(value) do
          expanded[#expanded + 1] = { kind = "glyph", code = charmap ~= nil and charmap[char] or 0, text = char }
        end
      end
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
function BugContestSwapMenuSurface.splitLines(tokens)
  local lines = { { tokens = {}, align = "left" } }
  for _, token in ipairs(tokens) do
    if token.kind == "line_break" or token.kind == "page_break" or token.kind == "prompt_break" then
      lines[#lines + 1] = { tokens = {}, align = "left" }
    elseif token.control == FieldMessageText.ALN_CENTER then
      lines[#lines].align = "center"
    elseif token.control == FieldMessageText.ALN_RIGHT then
      lines[#lines].align = "right"
    else
      local line = lines[#lines]
      line.tokens[#line.tokens + 1] = token
    end
  end
  return lines
end

-- Cuts lines to the revealed glyph budget: glyphs beyond the budget
-- drop away; nil reveals everything.
---@param lines table<string, unknown>[]
---@param revealed integer?
---@return table<string, unknown>[] visible
function BugContestSwapMenuSurface.sliceLines(lines, revealed)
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

---@param text string
---@param renderer table<string, unknown>?
---@return table<string, unknown>[] glyph tokens
function BugContestSwapMenuSurface.glyphTokens(text, renderer)
  local charmap = type(renderer) == "table" and type(renderer.fontDef) == "table" and renderer.fontDef.charmap or nil
  local tokens = {}
  for char in Utf8Glyphs.iter(text) do
    tokens[#tokens + 1] = { kind = "glyph", code = charmap ~= nil and charmap[char] or 0, text = char }
  end
  return tokens
end

---@param renderer table<string, unknown>?
---@param tokens table<string, unknown>
---@param x integer
---@param y integer
---@param palette table<string, unknown>
---@param revealed integer?
---@param names table<integer, string>
---@param boxWidth integer?
local function drawText(renderer, tokens, x, y, palette, revealed, names, boxWidth)
  if type(renderer) ~= "table" or type(renderer.drawLineWithPalette) ~= "function" then
    return
  end
  if type(tokens) ~= "table" then
    return
  end
  local lines = BugContestSwapMenuSurface.sliceLines(
    BugContestSwapMenuSurface.splitLines(BugContestSwapMenuSurface.expandTokens(tokens, names, renderer)),
    revealed
  )
  for index, line in ipairs(lines) do
    local lineX = x
    if line.align == "center" and boxWidth ~= nil and type(renderer.lineWidth) == "function" then
      lineX = x + math.floor((boxWidth - renderer:lineWidth(line.tokens)) / 2)
    elseif line.align == "right" and boxWidth ~= nil and type(renderer.lineWidth) == "function" then
      lineX = x + boxWidth - renderer:lineWidth(line.tokens)
    end
    renderer:drawLineWithPalette(line.tokens, lineX, y + (index - 1) * LINE_HEIGHT, palette)
  end
end

-- Materializes every glyph quad the finite message and panel lines
-- can need, so steady paint allocates no geometry. Called once at
-- preparation, never during draw.
---@param assets table<string, unknown> committed bundle
---@param view table<string, unknown> controller view
---@param text0 table<string, unknown>? panel font renderer
---@param text1 table<string, unknown>? message font renderer
function BugContestSwapMenuSurface.prepareTextQuads(assets, view, text0, text1)
  local manifest = type(assets.manifest) == "table" and assets.manifest or {}
  local messages = type(manifest.messages) == "table" and manifest.messages or {}
  local panels = type(view.panels) == "table" and view.panels or {}
  local newName = panels[1] ~= nil and panels[1].speciesName or ""
  local previousName = panels[2] ~= nil and panels[2].speciesName or newName
  local names = { [0] = newName, [1] = previousName }
  local function prepare(renderer, tokens, tokenNames)
    if type(renderer) ~= "table" or type(renderer.prepareLineQuads) ~= "function" or type(tokens) ~= "table" then
      return
    end
    local lines = BugContestSwapMenuSurface.splitLines(
      BugContestSwapMenuSurface.expandTokens(tokens, tokenNames or names, renderer)
    )
    for _, line in ipairs(lines) do
      renderer:prepareLineQuads(line.tokens)
    end
  end
  for messageId = 0, 3 do
    prepare(text1, messages[messageId])
  end
  for _, panel in ipairs(panels) do
    local panelNames = { [0] = panel.speciesName }
    prepare(text0, messages[4], panelNames)
    prepare(text0, messages[panel.gender == "female" and 6 or panel.gender == "male" and 5 or 7], panelNames)
  end
end

-- Paints one image record at an anchor through its prepared visual,
-- the one production record path: preparation builds a prepared
-- visual for every manifest record, so paint never falls back to raw
-- draw-time images. Paint allocates nothing.
---@param graphics table<string, unknown>
---@param assets table<string, unknown>
---@param record table<string, unknown>?
---@param x integer
---@param y integer
local function drawRecord(graphics, assets, record, x, y)
  if type(record) ~= "table" or type(record.path) ~= "string" then
    return
  end
  local preparedVisuals = assets.preparedVisuals
  local prepared = type(preparedVisuals) == "table" and preparedVisuals[record.path] or nil
  if prepared ~= nil then
    PreparedMenuVisual.drawPrepared(graphics, prepared, { x = x, y = y })
  end
end

---@param palette table<string, unknown>?
---@param role string
---@return table<string, unknown>? palette role
local function paletteRole(palette, role)
  if type(palette) ~= "table" then
    return nil
  end
  local entry = palette[role]
  if type(entry) ~= "table" then
    return nil
  end
  return entry
end

-- The placements of one panel number exactly as the native numeric
-- printer prints it (MessagePrinter_New(1, 2, 0) over graphic_font
-- member 5): a prefix glyph at the window origin (the 16px level
-- bitmap, or the 8px slash), then a three-digit right-aligned field
-- beginning 16 pixels later even for the narrower slash. Current HP
-- prints the unprefixed field at its window origin. Leading cells
-- stay blank: one-digit values land in the third cell.
---@param value integer|string panel number value
---@param prefix string? "level" or "slash", nil for digits alone
---@param glyphs table<string, unknown> compiled number glyph records
---@param x integer window origin x
---@param y integer window origin y
---@return { record: table<string, unknown>, x: integer, y: integer }[] placements
function BugContestSwapMenuSurface.numberPlacements(value, prefix, glyphs, x, y)
  local digits = tostring(value)
  assert(#digits >= 1 and #digits <= 3, "panel numbers print in a three-digit field")
  local placements = {}
  local fieldX = x
  if prefix ~= nil then
    assert(prefix == "level" or prefix == "slash", "panel number prefixes are the level or slash glyph")
    placements[#placements + 1] = { record = glyphs[prefix], x = x, y = y }
    fieldX = x + 16
  end
  local records = glyphs.digits --[[@as table<integer, table<string, unknown>>]]
  local startX = fieldX + (3 - #digits) * 8
  for index = 1, #digits do
    local digit = tonumber(digits:sub(index, index))
    assert(digit ~= nil, "panel numbers print decimal digits")
    placements[#placements + 1] = { record = records[digit + 1], x = startX + (index - 1) * 8, y = y }
  end
  return placements
end

-- Paints one panel number through its compiled glyph records at the
-- native printer placements. Production bundles always carry the
-- glyphs (the closed manifest contract requires them); a bundle
-- without them paints no numbers rather than substituting text.
---@param graphics table<string, unknown>
---@param assets table<string, unknown>
---@param value integer|string panel number value
---@param prefix string? "level" or "slash", nil for digits alone
---@param rect { x: integer, y: integer }
local function drawNumberField(graphics, assets, value, prefix, rect)
  local manifest = type(assets.manifest) == "table" and assets.manifest or {}
  local glyphs = manifest.numberGlyphs
  if type(glyphs) ~= "table" then
    return
  end
  for _, placement in ipairs(BugContestSwapMenuSurface.numberPlacements(value, prefix, glyphs, rect.x, rect.y)) do
    drawRecord(graphics, assets, placement.record, placement.x, placement.y)
  end
end

-- The cursor clip frame at one age in ticks, walked over the compiled
-- per-frame durations so playback honors the manifest's own timing.
---@param frames table<string, unknown>[]
---@param age integer ticks since the cursor appeared
---@return table<string, unknown>? frame
local function cursorFrameAt(frames, age)
  local total = 0
  for _, frame in ipairs(frames) do
    local duration = frame.duration
    if type(duration) ~= "number" or duration < 1 then
      duration = 1
    end
    total = total + duration
  end
  if total == 0 then
    return nil
  end
  local at = (age % total) + 1
  for _, frame in ipairs(frames) do
    local duration = frame.duration
    if type(duration) ~= "number" or duration < 1 then
      duration = 1
    end
    if at <= duration then
      return frame
    end
    at = at - duration
  end
  return frames[#frames]
end

---@param graphics table<string, unknown>
---@param assets table<string, unknown>
---@param panel table<string, unknown>
local function drawPanel(graphics, assets, panel)
  local manifest = type(assets.manifest) == "table" and assets.manifest or {}
  local messages = type(manifest.messages) == "table" and manifest.messages or {}
  local palette = type(manifest.palette) == "table" and manifest.palette or {}
  local panelWindows = type(manifest.panelWindows) == "table" and manifest.panelWindows or {}
  local text0 = assets.text0
  local tileX = math.floor(panel.x / 8)
  -- One source-relative pixel translation for every panel layer:
  -- windows anchor at their initial tile position plus the same
  -- accumulated pixel displacement the sprites take, so text, HP
  -- tiles, icon, and frame never snap apart at fractional offsets.
  local anchorY = panel.anchorY or panel.y
  local visualY = panel.visualY or panel.y
  local displacement = visualY - anchorY
  local function windowRect(template)
    return {
      x = (tileX + template.x) * 8,
      y = anchorY + template.y * 8 + displacement,
      width = template.width * 8,
      height = template.height * 8,
    }
  end
  -- Source layer order, back to front: the panel and icon sprites
  -- are OBJ layer (bgPriority 2) behind the BG2/BG3 panel windows
  -- (priority 1), whose text pixel buffers are zero-filled outside
  -- the glyph ink, so the frame shows through the transparent
  -- backing and the glyphs and health tiles paint over it.
  local animations = type(manifest.animations) == "table" and manifest.animations or {}
  local panelSequence = type(animations.panel) == "table" and animations.panel or {}
  local panelFrame = type(panelSequence.frames) == "table" and panelSequence.frames[1] or nil
  drawRecord(graphics, assets, panelFrame, panel.x, visualY)
  local iconDraws = type(assets.iconDraws) == "table" and assets.iconDraws or nil
  local iconEntry = panel.iconKey ~= nil and iconDraws ~= nil and iconDraws[panel.iconKey] or nil
  if type(iconEntry) == "table" and iconEntry.quad ~= nil then
    local iconWidth = iconEntry.width or 32
    local iconHeight = iconEntry.height or 32
    local iconX = panel.x - 44 - math.floor(iconWidth / 2)
    local iconY = visualY - 8 - math.floor(iconHeight / 2)
    local handle = iconEntry.handle
    if type(handle) == "table" and type(handle.drawQuad) == "function" then
      handle:drawQuad(graphics, iconEntry.quad, iconX, iconY)
    elseif iconEntry.image ~= nil and type(iconEntry.image) == "userdata" then
      graphics.draw(iconEntry.image, iconEntry.quad, iconX, iconY)
    end
  end
  -- Panel window tilemaps on their BG layers, then the health-bar
  -- tiles over the bar window.
  for _, template in ipairs(PANEL_WINDOW_TEMPLATES) do
    local rect = windowRect(template)
    drawRecord(graphics, assets, panelWindows[template.role], rect.x, rect.y)
  end
  local hpBarTemplate = PANEL_WINDOW_BY_ROLE.hpBar
  local hpRect = windowRect(hpBarTemplate)
  local hpFamily = type(manifest.hpBar) == "table" and manifest.hpBar[panel.hpColor] or nil
  local hpTiles = type(hpFamily) == "table" and hpFamily.tiles or nil
  if type(hpTiles) == "table" then
    for index = 0, 5 do
      local fill = math.max(0, math.min(8, (panel.fillPixels or 0) - index * 8))
      drawRecord(graphics, assets, hpTiles[fill], hpRect.x + index * 8, hpRect.y)
    end
  end
  -- Panel texts: species (format message at x4 y1), gender label,
  -- level, current and maximum health right aligned in their
  -- windows, all in panel font 0.
  local panelNames = { [0] = panel.speciesName }
  local nameRect = windowRect(PANEL_WINDOW_BY_ROLE.name)
  local namePalette = paletteRole(palette, "panel")
  if namePalette ~= nil then
    drawText(text0, messages[4], nameRect.x + 4, nameRect.y + 1, namePalette, nil, panelNames)
  end
  local genderRect = windowRect(PANEL_WINDOW_BY_ROLE.gender)
  local genderMessage = panel.gender == "female" and 6 or panel.gender == "male" and 5 or 7
  local genderPalette = paletteRole(palette, panel.gender == "female" and "panelFemale" or "panelMale")
  if genderPalette ~= nil then
    drawText(text0, messages[genderMessage], genderRect.x, genderRect.y + 1, genderPalette, nil, panelNames)
  end
  drawNumberField(graphics, assets, panel.level, "level", windowRect(PANEL_WINDOW_BY_ROLE.level))
  drawNumberField(graphics, assets, panel.currentHp, nil, windowRect(PANEL_WINDOW_BY_ROLE.hp))
  drawNumberField(graphics, assets, panel.maxHp, "slash", windowRect(PANEL_WINDOW_BY_ROLE.maxHp))
end

-- Draws the committed whole bundle through the identical placements
-- the pointer inverse uses. Pending statuses draw black over their
-- native panes; nothing is acquired or updated here.
---@param resources table<string, unknown> host graphics plus prepared images
---@param view table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function BugContestSwapMenuSurface.render(resources, view, plan)
  local graphics = assert(resources.graphics, "catch comparison rendering requires its host graphics namespace")
  local assets = type(view.assets) == "table" and view.assets or nil
  local controllerView = type(view.view) == "table" and view.view or { panels = {} }
  local brightness = view.brightness
  for _, pane in ipairs(plan.panes) do
    local paneId = pane.id
    LogicalSurface.draw(graphics, pane.placement, function()
      graphics.setColor(1, 1, 1, 1)
      if assets == nil then
        graphics.setColor(0, 0, 0, 1)
        graphics.rectangle("fill", 0, 0, 256, 192)
        graphics.setColor(1, 1, 1, 1)
        return
      end
      local manifest = type(assets.manifest) == "table" and assets.manifest or {}
      local screens = type(manifest.screens) == "table" and manifest.screens or {}
      if paneId == BugContestSwapMenuSurface.SUB_NATIVE.id then
        drawRecord(graphics, assets, screens.sub, 0, 0)
      else
        drawRecord(graphics, assets, screens.main, 0, 0)
        local panels = type(controllerView.panels) == "table" and controllerView.panels or {}
        for _, panel in ipairs(panels) do
          drawPanel(graphics, assets, panel)
        end
        -- The choice cursor sprite between the panels from the
        -- moment both panels appear (the compare message starts
        -- printing) until a keeper is chosen, animating on the
        -- compiled clip's own frame durations.
        local cursorVisible = controllerView.cursorVisible
        if cursorVisible == nil then
          cursorVisible = controllerView.prompt ~= nil
        end
        if cursorVisible then
          local animations = type(manifest.animations) == "table" and manifest.animations or {}
          local cursor = type(animations.cursor) == "table" and animations.cursor or {}
          local frames = type(cursor.frames) == "table" and cursor.frames or {}
          local age = controllerView.cursorTick or controllerView.tick or 0
          local frame = cursorFrameAt(frames, age)
          if frame ~= nil then
            drawRecord(graphics, assets, frame, PANEL_X, 72)
          end
        end
        if controllerView.prompt ~= nil then
          local prompt = assets.prompt
          if type(prompt) == "table" and type(prompt.draw) == "function" then
            prompt:draw({
              active = true,
              selected = controllerView.prompt.selected,
              selectionHighlighted = true,
              buttons = {
                yes = { x = YES_RECT.x, y = YES_RECT.y, width = YES_RECT.width, height = YES_RECT.height },
                no = { x = NO_RECT.x, y = NO_RECT.y, width = NO_RECT.width, height = NO_RECT.height },
              },
            })
          end
        end
        -- The workflow message window on the main text layer.
        local messages = type(manifest.messages) == "table" and manifest.messages or {}
        local messageId = controllerView.messageId
        if messageId ~= nil and messages[messageId] ~= nil then
          local palette = type(manifest.palette) == "table" and manifest.palette or {}
          local mainPalette = paletteRole(palette, "main")
          local window = assets.window
          if mainPalette ~= nil and type(window) == "table" and type(window.drawWindow) == "function" then
            local background = mainPalette.background
            window:drawWindow(
              { x = MESSAGE_BOX.x, y = MESSAGE_BOX.y, width = MESSAGE_BOX.width, height = MESSAGE_BOX.height },
              view.frameIndex or 0,
              { (background.r or 0) / 255, (background.g or 0) / 255, (background.b or 0) / 255, 1 }
            )
          end
          if mainPalette ~= nil then
            local names = {
              [0] = panels[1] ~= nil and panels[1].speciesName or "",
              [1] = panels[2] ~= nil and panels[2].speciesName or (panels[1] ~= nil and panels[1].speciesName or ""),
            }
            drawText(
              assets.text1,
              messages[messageId],
              MESSAGE_BOX.x + 8,
              MESSAGE_BOX.y + 2,
              mainPalette,
              controllerView.revealedGlyphs,
              names,
              MESSAGE_BOX.width - 16
            )
          end
        end
      end
      if type(brightness) == "number" and brightness > 0 then
        graphics.setColor(0, 0, 0, math.min(1, brightness / 16))
        graphics.rectangle("fill", 0, 0, 256, 192)
        graphics.setColor(1, 1, 1, 1)
      end
    end)
  end
end

-- Maps one session-inverted pointer event into native MAIN-pane
-- coordinates. The application session already selected the topmost
-- interactive pane and inverted host units into native logical
-- coordinates exactly once: this leaf only honors events the session
-- tagged with the main pane identity (the physical touch screen) and
-- forwards their native coordinates untouched.
---@param event table<string, unknown> session-inverted logical input
---@return table<string, unknown>? logical touch event, or nil when consumed
function BugContestSwapMenuSurface.mapInput(event, _, _)
  if event.outside == true then
    return nil
  end
  if event.paneId ~= BugContestSwapMenuSurface.MAIN_NATIVE.id then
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

return BugContestSwapMenuSurface
