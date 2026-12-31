-- The Berry Pots native surface: the two-pane presentation plan (SUB
-- pane on top, interactive MAIN pane below), the retail pot/row/close
-- hitboxes as MenuSurface controls, and the renderer over prepared
-- borrows. Draw and pointer inverse share the identical plan; the
-- renderer only paints committed prepared records, never acquiring
-- or allocating in paint.

local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuSurface = require("libs.ui.src.MenuSurface")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class BerryPotsSurface
local BerryPotsSurface = {}

BerryPotsSurface.MAIN_NATIVE = { id = "main", width = 256, height = 192 }
BerryPotsSurface.SUB_NATIVE = { id = "sub", width = 256, height = 192 }
BerryPotsSurface.INPUT_KEY = "berry-pots"
BerryPotsSurface.INACTIVE_INPUT_KEY = "berry-pots-inactive"

local LAYER = "controls"

BerryPotsSurface.CLOSE_RECT = { x = 192, y = 160, width = 64, height = 32 }
BerryPotsSurface.STATUS_RECT = { x = 16, y = 152, width = 152, height = 32 }
BerryPotsSurface.STATUS_WIDE_RECT = { x = 16, y = 152, width = 216, height = 32 }

-- The pot touch rectangles are the retail half-open hitboxes, distinct
-- from sprite spacing: x [16+28i, 38+28i), y [88,112) below stage 3
-- and [72,104) at or above it.
---@param index integer zero-based pot index
---@param stage integer logical growth stage
---@return table<string, integer> rect
function BerryPotsSurface.potRect(index, stage)
  local tall = stage >= 3
  return {
    x = 16 + 28 * index,
    y = tall and 72 or 88,
    width = 22,
    height = tall and 32 or 24,
  }
end

-- The 2/3-row action menu geometry: outer x120, rows 16px tall on a
-- 24px pitch starting one border tile below the outer top.
---@param rows integer 2 or 3
---@param row integer zero-based row
---@return table<string, integer> rect
function BerryPotsSurface.rowRect(rows, row)
  local outerY = rows == 3 and 56 or 80
  return { x = 128, y = outerY + 8 + 24 * row, width = 112, height = 16 }
end

---@param view table<string, unknown> pots view
---@return table<string, string[]> stage kind allowlist
function BerryPotsSurface.stageKinds(view)
  local phase = view.phase
  if phase == "context" then
    return { "row" }
  end
  if phase == "idle" or phase == "growth" or phase == "watering" then
    return { "pot", "close" }
  end
  return {}
end

-- Builds the MAIN-pane controls for the current phase: the four pot
-- hitboxes and the close control while pots own input, the context
-- rows while the menu stands. Every other phase admits no controls.
---@param view table<string, unknown> pots view
---@param commands table<string, unknown> the screen's one executable command binding
---@return MenuSurface.Plan
function BerryPotsSurface.buildSurface(view, commands)
  local controls = {}
  local phase = view.phase
  local function addPotControls()
    local pots = assert(view.pots, "pot surfaces read the pot projection")
    for index = 0, 3 do
      local pot = assert(pots[index + 1], "pot surfaces carry every pot")
      local rect = BerryPotsSurface.potRect(index, pot.logicalStage or pot.stage or 0)
      controls[#controls + 1] = MenuSurface.control({
        id = "pot" .. index,
        layer = LAYER,
        gesture = "activateOnDown",
        rect = rect,
        hitRect = rect,
        action = { kind = "pot", index = index },
        children = MenuSurface.list({}),
      })
    end
    controls[#controls + 1] = MenuSurface.control({
      id = "close",
      layer = LAYER,
      gesture = "activateOnDown",
      rect = BerryPotsSurface.CLOSE_RECT,
      hitRect = BerryPotsSurface.CLOSE_RECT,
      action = { kind = "close" },
      children = MenuSurface.list({}),
    })
  end
  if phase == "context" then
    local rows = assert(view.contextRows, "context surfaces read their rows")
    for index, _ in ipairs(rows) do
      local rect = BerryPotsSurface.rowRect(#rows, index - 1)
      controls[#controls + 1] = MenuSurface.control({
        id = "row" .. (index - 1),
        layer = LAYER,
        gesture = "activateOnDown",
        rect = rect,
        hitRect = rect,
        action = { kind = "row", index = index - 1 },
        children = MenuSurface.list({}),
      })
    end
  elseif phase == "idle" or phase == "growth" or phase == "watering" then
    addPotControls()
  end
  local subset = {}
  for _, kind in ipairs(BerryPotsSurface.stageKinds(view)) do
    subset[kind] = assert(commands[kind], "pot command binding needs its " .. kind .. " definition")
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
    render = BerryPotsSurface.render,
    mapInput = BerryPotsSurface.mapInput,
  }
end

---@param geometry table<string, unknown>
---@param inputKey string
---@param view table<string, unknown> committed screen status
---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, unknown>
local function pairPlan(geometry, inputKey, view, commands)
  local main = assert(geometry.placements[BerryPotsSurface.MAIN_NATIVE.id], "a pair places main")
  local sub = assert(geometry.placements[BerryPotsSurface.SUB_NATIVE.id], "a pair places sub")
  local potsView = assert(view.view, "pot plans resolve from the pots view")
  return {
    panes = {
      { id = BerryPotsSurface.MAIN_NATIVE.id, placement = main, interactive = true },
      { id = BerryPotsSurface.SUB_NATIVE.id, placement = sub, interactive = false },
    },
    frames = geometry.frames or {},
    content = { menuSurface = BerryPotsSurface.buildSurface(potsView, commands) },
    inputKey = inputKey,
    render = BerryPotsSurface.render,
    mapInput = BerryPotsSurface.mapInput,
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
      [BerryPotsSurface.MAIN_NATIVE.id] = placement(mainRect),
      [BerryPotsSurface.SUB_NATIVE.id] = placement(subRect),
    },
    frames = {},
  }, inputKey, view, commands)
end

---@param view table<string, unknown> committed screen status
---@return string input key
local function inputKeyFor(view)
  if view.preparing == true then
    return BerryPotsSurface.INACTIVE_INPUT_KEY
  end
  return BerryPotsSurface.INPUT_KEY
end

---@param commands table<string, unknown> the screen's one executable command binding
---@return table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>>
function BerryPotsSurface.defaults(commands)
  assert(type(commands) == "table", "the pot interface binds its command set")

  local function dualDisplay(context, view)
    local geometry = ApplicationLayout.nativeDual(context, BerryPotsSurface.SUB_NATIVE, BerryPotsSurface.MAIN_NATIVE)
    if geometry == nil or geometry.placements == nil or geometry.placements[BerryPotsSurface.MAIN_NATIVE.id] == nil then
      return inactivePlan(inputKeyFor(view))
    end
    return pairPlan(geometry, inputKeyFor(view), view, commands)
  end

  local function wide(context, view)
    local geometry = ApplicationLayout.sideBySide(context, BerryPotsSurface.SUB_NATIVE, BerryPotsSurface.MAIN_NATIVE)
    if geometry == nil or geometry.placements == nil or geometry.placements[BerryPotsSurface.MAIN_NATIVE.id] == nil then
      return fractionalPair(context, true, inputKeyFor(view), view, commands)
    end
    return pairPlan(geometry, inputKeyFor(view), view, commands)
  end

  local function tall(context, view)
    local geometry = ApplicationLayout.stacked(context, BerryPotsSurface.SUB_NATIVE, BerryPotsSurface.MAIN_NATIVE)
    if geometry == nil or geometry.placements == nil or geometry.placements[BerryPotsSurface.MAIN_NATIVE.id] == nil then
      return fractionalPair(context, false, inputKeyFor(view), view, commands)
    end
    return pairPlan(geometry, inputKeyFor(view), view, commands)
  end

  return { dualDisplay = dualDisplay, nativeLike = tall, wide = wide, tall = tall }
end

-- Draws the committed whole bundle through the identical placements
-- the pointer inverse uses.
---@param resources table<string, unknown> host graphics namespace
---@param view table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function BerryPotsSurface.render(resources, view, plan)
  local graphics = assert(resources.graphics, "pot rendering requires its host graphics namespace")
  local assets = view.assets
  local renderer = type(assets) == "table" and assets.renderer or nil
  assert(
    type(renderer) == "table" and type(renderer.drawPair) == "function",
    "pot rendering requires its committed renderer port"
  )
  renderer:drawPair(graphics, view, plan)
end

-- Maps one session-inverted pointer event into native MAIN-pane
-- coordinates; the session already selected the interactive pane and
-- inverted host units exactly once.
---@param event table<string, unknown> session-inverted logical input
---@return table<string, unknown>? logical touch event, or nil when consumed
function BerryPotsSurface.mapInput(event, _, _)
  if event.outside == true then
    return nil
  end
  if event.paneId ~= BerryPotsSurface.MAIN_NATIVE.id then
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
-- codes of the caller's display strings: every STRVAR token names its
-- MessageFormat field slot in args[1], matching the retail
-- StringExpandPlaceholders buffer binding.
---@param tokens table<string, unknown> compiled message tokens
---@param values table<integer, string> substitution display strings keyed by source field slot
---@param fontDef table<string, unknown> the printing font's definition
---@return table<string, unknown> expanded token line
function BerryPotsSurface.formatTemplate(tokens, values, fontDef)
  assert(type(tokens) == "table", "pot templates carry their tokens")
  assert(type(values) == "table", "pot templates need their display values")
  local charmap = assert(fontDef.charmap, "pot templates resolve glyphs through the printing font")
  local expanded = {}
  for _, token in ipairs(tokens) do
    if token.kind == "substitution" then
      local args = token.args
      assert(
        type(args) == "table" and type(args[1]) == "number",
        "pot template substitutions name their source field slot"
      )
      local slot = args[1]
      local value = assert(values[slot], "pot template substitution " .. slot .. " has a display value")
      for char in Utf8Glyphs.iter(value) do
        expanded[#expanded + 1] = { kind = "glyph", code = charmap[char] or 0 }
      end
    else
      expanded[#expanded + 1] = token
    end
  end
  return expanded
end

---@class BerryPotsSurface.Renderer
---@field private _text1 table<string, unknown> borrowed Font1 renderer
---@field private _text4 table<string, unknown> borrowed Font4 renderer
---@field private _window table<string, unknown> borrowed window renderer
---@field private _frameIndex integer? selected player frame
---@field private _itemIcons table<string, unknown>? borrowed item icon provider
---@field private _statusPalette table<string, unknown> FontPal1 status palette triple
---@field private _closePalette table<string, unknown> close-label palette triple
---@field private _listNormalPalette table<string, unknown> list normal palette triple
---@field private _listSelectedPalette table<string, unknown> list selected palette triple
---@field private _released boolean
local Renderer = {}
Renderer.__index = Renderer

-- One manifest ink triple as a draw palette: glyph slots resolve
-- against the triple with the retail transparent index 0 as
-- background.
---@param colors table<string, unknown> { foreground, shadow, background } semantic colors
---@return table<string, unknown> palette triple
local function paletteTriple(colors)
  local function copy(color)
    assert(type(color) == "table", "pot text colors carry their components")
    return {
      r = assert(color.r, "pot text colors carry red"),
      g = assert(color.g, "pot text colors carry green"),
      b = assert(color.b, "pot text colors carry blue"),
    }
  end
  local background = copy(assert(colors.background, "pot text colors carry their background"))
  background.a = 0
  return {
    foreground = copy(assert(colors.foreground, "pot text colors carry their foreground")),
    shadow = copy(assert(colors.shadow, "pot text colors carry their shadow")),
    background = background,
  }
end

---@param opts table<string, unknown> { textColors, text1, text4, window, frameIndex, itemIcons }
---@return BerryPotsSurface.Renderer
local function newRenderer(opts)
  assert(type(opts) == "table", "pot renderer requires its options")
  assert(type(opts.text1) == "table", "pot renderer borrows its Font1 renderer")
  assert(type(opts.text4) == "table", "pot renderer borrows its Font4 renderer")
  assert(type(opts.window) == "table", "pot renderer borrows its window renderer")
  assert(opts.itemIcons == nil or type(opts.itemIcons) == "table", "pot renderer borrows its item icons")
  local textColors = assert(opts.textColors, "pot renderer borrows its ink triples")
  assert(type(textColors) == "table", "pot ink triples are a record")
  for _, role in ipairs({ "status", "close", "listNormal", "listSelected" }) do
    assert(type(textColors[role]) == "table", "the manifest publishes the " .. role .. " ink triple")
  end
  return setmetatable({
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _frameIndex = opts.frameIndex,
    _itemIcons = opts.itemIcons,
    _statusPalette = paletteTriple(textColors.status),
    _closePalette = paletteTriple(textColors.close),
    _listNormalPalette = paletteTriple(textColors.listNormal),
    _listSelectedPalette = paletteTriple(textColors.listSelected),
    _released = false,
  }, Renderer)
end

---@param self BerryPotsSurface.Renderer
---@param graphics love.graphics
---@param tiles table<string, unknown> prepared list tiles in source order
---@param tileIndex integer one-based list tile index
---@param x number tile origin x on the pane
---@param y number tile origin y on the pane
function Renderer:_drawTile(graphics, tiles, tileIndex, x, y)
  local tile = assert(tiles[tileIndex], "list tile " .. tostring(tileIndex) .. " is selected")
  tile:draw(graphics, x, y)
end

---@param self BerryPotsSurface.Renderer
---@param lines table<string, unknown>[] prepared positioned lines
---@param text table<string, unknown> borrowed font renderer
---@param palette table<string, unknown> palette triple
---@param originX number window origin x on the pane
---@param originY number window origin y on the pane
function Renderer:_drawLines(lines, text, palette, originX, originY)
  for _, line in ipairs(lines) do
    text:drawLineWithPalette(line.tokens, originX + line.x, originY + line.y, palette)
  end
end

-- Draws the source list menu: top/separator/bottom three-tile groups
-- with the focused row's highlight (+12) and the separator below it
-- (+18), row fills and centered Font4 labels in the normal ink. The
-- chosen row alone takes the selected ink pair while its feedback
-- blink shows it, swapping every two ticks.
---@param self BerryPotsSurface.Renderer
---@param graphics love.graphics
---@param view table<string, unknown> pots view
---@param visuals table<string, unknown> prepared visual tree
---@param texts table<string, unknown> prepared text view
function Renderer:_drawListMenu(graphics, view, visuals, texts)
  local tiles = assert(visuals.listMenu and visuals.listMenu.tiles, "list tiles are selected")
  local rows = assert(view.contextRows, "the menu stands over its rows")
  local count = #rows
  if count == 0 then
    return
  end
  local focused = view.focusedRow or 0
  local feedbackTicks = view.feedbackTicks or 0
  local blinking = view.phase == "contextFeedback"
  local chosenSelected = blinking and math.floor(feedbackTicks / 2) % 2 == 0
  local outerY = count == 3 and 56 or 80
  local function focusedAt(row)
    return row == focused
  end
  local function selectedAt(row)
    return focusedAt(row) and chosenSelected
  end
  local function border(base, at, highlighted)
    local tileBase = base + (highlighted and 12 or 0)
    self:_drawTile(graphics, tiles, tileBase + 1, 120, outerY + at)
    for column = 1, 14 do
      self:_drawTile(graphics, tiles, tileBase + 2, 120 + 8 * column, outerY + at)
    end
    self:_drawTile(graphics, tiles, tileBase + 3, 240, outerY + at)
  end
  border(0, 0, focusedAt(0))
  for row = 0, count - 1 do
    local rectY = outerY + 8 + 24 * row
    local palette = selectedAt(row) and self._listSelectedPalette or self._listNormalPalette
    graphics.setColor(palette.background.r / 255, palette.background.g / 255, palette.background.b / 255, 1)
    graphics.rectangle("fill", 128, rectY, 112, 16)
    graphics.setColor(1, 1, 1, 1)
    local sideBase = 3 + (focusedAt(row) and 12 or 0)
    for step = 0, 1 do
      self:_drawTile(graphics, tiles, sideBase + 1, 120, rectY + 8 * step)
      self:_drawTile(graphics, tiles, sideBase + 3, 240, rectY + 8 * step)
    end
    local role = rows[row + 1]
    local lines = assert(texts.rows and texts.rows[role], "menu rows publish their labels: " .. tostring(role))
    self:_drawLines(lines, self._text4, palette, 128, rectY)
    if row < count - 1 then
      local separatorBase = 6
      if focusedAt(row) then
        separatorBase = separatorBase + 12
      elseif focusedAt(row + 1) then
        separatorBase = separatorBase + 18
      end
      local separatorY = outerY + 24 + 24 * row
      self:_drawTile(graphics, tiles, separatorBase + 1, 120, separatorY)
      for column = 1, 14 do
        self:_drawTile(graphics, tiles, separatorBase + 2, 128 + 8 * (column - 1), separatorY)
      end
      self:_drawTile(graphics, tiles, separatorBase + 3, 240, separatorY)
    end
  end
  border(9, 24 * count, focusedAt(count - 1))
end

---@param self BerryPotsSurface.Renderer
---@param graphics love.graphics
---@param status table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function Renderer:drawPair(graphics, status, plan)
  assert(not self._released, "a released pot renderer draws nothing")
  local view = assert(status.view, "the pot renderer reads the pots view")
  local assets = assert(status.assets, "the pot renderer reads its committed assets")
  local visuals = assert(assets.visuals, "the committed assets carry their prepared visual tree")
  local texts = assert(assets.texts, "the committed assets carry their prepared text view")
  local common = assert(visuals.common, "the prepared visual tree carries its common clips")
  local elapsed = view.elapsed or 0
  local pots = assert(view.pots, "the pot renderer reads its projection")
  local effects = {}
  for _, effect in ipairs(view.growthEffects or {}) do
    if type(effect) == "table" and type(effect.index) == "number" then
      effects[effect.index] = effect
    end
  end

  local function drawBrightness()
    local brightness = view.brightness or 0
    if brightness > 0 then
      graphics.setColor(0, 0, 0, brightness / 16)
      graphics.rectangle("fill", 0, 0, 256, 192)
      graphics.setColor(1, 1, 1, 1)
    end
  end

  local function soilFrame(pot, role)
    local soil = pot.soil or 0
    assert(
      type(soil) == "number" and soil % 1 == 0 and soil >= 0,
      role .. " frame index is invalid: " .. tostring(soil)
    )
    return soil + 1
  end

  for _, pane in ipairs(assert(plan.panes, "the pot plan carries its panes")) do
    if pane.id == "sub" then
      LogicalSurface.draw(graphics, pane.placement, function()
        local top = assert(visuals.backgrounds and visuals.backgrounds.top, "the top pane is selected")
        top:draw(graphics, 0, 0)
        drawBrightness()
      end)
    elseif pane.id == "main" then
      LogicalSurface.draw(graphics, pane.placement, function()
        local bottom = assert(visuals.backgrounds and visuals.backgrounds.bottom, "the bottom pane is selected")
        bottom:draw(graphics, 0, 0)
        -- Sprite priority back-to-front: close, soil, plant, growth
        -- effect, watering can, selection cursor.
        local closeClip = view.closePressed and common.cancelPressed or common.cancel
        local closeTicks = view.closePressed and (view.closeElapsed or 0) or elapsed
        assert(closeClip ~= nil, "close clips publish")
        closeClip:sample(closeTicks * 2):draw(graphics, 224, 176)
        local soilClip = assert(common.soil, "soil clips publish")
        for index = 0, 3 do
          local pot = pots[index + 1]
          soilClip:frame(soilFrame(pot, "soil")):draw(graphics, 27 + 27 * index, 99)
        end
        for index = 0, 3 do
          local pot = pots[index + 1]
          local stage = pot.stage or 0
          assert(stage >= 0 and stage % 1 == 0, "plant stage is invalid: " .. tostring(stage))
          if stage == 1 then
            local seed = assert(common.seed, "seed clips publish")
            seed:frame(soilFrame(pot, "seed")):draw(graphics, 27 + 27 * index, 96)
          elseif stage == 2 then
            local sprout = assert(common.sprout, "sprout clips publish")
            sprout:sample((pot.clipElapsed or 0) * 2):draw(graphics, 27 + 27 * index, 96)
          elseif stage >= 3 then
            local stageRole = stage == 3 and "growing" or stage == 4 and "bloom" or stage == 5 and "ripe" or nil
            assert(stageRole ~= nil, "plant stage is invalid: " .. tostring(stage))
            local plants = assert(visuals.plants, "prepared plant groups publish")
            local plant = assert(
              plants[pot.berryKey],
              "missing prepared plant: " .. tostring(pot.berryKey) .. " stage " .. stageRole
            )
            local clip = assert(plant[stageRole], "missing prepared plant stage: " .. stageRole)
            clip:sample((pot.clipElapsed or 0) * 2):draw(graphics, 27 + 27 * index, 96)
          end
        end
        for index = 0, 3 do
          local effect = effects[index]
          if effect ~= nil then
            local growthEffect = assert(common.growthEffect, "growth effect clips publish")
            growthEffect:sample((view.growthEffectElapsed or 0) * 2):draw(graphics, 27 + 27 * index, 88)
          end
        end
        local can = view.can
        if can ~= nil and can.visible ~= false then
          local clip = can.mode == "pour" and common.canPour or common.canRest
          assert(clip ~= nil, "can clips publish")
          clip:sample((can.elapsed or 0) * 2):draw(graphics, can.x or 31, 56)
        end
        if view.cursorVisible ~= false then
          local selected = view.selectedIndex or 0
          local clip = view.cursorTall and common.cursorTall or common.cursorShort
          assert(clip ~= nil, "cursor clips publish")
          clip:sample((view.cursorElapsed or 0) * 2):draw(graphics, 27 + 27 * selected, 96)
        end
        local icons = self._itemIcons
        if icons ~= nil then
          for _, flight in ipairs(view.flights or {}) do
            if flight.berryKey ~= nil then
              -- The retail icon sprite's cell origin is its center:
              -- the flight anchor is the sprite position, so the
              -- raster draws half a cell up-left of it.
              local size = icons:dimensions(flight.berryKey)
              graphics.draw(
                icons:image(),
                icons:quadFor(flight.berryKey),
                flight.x - size.width / 2,
                flight.y - size.height / 2
              )
            end
          end
        end
        -- The close label sits over the close graphic on the lower
        -- pane, centered in its 48px window.
        self:_drawLines(
          assert(texts.closeLabel, "the close label publishes"),
          self._text4,
          self._closePalette,
          200,
          168
        )
        local role = view.messageRole
        if type(role) == "string" and role ~= "" then
          local rect = view.messageWide and BerryPotsSurface.STATUS_WIDE_RECT or BerryPotsSurface.STATUS_RECT
          local background = self._statusPalette.background
          self._window:drawWindow(rect, self._frameIndex, {
            background.r / 255,
            background.g / 255,
            background.b / 255,
            1,
          })
          local lines
          if view.messageKey ~= nil then
            lines = assert(
              texts.combos and texts.combos[view.messageKey],
              "status message " .. role .. " has no prepared lines for key " .. tostring(view.messageKey)
            )
          else
            lines = assert(texts.roles and texts.roles[role], "status messages publish their lines: " .. role)
          end
          self:_drawLines(lines, self._text1, self._statusPalette, rect.x, rect.y)
        end
        if view.contextRows ~= nil and #view.contextRows > 0 then
          self:_drawListMenu(graphics, view, visuals, texts)
        end
        drawBrightness()
      end)
    end
  end
end

function Renderer:release()
  self._released = true
end

BerryPotsSurface.newRenderer = newRenderer

return BerryPotsSurface
