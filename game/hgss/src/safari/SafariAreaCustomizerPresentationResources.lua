-- The lazy field-owned Safari area customizer preparation leaf: one
-- finite image demand set (the overlay-108 closure plus the compact
-- prompt buttons) and the renderer over borrowed owners. At most one
-- active per-open lease exists; preparation advances the shared
-- semantic demand and one scoped pooled image candidate without
-- blocking, and release returns every borrowed image exactly once.
-- Borrowed fonts, window renderer, image pool, filesystem, and
-- derived request service are never released here. The renderer port
-- lives beside the lease because it is built over the candidate's
-- prepared visuals, exactly like the word editor's.

local ListMenuFrame = require("libs.hgss.src.ui.ListMenuFrame")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuImageScope = require("libs.hgss.src.presentation.MenuImageScope")
local MenuPainter = require("libs.hgss.src.ui.MenuPainter")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuVisual = require("libs.assets.src.MenuVisual")
local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
local SafariAreaCustomizerCache = require("libs.assets.src.SafariAreaCustomizerCache")
local SafariAreaCustomizerInterface = require("game.hgss.src.safari.SafariAreaCustomizerInterface")

-- Retail picture-cell centers: the one geometry source lives on the
-- interface (shared with hit rects); the renderer paints from it.
local SLOT_CENTERS = SafariAreaCustomizerInterface.SLOT_CENTERS
local AREA_CENTERS = SafariAreaCustomizerInterface.AREA_CENTERS
local MENU_POSITIONS = SafariAreaCustomizerInterface.MENU_POSITIONS

---@param record table<string, unknown>
---@return integer width
---@return integer height
local function recordDims(record)
  local width = assert(record.width, "manifest images carry their width")
  local height = assert(record.height, "manifest images carry their height")
  return width, --[[@as integer]]
    height --[[@as integer]]
end

---@class SafariAreaCustomizerRenderer
---@field _manifest table<string, unknown> borrowed semantic manifest
---@field _prepared table<string, table<string, unknown>> path-keyed prepared visuals
---@field _pageStrips table<integer, table<string, unknown>>? prepared page-strip region variants by DrawPageScreenPart value
---@field _screenStrips table<string, table<integer, table<string, unknown>>>? prepared 8px-row strips of the scrolling BG screens, keyed by manifest screen role
---@field _selectFrames table<string, unknown>? prepared select-frame region variants ([pane][mode][pos] strip lists in layer-map coordinates, hole cut out)
---@field _menuTiles table<integer, table<string, unknown>>? prepared list-menu tile strip, one record per tile index
---@field _menuPalette table<integer, table<string, number>>? sixteen list-menu palette colors
---@field _menuWidthTiles integer? measured list-menu middle width in tiles
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _prompt table<string, unknown>? borrowed prompt renderer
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

---@param self SafariAreaCustomizerRenderer
---@param graphics love.graphics
---@param path string
---@param x number
---@param y number
function Renderer:_drawImage(graphics, path, x, y)
  drawAt(graphics, self._prepared[path], x, y)
end

-- Source transition offsets for the picture sprites, from the
-- committed animation progress (fixed-tick state, never paint
-- time), at the retail rates: page changes move both 6-sprite banks
-- together by 32px per frame (256px over 8 frames), page scrolls
-- move both banks vertically by 24px per frame (192px over 8), and
-- swaps move the two records 12px per frame out and back. At rest
-- every offset is zero and pictures sit on their grid centers.
---@param view table<string, unknown> controller view
---@param slot integer? slot whose picture is drawn (swap offsets only)
---@return number dx, number dy
local function pictureOffset(view, slot)
  if view.animating ~= true then
    return 0, 0
  end
  local progress = view.animProgress or 0
  if view.animKind == "pageChange" then
    return (1 - progress) * 256 * (view.animDir or 1), 0
  elseif view.animKind == "pageScroll" then
    local direction = view.animTarget == "selectArea" and -1 or 1
    return 0, (1 - progress) * 192 * direction
  elseif view.animKind == "swap" and slot ~= nil then
    if slot ~= view.selectedSlot and slot ~= view.cursorPos then
      return 0, 0
    end
    local rowDirection = math.floor(slot / 3) == 0 and -1 or 1
    local magnitude
    if (view.animPhase or 0) == 0 then
      magnitude = progress * 96
    else
      magnitude = (1 - progress) * 96
    end
    return 0, magnitude * rowDirection
  end
  return 0, 0
end

-- The outgoing page bank's horizontal offset during a page change:
-- the mirror of the incoming bank, so all twelve sprites slide
-- together instead of the old page vanishing at the first frame.
---@param view table<string, unknown> controller view
---@return number dx
local function outgoingPageOffset(view)
  if view.animating ~= true or view.animKind ~= "pageChange" then
    return 0
  end
  return -(view.animProgress or 0) * 256 * (view.animDir or 1)
end

-- Vertical offsets for both banks during a page scroll: both
-- banks travel in the same direction (native RunPageScroll offsets
-- every sprite by the same delta), the outgoing bank leaving on
-- the target side while the incoming bank enters from the
-- opposite side. Slots to areas travels up; areas to slots down.
---@param view table<string, unknown> controller view
---@return number outgoingDy, number incomingDy
local function scrollOffsets(view)
  if view.animating ~= true or view.animKind ~= "pageScroll" then
    return 0, 0
  end
  local progress = view.animProgress or 0
  local sign = view.animTarget == "selectArea" and -1 or 1
  return progress * 192 * sign, -(1 - progress) * 192 * sign
end

-- Settled BG scroll positions by native mode: the retail VBlank
-- handler writes mainBgY to MAIN_1/MAIN_2 and subBgY to
-- SUB_0/SUB_2/SUB_1 only (MAIN_3, SUB_3, and MAIN_0 never scroll).
-- Slot modes rest at mainBgY 0 / subBgY -192; area modes rest at
-- mainBgY 192 / subBgY 0. A page scroll moves both by 24px per tick
-- for eight ticks between those settled positions, so the terminal
-- animation frame is exactly the settled frame of the new mode.
---@param stage string
---@return integer mainBgY, integer subBgY
local function settledBg(stage)
  if stage == "selectArea" or stage == "confirmArea" then
    return 192, 0
  end
  return 0, -192
end

---@param view table<string, unknown> controller view
---@return number mainBgY, number subBgY
local function bgOffsets(view)
  if view.animating == true and view.animKind == "pageScroll" then
    local fromMain, fromSub = settledBg(view.animFromStage or view.stage)
    local toMain, toSub = settledBg(view.animTarget or view.stage)
    local progress = view.animProgress or 0
    return fromMain + (toMain - fromMain) * progress, fromSub + (toSub - fromSub) * progress
  end
  return settledBg(view.stage)
end

---@param self SafariAreaCustomizerRenderer
---@param graphics love.graphics
---@param view table<string, unknown> controller view
---@param stage string
---@param pane "main"|"sub" engine pane being painted
---@param subBgY number SUB BG scroll position for the SUB_1 slot pictures
function Renderer:_drawPictures(graphics, view, stage, pane, subBgY)
  local areas = assert(view.areas, "customizer views carry their draft areas")
  local function drawSlotBank(dy, previewSlot, previewType)
    for slot = 0, 5 do
      local record = assert(areas[slot + 1], "slot records resolve")
      local areaType = slot == previewSlot and previewType or record.areaType
      local picture = assert(self._manifest.areas[areaType + 1], "area pictures publish by type")
      local center = SLOT_CENTERS[slot + 1]
      local _, pictureDy = pictureOffset(view, slot)
      self:_drawImage(graphics, picture.image, center[1], center[2] + (dy or pictureDy))
    end
  end
  local function drawAreaBank(page, dx, dy)
    for cursor = 0, 5 do
      local areaType = page * 6 + cursor
      local record = assert(self._manifest.areas[areaType + 1], "area pictures publish by type")
      local center = AREA_CENTERS[cursor + 1]
      self:_drawImage(graphics, record.image, center[1] + dx, center[2] + dy)
    end
  end
  if pane == "sub" then
    -- The upper pane's slot pictures live on SUB_1, whose tilemap
    -- viewport rides subBgY (settled -192 in slot modes, 0 in area
    -- modes): their screen position is the tilemap position minus
    -- subBgY, tracked separately from the MAIN sprite banks. The
    -- area page never replaces this overview; during confirmation
    -- the selected slot previews the candidate type
    -- (AskConfirmArea), and declining restores its own picture.
    local dy = -(subBgY or 0)
    -- The candidate preview lives only while the confirmation prompt
    -- does: accepting replaces the record outright, so the returning
    -- scroll already shows the candidate as the slot's own picture.
    if view.prompt ~= nil then
      drawSlotBank(dy, view.selectedSlot, view.page * 6 + view.cursorPos)
    else
      drawSlotBank(dy)
    end
    return
  end
  -- MAIN carries the selection bank: slot pictures in slot/move
  -- modes, the area page in area modes, both banks while a page
  -- scroll or page change slides between them.
  if view.animKind == "pageScroll" and view.animating == true then
    local outgoingDy, incomingDy = scrollOffsets(view)
    if view.animTarget == "selectArea" then
      drawSlotBank(outgoingDy)
      drawAreaBank(assert(view.page, "area stages carry their page"), 0, incomingDy)
    else
      drawAreaBank(assert(view.page, "area stages carry their page"), 0, outgoingDy)
      drawSlotBank(incomingDy)
    end
    return
  end
  if stage == "selectArea" or stage == "confirmArea" then
    local dx, dy = pictureOffset(view, nil)
    if view.animKind == "pageChange" and view.animating == true and type(view.animFromPage) == "number" then
      drawAreaBank(view.animFromPage, outgoingPageOffset(view), 0)
    end
    drawAreaBank(assert(view.page, "area stages carry their page"), dx, dy)
  else
    drawSlotBank(nil)
  end
end

-- Samples one manifest clip frame at a fixed-tick count: loops
-- over the clip total, walks per-frame durations. Pure paint-side
-- arithmetic over the committed view tick; no clock advances here.
---@param clip table<string, unknown>
---@param tick integer
---@return table<string, unknown>? frame record
local function clipFrameAt(clip, tick)
  local frames = clip.frames
  if type(frames) ~= "table" or #frames == 0 then
    return nil
  end
  local total = clip.totalTicks
  if type(total) ~= "number" or total <= 0 then
    total = 0
    for _, frame in ipairs(frames) do
      total = total + (frame.ticks or 1)
    end
  end
  local elapsed = total > 0 and (tick % total) or 0
  local walked = 0
  for _, frame in ipairs(frames) do
    walked = walked + (frame.ticks or 1)
    if elapsed < walked then
      return frame
    end
  end
  return frames[#frames]
end

-- The native cursor sprites by role (MoveCursor / ShowCursors /
-- StartMove / EndMove): sprite 0 is the MAIN slot-or-move cursor,
-- sprite 1 the MAIN area candidate, sprite 2 the SUB selected-slot
-- marker, and sprite 3 the MAIN move source marker. Sequences
-- follow MoveCursor exactly: 1 on the cancel row for every sprite,
-- 2 for the move source marker, 3 for the move-mode sprite 0, and
-- 0 elsewhere. Visibility follows the source's draw flags through
-- transitions: a page scroll offsets sprites 0 and 2 with their
-- banks while sprite 1 appears statically at the candidate when
-- leaving the slots and hides when returning; a page change hides
-- sprite 1 until the incoming page lands; a swap moves only the
-- pictures, never the cursors. Positions are picture centers; the
-- SUB marker rides subBgY with the SUB slot pictures. In touch
-- modality every cursor rests hidden until buttons return.
---@param view table<string, unknown> controller view
---@param subBgY number SUB BG scroll position
---@return table<string, table[]> plan one { sequenceId, x, y } list per pane
local function cursorPlan(view, subBgY)
  local plan = { main = {}, sub = {} }
  local stage = view.stage
  local function sequenceFor(index, pos)
    if pos >= 6 then
      return 1
    elseif index == 3 then
      return 2
    elseif index == 0 and stage == "moveArea" then
      return 3
    end
    return 0
  end
  local function addSlotMarker(pane, index, pos, dy)
    local center = SLOT_CENTERS[pos + 1] or { 224, 180 }
    plan[pane][#plan[pane] + 1] = {
      sequenceId = sequenceFor(index, pos),
      x = center[1],
      y = center[2] + (dy or 0),
    }
  end
  local function addAreaCandidate(pos)
    local center = AREA_CENTERS[pos + 1] or { 224, 180 }
    plan.main[#plan.main + 1] = { sequenceId = sequenceFor(1, pos), x = center[1], y = center[2] }
  end
  local function addSubMarker(pos)
    local center = SLOT_CENTERS[pos + 1] or { 224, 180 }
    plan.sub[#plan.sub + 1] = { sequenceId = sequenceFor(2, pos), x = center[1], y = center[2] - subBgY }
  end
  if view.animating == true and view.animKind == "pageScroll" then
    local outgoingDy, incomingDy = scrollOffsets(view)
    if view.animTarget == "selectArea" then
      addSlotMarker("main", 0, view.selectedSlot, outgoingDy)
      addAreaCandidate(view.cursorPos)
    else
      addSlotMarker("main", 0, view.selectedSlot, incomingDy)
    end
    addSubMarker(view.selectedSlot)
  elseif view.animating == true and view.animKind == "pageChange" then
    -- The candidate cursor hides for the slide and reappears at the
    -- landing cell; the SUB marker never leaves its slot.
    addSubMarker(view.selectedSlot)
  elseif stage == "moveArea" then
    addSlotMarker("main", 0, view.cursorPos, 0)
    addSlotMarker("main", 3, view.selectedSlot, 0)
  elseif stage == "selectArea" or stage == "confirmArea" then
    addAreaCandidate(view.cursorPos)
    addSubMarker(view.selectedSlot)
  elseif stage == "selectSlot" or stage == "slotMenu" then
    addSlotMarker("main", 0, view.selectedSlot, 0)
  end
  return plan
end

-- Paints one pane's cursor roles from the plan, frame-sampled from
-- the committed tick clock.
---@param self SafariAreaCustomizerRenderer
---@param graphics love.graphics
---@param view table<string, unknown> controller view
---@param pane "main"|"sub" engine pane being painted
---@param subBgY number SUB BG scroll position
function Renderer:_drawCursor(graphics, view, pane, subBgY)
  for _, entry in ipairs(cursorPlan(view, subBgY)[pane]) do
    local sequence = self._manifest.cursors[entry.sequenceId + 1]
    if sequence ~= nil then
      local frame = clipFrameAt(sequence, view.tickCount or 0)
      if frame ~= nil then
        self:_drawImage(graphics, frame.image, entry.x, entry.y)
      end
    end
  end
end

-- One field-font palette slot as a byte-valued RGB triple. The source
-- MAKE_TEXT_COLOR(fg, shadow, bg) slots index the field font palette;
-- normalized fixtures (0..1 components) and ROM palettes (0..255) both
-- normalize to byte RGB for the palette shader.
---@param self SafariAreaCustomizerRenderer
---@param slot integer
---@return { r: number, g: number, b: number }
function Renderer:_fontSlot(slot)
  local fontDef = self._text0.fontDef
  local palette = fontDef and fontDef.palette
  local color = type(palette) == "table" and palette[slot + 1] or nil
  assert(type(color) == "table", "customizer text requires field font palette slot " .. tostring(slot))
  local r = assert(tonumber(color.r or color[1]), "font palette slot carries red")
  local g = assert(tonumber(color.g or color[2]), "font palette slot carries green")
  local b = assert(tonumber(color.b or color[3]), "font palette slot carries blue")
  if r > 1 or g > 1 or b > 1 then
    return { r = r, g = g, b = b }
  end
  return { r = r * 255, g = g * 255, b = b * 255 }
end

---@param self SafariAreaCustomizerRenderer
---@param foregroundSlot integer
---@param shadowSlot integer
---@param backgroundSlot integer
---@return { foreground: { r: number, g: number, b: number }, shadow: { r: number, g: number, b: number }, background: { r: number, g: number, b: number } }
function Renderer:_textPalette(foregroundSlot, shadowSlot, backgroundSlot)
  return {
    foreground = self:_fontSlot(foregroundSlot),
    shadow = self:_fontSlot(shadowSlot),
    background = self:_fontSlot(backgroundSlot),
  }
end

---@param self SafariAreaCustomizerRenderer
---@param tokens table<string, unknown>?
---@param x number
---@param y number
---@param palette table<string, unknown>
function Renderer:_drawTokens(tokens, x, y, palette)
  if tokens == nil then
    return
  end
  self._text0:drawLineWithPalette(tokens, x, y, palette)
end

---@param self SafariAreaCustomizerRenderer
---@param messageId integer
---@param x number
---@param y number
---@param palette table<string, unknown>
function Renderer:_drawMessage(messageId, x, y, palette)
  self:_drawTokens(self._manifest.messages[messageId], x, y, palette)
end

-- Centers one message in a pixel span when its line width resolves.
---@param self SafariAreaCustomizerRenderer
---@param messageId integer
---@param spanX integer
---@param spanWidth integer
---@param y number
---@param palette table<string, unknown>
function Renderer:_drawMessageCentered(messageId, spanX, spanWidth, y, palette)
  local tokens = self._manifest.messages[messageId]
  if tokens == nil then
    return
  end
  local width = self._text0:lineWidth(tokens)
  local x = spanX + math.max(0, math.floor((spanWidth - width) / 2))
  self._text0:drawLineWithPalette(tokens, x, y, palette)
end

-- Draws one message with its buffer substitutions expanded: each
-- substitution token splices its replacement at the running x,
-- exactly the native BufferInteger / StringExpandPlaceholders
-- expansion the retail print routines perform.
---@param self SafariAreaCustomizerRenderer
---@param tokens table<string, unknown>[]
---@param replacements table<integer, string> one-based by buffer index
---@param x number
---@param y number
---@param palette table<string, unknown>
function Renderer:_drawExpanded(tokens, replacements, x, y, palette)
  local cursor = x
  local run = {}
  local function flush()
    if #run == 0 then
      return
    end
    self._text0:drawLineWithPalette(run, cursor, y, palette)
    cursor = cursor + self._text0:lineWidth(run)
    run = {}
  end
  for _, token in ipairs(tokens) do
    if token.kind == "substitution" then
      flush()
      local args = token.args
      local key = (type(args) == "table" and args[1] or 0) + 1
      local replacement = assert(replacements[key], "expanded messages resolve every buffer")
      self._text0:drawTextWithPalette(replacement, cursor, y, palette)
      cursor = cursor + self._text0:textWidth(replacement)
    else
      run[#run + 1] = token
    end
  end
  flush()
end

-- The measured width of one expanded message over its buffers.
---@param self SafariAreaCustomizerRenderer
---@param tokens table<string, unknown>[]
---@param replacements table<integer, string>
---@return number width
function Renderer:_expandedWidth(tokens, replacements)
  local width = 0
  local run = {}
  local function flush()
    if #run > 0 then
      width = width + self._text0:lineWidth(run)
      run = {}
    end
  end
  for _, token in ipairs(tokens) do
    if token.kind == "substitution" then
      flush()
      local args = token.args
      local key = (type(args) == "table" and args[1] or 0) + 1
      width = width + self._text0:textWidth(assert(replacements[key], "expanded messages resolve every buffer"))
    else
      run[#run + 1] = token
    end
  end
  flush()
  return width
end

-- The MAIN-pane windows: the mode heading window (window 0 at tile
-- (1,21), messages 0/1/2 by mode), the confirmation window (window
-- 1 at tile (1,19), message 3), and the page-number window (window
-- 3 on MAIN_3 at tile (13,0), the expanded page template centered
-- in its 48px span). All three live on MAIN, never on SUB.
---@param self SafariAreaCustomizerRenderer
---@param view table<string, unknown> controller view
function Renderer:_drawMainTexts(view)
  local stage = view.stage
  local heading = 0
  if stage == "selectArea" or stage == "confirmArea" then
    heading = 1
  elseif stage == "moveArea" then
    heading = 2
  end
  -- MAIN window 0/1 text: MAKE_TEXT_COLOR(13, 12, 14).
  local headingPalette = self:_textPalette(13, 12, 14)
  self:_drawMessage(heading, 8, 172, headingPalette)
  -- The confirmation window lives exactly as long as its prompt:
  -- accepting clears it before the return scroll starts, even
  -- though the logical stage still names the outgoing mode.
  if view.prompt ~= nil then
    self:_drawMessage(3, 8, 156, headingPalette)
  end
  local scrolling = view.animating == true and view.animKind == "pageScroll"
  if stage == "slotMenu" and not scrolling then
    -- The native Cancel text object stays visible under the slot
    -- menu too (the other stages carry it as the exit control's
    -- own text child over the same rect); the destroyed list menu
    -- takes its chrome with it when the scroll starts.
    self:_drawMessageCentered(4, 200, 48, 172, self:_textPalette(11, 6, 0))
  end
  -- The page number prints when the area page arrives (the start
  -- of the incoming scroll) and again when a page change lands;
  -- until then the outgoing page's number stays on screen.
  local shownPage = view.page
  if view.animating == true and view.animKind == "pageChange" and type(view.animFromPage) == "number" then
    shownPage = view.animFromPage
  end
  if stage == "selectArea" or stage == "confirmArea" or scrolling then
    local template = self._manifest.messages[9]
    if template ~= nil then
      local replacements = { tostring(shownPage + 1) }
      local width = self:_expandedWidth(template, replacements)
      local x = 104 + math.max(0, math.floor((48 - width) / 2))
      self:_drawExpanded(template, replacements, x, 0, self:_textPalette(3, 1, 2))
    end
  end
end

-- The native page-arrow sprites at (80,16) and (176,16) on MAIN:
-- enabled/disabled sequences 4/6 (previous) and 5/7 (next) derive
-- from the same page state as the touch hit rects, and stay visible
-- independently of the grid cursor and input modality.
---@param self SafariAreaCustomizerRenderer
---@param graphics love.graphics
---@param view table<string, unknown> controller view
function Renderer:_drawPageArrows(graphics, view)
  local stage = view.stage
  local areasVisible = stage == "selectArea"
    or stage == "confirmArea"
    or (view.animating == true and (view.animKind == "pageScroll" or view.animKind == "pageChange"))
  if not areasVisible then
    return
  end
  local tick = view.tickCount or 0
  local function drawArrow(sequenceId, x, y)
    local clip = self._manifest.cursors[sequenceId + 1]
    if clip == nil then
      return
    end
    local frame = clipFrameAt(clip, tick)
    if frame ~= nil then
      drawAt(graphics, self._prepared[frame.image], x, y)
    end
  end
  -- Arrow enablement follows the printed page number, which lags
  -- one page change behind the logical page until it lands.
  local shownPage = view.page
  if view.animating == true and view.animKind == "pageChange" and type(view.animFromPage) == "number" then
    shownPage = view.animFromPage
  end
  drawArrow(shownPage == 0 and 6 or 4, 80, 16)
  drawArrow(shownPage == 1 and 7 or 5, 176, 16)
end

-- One scrolling BG screen through its prepared 8px row strips: the
-- hardware map is 512px tall (64 tile rows) whatever the source
-- raster height, so the viewport period is 512 and rows past the
-- populated source raster are the cleared map half (transparent).
-- The viewport starts at map row bgY mod 64 and shows 192 rows, so
-- settled and animated positions address the native tilemap instead
-- of translating one whole raster. Without prepared strips (hosts
-- with no quad seam) the whole raster draws translated with its
-- 512px wrap copy.
---@param self SafariAreaCustomizerRenderer
---@param graphics love.graphics
---@param record table<string, unknown>
---@param strips table<integer, table<string, unknown>>?
---@param bgY number
function Renderer:_drawScreen(graphics, record, strips, bgY)
  if strips == nil then
    self:_drawImage(graphics, record.image, 0, -bgY)
    self:_drawImage(graphics, record.image, 0, 512 - bgY)
    return
  end
  local startRow = math.floor(bgY / 8 + 0.5) % 64
  for row = 0, 23 do
    local strip = strips[(startRow + row) % 64 + 1]
    if strip ~= nil then
      drawAt(graphics, strip, 0, row * 8)
    end
  end
end

---@param self SafariAreaCustomizerRenderer
---@param view table<string, unknown> controller view
function Renderer:_drawSubTexts(_, view)
  local areas = assert(view.areas, "customizer views carry their draft areas")
  -- StartPageScroll clears the SUB name window in both directions;
  -- the names reprint only when the scroll lands.
  local scrolling = view.animating == true and view.animKind == "pageScroll"
  local namePalette = self:_textPalette(8, 11, 12)
  if not scrolling then
    -- On the cancel row (selectedSlot 6..8) no slot record is
    -- selected; the slot-specific texts rest.
    local selected = areas[view.selectedSlot + 1]
    if selected ~= nil then
      -- Area-name window (window 4 on SUB_3 at tile (1,21)): the
      -- selected slot's name centered in the left 96px span at y172.
      self:_drawMessageCentered(16 + selected.areaType, 8, 96, 172, namePalette)
    end
    if view.stage == "selectArea" or view.stage == "confirmArea" then
      -- A page change leaves the outgoing names on screen until
      -- RunPageChange lands and reprints them for the new page.
      local shownPage, shownCursor = view.page, view.cursorPos
      if view.animating == true and view.animKind == "pageChange" then
        shownPage = assert(view.animFromPage, "page-change views carry the outgoing page")
        shownCursor = assert(view.animFromCursor, "page-change views carry the outgoing cursor")
      end
      if shownCursor < 6 then
        self:_drawMessageCentered(16 + shownPage * 6 + shownCursor, 152, 96, 172, namePalette)
      end
    end
  end
  -- Category labels print once at open and stand on every row
  -- (the cancel row clears only the numbers); counts right-align
  -- in the native width-2 field. Label windows sit at tile row
  -- i*4+1; count windows sit one tile below for i<4 and on the same
  -- final row for i==4 (making y 16,48,80,112,136).
  if view.objectsUnlocked == true then
    for category = 0, 4 do
      local y = 8 + category * 32
      local countY = category < 4 and y + 8 or y
      local labelPalette = self:_textPalette(11, 10, category % 2 == 0 and 8 or 9)
      self:_drawMessage(10 + category, 8, y, labelPalette)
      if view.counts ~= nil then
        self._text0:drawTextWithPalette(string.format("%2d", view.counts[category + 1]), 208, countY, labelPalette)
      end
    end
  end
  -- The slot menu itself paints on MAIN through its MenuSurface
  -- controls (interface-owned rects and text children); nothing
  -- menu-shaped is drawn on this pane.
end

-- Draws one prepared select-frame variant in layer-map
-- coordinates, shifted by the layer's own BG scroll: DrawSelect-
-- Frame copies the frame screen to MAIN_1/SUB_0 at tile row
-- 24*mode (the areas copy sits at map y192), cuts the selected
-- cell's 8x8 tile rect transparent, and on SUB_0 in slot mode
-- also writes source rows 24..26 at tile row 21. Without prepared
-- variants (hosts with no quad seam) the whole frame image draws
-- at its map destination under the same scroll.
---@param graphics love.graphics
---@param pane "main"|"sub"
---@param mode "slots"|"areas"
---@param pos integer
---@param bgY number the layer's BG scroll position
---@param clipBelowMapY number? layer-map row at or below which strips rest (the cleared MAIN_1 bottom rows closing a slot stay)
function Renderer:_drawSelectFrame(graphics, pane, mode, pos, bgY, clipBelowMapY)
  local screens = self._manifest.screens
  if screens.selectFrame == nil then
    return
  end
  local destY = pane == "main" and mode == "areas" and 192 or 0
  local variants = self._selectFrames
  local paneVariants = variants ~= nil and variants[pane] or nil
  local strips = paneVariants ~= nil and paneVariants[mode] ~= nil and paneVariants[mode][pos + 1] or nil
  if strips ~= nil then
    for _, strip in ipairs(strips) do
      if clipBelowMapY == nil or strip.dy < clipBelowMapY then
        drawAt(graphics, strip.prepared, strip.dx, strip.dy - bgY)
      end
    end
    return
  end
  self:_drawImage(graphics, screens.selectFrame.image, 0, destY - bgY)
end

function Renderer:drawPair(graphics, view, plan)
  assert(not self._released, "a released customizer renderer draws nothing")
  local controllerView = assert(view.view, "customizer rendering reads the controller view")
  local stage = controllerView.stage
  local screens = self._manifest.screens
  -- Per-layer BG viewports from the source mode plus animation
  -- progress: only MAIN_2 rides mainBgY and SUB_2 rides subBgY;
  -- MAIN_3/SUB_3 (and the MAIN_0 page strip and windows) stay put.
  local mainBgY, subBgY = bgOffsets(controllerView)
  local strips = self._screenStrips
  for _, pane in ipairs(plan.panes or {}) do
    if pane.id == "main" then
      local mainRecord = assert(screens.main, "the manifest carries the main screen")
      LogicalSurface.draw(graphics, pane.placement, function()
        -- MAIN_3 never scrolls.
        self:_drawImage(graphics, mainRecord.image, 0, 0)
        -- MAIN_2 rides mainBgY through its tilemap viewport.
        if screens.mainAlt ~= nil then
          self:_drawScreen(graphics, screens.mainAlt, strips ~= nil and strips.mainAlt or nil, mainBgY)
        end
        -- Modal visibility follows the modal's own lifetime, not
        -- the outgoing logical stage: the slot frame survives the
        -- list menu that opened over it (retained through the
        -- outgoing scroll, its MAIN_1 bottom rows cleared at scroll
        -- start), while the confirmation frame and page strip live
        -- only while the prompt does and clear before the return
        -- scroll, not at its end.
        local slotMenuOpen = stage == "slotMenu"
          and not (controllerView.animating == true and controllerView.animKind == "pageScroll")
        if stage == "slotMenu" then
          local clipBelowMapY = nil
          if controllerView.animating == true and controllerView.animKind == "pageScroll" then
            clipBelowMapY = 168
          end
          self:_drawSelectFrame(graphics, "main", "slots", controllerView.selectedSlot, mainBgY, clipBelowMapY)
        elseif controllerView.prompt ~= nil then
          self:_drawSelectFrame(graphics, "main", "areas", controllerView.cursorPos, mainBgY)
        end
        if self._pageStrips ~= nil then
          -- DrawPageScreenPart copies a state-specific source region
          -- to its destination rows on MAIN_0, which does not scroll:
          -- value 0 in the list stages, value 1 under the prompt.
          local value = controllerView.prompt ~= nil and 1 or 0
          local strip = self._pageStrips[value]
          if strip ~= nil then
            drawAt(graphics, strip, 0, (21 - value * 2) * 8)
          end
        end
        self:_drawPictures(graphics, controllerView, stage, "main", subBgY)
        self:_drawPageArrows(graphics, controllerView)
        self:_drawMainTexts(controllerView)
        self:_drawCursor(graphics, controllerView, "main", subBgY)
        -- The interactive pane paints the prepared component tree:
        -- slot-menu rows (highlight + message children over their
        -- hit rects) and the Cancel label ride the same surface the
        -- pointer admits on.
        local surface = type(plan.content) == "table" and plan.content.menuSurface or nil
        if surface ~= nil and MenuSurface.isPlan(surface) then
          local function drawMenuText(value, _, placement)
            local tokens = self._manifest.messages[value]
            if tokens == nil then
              return
            end
            local width = self._text0:lineWidth(tokens)
            local x = MenuSurface.alignedTextX(placement, width, function(v)
              return math.floor(v)
            end)
            self._text0:drawLine(tokens, x, placement.at.y)
          end
          MenuSurface.draw(surface, MenuPainter.new(graphics, { text = drawMenuText }))
        end
        if slotMenuOpen and self._menuTiles ~= nil and self._menuPalette ~= nil and self._menuWidthTiles ~= nil then
          -- The native slot menu itself: the shared sbox frame at
          -- the slot's tile origin over the measured width, Font4
          -- labels centered per entry, the cursor entry framed
          -- (its fill/text palette blinking while a choice latches).
          local origin =
            assert(MENU_POSITIONS[controllerView.selectedSlot + 1], "slot menus open at their slot position")
          -- Locals first: assert returns its message as a second
          -- value, which would otherwise expand the labels list
          -- into a phantom fourth entry drawn below the frame.
          local replaceLabel = assert(self._manifest.messages[7], "slot menu labels publish")
          local moveLabel = assert(self._manifest.messages[8], "slot menu labels publish")
          local cancelLabel = assert(self._manifest.messages[6], "slot menu labels publish")
          ListMenuFrame.drawPrepared(graphics, self._menuTiles, self._menuPalette, self._text4, {
            x = origin.x / 8,
            y = origin.y / 8,
            width = self._menuWidthTiles,
            labels = { replaceLabel, moveLabel, cancelLabel },
            cursor = controllerView.menuLatchedIndex or controllerView.menuIndex,
            highlightFill = controllerView.menuBlinkSelected == true,
          })
        end
        if stage == "confirmArea" and self._prompt ~= nil and controllerView.prompt ~= nil then
          -- The shared compact prompt on engine MAIN, drawn from
          -- the shared prompt controller's own status (selection,
          -- latched blink, and button rows).
          self._prompt:draw(controllerView.prompt)
        end
      end)
    elseif pane.id == "sub" then
      local subRecord = controllerView.objectsUnlocked and screens.unlocked or screens.locked
      subRecord = assert(subRecord, "the manifest carries the sub screen variant")
      LogicalSurface.draw(graphics, pane.placement, function()
        -- SUB_3 never scrolls.
        self:_drawImage(graphics, subRecord.image, 0, 0)
        -- SUB_2 rides subBgY through its tilemap viewport.
        if screens.subAlt ~= nil then
          self:_drawScreen(graphics, screens.subAlt, strips ~= nil and strips.subAlt or nil, subBgY)
        end
        if stage == "slotMenu" then
          self:_drawSelectFrame(graphics, "sub", "slots", controllerView.selectedSlot, subBgY)
        end
        self:_drawPictures(graphics, controllerView, stage, "sub", subBgY)
        self:_drawCursor(graphics, controllerView, "sub", subBgY)
        self:_drawSubTexts(graphics, controllerView)
      end)
    end
  end
end

function Renderer:release()
  self._released = true
end

---@param opts table<string, unknown>
---@return SafariAreaCustomizerRenderer
local function newRenderer(opts)
  return setmetatable({
    _manifest = assert(opts.manifest, "the renderer borrows its manifest"),
    _prepared = assert(opts.prepared, "the renderer borrows its prepared visuals"),
    _pageStrips = opts.pageStrips,
    _screenStrips = opts.screenStrips,
    _selectFrames = opts.selectFrames,
    _menuTiles = opts.menuTiles,
    _menuPalette = opts.menuPalette,
    _menuWidthTiles = opts.menuWidthTiles,
    _text0 = assert(opts.text0, "the renderer borrows its Font0 renderer"),
    _text4 = assert(opts.text4, "the renderer borrows its Font4 renderer"),
    _prompt = opts.prompt,
    _released = false,
  }, Renderer)
end

---@class SafariAreaCustomizerPresentationResources
---@field _cacheFs table<string, unknown> borrowed version cache reader
---@field _graphics love.graphics? host graphics namespace
---@field _imagePool table<string, unknown> borrowed session image owner
---@field _derivedAssets table<string, unknown> borrowed semantic cache host
---@field _uiManifest table<string, unknown> borrowed field UI manifest
---@field _text0 table<string, unknown> borrowed Font0 renderer
---@field _text1 table<string, unknown> borrowed Font1 renderer
---@field _text4 table<string, unknown> borrowed Font4 renderer
---@field _window table<string, unknown> borrowed window renderer
---@field _lease table<string, unknown>? the one active per-open lease
---@field _released boolean
local SafariAreaCustomizerPresentationResources = {}
SafariAreaCustomizerPresentationResources.__index = SafariAreaCustomizerPresentationResources

---@param opts table<string, unknown>
---@return SafariAreaCustomizerPresentationResources
function SafariAreaCustomizerPresentationResources.new(opts)
  assert(type(opts) == "table", "customizer preparation requires its options")
  assert(opts.cacheFs and opts.cacheFs.read, "customizer preparation borrows the version cache")
  assert(type(opts.imagePool) == "table", "customizer preparation borrows the shared image owner")
  assert(type(opts.derivedAssets) == "table", "customizer preparation borrows the semantic cache host")
  assert(type(opts.uiManifest) == "table", "customizer preparation borrows the field UI manifest")
  assert(type(opts.text0) == "table", "customizer preparation borrows the Font0 renderer")
  assert(type(opts.text1) == "table", "customizer preparation borrows the Font1 renderer")
  assert(type(opts.text4) == "table", "customizer preparation borrows the Font4 renderer")
  assert(type(opts.window) == "table", "customizer preparation borrows the window renderer")
  return setmetatable({
    _cacheFs = opts.cacheFs,
    _graphics = opts.graphics or (love and love.graphics) or nil,
    _imagePool = opts.imagePool,
    _derivedAssets = opts.derivedAssets,
    _uiManifest = opts.uiManifest,
    _text0 = opts.text0,
    _text1 = opts.text1,
    _text4 = opts.text4,
    _window = opts.window,
    _lease = nil,
    _released = false,
  }, SafariAreaCustomizerPresentationResources)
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

---@param self SafariAreaCustomizerPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function SafariAreaCustomizerPresentationResources:_releaseLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_renderer"))
  track(releaseOwned(lease, "_prompt"))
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
  lease._pending = nil
  lease._promptPaths = nil
  return firstFailure
end

---@param self SafariAreaCustomizerPresentationResources
---@param lease table<string, unknown>
---@return string? first cleanup failure
function SafariAreaCustomizerPresentationResources:_discardLeaseInterests(lease)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  track(releaseOwned(lease, "_renderer"))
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

-- Resolves the finite prompt image set once: the compact Yes/No button
-- visuals named by the field UI manifest.
---@param self SafariAreaCustomizerPresentationResources
---@return string[] promptPaths
---@return string? failure
function SafariAreaCustomizerPresentationResources:_promptPathsFor()
  local section = type(self._uiManifest) == "table" and self._uiManifest.yesNoPrompt or nil
  local shapes = type(section) == "table" and section.shapes or nil
  local compact = type(shapes) == "table" and shapes.compact or nil
  if type(compact) ~= "table" then
    return {}, "customizer prompt section is missing from the field UI manifest"
  end
  local seen, promptPaths = {}, {}
  local assets = type(self._uiManifest.assets) == "table" and self._uiManifest.assets or {}
  for _, row in ipairs({ "yes", "no" }) do
    local states = compact[row]
    if type(states) ~= "table" then
      return {}, "customizer prompt section carries no " .. row .. " row"
    end
    for _, state in ipairs({ "normal", "selected" }) do
      local visual = states[state]
      local assetId = type(visual) == "table" and visual.asset or nil
      local entry = type(assetId) == "string" and assets[assetId] or nil
      local path = type(entry) == "table" and entry.image or nil
      if type(path) ~= "string" or path == "" then
        return {}, "customizer prompt visual carries no image: " .. row .. "." .. state
      end
      if seen[path] == nil then
        seen[path] = true
        promptPaths[#promptPaths + 1] = path
      end
    end
  end
  return promptPaths, nil
end

---@param owner SafariAreaCustomizerPresentationResources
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

-- Maps every manifest image record by path, cursor frames included.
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

---@param owner SafariAreaCustomizerPresentationResources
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
    assert(derived.requestSafariAreaCustomizer, "customizer preparation requests through the semantic cache host")
  local ready, failure = request("required")
  if failure ~= nil then
    return failCleanup(owner, lease, tostring(failure))
  end
  if ready ~= true then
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
    local ok, manifest = pcall(SafariAreaCustomizerCache.loadManifest, owner._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return failCleanup(owner, lease, "safari area customizer manifest is unavailable: " .. tostring(manifest))
    end
    lease._manifest = manifest
  end
  local manifest = assert(lease._manifest, "prepared leases resolve their manifest before commit")
  local paths, seen = {}, {}
  for _, path in ipairs(SafariAreaCustomizerCache.referencedPaths(manifest)) do
    paths[#paths + 1] = path
    seen[path] = true
  end
  for _, path in ipairs(lease._promptPaths or {}) do
    if not seen[path] then
      seen[path] = true
      paths[#paths + 1] = path
    end
  end
  local scope = assert(lease._scope, "a live customizer lease owns its image scope")
  local result = scope:prepare(paths, { remaining = 64 })
  if result.kind == "pending" then
    return { kind = "pending" }
  end
  if result.kind == "failed" then
    return { kind = "failed", error = assert(result.error, "a failed preparation names its cause") }
  end
  local candidate = assert(result.candidate, "a ready preparation carries its candidate")
  local rawImages = candidate.images

  -- Normalized lease records: the manifest (and the field-UI asset
  -- map for prompt paths) owns dimensions, so prepared visuals bind
  -- against either a pool lease or a bare host image.
  local records = imageRecordsByPath(manifest)
  local uiAssets = type(owner._uiManifest.assets) == "table" and owner._uiManifest.assets or {}
  local images = {}
  for path, leaseImage in pairs(rawImages) do
    local record = records[path]
    local image = type(leaseImage) == "table" and leaseImage.image or leaseImage
    local width = record ~= nil and record.width or (type(leaseImage) == "table" and leaseImage.width or nil)
    local height = record ~= nil and record.height or (type(leaseImage) == "table" and leaseImage.height or nil)
    if width == nil or height == nil then
      for _, entry in pairs(uiAssets) do
        if type(entry) == "table" and entry.image == path then
          width = width or entry.width
          height = height or entry.height
          break
        end
      end
    end
    if (width == nil or height == nil) and type(image) == "userdata" then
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
      "prepared customizer images carry dimensions at " .. path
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

  -- The slot menu's measured width: native width-0 creation counts
  -- the widest Font4 label plus twice the template's zero xOffset,
  -- rounded up to tiles. The hit rects and the painted frame share
  -- this one measurement through the committed bundle.
  local menuWidthTiles = 0
  for _, messageId in ipairs({ 7, 8, 6 }) do
    local tokens = assert(manifest.messages[messageId], "slot menu labels publish")
    menuWidthTiles = math.max(menuWidthTiles, math.ceil(owner._text4:lineWidth(tokens) / 8))
    -- The finite slot-menu label glyph sets materialize through
    -- their font owner at admission, so the first list-menu paint
    -- allocates no glyph geometry (the shared font's lazy policy
    -- otherwise builds mask quads on first use).
    owner._text4:prepareLineQuads(tokens)
  end
  assert(menuWidthTiles >= 1, "slot menu labels measure a positive width")

  -- Region variants through prepared quads, built once per lease:
  -- the page strip's two DrawPageScreenPart regions (24 columns:
  -- value 0 copies source rows 0..24px to destination y 168;
  -- value 1 copies source rows 24..64px to y 152), the select
  -- frame's per-cell strip sets around the transparent 64x64
  -- cutout in layer-map coordinates for MAIN_1 (both modes) and
  -- SUB_0 (slots, with its extra bottom strip), and the shared
  -- list-menu tile strip one prepared tile at a time. Hosts
  -- without a quad seam prepare no variants and the renderer
  -- falls back to whole images.
  local function regionPrepared(imagePath, x, y, width, height)
    local leaseImage = assert(images[imagePath], "region variants borrow their lease")
    local visual = MenuVisual.visual({
      image = imagePath,
      width = width,
      height = height,
      offsetX = 0,
      offsetY = 0,
      region = { x = x, y = y, width = width, height = height },
    })
    local quad = owner._graphics.newQuad(x, y, width, height, leaseImage.width, leaseImage.height)
    return PreparedMenuVisual.prepare(images, visual, quad)
  end
  local pageStrips = nil
  local screenStrips = nil
  local selectFrames = nil
  local menuTiles = nil
  if owner._graphics ~= nil and type(owner._graphics.newQuad) == "function" then
    local pageRecord = manifest.screens.page
    if pageRecord ~= nil then
      pageStrips = {
        [0] = regionPrepared(pageRecord.image, 0, 0, 192, 24),
        [1] = regionPrepared(pageRecord.image, 0, 24, 192, 40),
      }
    end
    -- The scrolling BG screens (MAIN_2, SUB_2) draw through 8px row
    -- strips over their populated source rows so paint addresses
    -- the 512px hardware tilemap viewport at any settled or
    -- animated scroll position; map rows past the source raster
    -- are the cleared half and draw nothing.
    screenStrips = {}
    for _, role in ipairs({ "mainAlt", "subAlt" }) do
      local record = manifest.screens[role]
      if record ~= nil and record.height ~= nil and record.height >= 8 and record.height % 8 == 0 then
        local rows = {}
        for row = 0, record.height / 8 - 1 do
          rows[row + 1] = regionPrepared(record.image, 0, row * 8, 256, 8)
        end
        screenStrips[role] = rows
      end
    end
    local frameRecord = manifest.screens.selectFrame
    if frameRecord ~= nil then
      -- Strips live in layer-map coordinates: the areas frame is
      -- copied at tile row 24 (map y192) on MAIN_1, and the SUB_0
      -- slot frame additionally writes source rows 24..26px at
      -- tile row 21 (map y168) below the main copy.
      local function frameStrips(holeX, holeY, destY, withBottomStrip)
        local regions = {}
        local function add(x, y, width, height)
          if width > 0 and height > 0 then
            regions[#regions + 1] = {
              prepared = regionPrepared(frameRecord.image, x, y, width, height),
              dx = x,
              dy = y + destY,
            }
          end
        end
        add(0, 0, 256, holeY)
        -- The bottom region splits at source row 168 (tile row 21),
        -- the MAIN_1 rows the outgoing page scroll clears, so the
        -- renderer can rest the cleared part while retaining the
        -- frame above it.
        if holeY + 64 < 168 then
          add(0, holeY + 64, 256, 168 - holeY - 64)
          add(0, 168, 256, 192 - 168)
        else
          add(0, holeY + 64, 256, 192 - holeY - 64)
        end
        add(0, holeY, holeX, 64)
        add(holeX + 64, holeY, 256 - holeX - 64, 64)
        if withBottomStrip then
          regions[#regions + 1] = {
            prepared = regionPrepared(frameRecord.image, 0, 192, 256, 24),
            dx = 0,
            dy = 168,
          }
        end
        return regions
      end
      selectFrames = { main = { slots = {}, areas = {} }, sub = { slots = {} } }
      for pos = 0, 5 do
        local column, row = pos % 3, math.floor(pos / 3)
        local slotHoleX, slotHoleY = 24 + 72 * column, 24 + 72 * row
        selectFrames.main.slots[pos + 1] = frameStrips(slotHoleX, slotHoleY, 0, false)
        selectFrames.sub.slots[pos + 1] = frameStrips(slotHoleX, slotHoleY, 0, true)
        selectFrames.main.areas[pos + 1] = frameStrips(16 + 80 * column, 24 + 72 * row, 192, false)
      end
    end
    local listMenu = manifest.listMenu
    assert(
      type(listMenu) == "table"
        and type(listMenu.tiles) == "table"
        and type(listMenu.palette) == "table"
        and #listMenu.palette == 16,
      "the customizer manifest carries its list-menu tiles and palette"
    )
    menuTiles = {}
    local tileCount = math.floor(listMenu.tiles.width / 8)
    for tile = 0, tileCount - 1 do
      menuTiles[tile + 1] = regionPrepared(listMenu.tiles.image, tile * 8, 0, 8, 8)
    end
  end

  local YesNoPromptRenderer = require("libs.hgss.src.ui.YesNoPromptRenderer")
  local okPrompt, prompt = pcall(YesNoPromptRenderer.newPrepared, {
    manifest = owner._uiManifest,
    graphics = owner._graphics,
    images = images,
  })
  if not okPrompt then
    return failCleanup(owner, lease, "customizer prompt failed: " .. tostring(prompt))
  end
  lease._prompt = prompt

  local listMenu = manifest.listMenu
  lease._renderer = newRenderer({
    manifest = manifest,
    prepared = prepared,
    pageStrips = pageStrips,
    screenStrips = screenStrips,
    selectFrames = selectFrames,
    menuTiles = menuTiles,
    menuPalette = menuTiles ~= nil and type(listMenu) == "table" and listMenu.palette or nil,
    menuWidthTiles = menuWidthTiles,
    text0 = owner._text0,
    text4 = owner._text4,
    prompt = prompt,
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
    menuWidthTiles = menuWidthTiles,
  }
  -- Prepared, not adopted: the screen validates the host plan and
  -- menu token first, then commit() adopts this candidate and
  -- retires the prior generation. A rejected plan discards the
  -- candidate and keeps the previous generation whole.
  lease._pending = { assets = committed, candidate = candidate }
  return { kind = "ready", assets = committed, commitment = lease }
end

-- Acquires the one active per-open lease: preparation resolves the
-- semantic demand, admits the finite customizer-plus-prompt image
-- union through one scope, builds the prompt and renderer over those
-- borrows, and commits one whole asset bundle.
---@return table<string, unknown> lease with prepare/release
function SafariAreaCustomizerPresentationResources:acquire()
  assert(not self._released, "customizer preparation is released")
  assert(self._lease == nil, "one customizer lease owns the presented lifetime")
  local owner = self
  local lease = {
    _owner = owner,
    _released = false,
    _scope = MenuImageScope.new(self._imagePool),
    _manifest = nil,
    _promptPaths = nil,
    _prompt = nil,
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
      return "customizer lease is released"
    end
    if self._committed ~= nil then
      return nil
    end
    local pending = assert(self._pending, "a customizer commitment adopts its prepared candidate")
    local scope = assert(self._scope, "a live customizer lease owns its image scope")
    local retire = scope:adopt(pending.candidate)
    self._committed = pending.assets
    self._pending = nil
    return retire()
  end
  function lease:prepare()
    if self._released then
      return { kind = "failed", error = "customizer lease is released" }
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
function SafariAreaCustomizerPresentationResources:release()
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

return SafariAreaCustomizerPresentationResources
