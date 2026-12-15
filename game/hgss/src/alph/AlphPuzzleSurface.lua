-- The Ruins of Alph picture-puzzle surface: the two-pane presentation
-- plan over the touch board, its MenuSurface controls, and the native
-- renderer. The retail application selects GX_DISP_SELECT_SUB_MAIN:
-- engine MAIN is the lower touch screen carrying the board, engine
-- SUB is the upper screen carrying the hint window. Every pane keeps
-- its full native 256x192 surface; wide single displays place SUB
-- left and MAIN right, tall/nativeLike stack SUB above MAIN. Draw
-- and pointer inverse share the identical plan, and the geometry
-- tables here are the one source for both paint and hit rects.
-- Renderer draws only already-prepared borrows: no acquisition or
-- allocation happens in paint.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")

---@class AlphPuzzleSurface
local AlphPuzzleSurface = {}

AlphPuzzleSurface.MAIN_NATIVE = { id = "main", width = 256, height = 192 }
AlphPuzzleSurface.SUB_NATIVE = { id = "sub", width = 256, height = 192 }
AlphPuzzleSurface.INPUT_KEY = "alph-puzzle"
AlphPuzzleSurface.INACTIVE_INPUT_KEY = "alph-puzzle-inactive"

local LAYER = "controls"

-- Native geometry from the retail task: the board covers x 32..223
-- at 32px cells (tile centers x*32+48, z*32+16), the Quit hitbox is
-- x 209..254, y 169..190, and the shared prompt opens at tile
-- (25,10) on the touch pane.
AlphPuzzleSurface.QUIT_RECT = { x = 209, y = 169, width = 46, height = 22 }
-- The shared prompt's compact shape is 6x4 tiles per row (48x32):
-- Yes spans y 80..111 and No y 112..143 at tile (25,10).
AlphPuzzleSurface.YES_RECT = { x = 200, y = 80, width = 48, height = 32 }
AlphPuzzleSurface.NO_RECT = { x = 200, y = 112, width = 48, height = 32 }
AlphPuzzleSurface.CONFIRM_BOX = { x = 16, y = 152, width = 216, height = 32 }
AlphPuzzleSurface.ROTATION_OFFSETS = {
  [0] = { 0, 0 },
  [1] = { -1, 0 },
  [2] = { -1, -1 },
  [3] = { 0, -1 },
}

---@param tileX integer zero-based board column
---@param tileZ integer zero-based board row
---@return table<string, integer> rect
function AlphPuzzleSurface.tileRect(tileX, tileZ)
  return { x = 32 + tileX * 32, y = tileZ * 32, width = 32, height = 32 }
end

---@param view table<string, unknown> puzzle view
---@return table<string, string[]> stage kind allowlist
function AlphPuzzleSurface.stageKinds(view)
  local phase = assert(view.phase, "puzzle views carry their phase")
  if phase == "prompt" then
    return { "yes", "no" }
  elseif phase == "idle" or phase == "pickup" or phase == "holding" then
    return { "tile", "quit" }
  end
  return {}
end

-- Builds the touch-pane control surface for one view: Quit declares
-- first so it wins hit priority over every tile, movable tiles carry
-- drag controls keyed by their stable tile identity, and the prompt
-- stage admits only the shared prompt rows. Animation phases admit
-- no controls at all.
---@param view table<string, unknown> puzzle view
---@param commands table<string, unknown> the screen's one executable command binding
---@return MenuSurface.Plan
function AlphPuzzleSurface.buildSurface(view, commands)
  local phase = assert(view.phase, "puzzle views carry their phase")
  local controls = {}
  if phase == "idle" or phase == "pickup" or phase == "holding" then
    controls[#controls + 1] = MenuSurface.control({
      id = "quit",
      layer = LAYER,
      gesture = "activateOnDown",
      rect = AlphPuzzleSurface.QUIT_RECT,
      hitRect = AlphPuzzleSurface.QUIT_RECT,
      action = { kind = "quit" },
      children = MenuSurface.list({}),
    })
    for _, tile in ipairs(assert(view.tiles, "puzzle surfaces read the published board")) do
      if not tile.immovable then
        local rect = AlphPuzzleSurface.tileRect(tile.x, tile.z)
        controls[#controls + 1] = MenuSurface.control({
          id = "tile:" .. tile.id,
          identity = "tile:" .. tile.id,
          layer = LAYER,
          gesture = "drag",
          rect = rect,
          hitRect = rect,
          action = { kind = "tile", tileId = tile.id },
          children = MenuSurface.list({}),
        })
      end
    end
  elseif phase == "prompt" then
    controls[#controls + 1] = MenuSurface.control({
      id = "promptYes",
      layer = LAYER,
      gesture = "activateOnDown",
      rect = AlphPuzzleSurface.YES_RECT,
      hitRect = AlphPuzzleSurface.YES_RECT,
      action = { kind = "yes" },
      children = MenuSurface.list({}),
    })
    controls[#controls + 1] = MenuSurface.control({
      id = "promptNo",
      layer = LAYER,
      gesture = "activateOnDown",
      rect = AlphPuzzleSurface.NO_RECT,
      hitRect = AlphPuzzleSurface.NO_RECT,
      action = { kind = "no" },
      children = MenuSurface.list({}),
    })
  end
  local subset = {}
  for _, kind in ipairs(AlphPuzzleSurface.stageKinds(view)) do
    subset[kind] = assert(commands[kind], "puzzle command binding needs its " .. kind .. " definition")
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
    render = AlphPuzzleSurface.render,
    mapInput = AlphPuzzleSurface.mapInput,
  }
end

---@param geometry table<string, unknown>
---@param inputKey string
---@param view table<string, unknown> committed screen status
---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, unknown>
local function pairPlan(geometry, inputKey, view, commands)
  local main = assert(geometry.placements[AlphPuzzleSurface.MAIN_NATIVE.id], "a pair places main")
  local sub = assert(geometry.placements[AlphPuzzleSurface.SUB_NATIVE.id], "a pair places sub")
  local puzzleView = assert(view.view, "puzzle plans resolve from the puzzle view")
  return {
    panes = {
      { id = AlphPuzzleSurface.MAIN_NATIVE.id, placement = main, interactive = true },
      { id = AlphPuzzleSurface.SUB_NATIVE.id, placement = sub, interactive = false },
    },
    frames = geometry.frames or {},
    content = { menuSurface = AlphPuzzleSurface.buildSurface(puzzleView, commands) },
    inputKey = inputKey,
    render = AlphPuzzleSurface.render,
    mapInput = AlphPuzzleSurface.mapInput,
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
      [AlphPuzzleSurface.MAIN_NATIVE.id] = placement(mainRect),
      [AlphPuzzleSurface.SUB_NATIVE.id] = placement(subRect),
    },
    frames = {},
  }, inputKey, view, commands)
end

---@param view table<string, unknown> committed screen status
---@return string input key
local function inputKeyFor(view)
  if view.preparing == true then
    return AlphPuzzleSurface.INACTIVE_INPUT_KEY
  end
  return AlphPuzzleSurface.INPUT_KEY
end

---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>>
function AlphPuzzleSurface.defaults(commands)
  assert(type(commands) == "table", "the puzzle interface binds its command set")

  local function dualDisplay(context, view)
    local geometry = ApplicationLayout.nativeDual(context, AlphPuzzleSurface.SUB_NATIVE, AlphPuzzleSurface.MAIN_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[AlphPuzzleSurface.MAIN_NATIVE.id] == nil
    then
      return inactivePlan(inputKeyFor(view))
    end
    return pairPlan(geometry, inputKeyFor(view), view, commands)
  end

  local function wide(context, view)
    local geometry = ApplicationLayout.sideBySide(context, AlphPuzzleSurface.SUB_NATIVE, AlphPuzzleSurface.MAIN_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[AlphPuzzleSurface.MAIN_NATIVE.id] == nil
    then
      return fractionalPair(context, true, inputKeyFor(view), view, commands)
    end
    return pairPlan(geometry, inputKeyFor(view), view, commands)
  end

  local function tall(context, view)
    local geometry = ApplicationLayout.stacked(context, AlphPuzzleSurface.SUB_NATIVE, AlphPuzzleSurface.MAIN_NATIVE)
    if
      geometry == nil
      or geometry.placements == nil
      or geometry.placements[AlphPuzzleSurface.MAIN_NATIVE.id] == nil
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
function AlphPuzzleSurface.render(resources, view, plan)
  local graphics = assert(resources.graphics, "puzzle rendering requires its host graphics namespace")
  local assets = view.assets
  local renderer = type(assets) == "table" and assets.renderer or nil
  assert(
    type(renderer) == "table" and type(renderer.drawPair) == "function",
    "puzzle rendering requires its committed renderer port"
  )
  renderer:drawPair(graphics, view, plan)
end

-- Maps one session-inverted pointer event into native MAIN-pane
-- coordinates; the session already selected the interactive pane and
-- inverted host units exactly once.
---@param event table<string, unknown> session-inverted logical input
---@return table<string, unknown>? logical touch event, or nil when consumed
function AlphPuzzleSurface.mapInput(event, _, _)
  if event.outside == true then
    return nil
  end
  if event.paneId ~= AlphPuzzleSurface.MAIN_NATIVE.id then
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

---@class AlphPuzzleSurface.Renderer
---@field private _manifest table<string, unknown> borrowed semantic manifest
---@field private _prepared table<string, unknown> prepared records by image path
---@field private _texts table<string, unknown> prepared positioned lines (hints, quit label, confirmation)
---@field private _clips table<string, unknown> prepared MenuVisual cursor clips by sequence
---@field private _patches table<integer, unknown> prepared hover-patch records by role
---@field private _leases table<string, unknown> borrowed leases by image path
---@field private _pulseLeases table<string, unknown> borrowed clear-pulse mask leases by pulse image path
---@field private _text1 table<string, unknown> borrowed Font1 renderer
---@field private _text4 table<string, unknown> borrowed Font4 renderer
---@field private _window table<string, unknown> borrowed window renderer
---@field private _prompt table<string, unknown>? borrowed shared prompt renderer
---@field private _hintPalette table<string, unknown> puzzle BG bank-3 hint palette triple from the manifest text colors
---@field private _quitPalettes table<integer, table<string, unknown>> puzzle BG bank-3 quit palettes by cursor sequence
---@field private _confirmPalette table<string, unknown> FontPal1 confirmation palette triple from the manifest text colors
---@field private _released boolean
local Renderer = {}
Renderer.__index = Renderer

-- One manifest text-color triple as a draw palette. Hint and Quit
-- resolve against BG bank 3 with the retail transparent index 0;
-- the confirmation resolves against FontPal1, whose background
-- slot 15 is the window's opaque fill.
---@param colors table<string, unknown> { foreground, shadow, background } semantic colors
---@param transparentBackground boolean? true makes the background slot transparent
---@return table<string, unknown> palette triple
local function paletteTriple(colors, transparentBackground)
  local function copy(color)
    assert(type(color) == "table", "puzzle text colors carry their components")
    return {
      r = assert(color.r, "puzzle text colors carry red"),
      g = assert(color.g, "puzzle text colors carry green"),
      b = assert(color.b, "puzzle text colors carry blue"),
    }
  end
  local background = copy(assert(colors.background, "puzzle text colors carry their background"))
  if transparentBackground == true then
    background.a = 0
  end
  return {
    foreground = copy(assert(colors.foreground, "puzzle text colors carry their foreground")),
    shadow = copy(assert(colors.shadow, "puzzle text colors carry their shadow")),
    background = background,
  }
end

---@param opts table<string, unknown> { manifest, prepared, texts, clips, patches, leases, pulseLeases, text1, text4, window, prompt }
---@return AlphPuzzleSurface.Renderer
local function newRenderer(opts)
  assert(type(opts) == "table", "puzzle renderer requires its options")
  assert(type(opts.manifest) == "table", "puzzle renderer borrows its manifest")
  assert(type(opts.prepared) == "table", "puzzle renderer borrows its prepared records")
  assert(type(opts.texts) == "table", "puzzle renderer borrows its prepared positioned lines")
  assert(type(opts.clips) == "table", "puzzle renderer borrows its prepared cursor clips")
  assert(type(opts.patches) == "table", "puzzle renderer borrows its prepared hover patches")
  assert(type(opts.leases) == "table", "puzzle renderer borrows its image leases")
  assert(type(opts.pulseLeases) == "table", "puzzle renderer borrows its clear-pulse mask leases")
  assert(type(opts.text1) == "table", "puzzle renderer borrows its Font1 renderer")
  assert(type(opts.text4) == "table", "puzzle renderer borrows its Font4 renderer")
  assert(type(opts.window) == "table", "puzzle renderer borrows its window renderer")
  local textColors = assert(opts.manifest.textColors, "puzzle renderer borrows its BG bank-3 text colors")
  assert(
    type(textColors) == "table" and type(textColors.hint) == "table",
    "the manifest publishes the hint text colors"
  )
  assert(type(textColors.quit) == "table", "the manifest publishes the quit text colors")
  for sequence = 0, 2 do
    assert(type(textColors.quit[sequence]) == "table", "the manifest publishes quit colors for sequence " .. sequence)
  end
  assert(type(textColors.confirm) == "table", "the manifest publishes the FontPal1 confirmation colors")
  return setmetatable({
    _manifest = opts.manifest,
    _prepared = opts.prepared,
    _texts = opts.texts,
    _clips = opts.clips,
    _patches = opts.patches,
    _leases = opts.leases,
    _pulseLeases = opts.pulseLeases,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _prompt = opts.prompt,
    _hintPalette = paletteTriple(textColors.hint, true),
    _quitPalettes = {
      [0] = paletteTriple(textColors.quit[0], true),
      [1] = paletteTriple(textColors.quit[1], true),
      [2] = paletteTriple(textColors.quit[2], true),
    },
    _confirmPalette = paletteTriple(textColors.confirm, false),
    _released = false,
  }, Renderer)
end

-- The glyph-prefix of one prepared line: the tokens the native
-- printer has revealed after printing `budget` glyphs. A nil budget
-- draws the whole settled line.
---@param tokens table<string, unknown>[]
---@param budget integer?
---@return table<string, unknown>[]
local function revealedTokens(tokens, budget)
  if budget == nil then
    return tokens
  end
  local out = {}
  local glyphs = 0
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      glyphs = glyphs + 1
      if glyphs > budget then
        break
      end
    end
    out[#out + 1] = token
  end
  return out
end

---@param self AlphPuzzleSurface.Renderer
---@param graphics love.graphics
---@param record table<string, unknown> prepared background record
---@param x number
---@param y number
function Renderer:_drawPrepared(graphics, record, x, y)
  local prepared = assert(self._prepared[record.image], "the renderer prepared every manifest image")
  PreparedMenuVisual.drawPrepared(graphics, prepared, { x = x, y = y })
end

-- Draws one tile sprite affine-rotated about its cell anchor over
-- its borrowed pooled lease. The lease draw is the palette-exact
-- rule (an indexed lease samples through its palette, never
-- raw-drawn), and the record's published origin places the frame
-- relative to the anchor: rotation pivots on the anchor itself.
---@param self AlphPuzzleSurface.Renderer
---@param graphics love.graphics
---@param record table<string, unknown> tile visual record
---@param anchorX number
---@param anchorY number
---@param angleRad number
function Renderer:_drawTile(graphics, record, anchorX, anchorY, angleRad)
  local lease = assert(self._leases[record.image], "the renderer borrowed every tile lease")
  local offsetX = assert(record.offsetX, "tile visuals carry their origin x")
  local offsetY = assert(record.offsetY, "tile visuals carry their origin y")
  lease:draw(graphics, anchorX + offsetX, anchorY + offsetY, angleRad, 1, 1, -offsetX, -offsetY)
end

---@param self AlphPuzzleSurface.Renderer
---@param graphics love.graphics
---@param sequence integer cursor sequence
---@param x number cursor anchor x (retail sprite position)
---@param y number cursor anchor y (retail sprite position)
---@param elapsed integer ticks since the sequence was selected
function Renderer:_drawCursor(graphics, sequence, x, y, elapsed)
  local clip = assert(self._clips[sequence], "cursor clips publish every sequence")
  local visual = MenuVisual.sample(clip, elapsed)
  local prepared = self._prepared[visual.image]
  assert(prepared ~= nil, "the renderer prepared every cursor frame")
  -- The retail sprite position plus the frame's published origin,
  -- never a width/height guess.
  PreparedMenuVisual.drawPrepared(graphics, prepared, {
    x = x + assert(visual.offsetX, "cursor frames carry their origin x"),
    y = y + assert(visual.offsetY, "cursor frames carry their origin y"),
  })
end

-- The quit label recolors per cursor sequence exactly like the
-- retail toggle, resolving against the puzzle BG palette bank 3
-- (the same authority as the hint), never the font palette.
---@param self AlphPuzzleSurface.Renderer
---@param sequence integer cursor sequence
---@return table<string, unknown>
function Renderer:_quitPalette(sequence)
  return assert(self._quitPalettes[sequence], "quit palettes publish every cursor sequence")
end

---@param self AlphPuzzleSurface.Renderer
---@param lines table<string, unknown>[] prepared positioned lines
---@param text table<string, unknown> borrowed font renderer
---@param palette table<string, unknown> palette triple
---@param originX number window origin x on the pane
---@param originY number window origin y on the pane
---@param budget integer? revealed-glyph budget for the confirmation printer
function Renderer:_drawLines(lines, text, palette, originX, originY, budget)
  for _, line in ipairs(lines) do
    text:drawLineWithPalette(revealedTokens(line.tokens, budget), originX + line.x, originY + line.y, palette)
  end
end

---@param self AlphPuzzleSurface.Renderer
---@param graphics love.graphics
---@param status table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function Renderer:drawPair(graphics, status, plan)
  assert(not self._released, "a released puzzle renderer draws nothing")
  local view = assert(status.view, "the puzzle renderer reads the puzzle view")
  local manifest = self._manifest
  local backgrounds = assert(manifest.backgrounds, "the puzzle manifest carries its panes")
  for _, pane in ipairs(assert(plan.panes, "the puzzle plan carries its panes")) do
    if pane.id == "sub" then
      LogicalSurface.draw(graphics, pane.placement, function()
        self:_drawPrepared(graphics, assert(backgrounds.sub, "the sub pane publishes"), 0, 0)
        self:_drawPrepared(graphics, assert(backgrounds.subOverlay, "the sub overlay pane publishes"), 0, 0)
        self:_drawLines(
          assert(self._texts.hints[assert(view.puzzleId, "the puzzle view names its board")], "hints publish per board"),
          self._text4,
          self._hintPalette,
          32,
          120
        )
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
        local puzzle = assert(
          manifest.puzzles[assert(view.puzzleId, "the puzzle view names its board")],
          "boards publish per puzzle"
        )
        -- Hover and origin marks ride the background layer under the
        -- sprites as independent retail roles: the origin mark stays
        -- where the lifted tile left while the hover mark sits on
        -- its own cell (merging into the single role-3 mark when the
        -- hover is the origin itself).
        for _, mark in ipairs(view.marks or {}) do
          local patch = assert(self._patches[mark.role], "hover patches prepare every role")
          PreparedMenuVisual.drawPrepared(graphics, patch, { x = 32 + mark.x * 32, y = mark.z * 32 })
        end
        local selectedId = view.selectedTileId
        local selected = nil
        for _, tile in ipairs(assert(view.tiles, "the puzzle view publishes its tiles")) do
          local record = assert(puzzle.tiles[tile.id], "tile art publishes per tile")
          local offset = AlphPuzzleSurface.ROTATION_OFFSETS[tile.rotation]
          local anchorX = tile.x * 32 + 48 + offset[1]
          local anchorY = tile.z * 32 + 16 + offset[2]
          if tile.id == selectedId then
            selected = { record = record, tile = tile }
          else
            self:_drawTile(graphics, record, anchorX, anchorY, tile.rotation * (math.pi / 2))
          end
        end
        if selected ~= nil then
          local tile = selected.tile
          -- The origin cursor shows from the lift tick through the
          -- tap/rotation until deselection, then hides. Its anchor
          -- is the screen's visual anchor (the origin cell center
          -- until the first actual holding sample moves it), never
          -- the hover/drop bookkeeping position. The lifted tile
          -- rides the same anchor with the retail (-2,-2) selection
          -- offset plus its rotation-aware grid offset, in every
          -- selected phase including rotation.
          local anchor = assert(view.cursorAnchor, "selected tiles publish their cursor anchor")
          graphics.setColor(1, 1, 1, 0.5)
          self:_drawCursor(graphics, 3, anchor.x, anchor.y, view.originElapsed or 0)
          graphics.setColor(1, 1, 1, 1)
          local offset = AlphPuzzleSurface.ROTATION_OFFSETS[tile.rotation]
          local angle = tile.rotation * (math.pi / 2)
          if view.phase == "rotate" and view.rotateTileId == tile.id and view.rotateAngleRad ~= nil then
            angle = view.rotateAngleRad
          end
          self:_drawTile(graphics, selected.record, anchor.x + offset[1] - 2, anchor.y + offset[2] - 2, angle)
        end
        if view.phase == "clear" then
          -- The pulse blends only the tile pixels whose source palette
          -- entry sits in the clear-pulse subset: the prepared mask
          -- image is white exactly there and transparent elsewhere, so
          -- drawing it at the tile's own anchor and rotation with the
          -- blend as alpha moves those palette entries toward white
          -- and leaves every other pixel, the background, and the UI
          -- untouched.
          local blend = math.min(1, math.max(0, view.clearBlend or 0))
          if blend > 0 then
            graphics.setColor(1, 1, 1, blend)
            for _, tile in ipairs(assert(view.tiles, "the puzzle view publishes its tiles")) do
              local record = assert(puzzle.tiles[tile.id], "tile art publishes per tile")
              local pulseRecord = assert(record.pulse, "tile visuals carry their clear-pulse mask")
              local pulseLease = assert(self._pulseLeases[pulseRecord.image], "clear-pulse masks lease per tile")
              local offset = AlphPuzzleSurface.ROTATION_OFFSETS[tile.rotation]
              -- The mask rides the tile's own transform through its
              -- lease: palette-exact sampling and the published
              -- origin exactly as the tile itself draws.
              local offsetX = assert(record.offsetX, "tile visuals carry their origin x")
              local offsetY = assert(record.offsetY, "tile visuals carry their origin y")
              pulseLease:draw(
                graphics,
                tile.x * 32 + 48 + offset[1] + offsetX,
                tile.z * 32 + 16 + offset[2] + offsetY,
                tile.rotation * (math.pi / 2),
                1,
                1,
                -offsetX,
                -offsetY
              )
            end
            graphics.setColor(1, 1, 1, 1)
          end
        end
        -- The Quit label and its drop cursor share the native
        -- bottom-right window: idle voices sequence 0, a held tile
        -- the disabled sequence 2, the quit press sequence 1 for the
        -- animation only. The view's sequence clocks reset on every
        -- native selection, so played clips settle instead of
        -- wrapping on the global tick.
        local cursorSequence = assert(view.cursorSeq, "the view carries its cursor sequence")
        self:_drawLines(self._texts.quit, self._text4, self:_quitPalette(cursorSequence), 208, 168)
        self:_drawCursor(graphics, cursorSequence, 208, 168, view.cursorElapsed or 0)
        local prompt = view.prompt
        if view.confirmVisible == true then
          -- The confirmation window draws in the player's selected
          -- frame over the font's window background while its text
          -- prints; the Yes/No prompt itself appears only once the
          -- printer has finished.
          local box = AlphPuzzleSurface.CONFIRM_BOX
          -- The confirmation window and its text share the one
          -- prepared FontPal1 triple: the retail task loads
          -- member 8 into main BG bank 4, so both the fill and the
          -- glyphs resolve (1,2,15) against it -- unlike hint/Quit,
          -- which read the puzzle BG bank 3 above.
          local confirmBackground = self._confirmPalette.background
          self._window:drawWindow(box, view.frameIndex, {
            confirmBackground.r / 255,
            confirmBackground.g / 255,
            confirmBackground.b / 255,
            1,
          })
          self:_drawLines(
            self._texts.confirmQuit,
            self._text1,
            self._confirmPalette,
            box.x,
            box.y,
            view.confirmRevealed
          )
          if prompt ~= nil and prompt.visible == true and view.phase == "prompt" and self._prompt ~= nil then
            self._prompt:draw({
              active = true,
              selected = prompt.cursorIndex == 0 and "yes" or "no",
              selectionHighlighted = prompt.highlighted ~= false,
              buttons = { yes = AlphPuzzleSurface.YES_RECT, no = AlphPuzzleSurface.NO_RECT },
            })
          end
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

AlphPuzzleSurface.newRenderer = newRenderer

return AlphPuzzleSurface
