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
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

---@class VoltorbFlipInterface
local VoltorbFlipInterface = {}

VoltorbFlipInterface.INFORMATION_NATIVE = { id = "information", width = 256, height = 192 }
VoltorbFlipInterface.CONTROLS_NATIVE = { id = "controls", width = 256, height = 192 }

-- The finite modal input key behind the per-open session: active only
-- while the committed bundle admits input.
VoltorbFlipInterface.INPUT_KEY = "voltorb-flip"
VoltorbFlipInterface.INACTIVE_INPUT_KEY = "voltorb-flip-inactive"

---@param inputKey string
---@return table<string, unknown> a valid inactive plan: no panes, dismissal still routes
local function inactivePlan(inputKey)
  return {
    panes = {},
    frames = {},
    content = {},
    inputKey = inputKey,
    render = VoltorbFlipInterface.render,
    mapInput = VoltorbFlipInterface.mapInput,
  }
end

---@param geometry table<string, unknown>
---@param inputKey string
---@return table<string, unknown>
local function pairPlan(geometry, inputKey)
  local information =
    assert(geometry.placements[VoltorbFlipInterface.INFORMATION_NATIVE.id], "a pair places information")
  local controls = assert(geometry.placements[VoltorbFlipInterface.CONTROLS_NATIVE.id], "a pair places controls")
  return {
    panes = {
      { id = VoltorbFlipInterface.INFORMATION_NATIVE.id, placement = information, interactive = false },
      { id = VoltorbFlipInterface.CONTROLS_NATIVE.id, placement = controls, interactive = true },
    },
    frames = geometry.frames or {},
    content = {},
    inputKey = inputKey,
    render = VoltorbFlipInterface.render,
    mapInput = VoltorbFlipInterface.mapInput,
  }
end

---@param context table<string, unknown>
---@param horizontal boolean
---@param inputKey string
---@return table<string, unknown>
local function fractionalPair(context, horizontal, inputKey)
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
  local infoRect = { x = 0, y = 0, width = 256, height = 192 }
  local controlsRect
  if horizontal then
    controlsRect = { x = 256, y = 0, width = 256, height = 192 }
  else
    controlsRect = { x = 0, y = 192, width = 256, height = 192 }
  end
  return {
    panes = {
      { id = VoltorbFlipInterface.INFORMATION_NATIVE.id, placement = placement(infoRect), interactive = false },
      { id = VoltorbFlipInterface.CONTROLS_NATIVE.id, placement = placement(controlsRect), interactive = true },
    },
    frames = {},
    content = {},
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
---@return table<string, unknown>
function VoltorbFlipInterface.dualDisplay(context, view)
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
    return inactivePlan(inputKey)
  end
  return pairPlan(geometry, inputKey)
end

---@param context table<string, unknown>
---@param view table<string, unknown>
---@return table<string, unknown>
function VoltorbFlipInterface.wide(context, view)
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
    return fractionalPair(context, true, inputKey)
  end
  return pairPlan(geometry, inputKey)
end

---@param context table<string, unknown>
---@param view table<string, unknown>
---@return table<string, unknown>
function VoltorbFlipInterface.tall(context, view)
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
    return fractionalPair(context, false, inputKey)
  end
  return pairPlan(geometry, inputKey)
end

---@param context table<string, unknown>
---@param view table<string, unknown>
---@return table<string, unknown>
function VoltorbFlipInterface.nativeLike(context, view)
  return VoltorbFlipInterface.tall(context, view)
end

---@return table<string, fun(context: table<string, unknown>, view: table<string, unknown>): table<string, unknown>>
function VoltorbFlipInterface.defaults()
  return {
    dualDisplay = VoltorbFlipInterface.dualDisplay,
    nativeLike = VoltorbFlipInterface.nativeLike,
    wide = VoltorbFlipInterface.wide,
    tall = VoltorbFlipInterface.tall,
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
  if type(record) ~= "table" or type(record.path) ~= "string" then
    return
  end
  local lease = images[record.path]
  local image = type(lease) == "table" and lease.image or nil
  if image == nil then
    return
  end
  local origin = type(record.origin) == "table" and record.origin or { x = 0, y = 0 }
  graphics.draw(
    image,
    frame.x + (nativeX - (origin.x or 0)) * scale,
    frame.y + (nativeY - (origin.y or 0)) * scale,
    0,
    scale,
    scale
  )
end

-- Source window templates in tiles: (left, top, width, height) on
-- the main message layer, the board labels, and the information
-- labels. The fifteen information windows ride the top screen; the
-- wide and small message windows ride the board message layer.
local WINDOW_TEMPLATES = {
  [0] = { x = 2, y = 19, w = 27, h = 4 },
  [1] = { x = 2, y = 21, w = 27, h = 2 },
  [2] = { x = 25, y = 4, w = 6, h = 6 },
  [3] = { x = 25, y = 21, w = 6, h = 2 },
  [4] = { x = 1, y = 1, w = 30, h = 2 },
  [5] = { x = 1, y = 3, w = 30, h = 2 },
  [6] = { x = 13, y = 6, w = 18, h = 3 },
  [7] = { x = 13, y = 10, w = 18, h = 3 },
  [8] = { x = 1, y = 14, w = 19, h = 4 },
  [9] = { x = 1, y = 19, w = 19, h = 4 },
  [10] = { x = 1, y = 15, w = 7, h = 2 },
  [11] = { x = 1, y = 5, w = 30, h = 6 },
  [12] = { x = 10, y = 14, w = 21, h = 4 },
  [13] = { x = 10, y = 19, w = 21, h = 4 },
  [14] = { x = 1, y = 17, w = 30, h = 6 },
  [15] = { x = 2, y = 7, w = 6, h = 6 },
  [16] = { x = 1, y = 15, w = 30, h = 8 },
}

local ALN_CENTER = 0x0205
local ALN_RIGHT = 0x0206
local TRNAME_CONTROL = 0xF100
local LINE_HEIGHT = 16

-- The substitution text one control splices into a line: player-name
-- controls carry the profile name, the first variable family carries
-- the buffered values by selector (the level display stands in when
-- no message value is buffered), and anything else expands empty.
---@param token table<string, unknown>
---@param inner table<string, unknown> controller view projection
---@return string?
local function substitutionText(token, inner)
  local control = token.control
  if type(control) ~= "number" then
    return nil
  end
  if control == TRNAME_CONTROL then
    local name = inner.playerName
    return type(name) == "string" and name or nil
  end
  local family = math.floor(control / 256) * 256
  if family == 0x0300 then
    local name = inner.playerName
    return type(name) == "string" and name or nil
  end
  if family == 0x0100 then
    local selector = control % 256
    if selector == 0 then
      local value = inner.substitution0
      if value == nil then
        value = inner.levelDisplay
      end
      return type(value) == "number" and tostring(math.floor(value)) or nil
    end
    if selector == 1 then
      local value = inner.substitution1
      return type(value) == "number" and tostring(math.floor(value)) or nil
    end
  end
  return nil
end

-- Expands one message token stream: substitutions splice as glyph
-- tokens through the font charmap, alignment controls ride along for
-- the line splitter, and the stream ends at its terminator.
---@param tokens table<string, unknown>
---@param inner table<string, unknown>
---@param renderer table<string, unknown>? borrowed font renderer
---@return table<string, unknown>[] expanded
local function expandTokens(tokens, inner, renderer)
  local charmap = type(renderer) == "table" and type(renderer.fontDef) == "table" and renderer.fontDef.charmap or nil
  local expanded = {}
  for _, token in ipairs(tokens) do
    if token.kind == "eos" then
      break
    elseif token.kind == "substitution" then
      local text = substitutionText(token, inner)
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

-- Runs paint in native pane coordinates: unit scale draws through
-- the frame offset directly; other scales ride the host transform
-- when the graphics namespace offers one.
---@param graphics table<string, unknown>
---@param frame table<string, unknown>
---@param scale number
---@param draw fun(ox: number, oy: number)
local function withNative(graphics, frame, scale, draw)
  if
    scale ~= 1
    and type(graphics.push) == "function"
    and type(graphics.translate) == "function"
    and type(graphics.scale) == "function"
  then
    graphics.push()
    graphics.translate(frame.x, frame.y)
    graphics.scale(scale, scale)
    draw(0, 0)
    graphics.pop()
  else
    draw(frame.x, frame.y)
  end
end

-- Draws one source window: its frame through the borrowed window
-- renderer, then its lines through the borrowed font renderer at
-- LINE_HEIGHT pitch, the last lines that fit standing in the window
-- as the source printer scrolls. Missing collaborators draw nothing.
---@param graphics table<string, unknown>
---@param assets table<string, unknown>
---@param inner table<string, unknown>
---@param frame table<string, unknown>
---@param scale number
---@param template table<string, unknown>
---@param tokens table<string, unknown>?
---@param fontField string assets field naming the font renderer
---@param revealed integer?
---@param yOffset integer? native pixel offset inside the window
local function drawWindowText(graphics, assets, inner, frame, scale, template, tokens, fontField, revealed, yOffset)
  if type(tokens) ~= "table" or #tokens == 0 then
    return
  end
  local manifest = assets.manifest
  local palette = type(manifest) == "table" and manifest.palette or nil
  local renderer = assets[fontField]
  local window = assets.window
  local hasPalette = type(palette) == "table"
    and type(palette.foreground) == "table"
    and type(palette.shadow) == "table"
    and type(palette.background) == "table"
  local hasText = hasPalette and type(renderer) == "table" and type(renderer.drawLineWithPalette) == "function"
  local hasWindow = type(window) == "table" and type(window.drawWindow) == "function"
  if not hasText and not hasWindow then
    return
  end
  local boxX, boxY = template.x * 8, template.y * 8 + (yOffset or 0)
  local boxW, boxH = template.w * 8, template.h * 8 - (yOffset or 0)
  local lines = hasText and sliceLines(splitLines(expandTokens(tokens, inner, renderer)), revealed) or {}
  local maxLines = math.max(1, math.floor(boxH / LINE_HEIGHT))
  if #lines > maxLines then
    local tail = {}
    for index = #lines - maxLines + 1, #lines do
      tail[#tail + 1] = lines[index]
    end
    lines = tail
  end
  withNative(graphics, frame, scale, function(ox, oy)
    if hasWindow and type(palette) == "table" and type(palette.background) == "table" then
      local bg = palette.background
      window:drawWindow(
        { x = ox + boxX, y = oy + boxY, width = boxW, height = boxH },
        type(inner.frameIndex) == "number" and inner.frameIndex or 0,
        { (bg.r or 0) / 255, (bg.g or 0) / 255, (bg.b or 0) / 255, 1 }
      )
    end
    if not hasText then
      return
    end
    for index, line in ipairs(lines) do
      local width = 0
      if type(renderer.lineWidth) == "function" then
        width = renderer:lineWidth(line.tokens)
      end
      local x = ox + boxX
      if line.align == "center" then
        x = ox + boxX + math.floor((boxW - width) / 2)
      elseif line.align == "right" then
        x = ox + boxX + boxW - width
      end
      renderer:drawLineWithPalette(line.tokens, x, oy + boxY + (index - 1) * LINE_HEIGHT, palette)
    end
  end)
end

-- The framed list menu the source touchscreen list builds: one
-- thirteen-tile row per option at the template pitch, labels centered
-- in their rows through the fourth font. Rectangles derive from the
-- template geometry alone; string width only centers inside a row.
---@param graphics table<string, unknown>
---@param assets table<string, unknown>
---@param inner table<string, unknown>
---@param frame table<string, unknown>
---@param scale number
local function drawListMenu(graphics, assets, inner, frame, scale)
  local options = inner.options
  local manifest = assets.manifest
  local messages = type(manifest) == "table" and manifest.messages or nil
  local renderer = assets.text4
  if type(options) ~= "table" or #options == 0 or type(messages) ~= "table" then
    return
  end
  if type(renderer) ~= "table" or type(renderer.drawLineWithPalette) ~= "function" then
    return
  end
  local palette = manifest.palette
  if type(palette) ~= "table" or type(palette.background) ~= "table" then
    return
  end
  local topTile = 17 - 3 * #options
  withNative(graphics, frame, scale, function(ox, oy)
    for index, messageId in ipairs(options) do
      local tokens = messages[messageId]
      if type(tokens) == "table" then
        local boxX = ox + 18 * 8
        local boxY = oy + (topTile + 1 + 3 * (index - 1)) * 8
        local boxW = 13 * 8
        if
          type(graphics.setColor) == "function"
          and type(graphics.rectangle) == "function"
          and type(palette) == "table"
        then
          local bg = palette.background
          if inner.menuCursor == index - 1 then
            graphics.setColor((bg.r or 0) / 510, (bg.g or 0) / 510, (bg.b or 0) / 510, 1)
          else
            graphics.setColor((bg.r or 0) / 255, (bg.g or 0) / 255, (bg.b or 0) / 255, 1)
          end
          graphics.rectangle("fill", boxX, boxY, boxW, 16)
          graphics.setColor(1, 1, 1, 1)
        end
        local line = splitLines(expandTokens(tokens, inner, renderer))[1]
        if line ~= nil then
          local width = 0
          if type(renderer.lineWidth) == "function" then
            width = renderer:lineWidth(line.tokens)
          end
          renderer:drawLineWithPalette(line.tokens, boxX + math.floor((boxW - width) / 2), boxY, palette)
        end
      end
    end
  end)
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
  local screens = type(manifest.screens) == "table" and manifest.screens or {}
  local inner = type(view.view) == "table" and view.view or view
  if infoPane ~= nil then
    local frame = infoPane.placement.frame
    local scale = frame.width / 256
    local role = type(inner.screenRole) == "string" and inner.screenRole or "coins"
    drawRecord(graphics, images, screens[role] or screens.coins, frame, scale, 0, 0)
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
    for _, label in ipairs(subLabels[role] or subLabels.coins) do
      drawWindowText(
        graphics,
        assets,
        inner,
        frame,
        scale,
        WINDOW_TEMPLATES[label[1]],
        messages[label[2]],
        label[3],
        nil,
        label[4]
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
  end
  if boardPane == nil then
    return
  end
  local frame = boardPane.placement.frame
  local scale = frame.width / 256
  drawRecord(graphics, images, screens.board, frame, scale, 0, 0)
  local cards = type(inner.cards) == "table" and inner.cards or {}
  local cardManifest = type(manifest.cards) == "table" and manifest.cards or {}
  local shared = type(cardManifest.shared) == "table" and cardManifest.shared or {}
  local faces = type(cardManifest.faces) == "table" and cardManifest.faces or {}
  local memoManifest = type(manifest.memo) == "table" and manifest.memo or {}
  for cardId = 0, 24 do
    local card = cards[cardId + 1]
    if type(card) == "table" then
      local col = cardId % 5
      local row = math.floor(cardId / 5)
      local x, y = 8 + 32 * col, 8 + 32 * row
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
            drawRecord(graphics, images, memoManifest[flag], frame, scale, x + offsets[index][1], y + offsets[index][2])
          end
        end
      end
    end
  end
  -- The memo selector dims the board backdrop alone; hints, sprites,
  -- and text stay lit. The board labels ride the text layer.
  drawDim(graphics, frame, inner.dimBG0)
  local messages = type(manifest.messages) == "table" and manifest.messages or {}
  drawWindowText(
    graphics,
    assets,
    inner,
    frame,
    scale,
    WINDOW_TEMPLATES[2],
    messages[inner.memoOpen == true and 7 or 6],
    "text4",
    nil,
    0
  )
  drawWindowText(graphics, assets, inner, frame, scale, WINDOW_TEMPLATES[3], messages[8], "text4", nil, 0)
  -- The hint totals ride the board screen outside the card grid: two
  -- points digits and one voltorb digit per row and column, at the
  -- source tile anchors. They draw only while a round exists to hint at.
  local hint = type(manifest.hint) == "table" and manifest.hint or {}
  local pointsDigits = type(hint.pointsDigits) == "table" and hint.pointsDigits or {}
  local voltorbDigits = type(hint.voltorbDigits) == "table" and hint.voltorbDigits or {}
  if inner.state ~= nil and inner.state ~= "idle" then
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
  if type(sprites.panel) == "table" then
    drawSprite(
      graphics,
      images,
      mainSequence(manifest, sprites.panel.seq),
      sprites.panel.ticks or 0,
      frame,
      scale,
      sprites.panel.x,
      sprites.panel.y,
      true
    )
  end
  if type(sprites.flags) == "table" then
    for _, flag in ipairs(sprites.flags) do
      drawSprite(
        graphics,
        images,
        mainSequence(manifest, flag.seq),
        flag.ticks or 0,
        frame,
        scale,
        flag.x,
        flag.y,
        false
      )
    end
  end
  if type(sprites.exitSprite) == "table" then
    drawSprite(
      graphics,
      images,
      mainSequence(manifest, sprites.exitSprite.seq),
      sprites.exitSprite.ticks or 0,
      frame,
      scale,
      sprites.exitSprite.x,
      sprites.exitSprite.y,
      false
    )
  end
  if type(sprites.memoIcon) == "table" then
    drawSprite(
      graphics,
      images,
      mainSequence(manifest, sprites.memoIcon.seq),
      sprites.memoIcon.ticks or 0,
      frame,
      scale,
      sprites.memoIcon.x,
      sprites.memoIcon.y,
      false
    )
  end
  if type(sprites.quitIcon) == "table" then
    drawSprite(
      graphics,
      images,
      mainSequence(manifest, sprites.quitIcon.seq),
      sprites.quitIcon.ticks or 0,
      frame,
      scale,
      sprites.quitIcon.x,
      sprites.quitIcon.y,
      false
    )
  end
  if type(sprites.flipEffect) == "table" then
    drawSprite(
      graphics,
      images,
      mainSequence(manifest, sprites.flipEffect.seq),
      sprites.flipEffect.ticks or 0,
      frame,
      scale,
      sprites.flipEffect.x,
      sprites.flipEffect.y,
      false
    )
  end
  if type(sprites.cursor) == "table" then
    drawSprite(
      graphics,
      images,
      cursorSequence(manifest, sprites.cursor.bank, sprites.cursor.seq),
      sprites.cursor.ticks or 0,
      frame,
      scale,
      sprites.cursor.x,
      sprites.cursor.y,
      false
    )
  end
  if type(sprites.memoCursor) == "table" then
    drawSprite(
      graphics,
      images,
      cursorSequence(manifest, sprites.memoCursor.bank, sprites.memoCursor.seq),
      sprites.memoCursor.ticks or 0,
      frame,
      scale,
      sprites.memoCursor.x,
      sprites.memoCursor.y,
      false
    )
  end
  -- The menu and confirm dim covers every board layer except the
  -- message layer, which draws over it.
  drawDim(graphics, frame, inner.dimMain)
  local messageId = inner.messageId
  if type(messageId) == "number" and messages[messageId] ~= nil then
    if messageId >= 29 and messageId <= 32 then
      drawWindowText(graphics, assets, inner, frame, scale, WINDOW_TEMPLATES[1], messages[messageId], "text1", nil, 0)
    elseif messageId >= 14 then
      drawWindowText(
        graphics,
        assets,
        inner,
        frame,
        scale,
        WINDOW_TEMPLATES[0],
        messages[messageId],
        "text1",
        inner.printerRevealed,
        0
      )
    end
  end
  drawListMenu(graphics, assets, inner, frame, scale)
  if type(inner.prompt) == "table" and type(assets.prompt) == "table" and type(assets.prompt.draw) == "function" then
    assets.prompt:draw(inner.prompt)
  end
end

return VoltorbFlipInterface
