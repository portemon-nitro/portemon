-- Draws compiled Storage visuals through the paired source presentation plan.

local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local ImageSampling = require("libs.nds.src.love.ImageSampling")
local MonCache = require("libs.assets.src.MonCache")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local PcStorageAnimation = require("libs.hgss.src.ui.PcStorageAnimation")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")

---@class PcStorageRenderer
---@field _graphics love.graphics
---@field _manifest table<string, unknown>
---@field _text table<string, unknown>
---@field _images table<string, love.Image> resolved visual images by path for draw identity
---@field _leases table<string, unknown> installed shared-owner borrows by path
---@field _pool table<string, unknown> the borrowed shared image owner behind every visual
---@field _readySignature string? stable identity of the installed visual group
---@field _pending PcStorageVisualPending? the enrolled visual group resolving outside drawing
---@field _cacheFs table<string, unknown> cache filesystem behind shared mon/move manifests
---@field _monPortraits table<string, unknown>? lazily loaded portrait manifest
---@field _moveIcons table<string, unknown>? lazily loaded move-icon manifest
---@field _quads table<string, love.Quad> shared quads by page rectangle
---@field _animation PcStorageAnimation presentation animation owner
---@field _disposed boolean
local PcStorageRenderer = {}
PcStorageRenderer.__index = PcStorageRenderer

-- Storage visuals sample point-filtered and clamped, matching the shared
-- construction below, so pooled leases draw identically.
local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- Bounds the GPU realizations one update may install, so a cold open
-- spreads its uploads across frames instead of stalling the field. The
-- wallpaper chooser adds four swatch variants plus its cursor on one tick.
local MAX_ACQUISITIONS_PER_UPDATE = 4
-- Editor views stage a whole chooser at once (four swatches, the selection
-- band, its triangle and the bar chrome) so opening one does not gate the host
-- for several frames.
local MAX_EDITOR_ACQUISITIONS_PER_UPDATE = 12

---@class PcStorageVisualPending
---@field signature string stable identity of the resolving visual group
---@field paths string[] every required path in stable order
---@field entries { path: string, token: integer }[] freshly enrolled borrows
---@field tokenByPath table<string, integer> freshly enrolled token by path
---@field staged table<integer, table<string, unknown>> acquired leases by token

-- State visuals borrow instead of owning: each drawn visual holds one
-- installed shared-owner lease, so two opens of one box resolve one
-- physical image per visual through the pool's own dedup.

local ACTION_MESSAGES = {
  deposit = 70,
  withdraw = 69,
  move = 61,
  summary = 65,
  heldItems = 66,
  markings = 67,
  release = 68,
  wallpaper = 26,
  boxName = 27,
  bagItem = 80,
  takeItem = 80,
  giveItem = 81,
  swapItems = 64,
  cancel = 73,
}

local function sourceText(self, messageId, bankId)
  bankId = bankId or 24
  local text = self._manifest and self._manifest.text
  local banks = type(text) == "table" and text.banks or nil
  local bank = type(banks) == "table" and banks[bankId] or nil
  if type(bank) ~= "table" then
    return "?"
  end
  local tokens = bank[messageId]
  if tokens == nil then
    return "?"
  end
  local ok, rendered = pcall(FieldMessageText.tokensToText, tokens)
  if not ok or type(rendered) ~= "string" then
    return "?"
  end
  return rendered
end

local function sourceLabel(self, action)
  local messageId = ACTION_MESSAGES[action]
  if messageId == nil then
    return "?"
  end
  return sourceText(self, messageId)
end

---@param pending PcStorageVisualPending
---@return boolean complete every freshly enrolled lease staged its borrow
local function stagedComplete(pending)
  for _, entry in ipairs(pending.entries) do
    if pending.staged[entry.token] == nil then
      return false
    end
  end
  return true
end

-- Resolves one admitted visual lease for drawing. An installed lease wins;
-- a fully staged group also resolves, so a view that just reported ready
-- draws with no image-owner traffic before its cutover installs it.
-- Preparation stages or installs every drawn path before the present, so
-- drawing never enrolls, polls, acquires, sleeps, or creates GPU objects.
-- A path that was never admitted is skipped so one stale or incomplete
-- preparation never crashes the whole box screen.
---@param self PcStorageRenderer
---@param visual table<string, unknown>?
---@return table<string, unknown>? lease resolving the immutable visual, nil when undrawable
local function imageFor(self, visual)
  if type(visual) ~= "table" or type(visual.image) ~= "string" then
    return nil
  end
  local path = visual.image
  local lease = self._leases[path]
  if lease == nil then
    local pending = self._pending
    if pending ~= nil and stagedComplete(pending) then
      local token = pending.tokenByPath[path]
      if token ~= nil then
        lease = pending.staged[token]
      end
    end
  end
  return lease
end

local function drawVisual(self, visual, x, y)
  local lease = imageFor(self, visual)
  if lease == nil then
    return
  end
  if type(x) ~= "number" or type(y) ~= "number" then
    return
  end
  self._graphics.setColor(1, 1, 1, 1)
  local offset = (type(visual) == "table" and visual.offset) or { x = 0, y = 0 }
  local ox = type(offset.x) == "number" and offset.x or 0
  local oy = type(offset.y) == "number" and offset.y or 0
  local ok = pcall(ImageSampling.draw, self._graphics, lease, nil, x + ox, y + oy)
  if not ok then
    return
  end
end

-- One 8x8 source cell of a compiled strip/atlas, drawn at (x, y). The 96x8
-- frame atlas and the 8x24 plate columns both resolve through this.
local function drawAtlasTile(self, visual, tileIndex, x, y)
  if type(visual) ~= "table" or type(visual.image) ~= "string" then
    return
  end
  if type(tileIndex) ~= "number" or type(x) ~= "number" or type(y) ~= "number" then
    return
  end
  if type(visual.width) ~= "number" or visual.width < 8 then
    return
  end
  local path = visual.image
  local key = path .. ":" .. tileIndex
  local quad = self._quads[key]
  if quad == nil then
    local lease = imageFor(self, visual)
    if lease == nil then
      return
    end
    local image = lease.image
    if image == nil or type(image.getWidth) ~= "function" or type(image.getHeight) ~= "function" then
      return
    end
    local across = math.floor(visual.width / 8)
    if across < 1 then
      return
    end
    local okW, w = pcall(function()
      return image:getWidth()
    end)
    local okH, h = pcall(function()
      return image:getHeight()
    end)
    if not okW or not okH or type(w) ~= "number" or type(h) ~= "number" then
      return
    end
    local ok, created =
      pcall(self._graphics.newQuad, (tileIndex % across) * 8, math.floor(tileIndex / across) * 8, 8, 8, w, h)
    if not ok or created == nil then
      return
    end
    quad = created
    self._quads[key] = quad
  end
  self._graphics.setColor(1, 1, 1, 1)
  local lease = imageFor(self, visual)
  if lease == nil then
    return
  end
  pcall(ImageSampling.draw, self._graphics, lease, quad, x, y)
end

local function fillColor(self, color)
  local graphics = self._graphics
  if type(color) ~= "table" or type(color.r) ~= "number" or type(color.g) ~= "number" or type(color.b) ~= "number" then
    graphics.setColor(1, 1, 1, 1)
    return
  end
  graphics.setColor(color.r / 255, color.g / 255, color.b / 255, 1)
end

-- PCBox_DrawButtonWindow: eight named 8x8 tiles of the member-64 frame around
-- a flat interior filled with window palette entry 4 (never the source's
-- unused style 1). Nothing is scaled: the edges tile, the corners sit at the
-- rect corners.
local FRAME_ROLES = {
  topleft = 0,
  top = 1,
  topright = 2,
  left = 3,
  right = 5,
  bottomleft = 9,
  bottom = 10,
  bottomright = 11,
}
local function drawFramePlate(self, rect)
  if
    type(rect) ~= "table"
    or type(rect.x) ~= "number"
    or type(rect.y) ~= "number"
    or type(rect.width) ~= "number"
    or type(rect.height) ~= "number"
  then
    return
  end
  local storage = self._manifest and self._manifest.storage
  local frames = type(storage) == "table" and storage.ui and storage.ui.windowFrames or nil
  if type(frames) ~= "table" then
    return
  end
  local atlas = frames.standard and frames.standard.paletteBank0 or nil
  if type(atlas) ~= "table" or type(atlas.image) ~= "string" then
    return
  end
  local graphics = self._graphics
  if type(frames.fill) == "table" then
    fillColor(self, frames.fill)
  else
    graphics.setColor(1, 1, 1, 1)
  end
  pcall(graphics.rectangle, "fill", rect.x + 8, rect.y + 8, rect.width - 16, rect.height - 16)
  graphics.setColor(1, 1, 1, 1)
  local columns, rows = math.floor(rect.width / 8), math.floor(rect.height / 8)
  if columns < 2 or rows < 2 then
    return
  end
  drawAtlasTile(self, atlas, FRAME_ROLES.topleft, rect.x, rect.y)
  drawAtlasTile(self, atlas, FRAME_ROLES.topright, rect.x + (columns - 1) * 8, rect.y)
  drawAtlasTile(self, atlas, FRAME_ROLES.bottomleft, rect.x, rect.y + (rows - 1) * 8)
  drawAtlasTile(self, atlas, FRAME_ROLES.bottomright, rect.x + (columns - 1) * 8, rect.y + (rows - 1) * 8)
  for index = 1, rows - 2 do
    drawAtlasTile(self, atlas, FRAME_ROLES.left, rect.x, rect.y + index * 8)
    drawAtlasTile(self, atlas, FRAME_ROLES.right, rect.x + (columns - 1) * 8, rect.y + index * 8)
  end
  for index = 1, columns - 2 do
    drawAtlasTile(self, atlas, FRAME_ROLES.top, rect.x + index * 8, rect.y)
    drawAtlasTile(self, atlas, FRAME_ROLES.bottom, rect.x + index * 8, rect.y + (rows - 1) * 8)
  end
end

-- The tab/summary plate: a left cap as wide as its source tile rows (the tab
-- keeps one 8px column, SUMMARY keeps its 24px ball cap), a repeating 8px
-- middle and an 8px right cap, three 8px rows tall (PCBox_DrawTabWindow /
-- _DrawSummaryButton).
local function drawRolePlate(self, rect, role)
  if type(rect) ~= "table" or type(rect.x) ~= "number" or type(rect.y) ~= "number" or type(rect.width) ~= "number" then
    return
  end
  local storage = self._manifest and self._manifest.storage
  local plates = type(storage) == "table" and storage.ui and storage.ui.plates or nil
  if type(plates) ~= "table" then
    drawFramePlate(self, rect)
    return
  end
  local plate = plates[role]
  if
    type(plate) ~= "table"
    or type(plate.left) ~= "table"
    or type(plate.middle) ~= "table"
    or type(plate.right) ~= "table"
  then
    drawFramePlate(self, rect)
    return
  end
  local capWidth = plate.left.width
  if type(capWidth) ~= "number" then
    drawFramePlate(self, rect)
    return
  end
  drawVisual(self, plate.left, rect.x, rect.y)
  local x = rect.x + capWidth
  local right = rect.x + rect.width - 8
  while x < right do
    drawVisual(self, plate.middle, x, rect.y)
    x = x + 8
  end
  drawVisual(self, plate.right, right, rect.y)
end

local function drawPlate(self, rect, style)
  if style == "tab" or style == "summary" then
    drawRolePlate(self, rect, style)
  else
    drawFramePlate(self, rect)
  end
end

-- Centre one line of label text on the plate with the source's button font.
local function labelText(self)
  return self._labelText or self._text
end

-- A fully transparent text background: labels over plates and wallpaper
-- leave their art showing, matching the source's clear print.
local TRANSPARENT = { r = 0, g = 0, b = 0, a = 0 }

-- Resolves one compiled label role to the palette triple the text renderer
-- paints through: the role's ink and shadow over its window fill, or the
-- clear plate where the source prints without filling.
---@param self PcStorageRenderer
---@param role string
---@return table<string, unknown>
local function labelPalette(self, role)
  local storage = self._manifest and self._manifest.storage
  local colors = type(storage) == "table" and storage.ui and storage.ui.labelColors or nil
  local entry = type(colors) == "table" and colors[role] or nil
  if type(entry) ~= "table" then
    return { foreground = { r = 255, g = 255, b = 255 }, shadow = { r = 0, g = 0, b = 0 }, background = TRANSPARENT }
  end
  return { foreground = entry.ink, shadow = entry.shadow, background = entry.background or TRANSPARENT }
end

-- Centres one line through a text renderer, on the integer half width
-- (PCBox_PrintAligned subtracts the truncated half).
local function centeredIn(renderer, text, centerX, y, palette)
  if renderer == nil or type(renderer.drawText) ~= "function" then
    return
  end
  if type(text) ~= "string" then
    text = tostring(text)
  end
  if type(centerX) ~= "number" or type(y) ~= "number" then
    return
  end
  local okWidth, width = pcall(function()
    return renderer:textWidth(text)
  end)
  if not okWidth or type(width) ~= "number" then
    width = 0
  end
  local x = centerX - math.floor(width / 2)
  if palette ~= nil and type(renderer.drawTextWithPalette) == "function" then
    renderer:drawTextWithPalette(text, x, y, palette)
  else
    renderer:drawText(text, x, y)
  end
end

local function drawCenteredLine(self, text, centerX, y, palette)
  local renderer = labelText(self)
  centeredIn(renderer, text, centerX, y, palette or labelPalette(self, "button"))
end

-- Centres one line of field-font text (tray names, the box name): the
-- source prints those text objects in font 0, never the button font.
local function drawFieldCenteredLine(self, text, centerX, y, palette)
  centeredIn(self._text, text, centerX, y, palette)
end

-- A framed plate with one centred text line per source line
-- (PCBox_PrintAligned(..., width*8/2, 4, font 4, align 2)). Tab and SUMMARY
-- plates print through the plate palette; framed plates through the button
-- palette unless the caller names another role.
local function drawButton(self, rect, label, style, palette)
  if
    type(rect) ~= "table"
    or type(rect.x) ~= "number"
    or type(rect.y) ~= "number"
    or type(rect.width) ~= "number"
    or type(rect.height) ~= "number"
  then
    return
  end
  drawPlate(self, rect, style)
  if palette == nil then
    palette = labelPalette(self, (style == "tab" or style == "summary") and "plate" or "button")
  end
  if type(label) ~= "string" then
    label = tostring(label)
  end
  local line = 0
  local okIter, iter = pcall(function()
    return label:gmatch("[^\n]+")
  end)
  if not okIter or type(iter) ~= "function" then
    return
  end
  for text in iter do
    local renderer = labelText(self)
    centeredIn(renderer, text, rect.x + rect.width / 2, rect.y + 4 + line * 16, palette)
    line = line + 1
  end
end

-- A centred panel label over its window fill (PCBox_PrintCenteredLabel fills
-- with entry 13 and prints 0x90A0D through palette bank 1).
local function drawPanelLabel(self, rect, messageId)
  if
    type(rect) ~= "table"
    or type(rect.x) ~= "number"
    or type(rect.y) ~= "number"
    or type(rect.width) ~= "number"
    or type(rect.height) ~= "number"
  then
    return
  end
  local storage = self._manifest and self._manifest.storage
  local colors = type(storage) == "table" and storage.ui and storage.ui.labelColors or nil
  local panel = type(colors) == "table" and colors.panel or nil
  if type(panel) == "table" and panel.background ~= nil then
    fillColor(self, panel.background)
  else
    self._graphics.setColor(1, 1, 1, 1)
  end
  pcall(self._graphics.rectangle, "fill", rect.x, rect.y, rect.width, rect.height)
  self._graphics.setColor(1, 1, 1, 1)
  local renderer = labelText(self)
  centeredIn(renderer, sourceText(self, messageId), rect.x + rect.width / 2, rect.y, labelPalette(self, "panel"))
end

-- PCBox_DrawButtonWindow's multi-line variant (PCBox_PrintWindowMessage with
-- align 3): one column centred on the widest line (align 3 subtracts the
-- multiline half width once), every line printing from the top of that box.
local function drawWindowMessage(self, rect, label, style)
  if
    type(rect) ~= "table"
    or type(rect.x) ~= "number"
    or type(rect.y) ~= "number"
    or type(rect.width) ~= "number"
    or type(rect.height) ~= "number"
  then
    return
  end
  drawPlate(self, rect, style)
  if type(label) ~= "string" then
    label = tostring(label)
  end
  local lines = {}
  local widest = 0
  local renderer = labelText(self)
  if renderer == nil or type(renderer.textWidth) ~= "function" then
    return
  end
  for text in label:gmatch("[^\n]+") do
    lines[#lines + 1] = text
    local ok, w = pcall(function()
      return renderer:textWidth(text)
    end)
    if ok and type(w) == "number" then
      widest = math.max(widest, w)
    end
  end
  local palette = labelPalette(self, "button")
  local x = rect.x + rect.width / 2 - math.floor(widest / 2)
  for line, text in ipairs(lines) do
    if type(renderer.drawTextWithPalette) == "function" then
      renderer:drawTextWithPalette(text, x, rect.y + 8 + (line - 1) * 16, palette)
    else
      renderer:drawText(text, x, rect.y + 8 + (line - 1) * 16)
    end
  end
end

-- Lazily loads the shared generated manifests the top-screen info needs.
-- A view without a selected portrait or types never touches them.
-- Missing or malformed manifests resolve to nil so the info panel simply
-- skips portraits/type icons instead of crashing the box screen.
function PcStorageRenderer:_portraitManifest()
  if self._monPortraits == nil then
    local ok, manifest = pcall(function()
      return self._cacheFs:loadLua(MonCache.portraitManifestPath())
    end)
    if not ok or type(manifest) ~= "table" or type(manifest.entries) ~= "table" then
      return nil
    end
    self._monPortraits = manifest
  end
  return self._monPortraits
end

function PcStorageRenderer:_moveIconManifest()
  if self._moveIcons == nil then
    local ok, manifest = pcall(MoveIconCache.loadManifest, self._cacheFs)
    if not ok or type(manifest) ~= "table" then
      return nil
    end
    self._moveIcons = manifest
  end
  return self._moveIcons
end

-- The portrait entry and page geometry behind one selector.
---@param selector string
---@return table<string, unknown>? entry
---@return table<string, unknown>? page
function PcStorageRenderer:_portraitFor(selector)
  if type(selector) ~= "string" then
    return nil, nil
  end
  local manifest = self:_portraitManifest()
  if type(manifest) ~= "table" or type(manifest.entries) ~= "table" then
    return nil, nil
  end
  local entry = manifest.entries[selector]
  if type(entry) ~= "table" or type(entry.pageId) ~= "number" then
    return nil, nil
  end
  local pages = manifest.pages
  local page = type(pages) == "table" and pages[entry.pageId] or nil
  if type(page) ~= "table" then
    return nil, nil
  end
  return entry, page
end

-- Draws one shared cache image at its top-left corner.
---@param path string
---@param x number
---@param y number
---@param width number?
---@param height number?
function PcStorageRenderer:_drawImagePath(path, x, y, width, height)
  if type(path) ~= "string" or type(x) ~= "number" or type(y) ~= "number" then
    return
  end
  local lease = imageFor(self, { image = path })
  if lease == nil then
    return
  end
  local quad = nil
  if width ~= nil and height ~= nil then
    if type(width) ~= "number" or type(height) ~= "number" or width <= 0 or height <= 0 then
      return
    end
    local key = path .. ":" .. tostring(width) .. "x" .. tostring(height)
    quad = self._quads[key]
    if quad == nil then
      local image = lease.image
      if image == nil or type(image.getWidth) ~= "function" or type(image.getHeight) ~= "function" then
        return
      end
      local okW, w = pcall(function()
        return image:getWidth()
      end)
      local okH, h = pcall(function()
        return image:getHeight()
      end)
      if not okW or not okH then
        return
      end
      local ok, created = pcall(self._graphics.newQuad, 0, 0, width, height, w, h)
      if not ok or created == nil then
        return
      end
      quad = created
      self._quads[key] = quad
    end
  end
  pcall(ImageSampling.draw, self._graphics, lease, quad, x, y)
end

-- Collects the exact generated-image paths one published view draws,
-- branch by branch with the pane rendering below: the upper info pane
-- with the selected mon's marking tiles, the lower base, wallpaper, and
-- box pane, the tray and marking panel while open, the editor chrome,
-- the arrows and cursor of the current pose, and the button frame while
-- any button draws. Hidden wallpapers and undrawn poses never enroll.
---@param self PcStorageRenderer
---@param view table<string, unknown>
---@return string[] sorted required paths
local function requiredPaths(self, view)
  if type(view) ~= "table" then
    return {}
  end
  local manifest = self._manifest
  local storage = type(manifest) == "table" and manifest.storage or nil
  if type(storage) ~= "table" then
    return {}
  end
  local ui = storage.ui
  if type(ui) ~= "table" then
    return {}
  end
  local set = {} ---@type table<string, boolean>
  local function add(visual)
    if type(visual) == "table" and type(visual.image) == "string" then
      set[visual.image] = true
    end
  end
  local function addPath(path)
    if type(path) == "string" then
      set[path] = true
    end
  end
  -- The top screen carries only the selected mon's info panel.
  add(ui.infoPane)
  local focus = view.focus
  local selected = view.carry and type(view.carry) == "table" and view.carry.mon or nil
  if selected == nil and type(focus) == "table" then
    local party = focus.domain == "party" or focus.kind == "party"
    local slots = party and view.party or view.boxSlots
    if type(slots) == "table" and type(focus.slot) == "number" then
      local ok, entry = pcall(function()
        return slots[focus.slot + 1]
      end)
      if ok then
        selected = entry
      end
    end
  end
  -- The marking row draws the focused mon's marks, or an all-clear row
  -- while the info is cleared: both variants of every well stay enrolled.
  do
    local markings = ui.markings
    if type(markings) == "table" then
      for bit = 0, 5 do
        local well = markings[bit]
        if type(well) == "table" then
          add(well.set)
          add(well.clear)
        end
      end
    end
  end
  local info = view.info
  if type(info) == "table" then
    if type(info.portraitSelector) == "string" then
      local okEntry, entry = pcall(function()
        return self:_portraitFor(info.portraitSelector)
      end)
      if okEntry and type(entry) == "table" and type(entry.pageId) == "number" then
        local okPath, portraitPath = pcall(MonCache.pageImagePath, "portraits", entry.pageId)
        if okPath then
          addPath(portraitPath)
        end
      end
    end
    if info.egg ~= true and type(info.types) == "table" and #info.types > 0 then
      local okIcons, icons = pcall(function()
        return self:_moveIconManifest()
      end)
      if okIcons and type(icons) == "table" and type(icons.types) == "table" then
        local limit = math.min(2, #info.types)
        for index = 1, limit do
          local visual = icons.types[info.types[index]]
          add(visual)
        end
      end
    end
    if info.egg ~= true then
      add(view.mode == 3 and ui.itemPanel or ui.movesPanel)
    end
  end
  if type(view.info) == "table" then
    local glyphs = ui.infoGlyphs
    if type(glyphs) == "table" then
      add(glyphs.lv)
      if type(view.info.dexNumber) == "number" and view.info.dexNumber > 0 then
        add(glyphs.no)
      end
    end
  end
  local message = view.message
  if type(message) == "table" and message.yesNo == true then
    local prompt = ui.yesNo
    if type(prompt) == "table" then
      add(prompt.yesNormal)
      add(prompt.yesSelected)
      add(prompt.noNormal)
      add(prompt.noSelected)
    end
  end
  add(storage.backgrounds and storage.backgrounds.default or nil)
  -- A closing panel keeps drawing while its track is still in transit.
  -- Transit state is best-effort: a broken animator never blocks admission.
  do
    local ok, transit = pcall(function()
      return self._animation:transitPanels(view)
    end)
    if ok and type(transit) == "table" then
      for _, id in ipairs(transit) do
        if id == "partyY" or id == "partyX" then
          add(view.mode >= 2 and ui.partyTrayMove or ui.partyTray)
        elseif id == "movesX" then
          add(ui.movesPanel)
        elseif id == "itemY" then
          add(ui.itemPanel)
        end
      end
    else
      -- If transit state is unavailable, keep both party variants and both
      -- sub-panels enrolled so a closing slide never draws an unadmitted
      -- visual. Over-enrollment is one extra borrow; under-enrollment is a
      -- crash.
      add(ui.partyTrayMove)
      add(ui.partyTray)
      add(ui.movesPanel)
      add(ui.itemPanel)
    end
  end
  add(ui.wallpaperGap)
  do
    local wallpaperId = view.wallpaperId or 0
    if type(wallpaperId) ~= "number" then
      wallpaperId = 0
    end
    if type(storage.wallpapers) == "table" then
      add(storage.wallpapers[wallpaperId])
    end
  end
  -- A box scroll keeps painting the outgoing box's wallpaper until it ends.
  do
    local ok, retainedViews = pcall(function()
      return self._animation:retainedViews(view)
    end)
    if ok and type(retainedViews) == "table" then
      for _, retained in ipairs(retainedViews) do
        if type(retained) == "table" and type(retained.wallpaperId) == "number" then
          if type(storage.wallpapers) == "table" then
            add(storage.wallpapers[retained.wallpaperId])
          end
        end
      end
    end
  end
  add(ui.boxPane)
  local editor = view.editor
  if type(editor) ~= "table" then
    editor = nil
  end
  local trayOpen = view.tray ~= "closed" or view.transferSide ~= nil
  -- Withdraw keeps its standing prompt up while the arrows stay touchable:
  -- the gate is mode and state, not message presence.
  if editor == nil and not trayOpen and view.boxTray == nil and (view.message == nil or view.mode == 1) then
    if type(ui.arrows) == "table" then
      add(ui.arrows.left)
      add(ui.arrows.right)
    end
  end
  if trayOpen then
    -- Enroll both tray variants whenever the panel shows: the drawn variant
    -- follows view.mode, but a stale animation frame must never reference
    -- an unadmitted image if mode and visibility disagree for one tick.
    add(ui.partyTrayMove)
    add(ui.partyTray)
  end
  if view.boxTray ~= nil and type(view.boxTray) == "table" then
    add(ui.boxTray)
    add(ui.depositBoxTray)
    if type(ui.tray) == "table" then
      add(ui.tray.prev)
      add(ui.tray.next)
      add(ui.tray.marker)
      add(ui.tray.cursor)
      add(ui.tray.label)
    end
    local thumbnail = storage.boxThumbnail
    if type(thumbnail) == "table" and type(view.boxTray.boxes) == "table" then
      local unlocks = view.wallpaperUnlocks
      if type(unlocks) ~= "table" then
        unlocks = {}
      end
      for _, entry in ipairs(view.boxTray.boxes) do
        if type(entry) == "table" and type(entry.wallpaperId) == "number" then
          local entryWallpaper = entry.wallpaperId
          local logical = entryWallpaper >= 32 and entryWallpaper - 16 or entryWallpaper
          local unlocked = logical < 16 or unlocks[logical - 15] == true
          if unlocked then
            local variant = thumbnail.variants and thumbnail.variants[logical] or nil
            add(variant ~= nil and variant or thumbnail.locked)
          else
            add(thumbnail.locked)
          end
        else
          add(thumbnail.locked)
        end
      end
    end
  end
  if type(editor) == "table" and editor.kind == "markings" then
    add(ui.markingPanel)
  end
  if type(editor) == "table" then
    if editor.kind == "markings" then
      local markings = ui.panelMarkings
      if type(markings) == "table" and type(editor.mask) == "number" then
        for bit = 0, 5 do
          local marked = math.floor(editor.mask / (2 ^ bit)) % 2 == 1
          local well = markings[bit]
          if type(well) == "table" then
            add(well[marked and "set" or "clear"])
          end
        end
      end
    elseif editor.kind == "wallpaper" then
      add(ui.wallpaperBar)
      if type(ui.tray) == "table" then
        add(ui.tray.prev)
        add(ui.tray.next)
        add(ui.tray.wallpaperCursor)
        add(ui.tray.marker)
        add(ui.tray.label)
      end
      local art = storage.wallpaperSwatchArt
      if type(art) == "table" and type(editor.selected) == "number" then
        local pageSize = PcStorageGeometry.WALLPAPER_PAGE_SIZE
        if type(pageSize) ~= "number" or pageSize < 1 then
          pageSize = 4
        end
        local pageStart = editor.selected - editor.selected % pageSize
        local unlocks = view.wallpaperUnlocks
        if type(unlocks) ~= "table" then
          unlocks = {}
        end
        for slot = 0, pageSize - 1 do
          local logicalId = pageStart + slot
          local unlocked = logicalId < 16 or unlocks[logicalId - 15] == true
          if unlocked then
            local variant = art.variants and art.variants[logicalId] or nil
            add(variant ~= nil and variant or art.locked)
          else
            add(art.locked)
          end
        end
      end
      if storage.ui and storage.ui.windowFrames and storage.ui.windowFrames.standard then
        add(storage.ui.windowFrames.standard.paletteBank0)
      end
    else
      -- Unknown editor kinds enroll nothing and draw nothing: a future
      -- editor must never crash the box on an old renderer.
    end
  end
  -- Plate art follows the exact button lists drawing walks: the framed
  -- plate for unstyled buttons, the role plate for styled ones. The
  -- wallpaper confirm pair is always framed. Button enumeration is
  -- best-effort so a future button kind never blocks admission.
  local buttonStyles = {} ---@type (string|false)[]
  if type(self._text) == "table" and self._text.drawText ~= nil then
    if type(view.menu) == "table" and type(view.menu.actions) == "table" then
      for _, action in ipairs(view.menu.actions) do
        local ok, style = pcall(PcStorageGeometry.actionStyle, action)
        buttonStyles[#buttonStyles + 1] = (ok and style) or false
      end
    end
    do
      local ok, buttons = pcall(PcStorageGeometry.bottomButtons, view)
      if ok and type(buttons) == "table" then
        for _, button in ipairs(buttons) do
          if type(button) == "table" then
            buttonStyles[#buttonStyles + 1] = button.style or false
          else
            buttonStyles[#buttonStyles + 1] = false
          end
        end
      end
    end
  end
  if type(editor) == "table" and editor.kind == "wallpaper" then
    buttonStyles[#buttonStyles + 1] = false
  end
  -- The framed title plates (menu title, deposit title, wallpaper title)
  -- draw even when no button draws, so the frame is always enrolled.
  -- Without it a title-only view would draw an unadmitted frame.
  buttonStyles[#buttonStyles + 1] = false
  local plates = storage.ui and storage.ui.plates or nil
  local frameAtlas = storage.ui
      and storage.ui.windowFrames
      and storage.ui.windowFrames.standard
      and storage.ui.windowFrames.standard.paletteBank0
    or nil
  for _, style in ipairs(buttonStyles) do
    if style == false then
      add(frameAtlas)
    else
      local plate = type(plates) == "table" and plates[style] or nil
      if type(plate) == "table" then
        add(plate.left)
        add(plate.middle)
        add(plate.right)
      else
        add(frameAtlas)
      end
    end
  end
  -- Cursor frames for every known pose stay enrolled: the hand pose can
  -- change between preparation and draw, and over-enrolling all poses is
  -- cheaper than crashing on a pose that was not predicted.
  if type(ui.cursors) == "table" then
    for _, pose in pairs(ui.cursors) do
      if type(pose) == "table" and type(pose.frames) == "table" then
        for _, frame in ipairs(pose.frames) do
          add(frame)
        end
      end
    end
  end
  if type(view.cursor) == "table" then
    local pose = ui.cursors and ui.cursors[view.cursor.pose] or nil
    if type(pose) == "table" and type(pose.frames) == "table" then
      for _, frame in ipairs(pose.frames) do
        add(frame)
      end
    end
  end
  local paths = {} ---@type string[]
  for path in pairs(set) do
    paths[#paths + 1] = path
  end
  table.sort(paths)
  return paths
end

-- Enrolls the freshly needed paths of one visual group: paths the
-- installed group already holds stay on their existing leases without a
-- new request, so a wallpaper turnover borrows only its new wallpaper.
---@param self PcStorageRenderer
---@param pool table<string, unknown>
---@param paths string[]
---@param signature string
---@return PcStorageVisualPending
local function enroll(self, pool, paths, signature)
  local tokenByPath = {} ---@type table<string, integer>
  local entries = {} ---@type { path: string, token: integer }[]
  for _, path in ipairs(paths) do
    if type(path) == "string" and self._leases[path] == nil and tokenByPath[path] == nil then
      local ok, token = pcall(pool.request, pool, path, POOLED_SAMPLER, "demand")
      if ok and token ~= nil then
        tokenByPath[path] = token
        entries[#entries + 1] = { path = path, token = token }
      else
        -- A rejected enrollment still tracks the path with a sentinel so
        -- prepare reports it as a missing visual instead of crashing.
        -- Use a negative sentinel token that poll treats as failed.
        tokenByPath[path] = -1
        entries[#entries + 1] = { path = path, token = -1 }
      end
    end
  end
  return { signature = signature, paths = paths, entries = entries, tokenByPath = tokenByPath, staged = {} }
end

-- Forgets one resolving group without touching the installed state:
-- staged leases return and unconsumed tokens cancel, each exactly once.
-- Every pool call is guarded so a broken pool never crashes the box.
---@param pool table<string, unknown>
---@param pending PcStorageVisualPending
local function abandonPending(pool, pending)
  if type(pending) ~= "table" or type(pending.entries) ~= "table" then
    return
  end
  for _, entry in ipairs(pending.entries) do
    if type(entry) == "table" then
      local staged = pending.staged and pending.staged[entry.token] or nil
      if staged ~= nil then
        pcall(function()
          return pool:release(staged)
        end)
      else
        pcall(function()
          return pool:cancel(entry.token)
        end)
      end
    end
  end
  pending.staged = {}
end

-- Installs one fully acquired group atomically: carried-over leases stay
-- borrowed, staged leases move into the installed group, and only the
-- leases the new group no longer needs return. Missing leases are skipped
-- so a partial group never crashes the commit; the next prepare will fill
-- the gap.
---@param self PcStorageRenderer
---@param pool table<string, unknown>
---@param pending PcStorageVisualPending
local function publishPending(self, pool, pending)
  local leases = {} ---@type table<string, unknown>
  local images = {} ---@type table<string, love.Image>
  for _, path in ipairs(pending.paths) do
    local lease = self._leases[path]
    if lease == nil then
      local token = pending.tokenByPath and pending.tokenByPath[path] or nil
      if token ~= nil and pending.staged ~= nil then
        lease = pending.staged[token]
      end
    end
    if lease ~= nil then
      leases[path] = lease
      if lease.image ~= nil then
        images[path] = lease.image
      end
    end
  end
  for path, lease in pairs(self._leases) do
    if leases[path] == nil then
      pcall(function()
        return pool:release(lease)
      end)
    end
  end
  self._leases = leases
  self._images = images
  self._readySignature = pending.signature
  self._pending = nil
end

--- Stages one published view outside drawing: enrolls the exact visible
--- paths once, then polls and borrows at most four ready leases per
--- call. Returns true once every required lease is staged or already
--- installed and the view could draw with no image-owner traffic;
--- installation waits for an explicit commit once every other
--- prerequisite for the same view is ready, so a pending replacement
--- never retires the installed group. Returns false while the worker is
--- still resolving, or false with the missing path's cause when a
--- required visual fails. A superseded resolving group never publishes:
--- its partial work returns while the installed group stays drawable.
---@param view table<string, unknown> the published snapshot drawing will use
---@return boolean ready
---@return string? failure the named missing visual when a required path failed
function PcStorageRenderer:prepare(view)
  if self._disposed then
    return false, "storage renderer is disposed"
  end
  if type(view) ~= "table" then
    return false, "storage preparation requires its published view"
  end
  local pool = self._pool
  if type(pool) ~= "table" then
    return false, "storage renderer borrows its shared image owner"
  end
  local okPaths, pathsOrErr = pcall(requiredPaths, self, view)
  if not okPaths or type(pathsOrErr) ~= "table" then
    return false, "storage preparation failed: " .. tostring(pathsOrErr)
  end
  local paths = pathsOrErr
  local signatureOk, signature = pcall(table.concat, paths, "\0")
  if not signatureOk or type(signature) ~= "string" then
    return false, "storage preparation failed to identify its visual group"
  end
  local pending = self._pending
  if pending ~= nil and pending.signature ~= signature then
    abandonPending(pool, pending)
    self._pending = nil
    pending = nil
  end
  if pending == nil then
    if self._readySignature == signature then
      return true
    end
    pending = enroll(self, pool, paths, signature)
    self._pending = pending
  end
  local acquired = 0
  local budget = type(view.editor) == "table" and MAX_EDITOR_ACQUISITIONS_PER_UPDATE or MAX_ACQUISITIONS_PER_UPDATE
  for _, entry in ipairs(pending.entries) do
    if type(entry) == "table" and pending.staged[entry.token] == nil then
      if entry.token == -1 then
        abandonPending(pool, pending)
        self._pending = nil
        return false, "compiled Storage image missing at " .. tostring(entry.path) .. ": enrollment rejected"
      end
      local okPoll, status, failure = pcall(function()
        return pool:poll(entry.token)
      end)
      if not okPoll then
        abandonPending(pool, pending)
        self._pending = nil
        return false, "compiled Storage image missing at " .. tostring(entry.path) .. ": " .. tostring(status)
      end
      if status == "failed" then
        abandonPending(pool, pending)
        self._pending = nil
        return false, "compiled Storage image missing at " .. entry.path .. ": " .. tostring(failure)
      end
      if status ~= "pending" and status ~= "ready" then
        -- Unknown pool states wait like pending so a future pool never
        -- crashes the box on a new status.
        status = "pending"
      end
      if status == "ready" and acquired < budget then
        local ok, lease = pcall(pool.acquire, pool, entry.token)
        if not ok or lease == nil then
          abandonPending(pool, pending)
          self._pending = nil
          return false, "compiled Storage image missing at " .. entry.path .. ": " .. tostring(lease)
        end
        pending.staged[entry.token] = lease
        acquired = acquired + 1
      end
    end
  end
  if not stagedComplete(pending) then
    return false
  end
  return true
end

--- Installs one fully staged visual group: the staged leases move into
--- the installed group atomically and only the leases the new group no
--- longer needs return. A view matching the installed group is a quiet
--- no-op. A view without a complete staged group is ignored so a pending
--- replacement can never retire the installed visuals before its own
--- admission.
---@param view table<string, unknown> the staged snapshot to install
function PcStorageRenderer:commitPrepared(view)
  if self._disposed then
    return
  end
  if type(view) ~= "table" then
    return
  end
  local pool = self._pool
  if type(pool) ~= "table" then
    return
  end
  local okPaths, pathsOrErr = pcall(requiredPaths, self, view)
  if not okPaths or type(pathsOrErr) ~= "table" then
    return
  end
  local okSig, signature = pcall(table.concat, pathsOrErr, "\0")
  if not okSig or type(signature) ~= "string" then
    return
  end
  local pending = self._pending
  if pending == nil or pending.signature ~= signature then
    return
  end
  if not stagedComplete(pending) then
    return
  end
  publishPending(self, pool, pending)
end

---@param options { graphics: love.graphics, cacheFs: table<string, unknown>, manifest: table<string, unknown>, text: table<string, unknown>, labelText?: table<string, unknown>, messageText?: table<string, unknown>, imagePool: table<string, unknown> }
---@return PcStorageRenderer
function PcStorageRenderer.new(options)
  assert(type(options) == "table", "Storage renderer requires its borrowed collaborators")
  local pool = assert(options.imagePool, "Storage renderer borrows its shared image owner")
  assert(
    type(pool.request) == "function"
      and type(pool.poll) == "function"
      and type(pool.acquire) == "function"
      and type(pool.release) == "function",
    "Storage renderer drives request, poll, acquire, and release"
  )
  return setmetatable({
    _graphics = assert(options.graphics, "Storage renderer requires graphics"),
    _manifest = assert(options.manifest, "Storage renderer requires the PC manifest"),
    _text = assert(options.text, "Storage renderer borrows the shared text renderer"),
    -- Button, tab and title labels print with the source's small button font
    -- (font 4) when the composition supplies that renderer; info text,
    -- messages and names always keep the field font.
    _labelText = options.labelText,
    -- Prompt and panel-hint messages print with the source message font
    -- (font 1), never the field font behind the info text.
    _messageText = options.messageText,
    _images = {},
    _leases = {},
    _pool = pool,
    _readySignature = nil,
    _pending = nil,
    _cacheFs = assert(options.cacheFs, "Storage renderer borrows its cache filesystem"),
    _monPortraits = nil,
    _moveIcons = nil,
    _quads = {},
    _animation = PcStorageAnimation.new(),
    _cursorTick = 0,
    _disposed = false,
  }, PcStorageRenderer)
end

-- Mon icons resolve through the shared mon provider's sampling handles
-- so indexed pages bind their exact palette on capable hardware. Item
-- icons ride the shared item provider's own read surface, which stays
-- owned by its own provider.
-- G2_SetBlendAlpha(..., 6, 10): the source dims at the 6/16 blend. Box icons
-- dim while the party panel stands open without the box tray; Item mode dims
-- mons without an item; the release prompt dims the subject's side but keeps
-- the subject opaque; other yes/no prompts dim every icon.
local DIMMED_ALPHA = 0.375
local function dimmedIcon(view, domain, slot)
  if type(view) ~= "table" then
    return false
  end
  if type(view.editor) == "table" and view.editor.kind == "markings" then
    local focus = view.focus
    return not (type(focus) == "table" and focus.domain == domain and focus.slot == slot)
  end
  if type(view.message) == "table" and view.message.yesNo == true then
    local subject = view.releaseSubject
    if subject == nil and type(view.release) == "table" then
      local ok, address = pcall(function()
        return view.release.address
      end)
      if ok then
        subject = address
      end
    end
    -- The release prompt dims the subject's side but keeps the subject
    -- itself opaque; every other yes/no prompt dims every icon.
    if type(subject) == "table" and subject.kind == domain and (domain == "party" or subject.box == view.activeBox) then
      return slot ~= subject.slot
    end
    return true
  end
  if view.mode == 3 then
    local slots = domain == "party" and view.party or view.boxSlots
    if type(slots) ~= "table" or type(slot) ~= "number" then
      return false
    end
    local ok, mon = pcall(function()
      return slots[slot + 1]
    end)
    if not ok then
      return false
    end
    return type(mon) == "table" and (mon.heldItem == nil or mon.heldItem == "NONE")
  end
  if domain == "box" then
    local traySide = view.tray ~= "closed" and view.tray or view.transferSide
    if traySide ~= nil and view.boxTray == nil then
      return true
    end
  end
  return false
end

local function drawIcon(graphics, provider, iconKey, x, y, scale, alpha)
  if iconKey == nil or provider == nil then
    return
  end
  if type(x) ~= "number" or type(y) ~= "number" or type(scale) ~= "number" then
    return
  end
  if
    type(provider.dimensions) ~= "function"
    or type(provider.handleFor) ~= "function"
    or type(provider.quadFor) ~= "function"
  then
    return
  end
  local okDim, dimensions = pcall(function()
    return provider:dimensions(iconKey)
  end)
  if
    not okDim
    or type(dimensions) ~= "table"
    or type(dimensions.width) ~= "number"
    or type(dimensions.height) ~= "number"
    or dimensions.width <= 0
    or dimensions.height <= 0
  then
    return
  end
  local okHandle, handle = pcall(function()
    return provider:handleFor(iconKey)
  end)
  if not okHandle or handle == nil then
    return
  end
  local okQuad, quad = pcall(function()
    return provider:quadFor(iconKey)
  end)
  if not okQuad then
    return
  end
  graphics.setColor(1, 1, 1, alpha or 1)
  pcall(ImageSampling.draw, graphics, handle, quad, x, y, 0, scale / dimensions.width, scale / dimensions.height)
end

-- Held-item icons ride the shared item provider's pooled atlas borrow
-- through the exact sampler; the eager RGBA-direct atlas keeps its raw
-- draw. Extra placement arguments pass through to the draw call.
local function drawItemIcon(graphics, provider, iconKey, x, y, scale)
  if iconKey == nil or provider == nil then
    return
  end
  if type(x) ~= "number" or type(y) ~= "number" or type(scale) ~= "number" then
    return
  end
  if type(provider.dimensions) ~= "function" or type(provider.quadFor) ~= "function" then
    return
  end
  local okDim, dimensions = pcall(function()
    return provider:dimensions(iconKey)
  end)
  if
    not okDim
    or type(dimensions) ~= "table"
    or type(dimensions.width) ~= "number"
    or type(dimensions.height) ~= "number"
    or dimensions.width <= 0
    or dimensions.height <= 0
  then
    return
  end
  local okQuad, quad = pcall(function()
    return provider:quadFor(iconKey)
  end)
  if not okQuad then
    return
  end
  local handle = nil
  if type(provider.handle) == "function" then
    local okHandle, resolved = pcall(function()
      return provider:handle()
    end)
    if okHandle then
      handle = resolved
    end
  end
  if handle ~= nil then
    pcall(ImageSampling.draw, graphics, handle, quad, x, y, 0, scale / dimensions.width, scale / dimensions.height)
    return
  end
  if type(provider.image) ~= "function" then
    return
  end
  local okImage, image = pcall(function()
    return provider:image()
  end)
  if not okImage or image == nil then
    return
  end
  pcall(graphics.draw, image, quad, x, y, 0, scale / dimensions.width, scale / dimensions.height)
end

-- The source's 8-piece icon outline: the selected mon's own 32x32 character
-- drawn eight times at the one-pixel neighbourhood in OBJ palette slot 8,
-- which the box screen never loads, so every non-zero pixel renders as the
-- silhouette colour and index 0 stays clear. Drawing the copies behind the
-- icon leaves a 1px ring.
local OUTLINE_OFFSETS = {
  { 1, 0 },
  { -1, 0 },
  { 0, 1 },
  { 0, -1 },
  { 1, 1 },
  { 1, -1 },
  { -1, 1 },
  { -1, -1 },
}

-- The outline override paints every visible pixel one red: OBJ palette slot
-- 8 (PCBox_LoadSpriteResources order lands member 69 bank 2 there, whose
-- fifteen visible entries agree), never the black the plate path clears to.
local function outlineColor(self)
  local storage = self._manifest and self._manifest.storage
  local ui = type(storage) == "table" and storage.ui or nil
  local color = type(ui) == "table" and ui.selectionOutline or nil
  if type(color) ~= "table" or type(color.r) ~= "number" or type(color.g) ~= "number" or type(color.b) ~= "number" then
    return 1, 0, 0
  end
  return color.r / 255, color.g / 255, color.b / 255
end

local function drawIconOutline(self, provider, iconKey, x, y, scale, alpha)
  local graphics = self._graphics
  if iconKey == nil or provider == nil then
    return
  end
  if type(x) ~= "number" or type(y) ~= "number" or type(scale) ~= "number" then
    return
  end
  if
    type(provider.handleFor) ~= "function"
    or type(provider.quadFor) ~= "function"
    or type(provider.dimensions) ~= "function"
  then
    return
  end
  local okHandle, handle = pcall(function()
    return provider:handleFor(iconKey)
  end)
  local okQuad, quad = pcall(function()
    return provider:quadFor(iconKey)
  end)
  local okDim, dimensions = pcall(function()
    return provider:dimensions(iconKey)
  end)
  if not okHandle or not okQuad or not okDim or handle == nil then
    return
  end
  if
    type(dimensions) ~= "table"
    or type(dimensions.width) ~= "number"
    or type(dimensions.height) ~= "number"
    or dimensions.width <= 0
    or dimensions.height <= 0
  then
    return
  end
  -- A multi-value call outside the final argument would truncate to one
  -- channel, so the triple lands in locals first.
  local r, g, b = outlineColor(self)
  graphics.setColor(r, g, b, alpha or 1)
  for _, offset in ipairs(OUTLINE_OFFSETS) do
    pcall(
      ImageSampling.draw,
      graphics,
      handle,
      quad,
      x + offset[1],
      y + offset[2],
      0,
      scale / dimensions.width,
      scale / dimensions.height
    )
  end
  graphics.setColor(1, 1, 1, 1)
end

local function drawItemIconOutline(self, provider, iconKey, x, y, scale)
  local graphics = self._graphics
  if iconKey == nil or provider == nil then
    return
  end
  if type(x) ~= "number" or type(y) ~= "number" or type(scale) ~= "number" then
    return
  end
  if type(provider.quadFor) ~= "function" or type(provider.dimensions) ~= "function" then
    return
  end
  local okQuad, quad = pcall(function()
    return provider:quadFor(iconKey)
  end)
  local okDim, dimensions = pcall(function()
    return provider:dimensions(iconKey)
  end)
  if not okQuad or not okDim then
    return
  end
  if
    type(dimensions) ~= "table"
    or type(dimensions.width) ~= "number"
    or type(dimensions.height) ~= "number"
    or dimensions.width <= 0
    or dimensions.height <= 0
  then
    return
  end
  local handle = nil
  if type(provider.handle) == "function" then
    local okHandle, resolved = pcall(function()
      return provider:handle()
    end)
    if okHandle then
      handle = resolved
    end
  end
  local r, g, b = outlineColor(self)
  graphics.setColor(r, g, b, 1)
  for _, offset in ipairs(OUTLINE_OFFSETS) do
    if handle ~= nil then
      ImageSampling.draw(
        graphics,
        handle,
        quad,
        x + offset[1],
        y + offset[2],
        0,
        scale / dimensions.width,
        scale / dimensions.height
      )
    else
      graphics.draw(
        provider:image(),
        quad,
        x + offset[1],
        y + offset[2],
        0,
        scale / dimensions.width,
        scale / dimensions.height
      )
    end
  end
  graphics.setColor(1, 1, 1, 1)
end

-- The hand cursor sprite at a nav-table node (OBJ set A anims 8, 14 and 10).
-- The browsing and menu hands are two-frame source pulses: the tick the
-- renderer advances once per presented frame selects the visible cell
-- through the poses' own tick durations.
---@param pose table<string, unknown>
---@param tick integer
---@return table<string, unknown>? frame, nil when the pose carries no frames
local function cursorFrameAt(pose, tick)
  if type(pose) ~= "table" or type(pose.frames) ~= "table" or #pose.frames == 0 then
    return nil
  end
  local frames = pose.frames
  local total = 0
  for _, frame in ipairs(frames) do
    if type(frame) == "table" and type(frame.duration) == "number" then
      total = total + frame.duration
    end
  end
  if total <= 0 then
    return frames[1]
  end
  if type(tick) ~= "number" then
    tick = 0
  end
  local position = tick % total
  local accumulated = 0
  for _, frame in ipairs(frames) do
    if type(frame) == "table" and type(frame.duration) == "number" then
      accumulated = accumulated + frame.duration
      if position < accumulated then
        return frame
      end
    end
  end
  return frames[1]
end

-- The hand restarts its source pulse whenever its pose changes: the first
-- presented frame of a new pose is always the pose's first source cell, and
-- the tick advances once per presented frame within a pose.
local function drawCursor(self, pose, x, y)
  if type(pose) ~= "string" or type(x) ~= "number" or type(y) ~= "number" then
    return
  end
  local storage = self._manifest and self._manifest.storage
  local cursors = type(storage) == "table" and storage.ui and storage.ui.cursors or nil
  if type(cursors) ~= "table" then
    return
  end
  local sequence = cursors[pose]
  if type(sequence) ~= "table" then
    return
  end
  local tick = self._cursorTick or 0
  if pose ~= self._cursorPose then
    self._cursorPose = pose
    tick = 0
    self._cursorTick = 0
  end
  local frame = cursorFrameAt(sequence, tick)
  if type(frame) ~= "table" then
    return
  end
  local ax = type(frame.anchorX) == "number" and frame.anchorX or 0
  local ay = type(frame.anchorY) == "number" and frame.anchorY or 0
  drawVisual(self, frame, x + ax, y + ay)
end

local BOX_ICON_SIZE = 32

-- Box icons are 32x32 sprites centred four pixels above their slot's centre
--.
local CARRY_LIFT = 8

-- Whether the source shows the selected-icon outline on this custody cell:
-- an open action list selects the focused mon. A held mon carries no outline
-- (only drags keep one), and Item mode never outlines the mon itself — the
-- outline belongs to the held item.
local function outlinedCell(view, domain, slot)
  if type(view) ~= "table" then
    return false
  end
  if view.mode == 3 then
    return false
  end
  if type(view.menu) == "table" then
    local focus = view.focus
    return type(focus) == "table" and focus.domain == domain and focus.slot == slot
  end
  return false
end

local function drawBoxMon(self, resources, mon, slot, carried, view)
  if type(mon) ~= "table" then
    return
  end
  if type(slot) ~= "number" then
    return
  end
  local okRect, rect = pcall(PcStorageGeometry.boxSlotRect, slot)
  if not okRect or type(rect) ~= "table" then
    return
  end
  local icons = type(resources) == "table" and resources.icons or nil
  if
    type(rect.x) ~= "number"
    or type(rect.y) ~= "number"
    or type(rect.width) ~= "number"
    or type(rect.height) ~= "number"
  then
    return
  end
  local lift = carried and CARRY_LIFT or 0
  local x, y = rect.x + rect.width / 2 - BOX_ICON_SIZE / 2, rect.y + rect.height / 2 - 4 - lift - BOX_ICON_SIZE / 2
  local alpha = dimmedIcon(view, "box", slot) and DIMMED_ALPHA or 1
  if outlinedCell(view, "box", slot) then
    drawIconOutline(self, icons, mon.iconKey, x, y, BOX_ICON_SIZE, alpha)
  end
  drawIcon(self._graphics, icons, mon.iconKey, x, y, BOX_ICON_SIZE, alpha)
  self._graphics.setColor(1, 1, 1, 1)
end

-- Top-screen info text at the source window positions:
-- message 87/88/89 label the Nature, Ability and Item values, 92 is "None"
-- and 93 stands in for an egg's hidden values.
local function drawSelectedMarkings(self, view)
  if type(view) ~= "table" then
    return
  end
  local storage = self._manifest and self._manifest.storage
  local markings = type(storage) == "table" and storage.ui and storage.ui.markings or nil
  if type(markings) ~= "table" then
    return
  end
  local mon = nil
  if type(view.carry) == "table" then
    mon = view.carry.mon
  end
  if mon == nil and type(view.info) == "table" and type(view.focus) == "table" then
    local party = view.focus.domain == "party" or view.focus.kind == "party"
    local slots = party and view.party or view.boxSlots
    if type(slots) == "table" and type(view.focus.slot) == "number" then
      local ok, entry = pcall(function()
        return slots[view.focus.slot + 1]
      end)
      if ok then
        mon = entry
      end
    end
  end
  -- PCBox_ClearMonInfo draws markings 0: with the info cleared every well
  -- shows its empty cell, never the focused mon's marks.
  local monMarkings = 0
  if type(mon) == "table" and type(mon.markings) == "number" then
    monMarkings = mon.markings
  else
    mon = nil
  end
  for bit = 0, 5 do
    local selected = mon ~= nil and math.floor(monMarkings / (2 ^ bit)) % 2 == 1
    local well = markings[bit]
    if type(well) == "table" then
      drawVisual(self, well[selected and "set" or "clear"], 120 + bit * 8, 144)
    end
  end
end

local function drawInfo(self, info)
  if type(info) ~= "table" then
    return
  end
  local text = self._text
  if text == nil or type(text.drawText) ~= "function" then
    return
  end
  pcall(text.drawText, text, tostring(info.nickname), 8, 56)
  if info.speciesName ~= nil then
    pcall(text.drawText, text, tostring(info.speciesName), 64, 40)
    -- PCBox_PrintLevel/PCBox_PrintDexNumber blit the raw 16x8 "Lv."/"No."
    -- bitmaps into their windows and print the number after them.
    local storage = self._manifest and self._manifest.storage
    local glyphs = type(storage) == "table" and storage.ui and storage.ui.infoGlyphs or nil
    if type(glyphs) == "table" then
      drawVisual(self, glyphs.lv, 32, 77)
    end
    pcall(text.drawText, text, tostring(info.level), 48, 72)
    -- A dex number of zero prints nothing.
    if type(info.dexNumber) == "number" and info.dexNumber > 0 then
      if type(glyphs) == "table" then
        drawVisual(self, glyphs.no, 8, 45)
      end
      pcall(text.drawText, text, string.format("%03d", info.dexNumber), 24, 40)
    end
    if info.gender ~= nil and type(text.drawTextWithColorVariant) == "function" then
      -- The box info panel prints the gender symbol in its own colour band:
      -- male foreground 7/shadow 8, female foreground 3/shadow 4.
      local variant = info.gender == "male" and 3 or 1
      pcall(text.drawTextWithColorVariant, text, sourceText(self, info.gender == "male" and 82 or 83), 128, 40, variant)
    end
  end
  local hidden = sourceText(self, 93)
  pcall(text.drawText, text, sourceText(self, 87), 8, 88)
  pcall(text.drawText, text, tostring(info.natureName or hidden), 8, 104)
  pcall(text.drawText, text, sourceText(self, 88), 8, 120)
  pcall(text.drawText, text, tostring(info.abilityName or hidden), 8, 136)
  pcall(text.drawText, text, sourceText(self, 89), 8, 152)
  pcall(text.drawText, text, tostring(info.itemName or sourceText(self, 92)), 8, 168)
end

-- The top-screen picture, type icons and the Move/Item info panel. The
-- portrait is the generated 80x80 front frame; the two type icons reuse the
-- shared move-icon sprites; the panel images are the source BG6 cell rasters.
---@param self PcStorageRenderer
---@param view table<string, unknown>
---@param resources table<string, unknown>
---@param panels table<string, number>? per-panel slide offsets
---@param showMoves boolean? draw the Move sub-panel (transit-aware)
---@param showItem boolean? draw the Item sub-panel (transit-aware)
local function drawInfoArt(self, view, resources, panels, showMoves, showItem)
  local info = view.info
  local movesX = panels ~= nil and panels.movesX or 0
  local itemY = panels ~= nil and panels.itemY or 0
  if showMoves == nil then
    showMoves = view.infoPanel == "moves"
  end
  if showItem == nil then
    showItem = view.infoPanel == "item"
  end
  if type(info) ~= "table" then
    return
  end
  local graphics = self._graphics
  if type(info.portraitSelector) == "string" then
    local okPortrait, entry, page = pcall(function()
      return self:_portraitFor(info.portraitSelector)
    end)
    if okPortrait and type(entry) == "table" and type(page) == "table" then
      local frames = entry.frames
      local firstFrame = type(frames) == "table" and frames[1] or nil
      if
        type(firstFrame) == "table"
        and type(entry.pageId) == "number"
        and type(firstFrame.width) == "number"
        and firstFrame.width > 0
        and type(firstFrame.height) == "number"
        and firstFrame.height > 0
        and type(page.width) == "number"
        and type(page.height) == "number"
      then
        local okPath, path = pcall(MonCache.pageImagePath, "portraits", entry.pageId)
        if okPath and type(path) == "string" then
          local lease = imageFor(self, { image = path })
          if lease ~= nil then
            local key = path
              .. ":"
              .. tostring(firstFrame.x)
              .. ","
              .. tostring(firstFrame.y)
              .. ","
              .. tostring(firstFrame.width)
              .. ","
              .. tostring(firstFrame.height)
            local quad = self._quads[key]
            if quad == nil then
              local okQuad, created = pcall(
                self._graphics.newQuad,
                firstFrame.x,
                firstFrame.y,
                firstFrame.width,
                firstFrame.height,
                page.width,
                page.height
              )
              if okQuad and created ~= nil then
                quad = created
                self._quads[key] = quad
              end
            end
            if quad ~= nil then
              local picture = PcStorageGeometry.INFO_MON_PICTURE
              if type(picture) == "table" then
                pcall(
                  ImageSampling.draw,
                  graphics,
                  lease,
                  quad,
                  picture.x,
                  picture.y,
                  0,
                  picture.width / firstFrame.width,
                  picture.height / firstFrame.height
                )
              end
            end
          end
        end
      end
    end
  end
  if info.egg == true then
    return
  end
  -- The Move/Item sub-panels stay drawn hidden and slide in only on
  -- selection: the renderer draws exactly the sub-panel the state publishes,
  -- plus a closing one while its track is still in transit.
  if type(info.types) == "table" and #info.types > 0 then
    local okIcons, icons = pcall(function()
      return self:_moveIconManifest()
    end)
    if okIcons and type(icons) == "table" and type(icons.types) == "table" then
      local limit = math.min(2, #info.types)
      for index = 1, limit do
        local visual = icons.types[info.types[index]]
        local anchor = PcStorageGeometry.INFO_TYPE_ICONS and PcStorageGeometry.INFO_TYPE_ICONS[index] or nil
        if type(visual) == "table" and type(anchor) == "table" then
          local offset = visual.offset
          if type(offset) ~= "table" or type(offset.x) ~= "number" or type(offset.y) ~= "number" then
            local vw = type(visual.width) == "number" and visual.width or 0
            local vh = type(visual.height) == "number" and visual.height or 0
            offset = { x = -vw / 2, y = -vh / 2 }
          end
          if type(anchor.x) == "number" and type(anchor.y) == "number" then
            self:_drawImagePath(visual.image, anchor.x + offset.x, anchor.y + offset.y)
          end
        end
      end
    end
  end
  if view.mode == 3 then
    if not showItem then
      return
    end
    local storage = self._manifest and self._manifest.storage
    local panelVisual = type(storage) == "table" and storage.ui and storage.ui.itemPanel or nil
    if type(PcStorageGeometry.INFO_ITEM_PANEL) == "table" then
      drawVisual(self, panelVisual, PcStorageGeometry.INFO_ITEM_PANEL.x, PcStorageGeometry.INFO_ITEM_PANEL.y + itemY)
    end
    local fill = type(storage) == "table" and storage.ui and storage.ui.itemPanelFill or nil
    if type(fill) == "table" and type(fill.r) == "number" then
      graphics.setColor(fill.r / 255, fill.g / 255, fill.b / 255, 1)
    else
      graphics.setColor(1, 1, 1, 1)
    end
    local name = PcStorageGeometry.INFO_ITEM_NAME
    local description = PcStorageGeometry.INFO_ITEM_DESC
    if type(name) == "table" and type(description) == "table" then
      pcall(graphics.rectangle, "fill", name.x, name.y + itemY, name.width, name.height)
      pcall(graphics.rectangle, "fill", description.x, description.y + itemY, description.width, description.height)
    end
    graphics.setColor(1, 1, 1, 1)
    if info.itemName ~= nil and self._text ~= nil and type(self._text.drawText) == "function" then
      pcall(self._text.drawText, self._text, tostring(info.itemName), name.x, name.y + itemY)
      if info.itemDescription ~= nil then
        -- The description bank already carries the source's own line breaks;
        -- the window prints them as-is (216x48 = 3 lines of 16 px).
        local line = 0
        for text in (tostring(info.itemDescription) .. "\n"):gmatch("(.-)\n") do
          pcall(self._text.drawText, self._text, text, description.x, description.y + itemY + line * 16)
          line = line + 1
          if line > 10 then
            break
          end
        end
      end
    end
    if info.itemIconKey ~= nil and type(resources) == "table" and resources.itemIcons ~= nil then
      local iconRect = PcStorageGeometry.INFO_ITEM_ICON
      if type(iconRect) == "table" then
        drawItemIcon(graphics, resources.itemIcons, info.itemIconKey, iconRect.x, iconRect.y + itemY, iconRect.width)
      end
    end
  else
    if not showMoves then
      return
    end
    local storage = self._manifest and self._manifest.storage
    local movesPanel = type(storage) == "table" and storage.ui and storage.ui.movesPanel or nil
    if type(PcStorageGeometry.INFO_MOVES_PANEL) == "table" then
      drawVisual(self, movesPanel, PcStorageGeometry.INFO_MOVES_PANEL.x + movesX, PcStorageGeometry.INFO_MOVES_PANEL.y)
    end
    -- An empty slot prints bank 750 message 0, the ASCII "-".
    for slot = 1, 4 do
      local moveRows = PcStorageGeometry.INFO_MOVE_ROWS
      local rowY = type(moveRows) == "table" and moveRows[slot] or nil
      if type(rowY) == "number" and self._text ~= nil and type(self._text.drawText) == "function" then
        local name = type(info.moves) == "table" and info.moves[slot] or nil
        pcall(self._text.drawText, self._text, tostring(name or "-"), 168 + movesX, rowY)
      end
    end
  end
end

-- Box tray / deposit selector: the panel strip, six 32x32 thumbnails with
-- their BASE_COLOR dots, page arrows, the current-box marker, the name/count
-- plate and the Change Box / EXIT plates.
---@param self PcStorageRenderer
---@param view table<string, unknown>
---@param panels table<string, number> slide offsets
local function drawBoxTray(self, view, panels)
  local tray = view.boxTray
  if type(tray) ~= "table" then
    return
  end
  local manifest = self._manifest
  local storage = type(manifest) == "table" and manifest.storage or nil
  if type(storage) ~= "table" then
    return
  end
  local ui = storage.ui
  if type(ui) ~= "table" then
    return
  end
  local graphics = self._graphics
  local deposit = tray.mode == "deposit"
  local stripY = type(panels) == "table" and type(panels.trayY) == "number" and panels.trayY or 0
  -- The deposit selector is a fixed band at y=48 that unfolds in place:
  -- its thumbnails, arrows, marker, cursor and label never ride the box
  -- tray's slide (trayY stays hidden while the selector is open).
  local contentY = deposit and 0 or stripY
  if deposit then
    -- The source blanks the band around the strip rather than painting it, so
    -- the layers underneath still show above and below the selector row. The
    -- selector unfolds top-down in six steps; its contents show once open.
    local unfold = type(panels) == "table" and type(panels.trayUnfold) == "number" and panels.trayUnfold or 6
    local strip = ui.depositBoxTray
    if type(strip) == "table" and type(strip.height) == "number" and type(strip.width) == "number" then
      local height = math.floor(strip.height * unfold / 6)
      if height > 0 then
        self:_drawImagePath(strip.image, 0, 48, strip.width, height)
      end
    end
    if unfold < 6 then
      return
    end
  else
    drawVisual(self, ui.boxTray, 0, stripY)
  end
  local thumbnail = storage.boxThumbnail
  local unlocks = view.wallpaperUnlocks
  if type(unlocks) ~= "table" then
    unlocks = {}
  end
  local pageSize = PcStorageGeometry.TRAY_PAGE_SIZE
  if type(pageSize) ~= "number" then
    pageSize = 6
  end
  for column = 0, pageSize - 1 do
    local entry = type(tray.boxes) == "table" and tray.boxes[column + 1] or nil
    local okRect, rect = pcall(PcStorageGeometry.traySlotRect, column, deposit)
    if type(entry) == "table" and okRect and type(rect) == "table" then
      local logical = entry.wallpaperId
      if type(logical) ~= "number" then
        logical = 0
      elseif logical >= 32 then
        logical = logical - 16
      end
      local unlocked = logical < 16 or unlocks[logical - 15] == true
      local variant = nil
      if type(thumbnail) == "table" then
        if unlocked then
          variant = thumbnail.variants and thumbnail.variants[logical] or nil
          if variant == nil then
            variant = thumbnail.locked
          end
        else
          variant = thumbnail.locked
        end
      end
      drawVisual(self, variant, rect.x, rect.y + contentY)
      if type(entry.dots) == "table" and type(thumbnail) == "table" then
        for slot, colorIndex in pairs(entry.dots) do
          local color = thumbnail.dots and thumbnail.dots[colorIndex] or nil
          if type(color) == "table" and type(slot) == "number" and type(rect.x) == "number" then
            local row = math.floor((slot - 1) / 6)
            local col = (slot - 1) % 6
            if type(thumbnail.dotOrigin) == "table" and type(thumbnail.dotStep) == "number" then
              graphics.setColor(color.r / 255, color.g / 255, color.b / 255, 1)
              pcall(
                graphics.rectangle,
                "fill",
                rect.x + thumbnail.dotOrigin.x + col * thumbnail.dotStep,
                rect.y + contentY + thumbnail.dotOrigin.y + row * thumbnail.dotStep,
                2,
                2
              )
            end
          end
        end
      end
    end
  end
  graphics.setColor(1, 1, 1, 1)
  local trayUi = type(ui.tray) == "table" and ui.tray or {}
  local arrowCenters = deposit and PcStorageGeometry.DEPOSIT_ARROW_CENTERS or PcStorageGeometry.TRAY_ARROW_CENTERS
  if type(arrowCenters) == "table" then
    for side, visual in pairs({ prev = trayUi.prev, next = trayUi.next }) do
      local center = arrowCenters[side]
      if type(center) == "table" and type(visual) == "table" and type(center.x) == "number" then
        local ax = type(visual.anchorX) == "number" and visual.anchorX or 0
        local ay = type(visual.anchorY) == "number" and visual.anchorY or 0
        drawVisual(self, visual, center.x + ax, center.y + contentY + ay)
      end
    end
  end
  if
    type(tray.trayBox) == "number"
    and type(view.activeBox) == "number"
    and type(PcStorageGeometry.TRAY_PAGE_SIZE) == "number"
  then
    local trayPage = math.floor(tray.trayBox / PcStorageGeometry.TRAY_PAGE_SIZE)
    if math.floor(view.activeBox / PcStorageGeometry.TRAY_PAGE_SIZE) == trayPage then
      local column = view.activeBox % PcStorageGeometry.TRAY_PAGE_SIZE
      local centerX = PcStorageGeometry.TRAY_BOX_CENTERS and PcStorageGeometry.TRAY_BOX_CENTERS[column + 1] or nil
      local centerY = deposit and 84 or 27
      if type(centerX) == "number" and type(trayUi.marker) == "table" then
        local ax = type(trayUi.marker.anchorX) == "number" and trayUi.marker.anchorX or 0
        local ay = type(trayUi.marker.anchorY) == "number" and trayUi.marker.anchorY or 0
        drawVisual(self, trayUi.marker, centerX + ax, centerY + contentY + ay)
      end
    end
  end
  if type(tray.trayBox) ~= "number" then
    return
  end
  local column = tray.trayBox % (PcStorageGeometry.TRAY_PAGE_SIZE or 6)
  local cursorX = PcStorageGeometry.TRAY_CURSOR_X and PcStorageGeometry.TRAY_CURSOR_X[column + 1] or nil
  if type(cursorX) ~= "number" then
    return
  end
  local plateX = cursorX
  local plateY = deposit and PcStorageGeometry.DEPOSIT_PLATE_Y or PcStorageGeometry.TRAY_PLATE_Y
  if type(plateY) ~= "number" then
    plateY = 0
  end
  if type(trayUi.cursor) == "table" then
    local ax = type(trayUi.cursor.anchorX) == "number" and trayUi.cursor.anchorX or 0
    local ay = type(trayUi.cursor.anchorY) == "number" and trayUi.cursor.anchorY or 0
    drawVisual(self, trayUi.cursor, plateX + ax, plateY + contentY + ay)
  end
  local boxCenters = PcStorageGeometry.TRAY_BOX_CENTERS
  local boxCenterX = type(boxCenters) == "table" and boxCenters[column + 1] or plateX
  local boxCenterY = deposit and 84 or 27
  -- The deposit selector's triangle points down at the row from 7 px above it.
  local labelY = deposit and 77 or boxCenterY
  if type(trayUi.label) == "table" and type(boxCenterX) == "number" then
    local ax = type(trayUi.label.anchorX) == "number" and trayUi.label.anchorX or 0
    local ay = type(trayUi.label.anchorY) == "number" and trayUi.label.anchorY or 0
    drawVisual(self, trayUi.label, boxCenterX + ax, labelY + contentY + ay)
  end
  if self._text ~= nil and type(self._text.drawText) == "function" then
    local selected = type(tray.boxes) == "table" and tray.boxes[column + 1] or nil
    if type(selected) == "table" then
      -- The name is centred in the 96 px slab at cursor-72 and the count in the
      -- 40 px slab at cursor+32 (PCBox_DrawTrayBoxNameAndCount, align 2): font-0
      -- text objects through the tray palette, never plate labels.
      local palette = labelPalette(self, "trayName")
      local nameOffset = PcStorageGeometry.TRAY_NAME_OFFSET
      local countOffset = PcStorageGeometry.TRAY_COUNT_OFFSET
      if type(nameOffset) == "table" and type(countOffset) == "table" then
        local textY = plateY + contentY + (type(nameOffset.y) == "number" and nameOffset.y or 0)
        drawFieldCenteredLine(
          self,
          tostring(selected.name),
          plateX + (type(nameOffset.x) == "number" and nameOffset.x or 0) + 48,
          textY,
          palette
        )
        drawFieldCenteredLine(
          self,
          tostring(selected.count) .. "/30",
          plateX + (type(countOffset.x) == "number" and countOffset.x or 0) + 20,
          textY,
          palette
        )
      end
    end
  end
  if deposit then
    -- The source blanks the band around the strip rather than painting it, so
    -- the title window below the selector still needs its frame: window 0x29
    -- is shared with the box-menu and wallpaper titles.
    drawWindowMessage(self, PcStorageGeometry.DEPOSIT_TITLE_RECT, sourceText(self, 79))
  end
  -- The strip's own plates (CONFIRM/CHANGE BOX/SUMMARY/EXIT) come from
  -- PcStorageGeometry.bottomButtons so only one owner draws them.
end

local function drawEditor(self, view, panels)
  local editor = view.editor
  if type(editor) ~= "table" or type(editor.kind) ~= "string" then
    return
  end
  local graphics = self._graphics
  graphics.setColor(1, 1, 1, 1)
  local markingY = type(panels) == "table" and type(panels.markingY) == "number" and panels.markingY or 0
  local wallpaperY = type(panels) == "table" and type(panels.wallpaperY) == "number" and panels.wallpaperY or 0
  local storage = self._manifest and self._manifest.storage
  if type(storage) ~= "table" or type(storage.ui) ~= "table" then
    return
  end
  if editor.kind == "markings" then
    -- One 8x8 member-14 tile per mark at panel tiles (3,2),(7,2)… — the 16x16
    -- touch rects are hit boxes, not draw rectangles.
    local markings = storage.ui.panelMarkings
    if type(markings) == "table" and type(editor.mask) == "number" then
      for bit = 0, 5 do
        local marked = math.floor(editor.mask / (2 ^ bit)) % 2 == 1
        local well = markings[bit]
        if type(well) == "table" then
          local visual = well[marked and "set" or "clear"]
          drawVisual(self, visual, 192 + 32 * (bit % 2), 64 + 24 * math.floor(bit / 2) + markingY)
        end
      end
    end
    -- PCBox_PrintCenteredLabel prints at the plate's own top (y = 0).
    local confirm = PcStorageGeometry.MARKING_CONFIRM_RECT
    local cancel = PcStorageGeometry.MARKING_CANCEL_RECT
    drawPanelLabel(
      self,
      { x = confirm.x, y = confirm.y + markingY, width = confirm.width, height = confirm.height },
      72
    )
    drawPanelLabel(self, { x = cancel.x, y = cancel.y + markingY, width = cancel.width, height = cancel.height }, 73)
  elseif editor.kind == "wallpaper" then
    local art = storage.wallpaperSwatchArt
    local unlocks = view.wallpaperUnlocks
    if type(unlocks) ~= "table" then
      unlocks = {}
    end
    if type(editor.selected) ~= "number" then
      return
    end
    local pageSize = PcStorageGeometry.WALLPAPER_PAGE_SIZE
    if type(pageSize) ~= "number" or pageSize < 1 then
      pageSize = 4
    end
    local pageStart = editor.selected - editor.selected % pageSize
    drawVisual(self, storage.ui.wallpaperBar, 0, wallpaperY)
    if type(PcStorageGeometry.WALLPAPER_ARROW_CENTERS) == "table" and type(storage.ui.tray) == "table" then
      for side, center in pairs(PcStorageGeometry.WALLPAPER_ARROW_CENTERS) do
        local role = side == "left" and "prev" or "next"
        local arrow = storage.ui.tray[role]
        if type(center) == "table" and type(arrow) == "table" then
          local ax = type(arrow.anchorX) == "number" and arrow.anchorX or 0
          local ay = type(arrow.anchorY) == "number" and arrow.anchorY or 0
          drawVisual(self, arrow, center.x + ax, center.y + wallpaperY + ay)
        end
      end
    end
    for slot = 0, pageSize - 1 do
      local logicalId = pageStart + slot
      local unlocked = logicalId < 16 or unlocks[logicalId - 15] == true
      local okRect, rect = pcall(PcStorageGeometry.wallpaperSlotRect, slot)
      if okRect and type(rect) == "table" and type(art) == "table" then
        local variant = unlocked and art.variants and art.variants[logicalId] or art.locked
        if variant == nil then
          variant = art.locked
        end
        drawVisual(self, variant, rect.x, rect.y + wallpaperY)
      end
    end
    -- The selected swatch's plate, triangle and name sit on the swatch row
    -- (PCBox_UpdateWallpaperCursor / _PlaceWallpaperMenuTextObj).
    local column = editor.selected % pageSize
    local swatchX = 59 + 46 * column
    -- The current wallpaper in this page carries the marker bar.
    local current = editor.current
    if type(current) == "number" and current >= pageStart and current < pageStart + 4 then
      local markerX = 59 + 46 * (current - pageStart)
      local marker = storage.ui.tray and storage.ui.tray.marker or nil
      if type(marker) == "table" then
        local ax = type(marker.anchorX) == "number" and marker.anchorX or 0
        local ay = type(marker.anchorY) == "number" and marker.anchorY or 0
        drawVisual(self, marker, markerX + ax, 35 + ay)
      end
    end
    local trayUi = storage.ui.tray
    if type(trayUi) == "table" then
      local cursor = trayUi.wallpaperCursor
      if type(cursor) == "table" then
        local ax = type(cursor.anchorX) == "number" and cursor.anchorX or 0
        local ay = type(cursor.anchorY) == "number" and cursor.anchorY or 0
        drawVisual(self, cursor, swatchX + ax, 35 + wallpaperY + ay)
      end
      local label = trayUi.label
      if type(label) == "table" then
        local ax = type(label.anchorX) == "number" and label.anchorX or 0
        local ay = type(label.anchorY) == "number" and label.anchorY or 0
        drawVisual(self, label, swatchX + ax, 35 + wallpaperY + ay)
      end
    end
    local selectedUnlocked = editor.selected < 16 or unlocks[editor.selected - 15] == true
    local name = sourceText(self, selectedUnlocked and 35 + editor.selected or 59)
    -- The name window is 96 px wide, centred on the swatch, top at swatch y - 8.
    drawCenteredLine(self, name, swatchX, 27 + wallpaperY)
    local wallpaperTitle = PcStorageGeometry.WALLPAPER_TITLE_RECT
    if type(wallpaperTitle) == "table" then
      drawWindowMessage(self, {
        x = wallpaperTitle.x,
        y = wallpaperTitle.y + wallpaperY,
        width = wallpaperTitle.width,
        height = wallpaperTitle.height,
      }, sourceText(self, 78))
    end
    -- The wallpaper CONFIRM keeps its framed plate but prints the centred
    -- panel label (0x90A0D), like the other PrintCenteredLabel call sites.
    drawButton(
      self,
      { x = 192, y = 168, width = 64, height = 24 },
      sourceText(self, 76),
      nil,
      labelPalette(self, "panel")
    )
  else
    -- Unknown editors draw nothing so a future editor never crashes the box.
    return
  end
  graphics.setColor(1, 1, 1, 1)
end

-- Party icons are 32x32 sprites centred in the open tray. The panel slides
-- vertically (PCBox_SlideIn/OutPartyPanel) and shifts horizontally between
-- sides (PCBox_ShiftPartyPanelRight/Left), so the ride offset is two-axis.
local function drawPartyMon(self, resources, mon, slot, side, carried, view, dx, dy)
  if type(mon) ~= "table" then
    return
  end
  if type(slot) ~= "number" or (side ~= "left" and side ~= "right") then
    return
  end
  local okRect, rect = pcall(PcStorageGeometry.partySlotRect, slot, side)
  if not okRect or type(rect) ~= "table" or type(rect.x) ~= "number" or type(rect.y) ~= "number" then
    return
  end
  local icons = type(resources) == "table" and resources.icons or nil
  local x = rect.x + (type(dx) == "number" and dx or 0)
  local y = rect.y + (type(dy) == "number" and dy or 0) - (carried and CARRY_LIFT or 0)
  local alpha = not carried and dimmedIcon(view, "party", slot) and DIMMED_ALPHA or 1
  local iconSize = PcStorageGeometry.PARTY_ICON_SIZE
  if type(iconSize) ~= "number" then
    iconSize = 32
  end
  if outlinedCell(view, "party", slot) then
    drawIconOutline(self, icons, mon.iconKey, x, y, iconSize, alpha)
  end
  drawIcon(self._graphics, icons, mon.iconKey, x, y, iconSize, alpha)
  self._graphics.setColor(1, 1, 1, 1)
end

-- Draws the moving icons of the presentation animator: mon flights between
-- slots and the shrinking icon of a released mon.
---@param self PcStorageRenderer
---@param resources table<string, unknown>
---@param frame PcStorageAnimation.Frame
local function drawAnimatingIcons(self, resources, frame)
  local graphics = self._graphics
  if type(frame) ~= "table" then
    return
  end
  local icons = type(resources) == "table" and resources.icons or nil
  local itemIcons = type(resources) == "table" and resources.itemIcons or nil
  if type(frame.icons) == "table" then
    for _, slots in pairs(frame.icons) do
      if type(slots) == "table" then
        for _, icon in pairs(slots) do
          if
            type(icon) == "table"
            and type(icon.mon) == "table"
            and type(icon.x) == "number"
            and type(icon.y) == "number"
          then
            local x, y = icon.x - 16, icon.y - 16
            drawIcon(graphics, icons, icon.mon.iconKey, x, y, 32)
          end
        end
      end
    end
  end
  if type(frame.item) == "table" and type(frame.item.x) == "number" and type(frame.item.y) == "number" then
    -- The item sprite is one 32x32 cell whose art is centred on its position.
    drawItemIcon(graphics, itemIcons, frame.item.iconKey, frame.item.x - 16, frame.item.y - 16, 32)
  end
  if type(frame.release) == "table" then
    for _, entry in ipairs(frame.release) do
      if
        type(entry) == "table"
        and type(entry.mon) == "table"
        and type(entry.scale) == "number"
        and type(entry.x) == "number"
        and type(entry.y) == "number"
      then
        local size = 32 * entry.scale
        if size > 0 then
          drawIcon(graphics, icons, entry.mon.iconKey, entry.x - size / 2, entry.y - size / 2, size)
        end
      end
    end
  end
end

-- The release animation hides its source cell while the shrink and the
-- release messages run, exactly like the source sprite's draw flag.
local function releasedSlot(view, domain, slot)
  if type(view) ~= "table" or type(domain) ~= "string" or type(slot) ~= "number" then
    return false
  end
  local release = view.release
  if type(release) ~= "table" or type(release.address) ~= "table" then
    return false
  end
  local address = release.address
  if address.kind ~= domain or address.slot ~= slot then
    return false
  end
  return domain ~= "box" or address.box == view.activeBox
end

local function carriedFrom(view, kind, index)
  if type(view) ~= "table" or type(kind) ~= "string" or type(index) ~= "number" then
    return false
  end
  local carry = view.carry
  if type(carry) ~= "table" then
    return false
  end
  local source = carry.source
  if type(source) ~= "table" or source.kind ~= kind or source.slot ~= index then
    return false
  end
  return kind == "party" or source.box == view.activeBox
end

-- A bank 25 message as text, with its one subject (a mon or item name) in place.
-- Missing banks or messages render as empty text so a bad message id never
-- crashes the box screen.
local function messageText(self, message)
  if type(message) ~= "table" then
    return ""
  end
  local manifest = self._manifest
  local banks = type(manifest) == "table" and manifest.text and manifest.text.banks or nil
  if type(banks) ~= "table" then
    return ""
  end
  local bank = banks[25]
  if type(bank) ~= "table" then
    return ""
  end
  local tokens = bank[message.id]
  if type(tokens) ~= "table" then
    return ""
  end
  local parts = {}
  for _, token in ipairs(tokens) do
    if token.kind == "glyph" then
      parts[#parts + 1] = token.text
    elseif token.kind == "substitution" then
      parts[#parts + 1] = message.subject or ""
    end
  end
  return table.concat(parts)
end

-- The prompt window in the player's own frame, plus the Yes / No pair.
-- Unknown windows or missing chrome draw nothing instead of crashing.
local function drawMessage(self, resources, message)
  if type(message) ~= "table" or type(message.window) ~= "string" then
    return
  end
  local window = PcStorageGeometry.MESSAGE_WINDOWS and PcStorageGeometry.MESSAGE_WINDOWS[message.window] or nil
  if type(window) ~= "table" then
    return
  end
  local windows = type(resources) == "table" and resources.windowRenderer or nil
  if type(windows) ~= "table" or type(windows.drawWindow) ~= "function" then
    return
  end
  local frameIndex = type(resources) == "table" and resources.applicationFrameIndex or nil
  local fill = nil
  if self._text ~= nil and type(self._text.windowBackgroundColor) == "function" then
    local ok, color = pcall(function()
      return self._text:windowBackgroundColor()
    end)
    if ok then
      fill = color
    end
  end
  if message.window == "W40" then
    -- PCBox_PrintPanelHint fills the hint strip without drawing a frame.
    pcall(windows.drawWindow, windows, window, nil, fill)
  else
    pcall(windows.drawWindow, windows, window, frameIndex, fill)
  end
  self._graphics.setColor(1, 1, 1, 1)
  local text = self._messageText or self._text
  if
    text ~= nil
    and type(text.drawText) == "function"
    and type(window.x) == "number"
    and type(window.y) == "number"
  then
    pcall(text.drawText, text, messageText(self, message), window.x, window.y)
  end
  if message.yesNo then
    -- The shared YesNoPrompt draws baked button art: the highlighted row
    -- swaps to its selected variant, and the other row keeps its idle art.
    local storage = self._manifest and self._manifest.storage
    local prompt = type(storage) == "table" and storage.ui and storage.ui.yesNo or nil
    if type(prompt) ~= "table" then
      return
    end
    local selected = message.yesNoChoice or "yes"
    local yesSelected = selected == "yes"
    local noSelected = selected == "no"
    local yesVisual = prompt[yesSelected and "yesSelected" or "yesNormal"]
    local noVisual = prompt[noSelected and "noSelected" or "noNormal"]
    if type(PcStorageGeometry.YES_RECT) == "table" and type(PcStorageGeometry.NO_RECT) == "table" then
      drawVisual(self, yesVisual, PcStorageGeometry.YES_RECT.x, PcStorageGeometry.YES_RECT.y)
      drawVisual(self, noVisual, PcStorageGeometry.NO_RECT.x, PcStorageGeometry.NO_RECT.y)
    end
  end
end

function PcStorageRenderer:drawPane(view, resources, paneId, placement, animated)
  if self._disposed then
    return
  end
  if type(view) ~= "table" then
    return
  end
  local graphics = self._graphics
  resources = type(resources) == "table" and resources or {}
  local frame = type(animated) == "table" and animated or nil
  if frame == nil then
    local cursor = type(view.cursor) == "table" and view.cursor or { x = 0, y = 0 }
    local cx = type(cursor.x) == "number" and cursor.x or 0
    local cy = type(cursor.y) == "number" and cursor.y or 0
    local wallpaperId = type(view.wallpaperId) == "number" and view.wallpaperId or 0
    frame = { cursor = { x = cx, y = cy }, wallpaper = { { id = wallpaperId, x = 0 } } }
  end
  if type(frame.cursor) ~= "table" then
    frame.cursor = { x = 0, y = 0 }
  end
  -- Drawing never propagates: a malformed view skips its frame instead of
  -- crashing the box screen. Preparation already gates admission.
  pcall(LogicalSurface.draw, graphics, placement, function()
    local manifest = self._manifest
    local storage = type(manifest) == "table" and manifest.storage or nil
    if type(storage) ~= "table" then
      return
    end
    -- Slide tracks ease panels toward the published visibility at 8 px per
    -- frame; an unstepped draw rests every panel at its static offset.
    -- A closing panel keeps drawing while its track is still in transit.
    local stepped = frame ~= nil and frame.panels or nil
    local panels = stepped or self._animation:restPanels(view)
    local rest = self._animation:restPanels(view)
    if paneId == "upper" then
      -- The top screen carries only the selected mon's info panel.
      if type(storage.ui) == "table" then
        drawVisual(self, storage.ui.infoPane, 0, 0)
      end
      -- The mode's header line, printed once at init on the top screen (F5620).
      if self._text ~= nil and type(self._text.drawText) == "function" and type(view.mode) == "number" then
        pcall(self._text.drawText, self._text, sourceText(self, 50 + view.mode, 25), 8, 8)
      end
      drawSelectedMarkings(self, view)
      if type(view.info) == "table" then
        drawInfo(self, view.info)
        local movesX = type(panels) == "table" and panels.movesX or nil
        local restMovesX = type(rest) == "table" and rest.movesX or nil
        local itemY = type(panels) == "table" and panels.itemY or nil
        local restItemY = type(rest) == "table" and rest.itemY or nil
        local showMoves = view.infoPanel == "moves" or (stepped ~= nil and movesX ~= restMovesX)
        local showItem = view.infoPanel == "item" or (stepped ~= nil and itemY ~= restItemY)
        drawInfoArt(self, view, resources, panels, showMoves, showItem)
      end
      return
    end
    -- Touch screen, back to front: the cream base, the wallpaper tilemap, the
    -- box icons (OBJ priority 3, behind the box pane's BG2 but over BG3), the
    -- box pane (transparent over the wallpaper), the party tray (BG1), and the
    -- party icons (OBJ priority 1, in front of the tray).
    if type(storage.backgrounds) == "table" then
      drawVisual(self, storage.backgrounds.default, 0, 0)
    end
    -- The compiled wallpaper is 21 tiles (168 px) wide; the source fills the
    -- two BG3 columns after it with tile 1 / palette 1, and that gap strip
    -- scrolls with the wallpaper.
    local wallpaperGap = storage.ui and storage.ui.wallpaperGap or nil
    local wallpapers = storage.wallpapers
    if
      type(frame.wallpaper) == "table"
      and type(wallpapers) == "table"
      and type(PcStorageGeometry.WALLPAPER) == "table"
    then
      for _, layer in ipairs(frame.wallpaper) do
        if type(layer) == "table" and type(layer.id) == "number" and type(layer.x) == "number" then
          local wallpaper = wallpapers[layer.id]
          if type(PcStorageGeometry.WALLPAPER.x) == "number" then
            drawVisual(self, wallpaper, PcStorageGeometry.WALLPAPER.x + layer.x, PcStorageGeometry.WALLPAPER.y)
            drawVisual(self, wallpaperGap, PcStorageGeometry.WALLPAPER.x + layer.x + 168, 0)
          end
        end
      end
    end
    if self._text ~= nil and type(self._text.drawText) == "function" then
      -- The box name is burned into the wallpaper's name plate (21x3 window
      -- centred at (84, 4) inside the plate), so it paints with the wallpaper
      -- and every overlay covers it: font-0 text through the wallpaper's own
      -- ink and shadow (0x20100).
      local title = tostring(view.boxName or "")
      if title ~= "" then
        local nameColorsMap = storage.wallpaperNameColors
        local wallpaperId = type(view.wallpaperId) == "number" and view.wallpaperId or 0
        local nameColors = type(nameColorsMap) == "table" and nameColorsMap[wallpaperId] or nil
        if type(nameColors) == "table" then
          drawFieldCenteredLine(self, title, 84, 20, {
            foreground = nameColors.ink,
            shadow = nameColors.shadow,
            background = TRANSPARENT,
          })
        end
      end
    end
    -- Slot icons paint from the view through this renderer's animation
    -- loops: carried, animating, and released slots hide here, and a
    -- closing party panel keeps its icons riding the slide (including
    -- the retained transfer side) while the logical tray is already
    -- closed. The Move-slice menu plan owns press admission only; it
    -- cannot express this animated geometry, so paint does not read it.
    if type(view.boxSlots) == "table" then
      for slot, mon in ipairs(view.boxSlots) do
        local okHide, hide = pcall(function()
          return not carriedFrom(view, "box", slot - 1)
            and PcStorageAnimation.iconAt(frame, "box", slot - 1) == nil
            and not releasedSlot(view, "box", slot - 1)
        end)
        if okHide and hide then
          pcall(drawBoxMon, self, resources, mon, slot - 1, false, view)
        end
      end
    end
    if type(storage.ui) == "table" then
      drawVisual(self, storage.ui.boxPane, 0, 0)
    end
    -- The box arrows are hidden while the party panel, a menu, an editor or a
    -- prompt occupies the screen (PCBox_SetBoxArrowsVisible call sites),
    -- except in Withdraw mode behind its standing prompt.
    local editing = type(view.editor) == "table"
    local traySide = view.tray ~= "closed" and view.tray or view.transferSide
    if type(traySide) ~= "string" then
      traySide = nil
    end
    -- A lowered party panel slides below the screen with its icons: the
    -- state keeps the side published while nothing of the panel may show.
    local lowered = view.partyPanelLowered == true
    local trayOpen = traySide ~= nil
    local boxArrows = not editing and not trayOpen and view.boxTray == nil and (view.message == nil or view.mode == 1)
    if
      boxArrows
      and type(storage.ui) == "table"
      and type(storage.ui.arrows) == "table"
      and type(PcStorageGeometry.BOX_ARROW_CENTERS) == "table"
    then
      for side, center in pairs(PcStorageGeometry.BOX_ARROW_CENTERS) do
        local arrow = storage.ui.arrows[side]
        if type(center) == "table" and type(arrow) == "table" and type(center.x) == "number" then
          local ax = type(arrow.anchorX) == "number" and arrow.anchorX or 0
          local ay = type(arrow.anchorY) == "number" and arrow.anchorY or 0
          drawVisual(self, arrow, center.x + ax, center.y + ay)
        end
      end
    end
    local panelDx, panelDy = 0, 0
    local partyX = type(panels) == "table" and panels.partyX or nil
    local partyY = type(panels) == "table" and panels.partyY or nil
    local restPartyX = type(rest) == "table" and rest.partyX or nil
    local restPartyY = type(rest) == "table" and rest.partyY or nil
    local showParty = not lowered and (trayOpen or (stepped ~= nil and (partyX ~= restPartyX or partyY ~= restPartyY)))
    -- A closing panel keeps painting while its slide is still in transit, so
    -- the icons ride the last shown side after the published side is gone.
    local side = traySide or frame.panelSide or "left"
    if side ~= "left" and side ~= "right" then
      side = "left"
    end
    if showParty then
      local origins = PcStorageGeometry.PARTY_TRAY_ORIGINS
      local origin = type(origins) == "table" and origins[side] or nil
      if
        type(origin) == "table"
        and type(origin.x) == "number"
        and type(origin.y) == "number"
        and type(partyX) == "number"
        and type(partyY) == "number"
      then
        -- Move/Item modes load the panel art that carries the SWITCH/EXIT plate.
        -- Either variant is enrolled, so a stale mode/visibility mix still draws.
        local trayMove = storage.ui and storage.ui.partyTrayMove or nil
        local trayNormal = storage.ui and storage.ui.partyTray or nil
        local partyTray = view.mode >= 2 and (trayMove or trayNormal) or (trayNormal or trayMove)
        drawVisual(self, partyTray, partyX, partyY)
        panelDx = partyX - origin.x
        panelDy = partyY - origin.y
      else
        showParty = false
      end
    end
    if type(view.editor) == "table" and view.editor.kind == "markings" then
      local origins = PcStorageGeometry.PARTY_TRAY_ORIGINS
      local panel = type(origins) == "table" and origins.right or nil
      if type(panel) == "table" then
        local markingY = type(panels) == "table" and type(panels.markingY) == "number" and panels.markingY or 0
        drawVisual(self, storage.ui and storage.ui.markingPanel or nil, panel.x, panel.y + markingY)
      end
    end
    pcall(drawBoxTray, self, view, panels)
    pcall(drawAnimatingIcons, self, resources, frame)
    if type(view.party) == "table" then
      for slot, mon in ipairs(view.party) do
        local okHide, hide = pcall(function()
          return showParty
            and not editing
            and not carriedFrom(view, "party", slot - 1)
            and PcStorageAnimation.iconAt(frame, "party", slot - 1) == nil
            and not releasedSlot(view, "party", slot - 1)
        end)
        if okHide and hide then
          pcall(drawPartyMon, self, resources, mon, slot - 1, side, false, view, panelDx, panelDy)
        end
      end
    end
    pcall(drawEditor, self, view, panels)
    do
      local okLabel, panelLabel = pcall(PcStorageGeometry.partyPanelLabel, view)
      if
        okLabel
        and type(panelLabel) == "table"
        and self._text ~= nil
        and type(self._text.drawText) == "function"
        and not lowered
        and showParty
      then
        if type(panelLabel.x) == "number" and type(panelLabel.messageId) == "number" then
          drawPanelLabel(self, {
            x = panelLabel.x + panelDx,
            y = panelLabel.y + panelDy,
            width = panelLabel.width,
            height = panelLabel.height,
          }, panelLabel.messageId)
        end
      end
    end
    local drag = view.drag
    if type(drag) == "table" then
      -- A stylus drag pins the carried mon's centre 8 px above the touch,
      -- and the held-item sprite's centre 4 px right/below it; the hand
      -- cursor itself hides for the whole drag.
      if drag.kind == "items" then
        if
          type(drag.mon) == "table"
          and drag.mon.heldItem ~= "NONE"
          and type(drag.x) == "number"
          and type(drag.y) == "number"
        then
          local iconKey = drag.mon.itemIconKey
          if iconKey ~= nil then
            drawItemIconOutline(
              self,
              type(resources) == "table" and resources.itemIcons or nil,
              iconKey,
              drag.x - 12,
              drag.y - 12,
              32
            )
            drawItemIcon(
              self._graphics,
              type(resources) == "table" and resources.itemIcons or nil,
              iconKey,
              drag.x - 12,
              drag.y - 12,
              32
            )
          end
        end
      elseif type(drag.mon) == "table" and type(drag.x) == "number" and type(drag.y) == "number" then
        drawIconOutline(
          self,
          type(resources) == "table" and resources.icons or nil,
          drag.mon.iconKey,
          drag.x - 16,
          drag.y - 24,
          32,
          1
        )
        drawIcon(
          self._graphics,
          type(resources) == "table" and resources.icons or nil,
          drag.mon.iconKey,
          drag.x - 16,
          drag.y - 24,
          32
        )
      end
    end
    if self._text ~= nil and type(self._text.drawText) == "function" then
      if type(view.menu) == "table" and type(view.menu.actions) == "table" then
        if view.menu.address == nil then
          local title = PcStorageGeometry.BOX_MENU_TITLE_RECT
          if type(title) == "table" and type(panels) == "table" and type(panels.titleX) == "number" then
            drawWindowMessage(
              self,
              { x = title.x + panels.titleX, y = title.y, width = title.width, height = title.height },
              sourceText(self, 77)
            )
          end
        end
        local count = #view.menu.actions
        if type(count) == "number" and count >= 1 then
          for index, action in ipairs(view.menu.actions) do
            local okRow, row = pcall(PcStorageGeometry.actionButtonRect, count, index - 1)
            local okStyle, style = pcall(PcStorageGeometry.actionStyle, action)
            if okRow and type(row) == "table" and type(panels) == "table" and type(panels.menuX) == "number" then
              drawButton(
                self,
                { x = row.x + panels.menuX, y = row.y, width = row.width, height = row.height },
                sourceLabel(self, action),
                okStyle and style or nil
              )
            end
          end
        end
      end
      -- Bottom buttons ride their own strip vertically: the tray's plates
      -- with the tray, the browse bar (and the list's EXIT) on its own.
      do
        local okButtons, buttons = pcall(PcStorageGeometry.bottomButtons, view)
        if okButtons and type(buttons) == "table" then
          local buttonsDY = 0
          if type(panels) == "table" then
            -- The tray's own plates ride the tray strip; the deposit
            -- selector's EXIT rides the bottom bar. Only the box tray
            -- shares the strip's slide.
            local onTray = view.boxTray ~= nil and type(view.boxTray) == "table" and view.boxTray.mode == "box"
            buttonsDY = onTray and (panels.trayY or 0) or (panels.buttonsY or 0)
          end
          if type(buttonsDY) ~= "number" then
            buttonsDY = 0
          end
          for _, button in ipairs(buttons) do
            if type(button) == "table" and type(button.rect) == "table" and type(button.messageId) == "number" then
              drawButton(self, {
                x = button.rect.x,
                y = button.rect.y + buttonsDY,
                width = button.rect.width,
                height = button.rect.height,
              }, sourceText(self, button.messageId), button.style)
            end
          end
        end
      end
      if type(view.message) == "table" then
        drawMessage(self, resources, view.message)
      end
    end
    -- The held mon rides above plates and prompts but below the hand (OBJ
    -- priority 0) and carries no outline; Item mode carries the held-item
    -- sprite instead, never the mon icon.
    if
      type(view.carry) == "table"
      and type(view.carry.mon) == "table"
      and view.carry.kind ~= "items"
      and view.drag == nil
    then
      local carry = view.carry
      if type(frame.cursor) == "table" and type(frame.cursor.x) == "number" and type(frame.cursor.y) == "number" then
        local icons = type(resources) == "table" and resources.icons or nil
        drawIcon(self._graphics, icons, carry.mon.iconKey, frame.cursor.x - 16, frame.cursor.y + 4 - 16, 32)
      end
    end
    -- Item mode shows exactly one held-item sprite: on the selected slot
    -- while its item list is open, or riding the hand while held. Hovering
    -- an item holder shows nothing; per-mon badges do not exist in the
    -- source. A drag draws its own held-item sprite above.
    if view.mode == 3 and view.drag == nil then
      local itemKey, itemX, itemY = nil, nil, nil
      local itemScale = type(frame.heldItemScale) == "number" and frame.heldItemScale or 1
      if type(view.carry) == "table" and view.carry.kind == "items" and type(view.carry.mon) == "table" then
        if view.carry.mon.heldItem ~= "NONE" then
          itemKey = view.carry.mon.itemIconKey
        end
        -- The carried cell rides the hand (x, y+8); its top-left sits 12 px
        -- up-left of that anchor (cell #80 at (-12,-12)).
        if type(frame.cursor) == "table" and type(frame.cursor.x) == "number" then
          itemX, itemY = frame.cursor.x, frame.cursor.y + 8
        end
      elseif type(view.menu) == "table" then
        local focus = view.focus
        if type(focus) == "table" and type(focus.slot) == "number" then
          local list = focus.domain == "party" and view.party or view.boxSlots
          local mon = type(list) == "table" and list[focus.slot + 1] or nil
          if type(mon) == "table" and mon.heldItem ~= "NONE" then
            -- The selected cell #81 anchors on the slot's own icon centre +
            -- (8, 8): box icons ride 4 px above their slot's centre, so the
            -- anchor's top-left lands 12 px up-left of it (cell #80).
            local iconX, iconY
            if focus.domain == "party" then
              if view.tray ~= "closed" and (view.tray == "left" or view.tray == "right") then
                local okRect, rect = pcall(PcStorageGeometry.partySlotRect, focus.slot, view.tray)
                if okRect and type(rect) == "table" then
                  iconX, iconY = rect.x, rect.y
                end
              end
            else
              local okRect, rect = pcall(PcStorageGeometry.boxSlotRect, focus.slot)
              if okRect and type(rect) == "table" then
                iconX, iconY = rect.x + rect.width / 2 - 16, rect.y + rect.height / 2 - 4 - 16
              end
            end
            if iconX ~= nil then
              itemKey, itemX, itemY = mon.itemIconKey, iconX + 24, iconY + 24
            end
          end
        end
      end
      if
        itemKey ~= nil
        and type(itemX) == "number"
        and type(itemY) == "number"
        and type(itemScale) == "number"
        and itemScale > 0
      then
        -- Item mode outlines the lifted/selected held-item icon the same way
        -- the source does: eight silhouette copies behind the icon, growing
        -- over the five selection ticks.
        local size = 32 * itemScale
        local itemIcons = type(resources) == "table" and resources.itemIcons or nil
        drawItemIconOutline(self, itemIcons, itemKey, itemX - 12, itemY - 12, size)
        drawItemIcon(self._graphics, itemIcons, itemKey, itemX - 12, itemY - 12, size)
      end
      if type(frame.heldItemShrink) == "table" then
        local shrink = frame.heldItemShrink
        if type(shrink.scale) == "number" and shrink.scale > 0 and type(shrink.x) == "number" then
          local size = 32 * shrink.scale
          local itemIcons = type(resources) == "table" and resources.itemIcons or nil
          drawItemIconOutline(self, itemIcons, shrink.iconKey, shrink.x - 12, shrink.y - 12, size)
          drawItemIcon(self._graphics, itemIcons, shrink.iconKey, shrink.x - 12, shrink.y - 12, size)
        end
      end
    end
    if type(view.cursor) == "table" and view.drag == nil then
      if type(frame.cursor) == "table" and type(frame.cursor.x) == "number" and type(frame.cursor.y) == "number" then
        drawCursor(self, view.cursor.pose, frame.cursor.x, frame.cursor.y)
      end
    end
  end)
end

-- Starts one Storage presentation session: the animator forgets the previous
-- open's last view so a new box does not animate in from stale pixels.
function PcStorageRenderer:beginSession()
  assert(not self._disposed, "disposed Storage renderer starts no session")
  self._animation:beginSession()
  self._cursorTick = 0
  self._cursorPose = nil
end

-- Advances one presented animation frame for this view.
---@param view table<string, unknown>
---@return PcStorageAnimation.Frame
function PcStorageRenderer:stepAnimation(view)
  assert(not self._disposed, "disposed Storage renderer animates nothing")
  self._cursorTick = (self._cursorTick or 0) + 1
  return self._animation:step(view)
end

-- The views the presentation animator can still paint from besides the
-- given published one, for icon preparation.
---@param view table<string, unknown>
---@return table<string, unknown>[]
function PcStorageRenderer:animatedViews(view)
  assert(not self._disposed, "disposed Storage renderer animates nothing")
  return self._animation:retainedViews(view)
end

-- Bounds physical retention after a state lease turnover through the
-- shared idle limit: returned borrows rest idle and resident while the
-- live panes keep their hard references, and the explicit trim frees
-- every idle visual exactly once. Borrowed visuals stay resident
-- regardless of idle age.
---@return integer freed physical image count
function PcStorageRenderer:trimIdle()
  assert(not self._disposed, "disposed Storage renderer trims nothing")
  return assert(self._pool, "Storage renderer borrows its shared image owner"):prune()
end

function PcStorageRenderer:dispose()
  if self._disposed then
    return
  end
  self._disposed = true
  local pool = assert(self._pool, "Storage renderer borrows its shared image owner")
  self._pool = nil
  local pending = self._pending
  self._pending = nil
  if pending ~= nil then
    abandonPending(pool, pending)
  end
  for _, lease in pairs(self._leases) do
    pool:release(lease)
  end
  self._leases = {}
  self._images = {}
  self._readySignature = nil
  self._animation = nil
end

function PcStorageRenderer:release()
  self:dispose()
end

return PcStorageRenderer
