-- Draws compiled Storage visuals through the paired source presentation plan.

local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
local ImageSampling = require("libs.nds.src.love.ImageSampling")
local MonCache = require("libs.assets.src.MonCache")
local MoveIconCache = require("libs.assets.src.MoveIconCache")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local PcStorageAnimation = require("libs.hgss.src.ui.PcStorageAnimation")
local MenuPainter = require("libs.hgss.src.ui.MenuPainter")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PcStorageMenu = require("libs.hgss.src.ui.PcStorageMenu")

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
  local arrowsShown = not trayOpen or view.keepBoxArrows == true
  if editor == nil and arrowsShown and view.boxTray == nil and (view.message == nil or view.mode == 1) then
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
local function drawIcon(graphics, provider, iconKey, x, y, scale, alpha)
  if iconKey == nil or provider == nil then
    return
  end
  if type(x) ~= "number" or type(y) ~= "number" or type(scale) ~= "number" then
    return
  end
  local dimensionsFn = provider.dimensions
  local handleForFn = provider.handleFor
  local quadForFn = provider.quadFor
  if type(dimensionsFn) ~= "function" or type(handleForFn) ~= "function" or type(quadForFn) ~= "function" then
    return
  end
  local okDim, dimensions = pcall(dimensionsFn, provider, iconKey)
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
  local okHandle, handle = pcall(handleForFn, provider, iconKey)
  if not okHandle or handle == nil then
    return
  end
  local okQuad, quad = pcall(quadForFn, provider, iconKey)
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
  local dimensionsFn = provider.dimensions
  local quadForFn = provider.quadFor
  if type(dimensionsFn) ~= "function" or type(quadForFn) ~= "function" then
    return
  end
  local okDim, dimensions = pcall(dimensionsFn, provider, iconKey)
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
  local okQuad, quad = pcall(quadForFn, provider, iconKey)
  if not okQuad then
    return
  end
  local scaleX, scaleY = scale / dimensions.width, scale / dimensions.height
  local handle = nil
  local handleFn = provider.handle
  if type(handleFn) == "function" then
    local okHandle, resolved = pcall(handleFn, provider)
    if okHandle then
      handle = resolved
    end
  end
  if handle ~= nil then
    pcall(ImageSampling.draw, graphics, handle, quad, x, y, 0, scaleX, scaleY)
    return
  end
  local imageFn = provider.image
  if type(imageFn) ~= "function" then
    return
  end
  local okImage, image = pcall(imageFn, provider)
  if not okImage or image == nil then
    return
  end
  pcall(graphics.draw, image, quad, x, y, 0, scaleX, scaleY)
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
  local handleForFn = provider.handleFor
  local quadForFn = provider.quadFor
  local dimensionsFn = provider.dimensions
  if type(handleForFn) ~= "function" or type(quadForFn) ~= "function" or type(dimensionsFn) ~= "function" then
    return
  end
  local okHandle, handle = pcall(handleForFn, provider, iconKey)
  local okQuad, quad = pcall(quadForFn, provider, iconKey)
  local okDim, dimensions = pcall(dimensionsFn, provider, iconKey)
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
  local scaleX, scaleY = scale / dimensions.width, scale / dimensions.height
  -- A multi-value call outside the final argument would truncate to one
  -- channel, so the triple lands in locals first.
  local r, g, b = outlineColor(self)
  graphics.setColor(r, g, b, alpha or 1)
  for _, offset in ipairs(OUTLINE_OFFSETS) do
    pcall(ImageSampling.draw, graphics, handle, quad, x + offset[1], y + offset[2], 0, scaleX, scaleY)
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
  local quadForFn = provider.quadFor
  local dimensionsFn = provider.dimensions
  if type(quadForFn) ~= "function" or type(dimensionsFn) ~= "function" then
    return
  end
  local okQuad, quad = pcall(quadForFn, provider, iconKey)
  local okDim, dimensions = pcall(dimensionsFn, provider, iconKey)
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
  local scaleX, scaleY = scale / dimensions.width, scale / dimensions.height
  local handle = nil
  local handleFn = provider.handle
  if type(handleFn) == "function" then
    local okHandle, resolved = pcall(handleFn, provider)
    if okHandle then
      handle = resolved
    end
  end
  local fallbackImage = nil
  if handle == nil then
    local imageFn = provider.image
    if type(imageFn) ~= "function" then
      return
    end
    local okImage, image = pcall(imageFn, provider)
    if not okImage or image == nil then
      return
    end
    fallbackImage = image
  end
  local r, g, b = outlineColor(self)
  graphics.setColor(r, g, b, 1)
  for _, offset in ipairs(OUTLINE_OFFSETS) do
    if handle ~= nil then
      ImageSampling.draw(graphics, handle, quad, x + offset[1], y + offset[2], 0, scaleX, scaleY)
    else
      graphics.draw(fallbackImage, quad, x + offset[1], y + offset[2], 0, scaleX, scaleY)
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
  local loop = pose.loop ~= false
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
  local position = loop and tick % total or math.min(tick, total - 1)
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
        -- A mono-type form carries its type in both slots; it draws one icon.
        if index > 1 and info.types[index] == info.types[1] then
          break
        end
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
        drawVisual(self, marker, markerX + ax, 35 + wallpaperY + ay)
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

-- Executes one admitted PC paint leaf at its resolved coordinates: the
-- adapter maps each typed custom op to the existing source raster
-- helper for that skin (mon/item sprites, thumbnails and their dots,
-- plates, window text, the hand cursor). It derives no geometry,
-- visibility or suppression of its own; those facts arrive resolved
-- in the op.
---@param self PcStorageRenderer
---@param resources table<string, unknown>
---@return table<string, unknown> a MenuPainter over the PC skins
local function pcLeafPainter(self, resources)
  local graphics = self._graphics
  local icons = type(resources) == "table" and resources.icons or nil
  local itemIcons = type(resources) == "table" and resources.itemIcons or nil
  ---@param op MenuSurface.Op
  local function customOp(op)
    local value = type(op.value) == "table" and op.value or {}
    local name = op.name
    if name == "storageMonIcon" then
      local x = op.anchor.x + (value.dx or 0)
      local y = op.anchor.y + (value.dy or 0)
      if value.outlined then
        drawIconOutline(self, icons, value.iconKey, x, y, value.size, value.alpha)
      end
      drawIcon(graphics, icons, value.iconKey, x, y, value.size, value.alpha)
      graphics.setColor(1, 1, 1, 1)
    elseif name == "storageItemIcon" then
      local x = op.anchor.x + (value.dx or 0)
      local y = op.anchor.y + (value.dy or 0)
      if value.outlined then
        drawItemIconOutline(self, itemIcons, value.iconKey, x, y, value.size)
      end
      drawItemIcon(graphics, itemIcons, value.iconKey, x, y, value.size)
      graphics.setColor(1, 1, 1, 1)
    elseif name == "storageThumbnail" then
      local rect = assert(op.rect, "thumbnail leaves resolve their rect")
      drawVisual(self, value.visual, rect.x, rect.y)
      local storage = self._manifest and self._manifest.storage or nil
      local thumbnail = type(storage) == "table" and storage.boxThumbnail or nil
      if type(value.dots) == "table" and type(thumbnail) == "table" and type(thumbnail.dotOrigin) == "table" then
        for slot, colorIndex in pairs(value.dots) do
          local color = thumbnail.dots and thumbnail.dots[colorIndex] or nil
          if type(color) == "table" and type(slot) == "number" then
            local row = math.floor((slot - 1) / 6)
            local col = (slot - 1) % 6
            graphics.setColor(color.r / 255, color.g / 255, color.b / 255, 1)
            pcall(
              graphics.rectangle,
              "fill",
              rect.x + thumbnail.dotOrigin.x + col * thumbnail.dotStep,
              rect.y + thumbnail.dotOrigin.y + row * thumbnail.dotStep,
              2,
              2
            )
          end
        end
        graphics.setColor(1, 1, 1, 1)
      end
    elseif name == "storageButton" then
      local rect = assert(op.rect, "button leaves resolve their rect")
      local label = value.action ~= nil and sourceLabel(self, value.action) or sourceText(self, value.messageId)
      drawButton(self, rect, label, value.style)
    elseif name == "storagePanelLabel" then
      drawPanelLabel(self, assert(op.rect, "panel label leaves resolve their rect"), value.messageId)
    elseif name == "storageWindow" then
      drawWindowMessage(self, assert(op.rect, "window leaves resolve their rect"), sourceText(self, value.messageId))
    elseif name == "storageCursor" then
      drawCursor(self, value.pose, op.anchor.x, op.anchor.y)
    elseif name == "storageWallpaperName" then
      local storage = self._manifest and self._manifest.storage or nil
      local nameColorsMap = type(storage) == "table" and storage.wallpaperNameColors or nil
      local nameColors = type(nameColorsMap) == "table" and nameColorsMap[value.wallpaperId] or nil
      if type(nameColors) == "table" then
        drawFieldCenteredLine(self, value.text, op.anchor.x, op.anchor.y, {
          foreground = nameColors.ink,
          shadow = nameColors.shadow,
          background = TRANSPARENT,
        })
      end
    elseif name == "storageDepositStrip" then
      local rect = assert(op.rect, "deposit strip leaves resolve their rect")
      local visual = assert(value.visual, "deposit strip leaves carry their visual")
      self:_drawImagePath(visual.image, rect.x, rect.y, visual.width, value.height)
    elseif name == "storageTrayText" then
      local palette = labelPalette(self, "trayName")
      drawFieldCenteredLine(self, value.name, op.anchor.x + value.nameDx, op.anchor.y, palette)
      drawFieldCenteredLine(self, value.count, op.anchor.x + value.countDx, op.anchor.y, palette)
    else
      assert(false, "unknown storage paint leaf " .. tostring(name))
    end
  end
  ---@param visual unknown
  ---@param anchor MenuSurface.Anchor
  local function imageLeaf(visual, anchor)
    drawVisual(self, visual, anchor.x, anchor.y)
  end
  ---@param rect MenuSurface.Rect
  ---@param draw fun()
  local function clipLeaf(rect, draw)
    LogicalSurface.clip(graphics, rect, draw)
  end
  return MenuPainter.new(graphics, {
    image = imageLeaf,
    custom = customOp,
    clip = clipLeaf,
  })
end

function PcStorageRenderer:drawPane(view, resources, paneId, placement, animated, menuPlan)
  if self._disposed then
    return
  end
  if type(view) ~= "table" then
    return
  end
  local graphics = self._graphics
  resources = type(resources) == "table" and resources or {}
  if paneId ~= "upper" then
    assert(MenuSurface.isPlan(menuPlan), "the lower storage pane paints its admitted resting plan")
  end
  local frame = type(animated) == "table" and animated or PcStorageAnimation.restFrame(view)
  if type(frame.cursor) ~= "table" then
    local copy = {}
    for key, value in pairs(frame) do
      copy[key] = value
    end
    copy.cursor = { x = 0, y = 0 }
    frame = copy
  end
  -- Programmer errors in the sampled composition and leaf painters
  -- propagate to the host: preparation gates admission, and silently
  -- continuing after a partially emitted plan would hide contract
  -- failures. Narrow legacy catches stay local to their own overlays.
  LogicalSurface.draw(graphics, placement, function()
    local manifest = self._manifest
    local storage = type(manifest) == "table" and manifest.storage or nil
    if type(storage) ~= "table" then
      return
    end
    -- Slide tracks ease panels toward the published visibility at 8 px per
    -- frame; an unstepped draw rests every panel at its static offset.
    -- A closing panel keeps drawing while its track is still in transit.
    local stepped = frame.panels or nil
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
    -- Touch screen: execute the admitted resting plan layer by layer in
    -- source order, substituting the sampled paint-only replacement for
    -- the layers the current frame differs on. The specialized marking
    -- panel, editor and message interleave at their existing seams.
    local prepared = assert(view.menuPrepared, "admitted storage views carry their prepared source facts")
    local transient = PcStorageMenu.paintFrame(prepared, view, frame)
    local painter = pcLeafPainter(self, resources)
    ---@param fn fun(op: table<string, unknown>)
    ---@return fun(op: table<string, unknown>)
    local function clippedSink(fn)
      ---@param op table<string, unknown>
      local function sinkOp(op)
        if op.clip ~= nil then
          LogicalSurface.clip(graphics, op.clip --[[@as MenuSurface.Rect]], function()
            fn(op)
          end)
        else
          fn(op)
        end
      end
      return sinkOp
    end
    local sink = {}
    for _, kind in ipairs({ "image", "fill", "text", "custom" }) do
      local fn = painter[kind]
      if fn ~= nil then
        sink[kind] = clippedSink(fn --[[@as fun(op: table<string, unknown>)]])
      end
    end
    local function emitLayer(layer)
      local source = transient ~= nil and transient.replaced[layer] == true and transient.plan or menuPlan
      MenuSurface.emitTrusted(source, layer, sink)
    end
    for _, layer in ipairs(PcStorageMenu.LAYER_ORDER) do
      emitLayer(layer)
      if layer == "partyPanel" and type(view.editor) == "table" and view.editor.kind == "markings" then
        local origins = PcStorageGeometry.PARTY_TRAY_ORIGINS
        local panel = type(origins) == "table" and origins.right or nil
        if type(panel) == "table" then
          local markingY = type(panels) == "table" and type(panels.markingY) == "number" and panels.markingY or 0
          drawVisual(self, storage.ui and storage.ui.markingPanel or nil, panel.x, panel.y + markingY)
        end
      elseif layer == "partyIcons" then
        pcall(drawEditor, self, view, panels)
      elseif layer == "bottomButtons" and type(view.message) == "table" then
        drawMessage(self, resources, view.message)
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
