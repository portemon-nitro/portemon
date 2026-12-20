-- The lazy field-owned Safari decoration preparation leaf: one
-- finite image demand set (the overlay-108 arrangement closure) and
-- the renderer over borrowed owners. At most one active per-open
-- lease exists; preparation advances the shared semantic demand and
-- one scoped pooled image candidate without blocking, and release
-- returns every borrowed image exactly once. Borrowed fonts, window
-- renderer, image pool, filesystem, and derived request service are
-- never released here. The renderer port lives beside the lease
-- because it is built over the candidate's prepared visuals.

local FieldRenderer = require("libs.hgss.src.presentation.FieldRenderer")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local Matrix4 = require("libs.math.src.Matrix4")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuPainter = require("libs.hgss.src.ui.MenuPainter")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local SafariDecorationCache = require("libs.assets.src.SafariDecorationCache")
local SafariDecorationInterface = require("game.hgss.src.safari.SafariDecorationInterface")
local SafariObjectModelCache = require("libs.assets.src.SafariObjectModelCache")
local SafariObjectModels = require("libs.hgss.src.presentation.SafariObjectModels")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")
local WindowTextLayout = require("libs.hgss.src.ui.WindowTextLayout")

-- The preview's neutral lighting environment: the retail model
-- view stores the time-of-day fact but draws under the GX default
-- lights with fog off; one white key record over a mid ambient
-- reproduces that unlit-by-band presentation for every object.
local PREVIEW_ENVIRONMENT = (function()
  local function slot(enabled)
    return {
      enabled = enabled,
      colorRgb555 = 0x7FFF,
      vectorFx12 = { 0, 2896, 2896 },
    }
  end
  local fogTable = {}
  for index = 1, 32 do
    fogTable[index] = 0
  end
  local edgeColors = {}
  for index = 0, 7 do
    edgeColors[index] = 0
  end
  return {
    lighting = {
      records = {
        {
          endHalfSeconds = 0,
          lights = { slot(true), slot(true), slot(false), slot(false) },
          diffuseRgb555 = 0x7FFF,
          ambientRgb555 = 0x3DEF,
          specularRgb555 = 0,
          emissionRgb555 = 0,
        },
      },
    },
    edgeColors = edgeColors,
    fog = { enabled = false, color = 0, offset = 0, slope = 0, alpha = 0, table = fogTable },
  }
end)()

-- Native refusal messages by controller error kind (bank 430 ids
-- four through seven in source result order).
local ERROR_MESSAGES = {
  noSpace = 4,
  notOnLand = 5,
  notByWater = 6,
  areaFull = 7,
}

---@param record table<string, unknown>
---@return integer width
---@return integer height
local function recordDims(record)
  local width = assert(record.width, "manifest images carry their width")
  local height = assert(record.height, "manifest images carry their height")
  return width, --[[@as integer]]
    height --[[@as integer]]
end

---@class SafariDecorationPreview
---@field _set table<string, unknown> object-model pool handle (demand-realized)
---@field _renderer table<string, unknown> shared scene renderer
---@field _canvas love.Canvas native-size model target, created at preparation
---@field _manifestCamera table<string, unknown> authored camera facts
---@field _committedKey string? model key of the committed preview
---@field _pendingKey string? model key being cooperatively prepared
---@field _committed table<string, unknown>? committed realization (instance + items)
---@field _committedItems table<string, unknown>? draw items sampled at the last fixed tick
---@field _released boolean
local Preview = {}
Preview.__index = Preview

---@class SafariDecorationRenderer
---@field _manifest table<string, unknown> borrowed semantic manifest
---@field _prepared table<string, table<string, unknown>> path-keyed prepared visuals
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _prompt table<string, unknown>? borrowed prompt renderer
---@field _window table<string, unknown> borrowed window frame renderer
---@field _frameIndex integer selected player window frame index
---@field _frameAvailable table<string, unknown>? prepared list-frame available visual
---@field _frameUnavailable table<string, unknown>? prepared list-frame unavailable visual
---@field _preview SafariDecorationPreview?
---@field _manifestCamera table<string, unknown>?
---@field _released boolean
local Renderer = {}
Renderer.__index = Renderer

---@param graphics love.graphics
---@param prepared table<string, unknown>
---@param x number
---@param y number
local function drawAt(graphics, prepared, x, y)
  if prepared ~= nil then
    PreparedMenuVisual.drawPrepared(graphics, prepared, { x = x, y = y })
  end
end

---@param self SafariDecorationRenderer
---@param graphics love.graphics
---@param path string
---@param x number
---@param y number
function Renderer:_drawImage(graphics, path, x, y)
  drawAt(graphics, self._prepared[path], x, y)
end

-- Samples one manifest clip frame at a fixed-tick count from the
-- compiled playback policy: a looping suffix starts at loopFrom after
-- the first pass, while a one-shot clamps on its terminal frame.
---@param clip table<string, unknown>
---@param tick integer
---@return table<string, unknown>? frame record
local function clipFrameAt(clip, tick)
  local frames = clip.frames
  if type(frames) ~= "table" or #frames == 0 then
    return nil
  end
  if #frames == 1 then
    return frames[1]
  end
  local total = clip.totalTicks
  if type(total) ~= "number" or total <= 0 then
    total = 0
    for _, frame in ipairs(frames) do
      total = total + (frame.ticks or 1)
    end
  end
  local elapsed = math.max(0, tick)
  local first = 1
  if clip.playback == "loop" then
    local loopFrom = clip.loopFrom
    if type(loopFrom) ~= "number" or loopFrom < 1 or loopFrom > #frames then
      loopFrom = 1
    end
    if elapsed >= total then
      local suffixTicks = 0
      for index = loopFrom, #frames do
        suffixTicks = suffixTicks + (frames[index].ticks or 1)
      end
      if suffixTicks <= 0 then
        suffixTicks = total
      end
      elapsed = (elapsed - total) % suffixTicks
      first = loopFrom
    end
  elseif elapsed >= total then
    return frames[#frames]
  end
  local walked = 0
  for index = first, #frames do
    walked = walked + (frames[index].ticks or 1)
    if elapsed < walked then
      return frames[index]
    end
  end
  return frames[#frames]
end

---@param self SafariDecorationRenderer
---@param graphics love.graphics
---@param sequenceId integer zero-based sprite sequence
---@param tick integer fixed-tick clock from the committed view
---@param x number sprite anchor x (retail sprite position)
---@param y number sprite anchor y
function Renderer:_drawSprite(graphics, sequenceId, tick, x, y)
  local sprites = self._manifest.sprites
  local clip = type(sprites) == "table" and sprites[sequenceId + 1] or nil
  if clip == nil then
    return
  end
  local frame = clipFrameAt(clip, tick)
  if frame == nil then
    return
  end
  drawAt(graphics, self._prepared[frame.image], x, y)
end

-- One field-font palette slot as byte-valued RGB for the palette
-- shader. Source MAKE_TEXT_COLOR(fg, shadow, bg) slots index the
-- selected font palette (Font0 for window text/pages, Font1 for the
-- refusal window, Font4 for object names/back label).
---@param renderer table<string, unknown>
---@param slot integer
---@return { r: number, g: number, b: number }
local function fontSlot(renderer, slot)
  local fontDef = renderer.fontDef
  local palette = fontDef and fontDef.palette
  local color = type(palette) == "table" and palette[slot + 1] or nil
  assert(type(color) == "table", "decoration text requires font palette slot " .. tostring(slot))
  local r = assert(tonumber(color.r or color[1]), "font palette slot carries red")
  local g = assert(tonumber(color.g or color[2]), "font palette slot carries green")
  local b = assert(tonumber(color.b or color[3]), "font palette slot carries blue")
  if r > 1 or g > 1 or b > 1 then
    return { r = r, g = g, b = b }
  end
  return { r = r * 255, g = g * 255, b = b * 255 }
end

---@param renderer table<string, unknown>
---@param foregroundSlot integer
---@param shadowSlot integer
---@param backgroundSlot integer
---@return { foreground: { r: number, g: number, b: number }, shadow: { r: number, g: number, b: number }, background: { r: number, g: number, b: number } }
local function textPalette(renderer, foregroundSlot, shadowSlot, backgroundSlot)
  return {
    foreground = fontSlot(renderer, foregroundSlot),
    shadow = fontSlot(renderer, shadowSlot),
    background = fontSlot(renderer, backgroundSlot),
  }
end

-- Native AddTextPrinter renders from a window-local pixel origin, clips
-- every glyph to the window content rectangle, and advances one font
-- line height for each explicit line break. WindowTextLayout resolves
-- those source controls over the generated font definition.
---@param renderer table<string, unknown>
---@param text string
---@return table<string, unknown>[]
local function stringTokens(renderer, text)
  local fontDef = assert(renderer.fontDef, "decoration text requires its committed font definition")
  local charmap = assert(fontDef.charmap, "decoration text requires its font charmap")
  local tokens = {}
  for _, char in Utf8Glyphs.each(text) do
    local code = charmap[char] or 0
    tokens[#tokens + 1] = { kind = "glyph", code = code, text = char }
  end
  return tokens
end

---@param renderer table<string, unknown>
---@param tokens table<string, unknown>[]
---@param replacements table<number, table<string, unknown>[]|string>
---@return table<string, unknown>[]
local function expandedTokens(renderer, tokens, replacements)
  local out = {}
  for _, token in ipairs(tokens) do
    if token.kind == "substitution" then
      local args = token.args
      local key = (type(args) == "table" and args[1] or 0) + 1
      local replacement = assert(replacements[key], "expanded messages resolve every buffer")
      if type(replacement) == "table" then
        for _, spliced in ipairs(replacement) do
          out[#out + 1] = spliced
        end
      else
        for _, spliced in ipairs(stringTokens(renderer, replacement)) do
          out[#out + 1] = spliced
        end
      end
    else
      out[#out + 1] = token
    end
  end
  return out
end

---@param tokens table<string, unknown>[]
---@return boolean
local function hasLineBreak(tokens)
  for _, token in ipairs(tokens) do
    if token.kind == "line_break" then
      return true
    end
  end
  return false
end

-- Draws one token stream inside its native window content rectangle.
-- The optional local origin is the source print coordinate inside the
-- window; line breaks, cursor pins, and alignment come from the one
-- window text layout owner, and every glyph is clipped to the window.
---@param graphics love.graphics
---@param renderer table<string, unknown>
---@param tokens table<string, unknown>[]
---@param box { x: number, y: number, width: number, height: number }
---@param palette table<string, unknown>
---@param originX number?
---@param originY number?
local function drawTokensInBox(graphics, renderer, tokens, box, palette, originX, originY)
  local localX = originX or 0
  local localY = originY or 0
  if hasLineBreak(tokens) then
    local fontDef = assert(renderer.fontDef, "decoration text requires its committed font definition")
    local lines = WindowTextLayout.layout(tokens, fontDef, {
      width = box.width --[[@as integer]],
      x = localX,
      y = localY,
    })
    LogicalSurface.clip(graphics, box, function()
      for _, line in ipairs(lines) do
        if #line.tokens > 0 then
          renderer:drawLineWithPalette(line.tokens, box.x + line.x, box.y + line.y, palette)
        end
      end
    end)
    return
  end
  LogicalSurface.clip(graphics, box, function()
    renderer:drawLineWithPalette(tokens, box.x + localX, box.y + localY, palette)
  end)
end

---@param self SafariDecorationRenderer
---@param graphics love.graphics
---@param tokens table<string, unknown>?
---@param box { x: number, y: number, width: number, height: number }
---@param palette table<string, unknown>
---@param renderer table<string, unknown>?
---@param originX number?
---@param originY number?
function Renderer:_drawTokens(graphics, tokens, box, palette, renderer, originX, originY)
  if tokens == nil then
    return
  end
  renderer = renderer or self._text0
  drawTokensInBox(graphics, renderer, tokens, box, palette, originX, originY)
end

---@param self SafariDecorationRenderer
---@param graphics love.graphics
---@param messageId integer
---@param box { x: number, y: number, width: number, height: number }
---@param palette table<string, unknown>
---@param renderer table<string, unknown>?
---@param originX number?
---@param originY number?
function Renderer:_drawMessage(graphics, messageId, box, palette, renderer, originX, originY)
  self:_drawTokens(graphics, self._manifest.messages[messageId], box, palette, renderer, originX, originY)
end

-- Draws one message with its buffer substitutions expanded: each
-- substitution token splices its replacement tokens (or plain string
-- glyphs) into the token stream, exactly the native BufferString /
-- BufferInteger expansion the retail print routines perform.
---@param self SafariDecorationRenderer
---@param graphics love.graphics
---@param tokens table<string, unknown>[]
---@param replacements table<number, table<string, unknown>[]|string> one-based by buffer index
---@param box { x: number, y: number, width: number, height: number }
---@param palette table<string, unknown>
---@param renderer table<string, unknown>?
---@param originX number?
---@param originY number?
function Renderer:_drawExpanded(graphics, tokens, replacements, box, palette, renderer, originX, originY)
  renderer = renderer or self._text0
  self:_drawTokens(graphics, expandedTokens(renderer, tokens, replacements), box, palette, renderer, originX, originY)
end

-- The six current-page object names over their native list-frame
-- cells: each occupied slot draws its available or unavailable
-- frame (the controller's one placeability verdict, the same one
-- choosing reads) and its Font4 name centered in the 14-character
-- name window; empty slots stay blank. Retail window geometry:
-- tile (1 + col*16, 6 + row*5), 14x2 characters.
---@param self SafariDecorationRenderer
---@param graphics love.graphics
---@param view table<string, unknown> controller view
function Renderer:_drawObjectList(graphics, view)
  local entries = view.entries
  if type(entries) ~= "table" then
    return
  end
  local namePalette = textPalette(self._text4, 1, 2, 0)
  for hit = 0, 5 do
    local entry = entries[hit + 1]
    if entry ~= nil and type(entry.objectId) == "number" then
      local rect = SafariDecorationInterface.CELL_RECTS[hit + 1]
      local cellX, cellY = rect.x, rect.y
      local frame = entry.placeable == true and self._frameAvailable or self._frameUnavailable
      if frame ~= nil then
        drawAt(graphics, frame, cellX, cellY)
      end
      local tokens = self._manifest.messages[14 + entry.objectId]
      if tokens ~= nil then
        local width = self._text4:lineWidth(tokens)
        local localX = math.max(0, math.floor((112 - width) / 2))
        self:_drawTokens(graphics, tokens, {
          x = cellX + 8,
          y = cellY + 8,
          width = 112,
          height = 16,
        }, namePalette, self._text4, localX, 0)
      end
    end
  end
end

-- The stage-owned sub-pane texts, printed from the bank-430 tokens
-- exactly where the retail routines print them: the capacity line,
-- page template, and back label belong to the list; the selected-name
-- window belongs to confirmation (and clears the page readout there);
-- the refusal line stands in its opaque framed window over the list in
-- the message stage. Each print stays clipped to its source window.
---@param self SafariDecorationRenderer
---@param graphics love.graphics
---@param view table<string, unknown> controller view
function Renderer:_drawSubTexts(graphics, view)
  local stage = view.stage
  local selectedId = view.selectedObjectId
  local windowPalette = textPalette(self._text0, 3, 4, 0)
  local namePalette = textPalette(self._text4, 1, 2, 0)
  local capacityBox = { x = 16, y = 8, width = 224, height = 16 }
  local backBox = { x = 200, y = 168, width = 48, height = 24 }
  local pageBox = { x = 104, y = 168, width = 48, height = 16 }
  local nameBox = { x = 72, y = 64, width = 112, height = 16 }
  local errorBox = { x = 16, y = 168, width = 216, height = 16 }
  -- The back label centers in its window (W2 at tiles (25,21),
  -- 6 wide) four pixels below the window top, like the native
  -- back-button state print. Font4 ink follows the source button
  -- colors: states 0/1 use MAKE_TEXT_COLOR(7,15,0); state 2
  -- (confirmation) uses MAKE_TEXT_COLOR(1,2,0).
  local function drawBackLabel()
    local tokens = self._manifest.messages[8]
    if tokens ~= nil then
      local width = self._text4:lineWidth(tokens)
      local localX = math.max(0, math.floor((48 - width) / 2))
      local palette = stage == "confirmPlace" and namePalette or textPalette(self._text4, 7, 15, 0)
      self:_drawTokens(graphics, tokens, backBox, palette, self._text4, localX, 4)
    end
  end
  -- The list windows (capacity, back label, page readout) persist
  -- under the refusal message exactly like the native window
  -- ownership: showing an error touches only its own window.
  if stage == "selectObject" or stage == "message" then
    -- Remaining-capacity line: message 2 with the slots-left buffer,
    -- or the full-area message 3 when nothing fits.
    local slotsLeft = view.slotsLeft or 0
    if slotsLeft == 0 then
      self:_drawMessage(graphics, 3, capacityBox, windowPalette)
    else
      self:_drawExpanded(
        graphics,
        self._manifest.messages[2],
        { string.format("%2d", slotsLeft) },
        capacityBox,
        windowPalette
      )
    end
    drawBackLabel()
    -- The native page template (message 12) with the page and page
    -- count buffers, never a hand-formatted readout.
    local pageTemplate = self._manifest.messages[12]
    if pageTemplate ~= nil then
      self:_drawExpanded(
        graphics,
        pageTemplate,
        { tostring(view.page + 1), tostring(view.numPages) },
        pageBox,
        windowPalette
      )
    end
    if stage == "message" and view.error ~= nil then
      local messageId = ERROR_MESSAGES[view.error]
      if messageId ~= nil then
        -- ShowErrorMessage fills the error window with palette slot
        -- 15, frames it with the player's selected user frame, and
        -- prints the refusal in Font1 with MAKE_TEXT_COLOR(1, 2, 15).
        assert(self._window, "the decoration renderer borrows the shared window renderer"):drawWindow(
          errorBox,
          self._frameIndex,
          self._text1:windowBackgroundColor()
        )
        self:_drawMessage(graphics, messageId, errorBox, textPalette(self._text1, 1, 2, 15), self._text1)
      end
    end
  elseif stage == "confirmPlace" and type(selectedId) == "number" then
    drawBackLabel()
    -- Message 0 buffered with the selected object's name, expanded
    -- into the line exactly like the native print routine, plus the
    -- selected-name window the retail prints on entering
    -- confirmation.
    self:_drawExpanded(
      graphics,
      self._manifest.messages[0],
      { self._manifest.messages[14 + selectedId] },
      capacityBox,
      windowPalette
    )
    local nameTokens = self._manifest.messages[14 + selectedId]
    if nameTokens ~= nil then
      local width = self._text4:lineWidth(nameTokens)
      local localX = math.max(0, math.floor((112 - width) / 2))
      self:_drawTokens(graphics, nameTokens, nameBox, namePalette, self._text4, localX, 0)
    end
  end
end

---@param self SafariDecorationRenderer
---@param graphics love.graphics
---@param view table<string, unknown> committed screen status
---@param plan table<string, unknown> published application plan
function Renderer:drawPair(graphics, view, plan)
  assert(not self._released, "a released decoration renderer draws nothing")
  local controllerView = assert(view.view, "decoration rendering reads the controller view")
  local stage = controllerView.stage
  local screens = self._manifest.screens
  for _, pane in ipairs(plan.panes or {}) do
    if pane.id == "main" then
      local backdrop = assert(screens.backdrop, "the manifest carries the model backdrop")
      local model = assert(screens.model, "the manifest carries the model screen")
      LogicalSurface.draw(graphics, pane.placement, function()
        -- Retail BG priorities draw member 2 (MAIN_3, priority 3)
        -- behind member 3 (MAIN_2, priority 1). The manifest roles
        -- name those source selections (model=2, backdrop=3).
        self:_drawImage(graphics, model.image, 0, 0)
        self:_drawImage(graphics, backdrop.image, 0, 0)
        local preview = self._preview
        if preview ~= nil and type(controllerView.previewCamera) == "table" then
          preview:draw(graphics, controllerView.previewCamera)
        end
        -- The description prints on MAIN_1 (priority 0), in front of
        -- the 3D layer, in its 28x6-tile window at pixel (16, 144)
        -- using Font0 and MAKE_TEXT_COLOR(1, 2, 0). It remains while
        -- the list confirmation overlays the sub screen.
        local selectedId = controllerView.selectedObjectId
        if type(selectedId) == "number" then
          local description = self._manifest.messages[38 + selectedId]
          if description ~= nil then
            self:_drawTokens(
              graphics,
              description,
              { x = 16, y = 144, width = 224, height = 48 },
              textPalette(self._text0, 1, 2, 0),
              self._text0
            )
          end
        end
      end)
    elseif pane.id == "sub" then
      local record = stage == "confirmPlace" and screens.confirm or screens.list
      record = assert(record, "the manifest carries the sub screen variant")
      LogicalSurface.draw(graphics, pane.placement, function()
        self:_drawImage(graphics, record.image, 0, 0)
        local tick = controllerView.tickCount or 0
        if stage == "selectObject" or stage == "message" then
          -- The populated list also stands beneath the modal error:
          -- retail shows the refusal window over the list, never a
          -- blank list background.
          self:_drawObjectList(graphics, controllerView)
          -- Retail cursor, back-button, and page-arrow sprites over
          -- the list: cursor sequence follows the back-row state,
          -- arrows show their enabled/disabled sequences by page.
          local cursor = controllerView.cursorPos
          if cursor == 6 then
            self:_drawSprite(graphics, 1, tick, 224, 180)
          elseif type(cursor) == "number" and cursor >= 0 and cursor <= 5 then
            local rect = SafariDecorationInterface.CELL_RECTS[cursor + 1]
            self:_drawSprite(graphics, 0, tick, rect.x, rect.y)
          end
          local page = controllerView.page or 0
          local numPages = controllerView.numPages or 1
          local pressDir = controllerView.pagePressDir
          local prevSeq = pressDir == -1 and 6 or (page == 0 and 7 or 5)
          local nextSeq = pressDir == 1 and 9 or (page >= numPages - 1 and 10 or 8)
          self:_drawSprite(graphics, prevSeq, tick, 32, 176)
          self:_drawSprite(graphics, nextSeq, tick, 72, 176)
        end
        local backSeq = stage == "confirmPlace" and 4 or (controllerView.backPressed == true and 3 or 2)
        local backTick = controllerView.backPressed == true and controllerView.backPressElapsed or tick
        self:_drawSprite(graphics, backSeq, backTick, 224, 180)
        self:_drawSubTexts(graphics, controllerView)
        if stage == "confirmPlace" and self._prompt ~= nil and controllerView.prompt ~= nil then
          -- The shared compact prompt, drawn from the shared prompt
          -- controller's own status at the retail placement.
          self._prompt:draw(controllerView.prompt)
        end
        local surface = type(plan.content) == "table" and plan.content.menuSurface or nil
        if surface ~= nil and MenuSurface.isPlan(surface) then
          MenuSurface.draw(surface, MenuPainter.new(graphics, {}))
        end
      end)
    end
  end
  -- Native BeginNormalPaletteFade dims every plane on both displays
  -- during the entry and exit ramps.
  local brightness = view.brightness
  if type(brightness) == "number" and brightness > 0 then
    local alpha = math.min(1, brightness / 16)
    for _, pane in ipairs(plan.panes or {}) do
      if type(pane.placement) == "table" then
        LogicalSurface.draw(graphics, pane.placement, function()
          graphics.setColor(0, 0, 0, alpha)
          graphics.rectangle("fill", 0, 0, 256, 192)
          graphics.setColor(1, 1, 1, 1)
        end)
      end
    end
  end
end

-- Prepares one selection cooperatively on the screen's fixed tick,
-- never in paint and never blocking: a new key enrolls its sources
-- and polls its candidate generation once per tick through
-- tryRealize(), so a cold selection advances the field without
-- stalling it and any selection change -- a newer key, a return to
-- the committed key, or Back -- retires the superseded candidate
-- generation whole (only the latest pending key can commit). On
-- commit the previous committed generation retires and the model
-- instances fresh (retail unloads and reloads on every selection
-- change, so revisiting a model restarts its animation).
-- A nil key (Back row or an empty slot) is an explicit empty
-- generation: the committed instance is discarded, so reselecting
-- the same model later starts its animation over.
---@param self SafariDecorationPreview
---@param modelKey string?
---@return string? committed model key after this attempt
function Preview:prepareSelection(modelKey)
  assert(not self._released, "a released decoration preview prepares nothing")
  if modelKey == nil then
    SafariObjectModels.discardCandidate(self._set)
    self._committed = nil
    self._committedKey = nil
    self._committedItems = nil
    self._pendingKey = nil
    SafariObjectModels.retireCommitted(self._set)
    return nil
  end
  if self._committedKey == modelKey and self._committed ~= nil then
    -- Returning to the committed model retires any candidate that
    -- was staged in between; its borrows and tickets die with its
    -- generation pool instead of lingering unnamed.
    SafariObjectModels.discardCandidate(self._set)
    self._pendingKey = nil
    return modelKey
  end
  if self._pendingKey ~= modelKey then
    self._pendingKey = modelKey
    -- Staging a new candidate releases the superseded generation.
    SafariObjectModels.prefetch(self._set, modelKey)
  end
  local entry = SafariObjectModels.tryRealize(self._set, modelKey)
  if entry == nil then
    return self._committedKey
  end
  local staged = SafariObjectModels.instantiate(self._set, modelKey)
  self._committed = staged
  self._committedKey = modelKey
  self._pendingKey = nil
  self._committedItems = staged.staticItems
  if staged.instance ~= nil then
    -- Stage the initial pose at frame zero without advancing the
    -- animation clock: the key admits only once a complete
    -- first frame can paint, on this same tick.
    staged.instance:evaluatePose()
    local items = staged.instance:drawItems(assert(staged.renderMeshesById))
    for _, item in ipairs(items) do
      item.modelKey = modelKey
    end
    self._committedItems = items
  end
  return modelKey
end

-- Advances the committed instance by one fixed tick and samples
-- its draw items for the next paint. Drawing only blits the
-- sampled items, so frames rendered without a tick keep the same
-- animation state and ticks without renders still advance it.
---@param self SafariDecorationPreview
function Preview:updateFixed()
  local committed = self._committed
  if committed == nil then
    return
  end
  local instance = committed.instance
  if instance ~= nil then
    instance:updateFixed()
    instance:evaluatePose()
    local items = instance:drawItems(assert(committed.renderMeshesById))
    for _, item in ipairs(items) do
      item.modelKey = self._committedKey
    end
    self._committedItems = items
  end
end

-- The authored preview camera in runtime units: the manifest's
-- opening angle indices, field-of-view index, and clipping planes
-- converted once from native model units (16 per tile). The
-- per-object entry supplies distance and target; the eye follows
-- the retail camera formula (azimuth around Y, elevation from the
-- negated X angle).
---@param cameraFacts table<string, unknown>
---@param entry table<string, unknown>
---@return table<string, unknown> camera for the shared scene renderer
local function previewCamera(cameraFacts, entry)
  local angle = assert(cameraFacts.angle, "the preview camera carries its angle indices")
  local targetEntry = assert(entry.target, "preview camera entries carry their target")
  local unit = 1 / 16
  local distance = assert(entry.distance) * unit
  local angleX = assert(angle.x) * 2 * math.pi / 65536
  local angleY = assert(angle.y) * 2 * math.pi / 65536
  local horizontal = distance * math.cos(angleX)
  local target = {
    assert(targetEntry.x) * unit,
    assert(targetEntry.y) * unit,
    assert(targetEntry.z) * unit,
  }
  local eye = {
    target[1] + math.sin(angleY) * horizontal,
    target[2] + math.sin(-angleX) * distance,
    target[3] + math.cos(angleY) * horizontal,
  }
  local viewMatrix = Matrix4.lookAt(eye, target, { 0, 1, 0 })
  local fullFov = assert(cameraFacts.fov) * 4 * math.pi / 65536
  local near = assert(cameraFacts.near) * unit
  local far = assert(cameraFacts.far) * unit
  local projectionMatrix = Matrix4.perspective(fullFov, 256 / 192, near, far)
  local function cameraView()
    return viewMatrix
  end
  local function cameraProjection()
    return projectionMatrix
  end
  return {
    far = far,
    zoom = 1,
    view = cameraView,
    projection = cameraProjection,
    billboardProjection = cameraProjection,
  }
end

-- Paints the committed prepared model under the authored camera
-- and blits it over the backdrop. Read-only: no realization, no
-- acquisition, and no animation advance happen here (the screen's
-- fixed tick owns both); with nothing committed yet the preview
-- pane simply stays blank over its backdrop.
---@param self SafariDecorationPreview
---@param graphics love.graphics
---@param cameraEntry table<string, unknown>
function Preview:draw(graphics, cameraEntry)
  assert(not self._released, "a released decoration preview draws nothing")
  local items = self._committedItems
  if items == nil then
    return
  end
  local cameraFacts = assert(self._manifestCamera, "the preview borrows its authored camera facts")
  graphics.push("all")
  local callerCanvas = graphics.getCanvas()
  local ok, failure = pcall(function()
    graphics.setCanvas(self._canvas)
    graphics.setScissor()
    graphics.clear(0, 0, 0, 0)
    self._renderer:draw(PREVIEW_ENVIRONMENT, previewCamera(cameraFacts, cameraEntry), { items }, nil, {
      worldViewport = { x = 0, y = 0, width = 256, height = 192 },
      referenceFrame = { x = 0, y = 0, width = 256, height = 192 },
    }, 1)
    graphics.setCanvas(callerCanvas)
    graphics.setColor(1, 1, 1, 1)
    graphics.draw(self._canvas, 0, 0)
  end)
  graphics.pop()
  if not ok then
    error(failure, 0)
  end
end

function Preview:release()
  if self._released then
    return
  end
  self._released = true
  self._canvas:release()
  self._renderer:release()
  SafariObjectModels.release(self._set)
end

-- Opens the preview pool (no model realized yet) and the
-- native-size preview target; called during lease preparation,
-- never during paint. Exception-safe: a failed construction
-- releases the canvas and pool it already acquired.
-- imageAssets is the borrowed session image owner.
---@param opts { cacheFs: table<string, unknown>, imageAssets: table<string, unknown>?, manifestCamera: table<string, unknown> }
---@return SafariDecorationPreview
local function newPreview(opts)
  local cacheFs = assert(opts.cacheFs, "the decoration preview borrows the version cache")
  local imageAssets = assert(opts.imageAssets, "the decoration preview borrows the shared image owner")
  local manifest = SafariObjectModelCache.loadManifest(cacheFs)
  local set = SafariObjectModels.newHandle(cacheFs, imageAssets, manifest)
  local graphics = love.graphics
  local canvas = nil
  local ok, preview = pcall(function()
    canvas = graphics.newCanvas(256, 192, { format = "rgba8", readable = true, dpiscale = 1 })
    canvas:setFilter("nearest", "nearest")
    return setmetatable({
      _set = set,
      _renderer = FieldRenderer.new({ clearColor = { 0, 0, 0, 0 }, graphics = graphics }),
      _canvas = canvas,
      _manifestCamera = assert(opts.manifestCamera, "the preview borrows its authored camera facts"),
      _committedKey = nil,
      _pendingKey = nil,
      _committed = nil,
      _committedItems = nil,
      _released = false,
    }, Preview)
  end)
  if not ok then
    if canvas ~= nil then
      canvas:release()
    end
    SafariObjectModels.release(set)
    error(preview, 0)
  end
  return preview
end

-- Prepares the view's selected model on the fixed tick (the
-- screen calls this before updateFixed; paint never realizes).
-- Returns the committed model key after the attempt: the screen
-- publishes the selected model and camera only when it equals the
-- requested key, so a pending replacement never draws the previous
-- model under the new selection's camera.
---@param view table<string, unknown> enriched controller view
---@return string? committedKey
function Renderer:preparePreview(view)
  local preview = self._preview
  if preview == nil then
    return nil
  end
  local modelKey = view.previewModelKey
  if type(modelKey) ~= "string" then
    modelKey = nil
  end
  return preview:prepareSelection(modelKey)
end

-- Advances the committed preview animation by one fixed tick.
function Renderer:updateFixed()
  local preview = self._preview
  if preview ~= nil then
    preview:updateFixed()
  end
end

function Renderer:release()
  if self._released then
    return
  end
  self._released = true
  local preview = self._preview
  self._preview = nil
  if preview ~= nil then
    preview:release()
  end
end

---@param opts table<string, unknown>
---@return SafariDecorationRenderer
local function newRenderer(opts)
  return setmetatable({
    _manifest = assert(opts.manifest, "the renderer borrows its manifest"),
    _prepared = assert(opts.prepared, "the renderer borrows its prepared visuals"),
    _text0 = assert(opts.text0, "the renderer borrows its Font0 renderer"),
    _text1 = assert(opts.text1, "the renderer borrows its Font1 renderer"),
    _text4 = assert(opts.text4, "the renderer borrows its Font4 renderer"),
    _window = assert(opts.window, "the renderer borrows the window renderer"),
    _frameIndex = assert(opts.frameIndex, "the renderer borrows the selected window frame"),
    _prompt = opts.prompt,
    _frameAvailable = opts.frameAvailable,
    _frameUnavailable = opts.frameUnavailable,
    _preview = opts.preview,
    _released = false,
  }, Renderer)
end

---@class SafariDecorationPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _modelImages table<string, unknown> borrowed session image owner behind preview models
---@field _modelCacheFs table<string, unknown> borrowed version cache reader over the object-model generation
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _uiManifest table<string, unknown> borrowed field UI manifest
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _window table<string, unknown> borrowed window renderer
---@field _frameIndex integer selected player window frame
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local SafariDecorationPresentationResources = {}
SafariDecorationPresentationResources.__index = SafariDecorationPresentationResources

---@param opts table<string, unknown>
---@return SafariDecorationPresentationResources
function SafariDecorationPresentationResources.new(opts)
  assert(type(opts) == "table", "decoration preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "decoration preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "decoration preparation borrows the shared image owner")
  assert(type(opts.modelImages) == "table", "decoration preparation borrows the model image owner")
  assert(opts.modelCacheFs and opts.modelCacheFs.read, "decoration preparation borrows the model cache")
  assert(type(opts.derivedAssets) == "table", "decoration preparation borrows the semantic cache host")
  assert(type(opts.uiManifest) == "table", "decoration preparation borrows the field UI manifest")
  assert(type(opts.text0) == "table", "decoration preparation borrows the Font0 renderer")
  assert(type(opts.text1) == "table", "decoration preparation borrows the Font1 renderer")
  assert(type(opts.text4) == "table", "decoration preparation borrows the Font4 renderer")
  assert(type(opts.window) == "table", "decoration preparation borrows the window renderer")
  assert(
    type(opts.frameIndex) == "number" and opts.frameIndex % 1 == 0 and opts.frameIndex >= 0,
    "decoration preparation borrows the selected window frame index"
  )
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _modelImages = opts.modelImages,
    _modelCacheFs = opts.modelCacheFs,
    _derivedAssets = opts.derivedAssets,
    _uiManifest = opts.uiManifest,
    _text0 = opts.text0,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _frameIndex = opts.frameIndex,
    _lease = nil,
    _released = false,
  }, SafariDecorationPresentationResources)
end

---@param lease table<string, unknown>
---@param field string owned renderer field to release and clear
---@return string? first cleanup failure
local function releaseOwned(lease, field)
  local owned = lease[field]
  if owned == nil then
    return nil
  end
  lease[field] = nil
  local ok, err = pcall(function()
    owned:release()
  end)
  if not ok then
    return tostring(err)
  end
  return nil
end

-- Resolves the finite prompt image set once: the compact Yes/No
-- button visuals named by the field UI manifest (the same seam the
-- area customizer prompt uses).
---@param self SafariDecorationPresentationResources
---@return string[] promptPaths
---@return string? failure
function SafariDecorationPresentationResources:_promptPathsFor()
  local section = type(self._uiManifest) == "table" and self._uiManifest.yesNoPrompt or nil
  local shapes = type(section) == "table" and section.shapes or nil
  local compact = type(shapes) == "table" and shapes.compact or nil
  if type(compact) ~= "table" then
    return {}, "decoration prompt section is missing from the field UI manifest"
  end
  local seen, promptPaths = {}, {}
  local assets = type(self._uiManifest.assets) == "table" and self._uiManifest.assets or {}
  for _, row in ipairs({ "yes", "no" }) do
    local states = compact[row]
    if type(states) ~= "table" then
      return {}, "decoration prompt section carries no " .. row .. " row"
    end
    for _, state in ipairs({ "normal", "selected" }) do
      local visual = states[state]
      local assetId = type(visual) == "table" and visual.asset or nil
      local entry = type(assetId) == "string" and assets[assetId] or nil
      local path = type(entry) == "table" and entry.image or nil
      if type(path) ~= "string" or path == "" then
        return {}, "decoration prompt visual carries no image: " .. row .. "." .. state
      end
      if seen[path] == nil then
        seen[path] = true
        promptPaths[#promptPaths + 1] = path
      end
    end
  end
  return promptPaths, nil
end

---@param self SafariDecorationPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function SafariDecorationPresentationResources:_releaseLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_renderer"))
  track(releaseOwned(lease, "_preview"))
  track(releaseOwned(lease, "_prompt"))
  lease._pending = nil
  local scope = lease._scope
  lease._scope = nil
  if scope ~= nil then
    local ok, failure = pcall(scope.release, scope)
    if not ok then
      track(tostring(failure))
    elseif failure ~= nil then
      track(tostring(failure))
    end
  end
  lease._manifest = nil
  lease._committed = nil
  return firstFailure
end

---@param self SafariDecorationPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function SafariDecorationPresentationResources:_discardLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_renderer"))
  track(releaseOwned(lease, "_preview"))
  track(releaseOwned(lease, "_prompt"))
  lease._pending = nil
  local scope = lease._scope
  if scope ~= nil then
    local ok, failure = pcall(scope.discard, scope)
    if not ok then
      track(tostring(failure))
    elseif failure ~= nil then
      track(tostring(failure))
    end
  end
  return firstFailure
end

---@param owner SafariDecorationPresentationResources
---@param lease table<string, unknown>
---@param primary string preparation failure that triggered cleanup
---@return table<string, unknown> failed outcome carrying both causes
local function failCleanup(owner, lease, primary)
  local cleanup = owner:_discardLeaseInterests(lease)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; release: " .. tostring(cleanup) }
  end
  return { kind = "failed", error = primary }
end

-- Maps every manifest image record by path.
---@param manifest table<string, unknown>
---@return table<string, table<string, unknown>>
local function imageRecordsByPath(manifest)
  local byPath = {}
  local function visit(value)
    if type(value) ~= "table" then
      return
    end
    if type(value.image) == "string" and value.width ~= nil then
      byPath[value.image] = value
      return
    end
    for _, child in pairs(value) do
      visit(child)
    end
  end
  visit(manifest)
  return byPath
end

---@param owner SafariDecorationPresentationResources
---@param lease table<string, unknown>
---@return table<string, unknown> preparation outcome
local function prepareLease(owner, lease)
  if lease._committed ~= nil then
    return { kind = "ready", assets = lease._committed }
  end
  if lease._pending ~= nil then
    return { kind = "ready", assets = lease._pending.assets, commitment = lease }
  end
  local derived = owner._derivedAssets
  local request =
    assert(derived.requestSafariDecoration, "decoration preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(owner, lease, tostring(failure))
  end
  if ready ~= true then
    return { kind = "pending" }
  end
  -- The preview draws real compiled models, so the object-model
  -- closure prepares beside the decoration screens (the two jobs
  -- are one committed generation here, never a paint-time fetch).
  local requestModels = derived.requestSafariObjectModels
  assert(
    type(requestModels) == "function",
    "decoration preparation requests the object models through the semantic cache host"
  )
  local modelsReady, modelsFailure = requestModels("required")
  if modelsFailure ~= nil then
    return failCleanup(owner, lease, tostring(modelsFailure))
  end
  if modelsReady ~= true then
    return { kind = "pending" }
  end
  if lease._promptPaths == nil then
    local promptPaths, promptFailure = owner:_promptPathsFor()
    if promptFailure ~= nil then
      return failCleanup(owner, lease, promptFailure)
    end
    lease._promptPaths = promptPaths
  end
  if lease._manifest == nil then
    local ok, manifest = pcall(SafariDecorationCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(owner, lease, "safari decoration manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths, seenPaths = {}, {}
  for _, path in ipairs(SafariDecorationCache.referencedPaths(manifest)) do
    paths[#paths + 1] = path
    seenPaths[path] = true
  end
  for _, path in ipairs(lease._promptPaths or {}) do
    if not seenPaths[path] then
      seenPaths[path] = true
      paths[#paths + 1] = path
    end
  end
  local scope = assert(lease._scope, "a live decoration lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local rawImages = candidate.images

  local records = imageRecordsByPath(manifest)
  local images = {}
  for path, leaseImage in pairs(rawImages) do
    local record = records[path]
    local image = type(leaseImage) == "table" and leaseImage.image or leaseImage
    local width = record ~= nil and record.width or (type(leaseImage) == "table" and leaseImage.width or nil)
    local height = record ~= nil and record.height or (type(leaseImage) == "table" and leaseImage.height or nil)
    if width == nil or height == nil then
      local imageSource = image --[[@as table<string, unknown>]]
      local getWidth = imageSource.getWidth --[[@as (fun(self: table<string, unknown>): number)?]]
      local getHeight = imageSource.getHeight --[[@as (fun(self: table<string, unknown>): number)?]]
      if type(getWidth) == "function" and type(getHeight) == "function" then
        width = width or getWidth(imageSource)
        height = height or getHeight(imageSource)
      end
    end
    assert(
      type(width) == "number" and type(height) == "number",
      "prepared decoration images carry dimensions at " .. path
    )
    images[path] = { image = image, width = width, height = height }
  end

  local prepared = {}
  for path, record in pairs(records) do
    local width, height = recordDims(record)
    local visual = MenuVisual.visual({
      image = path,
      width = width,
      height = height,
      offsetX = record.offsetX or 0,
      offsetY = record.offsetY or 0,
    })
    prepared[path] = PreparedMenuVisual.prepare(images, visual)
  end

  -- Native list-frame variants: the available frame region and
  -- its unavailable twin from the list-frame screen (16 tiles
  -- across each), prepared as region visuals over the borrowed
  -- image. Headless compositions without graphics skip the quads.
  local frameAvailable, frameUnavailable = nil, nil
  local listFrame = manifest.screens.listFrame
  if owner._graphics ~= nil and type(listFrame) == "table" and images[listFrame.image] ~= nil then
    local function frameVisual(offsetX)
      local visual = MenuVisual.visual({
        image = listFrame.image,
        width = 128,
        height = 32,
        offsetX = 0,
        offsetY = 0,
        region = { x = offsetX, y = 0, width = 128, height = 32 },
      })
      local leaseImage = images[listFrame.image]
      local quad = owner._graphics.newQuad(offsetX, 0, 128, 32, leaseImage.width, leaseImage.height)
      return PreparedMenuVisual.prepare(images, visual, quad)
    end
    frameAvailable = frameVisual(0)
    frameUnavailable = frameVisual(128)
  end

  local YesNoPromptRenderer = require("libs.hgss.src.ui.YesNoPromptRenderer")
  local okPrompt, prompt = pcall(YesNoPromptRenderer.newPrepared, {
    manifest = owner._uiManifest,
    graphics = owner._graphics,
    images = images,
  })
  if not okPrompt then
    return failCleanup(owner, lease, "decoration prompt failed: " .. tostring(prompt))
  end
  lease._prompt = prompt

  if lease._preview == nil then
    lease._preview = newPreview({
      cacheFs = owner._modelCacheFs,
      imageAssets = owner._modelImages,
      manifestCamera = manifest.camera,
    })
  end
  local preview = assert(lease._preview, "prepared leases open their model preview before commit")
  lease._preview = nil
  lease._renderer = newRenderer({
    manifest = manifest,
    prepared = prepared,
    text0 = owner._text0,
    text1 = owner._text1,
    text4 = owner._text4,
    window = owner._window,
    frameIndex = owner._frameIndex,
    prompt = prompt,
    frameAvailable = frameAvailable,
    frameUnavailable = frameUnavailable,
    preview = preview,
  })
  local committed = {
    manifest = manifest,
    images = images,
    text0 = owner._text0,
    text1 = owner._text1,
    text4 = owner._text4,
    window = owner._window,
    prompt = prompt,
    renderer = lease._renderer,
  }
  -- Prepared, not adopted: the screen validates the host plan and
  -- menu token first, then commit() adopts this candidate and
  -- retires the prior generation. A rejected plan discards the
  -- candidate and keeps the previous generation whole.
  lease._pending = { assets = committed, candidate = candidate }
  return { kind = "ready", assets = committed, commitment = lease }
end

-- Acquires the one active per-open lease: preparation resolves the
-- semantic demand, admits the finite decoration image union through
-- one scope, builds the renderer over those borrows, and commits one
-- whole asset bundle.
---@return table<string, unknown> lease with prepare/release
function SafariDecorationPresentationResources:acquire()
  assert(not self._released, "decoration preparation is released")
  assert(self._lease == nil, "one decoration lease owns the presented lifetime")
  local owner = self
  local lease = {
    _owner = owner,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _promptPaths = nil,
    _prompt = nil,
    _preview = nil,
    _renderer = nil,
    _committed = nil,
    _pending = nil,
  }
  -- Adopts the prepared candidate after the screen validated the
  -- host plan: scope adoption marks the candidate committed and
  -- the returned retirement drains prior-only borrows exactly once.
  ---@return string? first retirement cleanup failure
  function lease:commit()
    if self._released then
      return "decoration lease is released"
    end
    if self._committed ~= nil then
      return nil
    end
    local pending = assert(self._pending, "a decoration commitment adopts its prepared candidate")
    local scope = assert(self._scope, "a live decoration lease owns its image scope")
    local retire = scope:adopt(pending.candidate)
    self._committed = pending.assets
    self._pending = nil
    return retire()
  end
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "decoration lease is released" }
    end
    local ok, outcome = pcall(prepareLease, owner, self)
    if not ok then
      local cleanup = owner:_releaseLeaseInterests(self)
      if cleanup ~= nil then
        return { kind = "failed", error = tostring(outcome) .. "; release: " .. tostring(cleanup) }
      end
      return { kind = "failed", error = tostring(outcome) }
    end
    return outcome
  end
  ---@return string? first cleanup failure
  function lease:release()
    if self._released then
      return nil
    end
    self._released = true
    local failure = nil
    if not owner._released then
      failure = owner:_releaseLeaseInterests(self)
    end
    if owner._lease == self then
      owner._lease = nil
    end
    return failure
  end
  self._lease = lease
  return lease
end

-- Idempotent release of the field lifetime: invalidates the active
-- lease and returns every acquired image lease exactly once. Returns
-- the first cleanup failure, if any.
---@return string? first cleanup failure
function SafariDecorationPresentationResources:release()
  if self._released then
    return nil
  end
  self._released = true
  local lease = self._lease
  self._lease = nil
  if lease ~= nil then
    lease._released = true
    return self:_releaseLeaseInterests(lease)
  end
  return nil
end

return SafariDecorationPresentationResources
