-- Presentation-only animation for the PC Storage box screen.
-- The module diffs consecutive published views and advances one retail
-- VBlank step per call; it owns no love objects, no clock, and never mutates
-- a view. The renderer calls step once per presented lower pane.

local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")

---@class PcStorageAnimation.Slide
---@field x number
---@field y number
---@field toX number
---@field toY number
---@field stepX number
---@field stepY number
---@field xNegative boolean
---@field yNegative boolean
---@field frames integer

---@class PcStorageAnimation.Mon
---@field personality unknown?
---@field species unknown?
---@field trainerId unknown?
---@field otId unknown?
---@field nickname unknown?
---@field heldItem unknown?
---@field iconKey string?
---@field itemIconKey string?

---@class PcStorageAnimation.Move
---@field fromDomain string
---@field toDomain string
---@field from integer
---@field to integer
---@field sourceSide "left"|"right"|"closed"?
---@field mon PcStorageAnimation.Mon?
---@field timer integer

---@class PcStorageAnimation.ItemFlight
---@field fromDomain string
---@field toDomain string
---@field from integer
---@field to integer
---@field iconKey string
---@field fromX number
---@field fromY number
---@field toX number
---@field toY number
---@field timer integer

---@class PcStorageAnimation.Scroll
---@field direction integer
---@field frame integer
---@field previous table<string, unknown>
---@field view table<string, unknown>

---@class PcStorageAnimation
---@field private _prev table<string, unknown>?
---@field private _lastCursor { x: number, y: number }?
---@field private _cursorSlide PcStorageAnimation.Slide?
---@field private _moves PcStorageAnimation.Move[]?
---@field private _movesTransferGeneration integer?
---@field private _seenTransferGeneration integer?
---@field private _scroll PcStorageAnimation.Scroll?
---@field private _item PcStorageAnimation.ItemFlight?
---@field private _dip integer?
---@field private _itemGrow integer?
---@field private _itemShrink { iconKey: string, x: number, y: number, tick: integer }?
---@field private _panels table<string, number>? current slide-track positions in pixels (or unfold steps)
---@field private _partySide "left"|"right"? the last shown party-panel side
---@field private _frame PcStorageAnimation.Frame?
local PcStorageAnimation = {}
PcStorageAnimation.__index = PcStorageAnimation

local BOX_COLUMNS = 6
local BOX_ICON_CENTER_X = 24
local BOX_ICON_CENTER_Y = 48
local BOX_ICON_PITCH = 24
local PARTY_CENTERS = { { 40, 64 }, { 80, 72 }, { 40, 96 }, { 80, 104 }, { 40, 128 }, { 80, 136 } }
local PARTY_RIGHT_OFFSET = 152
local SCROLL_TICKS = 23
local SCROLL_STEP = 8
local SCROLL_SPAN = 184
local SCROLL_WRAP_RIGHT = 176
local SCROLL_WRAP_LEFT = -8
local MOVE_TICKS = 8
local ITEM_TICKS = 8
-- PCBox_AnimateTrayPickUp: the open hand takes four 2 px down steps while the
-- icon stays in its slot, then the closed hand lifts both four steps back up.
local DIP = { 2, 4, 6, 8, 6, 4, 2, 0 }
local DIP_DESCENT = 4
-- The held icon rides 4 px below the hand; at rest in its slot it sits 12 px
-- below the hand's resting node.
local DIP_ICON_SLOT_OFFSET = 8
-- Item cell set anims 1 and 2: the held-item sprite grows over five ticks on
-- selection and shrinks over four (then hides) on deselection.
local ITEM_GROW = { 0.2, 0.4, 0.6, 0.8, 1 }
local ITEM_SHRINK = { 0.8, 0.6, 0.4, 0.2 }
-- The held-item sprite sits at the selected slot's sprite position + (8, 8).
local ITEM_SLOT_OFFSET = 8
-- PCBox_UpdateReleaseShrink/UpdateReleaseGrow: forty -0.025 shrink steps and
-- twenty +0.05 grow steps, both anchored eight pixels below the slot centre.
-- Panel slide tracks ease 8 px per frame toward the published visibility;
-- the deposit selector unfolds one step per frame instead. Distances name
-- the travelled pixels: the party panel 18 frames, the L/R shift 19, the
-- action menu 11, bottom buttons 3, the box tray 6, the wallpaper list 7,
-- the title 11, marking 18, moves 12, item 9, and the deposit unfold 6.
local PANEL_RATE = 8
-- The party panel rests at y=48 on either side and hides below the
-- screen at y=192 (PCBox_PlacePartyPanelLeftHidden/RightHidden and
-- SlideIn/OutPartyPanel): the slide is vertical, the side selects the x
-- origin. The horizontal shift between sides is 152 px (19 cells).
local PARTY_LEFT_X = 16
local PARTY_RIGHT_X = 168
local PARTY_VISIBLE_Y = 48
local PARTY_HIDDEN_Y = 192
local TRAY_HIDDEN_Y = -48
local BUTTONS_HIDDEN_Y = 24
local MENU_HIDDEN_X = 88
local MOVES_HIDDEN_X = 96
local ITEM_HIDDEN_Y = 72
local MARKING_HIDDEN_Y = 144
local WALLPAPER_HIDDEN_Y = -56
local TITLE_HIDDEN_X = 88
local UNFOLD_STEPS = 6
local RELEASE_SHRINK_STEP = 0.025
local RELEASE_GROW_STEP = 0.05

---@class PcStorageAnimation.Frame
---@field cursor { x: number, y: number }
---@field wallpaper { id: integer, x: integer }[]
---@field icons table<string, table<integer, { x: number, y: number, mon: PcStorageAnimation.Mon?, scale: number? }>>?
---@field release table<integer, { domain: string, slot: integer, x: number, y: number, mon: PcStorageAnimation.Mon?, scale: number }?>?
---@field item { iconKey: string, x: number, y: number }?
---@field cursorPose string? the hand pose the frame overrides the view's with
---@field carryDrop integer? pixels the carried icon still sits below the hand's ride
---@field heldItemScale number? scale of the selected held-item sprite while it grows
---@field heldItemShrink { iconKey: string, x: number, y: number, scale: number }? a deselected held item shrinking at its sprite position
---@field panels table<string, number>? per-panel slide offsets: partyX/partyY are absolute, trayUnfold counts 0..6, the rest are pixel offsets
---@field panelSide "left"|"right"? the last shown party-panel side, for painting a closing slide
---@field itemFrom { domain: string, slot: integer }?
---@field itemTo { domain: string, slot: integer }?
---@field transferComplete boolean?
---@field scrolling boolean? true while the sample owns the complete scroll icon set

---@return PcStorageAnimation
function PcStorageAnimation.new()
  return setmetatable({
    _prev = nil,
    _lastCursor = nil,
    _cursorSlide = nil,
    _moves = nil,
    _movesTransferGeneration = nil,
    _seenTransferGeneration = nil,
    _scroll = nil,
    _item = nil,
    _dip = nil,
    _itemGrow = nil,
    _itemShrink = nil,
    _panels = nil,
    _partySide = nil,
    _frame = nil,
  }, PcStorageAnimation)
end

function PcStorageAnimation:beginSession()
  self._panels = nil
  self._partySide = nil
  self._prev = nil
  self._lastCursor = nil
  self._cursorSlide = nil
  self._moves = nil
  self._movesTransferGeneration = nil
  self._seenTransferGeneration = nil
  self._scroll = nil
  self._item = nil
  self._dip = nil
  self._itemGrow = nil
  self._itemShrink = nil
  self._frame = nil
end

---@param domain "box"|"party"
---@param slot integer zero-based slot
---@param side "left"|"right"|"closed"
---@return number x
---@return number y
local function slotCenter(domain, slot, side)
  if domain == "box" then
    return BOX_ICON_CENTER_X + (slot % BOX_COLUMNS) * BOX_ICON_PITCH,
      BOX_ICON_CENTER_Y + math.floor(slot / BOX_COLUMNS) * BOX_ICON_PITCH
  end
  local center = assert(PARTY_CENTERS[slot + 1], "party slot is within the six-slot tray")
  local x = center[1]
  if side == "right" then
    x = x + PARTY_RIGHT_OFFSET
  end
  return x, center[2]
end

---@param view table<string, unknown>
---@return PcStorageAnimation.Frame
local function restedFrame(view)
  local cursor = view.cursor or { x = 0, y = 0 }
  return {
    cursor = { x = cursor.x, y = cursor.y },
    wallpaper = { { id = view.wallpaperId or 0, x = 0 } },
  }
end

---@param frame PcStorageAnimation.Frame
---@param domain "box"|"party"
---@param slot integer
---@return { x: number, y: number, mon: PcStorageAnimation.Mon?, scale: number? }?
local function iconAt(frame, domain, slot)
  local icons = frame.icons
  return icons and icons[domain] and icons[domain][slot] or nil
end

PcStorageAnimation.iconAt = iconAt

-- Starts the four-step cursor slide of the source grid handler.
---@param self PcStorageAnimation
---@param fromX number
---@param fromY number
---@param toX number
---@param toY number
function PcStorageAnimation:_startCursorSlide(fromX, fromY, toX, toY)
  local dx, dy = toX - fromX, toY - fromY
  self._cursorSlide = {
    x = fromX,
    y = fromY,
    toX = toX,
    toY = toY,
    stepX = math.floor(math.abs(dx) / 4),
    stepY = math.floor(math.abs(dy) / 4),
    xNegative = dx < 0,
    yNegative = dy < 0,
    frames = 4,
  }
end

-- Starts one linear mon move (eight equal source steps, then the snap).
---@param self PcStorageAnimation
---@param entries { fromDomain: string, toDomain: string, from: integer, to: integer, mon: PcStorageAnimation.Mon? }[]
---@param transferGeneration integer?
---@param sourceSide "left"|"right"|"closed"?
function PcStorageAnimation:_startMoves(entries, transferGeneration, sourceSide)
  local moves = {}
  for _, entry in ipairs(entries) do
    moves[#moves + 1] = {
      fromDomain = entry.fromDomain,
      toDomain = entry.toDomain,
      from = entry.from,
      to = entry.to,
      sourceSide = entry.fromDomain == "party" and sourceSide or nil,
      mon = entry.mon,
      timer = 0,
    }
  end
  self._moves = moves
  self._movesTransferGeneration = transferGeneration
end

---@param view table<string, unknown>
---@return boolean started
function PcStorageAnimation:_startPublishedTransfer(view)
  local transfer = view.transfer
  if type(transfer) ~= "table" or view.transferGeneration == self._seenTransferGeneration then
    return false
  end
  local entries = assert(transfer.moves, "published transfer has a move group")
  self:_startMoves(entries, view.transferGeneration, view.transferSide)
  self._seenTransferGeneration = view.transferGeneration
  return true
end

-- Builds ordered identity occurrences across both custody domains. Including
-- species and trainer identity avoids treating personality collisions as the
-- same visual record.
---@param view table<string, unknown>
---@return table<string, { domain: string, slot: integer }[]>
local function slotsByIdentity(view)
  local map = {}
  for _, domain in ipairs({ "box", "party" }) do
    local slots = domain == "box" and view.boxSlots or view.party
    for index, mon in ipairs(slots or {}) do
      if mon ~= false and type(mon) == "table" and mon.personality ~= nil then
        local key = table.concat({
          tostring(mon.personality),
          tostring(mon.species),
          tostring(mon.trainerId or mon.otId),
          tostring(mon.nickname),
        }, "\31")
        map[key] = map[key] or {}
        map[key][#map[key] + 1] = { domain = domain, slot = index - 1 }
      end
    end
  end
  return map
end

-- Builds the slot -> held-item icon key map for one view and domain.
---@param view table<string, unknown>
---@param domain "box"|"party"
---@return table<string, { slot: integer, iconKey: string }>
local function itemByKey(view, domain)
  local map = {}
  local slots = domain == "box" and view.boxSlots or view.party
  for index, mon in ipairs(slots or {}) do
    if mon ~= false and type(mon) == "table" and mon.heldItem ~= nil and mon.heldItem ~= "NONE" then
      map[tostring(mon.heldItem) .. ":" .. tostring(mon.personality)] = {
        slot = index - 1,
        iconKey = assert(mon.itemIconKey, "held mons carry their item icon key"),
      }
    end
  end
  return map
end

---@param self PcStorageAnimation
---@param previous table<string, unknown>
---@param view table<string, unknown>
---@return { fromDomain: string, toDomain: string, from: integer, to: integer, mon: PcStorageAnimation.Mon? }[]
function PcStorageAnimation:_diffMons(previous, view)
  local entries = {}
  local before, after = slotsByIdentity(previous), slotsByIdentity(view)
  for identity, sources in pairs(before) do
    local destinations = after[identity] or {}
    for index, source in ipairs(sources) do
      local destination = destinations[index]
      if destination ~= nil and (source.domain ~= destination.domain or source.slot ~= destination.slot) then
        local slots = destination.domain == "box" and view.boxSlots or view.party
        entries[#entries + 1] = {
          fromDomain = source.domain,
          toDomain = destination.domain,
          from = source.slot,
          to = destination.slot,
          mon = slots and slots[destination.slot + 1] or nil,
        }
      end
    end
  end
  table.sort(entries, function(a, b)
    return a.fromDomain == b.fromDomain and a.from < b.from or a.fromDomain < b.fromDomain
  end)
  return entries
end

-- Starts the held-item icon flight when one item left a mon and one arrived.
---@param self PcStorageAnimation
---@param previous table<string, unknown>
---@param view table<string, unknown>
function PcStorageAnimation:_startItemFlight(previous, view)
  if view.carry ~= nil and view.carry.kind == "items" then
    return
  end
  -- One flight crosses domains (pc_box_ui.c): diff lost/gained across the
  -- box and party together, each side resolving through its own geometry.
  local before, after = {}, {}
  for _, domain in ipairs({ "box", "party" }) do
    for key, entry in pairs(itemByKey(previous, domain)) do
      before[key] = { domain = domain, slot = entry.slot, iconKey = entry.iconKey }
    end
    for key, entry in pairs(itemByKey(view, domain)) do
      after[key] = { domain = domain, slot = entry.slot, iconKey = entry.iconKey }
    end
  end
  local lost, gained
  local lostCount, gainedCount = 0, 0
  for key, entry in pairs(before) do
    if after[key] == nil then
      lost, lostCount = entry, lostCount + 1
    end
  end
  for key, entry in pairs(after) do
    if before[key] == nil then
      gained, gainedCount = entry, gainedCount + 1
    end
  end
  if lostCount == 1 and gainedCount == 1 then
    local fromX, fromY = slotCenter(lost.domain, lost.slot, view.tray)
    local toX, toY = slotCenter(gained.domain, gained.slot, view.tray)
    self._item = {
      fromDomain = lost.domain,
      toDomain = gained.domain,
      from = lost.slot,
      to = gained.slot,
      iconKey = gained.iconKey,
      -- The item sprite sits at the slot centre + (8, 8) while carried and
      -- + (0, 4) once placed; the flight interpolates the carried offset.
      fromX = fromX + 8,
      fromY = fromY + 8,
      toX = toX + 8,
      toY = toY + 8,
      timer = 0,
    }
  end
end

---@param self PcStorageAnimation
---@param previous table<string, unknown>
---@param view table<string, unknown>
function PcStorageAnimation:_startScroll(previous, view)
  -- The box arrows name their side, including across the 0/last wrap; a
  -- tray jump chooses by numeric order: a higher target scrolls the walls
  -- left, a lower target scrolls them right.
  local side = view.boxScrollDirection
  local direction
  if side == "next" then
    direction = -1
  elseif side == "prev" then
    direction = 1
  else
    assert(side == nil, "box scroll direction is prev, next, or derived")
    direction = view.activeBox > previous.activeBox and -1 or 1
  end
  self._scroll = {
    direction = direction,
    frame = 0,
    previous = previous,
    view = view,
  }
end

-- Applies one scroll tick to the outgoing and incoming icon sets.
---@param self PcStorageAnimation
---@return PcStorageAnimation.Frame
function PcStorageAnimation:_stepScroll()
  local scroll = assert(self._scroll)
  local k = scroll.frame + 1
  local direction = scroll.direction
  local previous, view = scroll.previous, scroll.view
  local frame = restedFrame(view)
  -- The scroll moves BG3 and the box icons only; the hand stays put.
  local cursor = self._lastCursor
  if cursor ~= nil then
    frame.cursor = { x = cursor.x, y = cursor.y }
  end
  frame.icons = { box = {}, party = {} }
  for slot = 0, 29 do
    local x = BOX_ICON_CENTER_X + (slot % BOX_COLUMNS) * BOX_ICON_PITCH
    local y = BOX_ICON_CENTER_Y + math.floor(slot / BOX_COLUMNS) * BOX_ICON_PITCH
    local sx = x + direction * SCROLL_STEP * k
    local fromIncoming = false
    if direction > 0 and sx >= SCROLL_WRAP_RIGHT then
      sx = sx - SCROLL_SPAN
      fromIncoming = true
    elseif direction < 0 and sx <= SCROLL_WRAP_LEFT then
      sx = sx + SCROLL_SPAN
      fromIncoming = true
    end
    local slots = fromIncoming and view.boxSlots or previous.boxSlots
    local mon = slots[slot + 1]
    if mon ~= false and type(mon) == "table" then
      frame.icons.box[slot] = { x = sx, y = y, mon = mon }
    end
  end
  local offset = direction * SCROLL_STEP * k
  frame.wallpaper = {
    { id = previous.wallpaperId or 0, x = offset },
    { id = view.wallpaperId or 0, x = offset - direction * SCROLL_SPAN },
  }
  scroll.frame = scroll.frame + 1
  frame.scrolling = true
  if scroll.frame == SCROLL_TICKS then
    self._scroll = nil
  end
  return frame
end

-- The views the next frames of this view can still paint from besides it:
-- the last presented box when the view starts a scroll away from it, a
-- scroll's outgoing and incoming boxes, and the mons of moves in flight.
---@param view table<string, unknown>
---@return table<string, unknown>[]
function PcStorageAnimation:retainedViews(view)
  local views = {}
  local previous = self._prev
  if previous ~= nil and previous.activeBox ~= view.activeBox then
    views[#views + 1] = previous
  end
  local scroll = self._scroll
  if scroll ~= nil then
    views[#views + 1] = scroll.previous
    views[#views + 1] = scroll.view
  end
  if self._moves ~= nil then
    local party = {}
    for _, move in ipairs(self._moves) do
      party[#party + 1] = move.mon
    end
    views[#views + 1] = { party = party }
  end
  return views
end

-- The slide-track targets for one published view: absolute party-panel x/y,
-- tray strip y, deposit unfold steps, and pixel offsets for the buttons,
-- action menu, info sub-panels, marking panel, wallpaper bar and title.
---@param view table<string, unknown>
---@param lastSide "left"|"right"
---@return table<string, number>
local function panelTargets(view, lastSide)
  local traySide = view.tray ~= "closed" and view.tray or view.transferSide
  local side = traySide or (view.mode == 0 and "left") or nil
  local targets = {} ---@type table<string, number>
  -- The horizontal side persists while closed so a closing slide keeps its
  -- side; a side shift while open eases across (PCBox_ShiftPartyPanelRight).
  local shownSide = side or lastSide
  targets.partyX = shownSide == "right" and PARTY_RIGHT_X or PARTY_LEFT_X
  if side ~= nil then
    targets.partyY = PARTY_VISIBLE_Y
  else
    targets.partyY = PARTY_HIDDEN_Y
  end
  local boxTray = view.boxTray
  targets.trayY = type(boxTray) == "table" and boxTray.mode == "box" and 0 or TRAY_HIDDEN_Y
  targets.trayUnfold = type(boxTray) == "table" and boxTray.mode == "deposit" and UNFOLD_STEPS or 0
  targets.buttonsY = #PcStorageGeometry.bottomButtons(view) > 0 and 0 or BUTTONS_HIDDEN_Y
  targets.menuX = view.menu ~= nil and 0 or MENU_HIDDEN_X
  targets.movesX = view.infoPanel == "moves" and 0 or MOVES_HIDDEN_X
  targets.itemY = view.infoPanel == "item" and 0 or ITEM_HIDDEN_Y
  local editorKind = type(view.editor) == "table" and view.editor.kind or nil
  targets.markingY = editorKind == "markings" and 0 or MARKING_HIDDEN_Y
  targets.wallpaperY = editorKind == "wallpaper" and 0 or WALLPAPER_HIDDEN_Y
  targets.titleX = view.menu ~= nil
      and view.menu.address == nil
      and type(boxTray) == "table"
      and boxTray.mode == "box"
      and 0
    or TITLE_HIDDEN_X
  return targets
end

-- The static offsets an unstepped draw uses: visible panels rest at their
-- origin while hidden ones rest off-screen (and stay undrawn).
--- The slide tracks currently in transit for one view: tracks whose eased
--- position has not reached the published target yet. Preparation enrolls
--- their visuals so a closing slide keeps drawing until it hides.
---@param view table<string, unknown>
---@return string[]
function PcStorageAnimation:transitPanels(view)
  if self._panels == nil then
    return {}
  end
  local targets = panelTargets(view, self._partySide or "left")
  local inTransit = {} ---@type string[]
  for id, target in pairs(targets) do
    if self._panels[id] ~= nil and self._panels[id] ~= target then
      inTransit[#inTransit + 1] = id
    end
  end
  return inTransit
end

---@param view table<string, unknown>
---@return table<string, number>
function PcStorageAnimation:restPanels(view)
  local panels = {} ---@type table<string, number>
  for id, target in pairs(panelTargets(view, "left")) do
    panels[id] = target
  end
  return panels
end

-- The pure resting projection of one view: the rested cursor and
-- wallpaper plus the slide tracks at their targets, with no transient
-- fields and no animator state read or advanced.
---@param view table<string, unknown>
---@return PcStorageAnimation.Frame
function PcStorageAnimation.restFrame(view)
  local frame = restedFrame(view)
  local panels = {} ---@type table<string, number>
  for id, target in pairs(panelTargets(view, "left")) do
    panels[id] = target
  end
  frame.panels = panels
  frame.panelSide = (type(view.tray) == "string" and view.tray ~= "closed" and view.tray)
    or view.transferSide
    or (view.mode == 0 and "left" or nil)
  return frame
end

-- Advances one presented frame from the last observed view.
---@param view table<string, unknown>
---@return PcStorageAnimation.Frame
function PcStorageAnimation:step(view)
  local previous = self._prev
  if previous == nil then
    self._prev = view
    previous = view
    local cursor = view.cursor or { x = 0, y = 0 }
    self._lastCursor = { x = cursor.x, y = cursor.y }
  end
  if self._scroll ~= nil then
    local scrollView = self._scroll.view
    local frame = self:_stepScroll()
    if self._scroll == nil then
      -- A published transfer carries its source identity across a coalesced
      -- box switch, where the scroll target may already contain final custody.
      -- Otherwise retain the scroll-start baseline for changes during scroll.
      if self:_startPublishedTransfer(view) then
        self._prev = view
      else
        self._prev = scrollView
      end
      self._lastCursor = { x = view.cursor and view.cursor.x or 0, y = view.cursor and view.cursor.y or 0 }
    end
    self:_stepPanels(view, frame)
    self._frame = frame
    return frame
  end
  if view.activeBox ~= previous.activeBox then
    self:_startScroll(previous, view)
    if self._scroll ~= nil then
      local frame = self:_stepScroll()
      self:_stepPanels(view, frame)
      self._frame = frame
      return frame
    end
  end
  self:_startPublishedTransfer(view)
  local frame = restedFrame(view)
  -- Cursor slide.
  local cursor = view.cursor
  if cursor ~= nil and self._lastCursor ~= nil then
    if self._cursorSlide == nil and (cursor.x ~= self._lastCursor.x or cursor.y ~= self._lastCursor.y) then
      self:_startCursorSlide(self._lastCursor.x, self._lastCursor.y, cursor.x, cursor.y)
    end
  end
  if self._cursorSlide ~= nil then
    local slide = assert(self._cursorSlide)
    if slide.frames == 0 then
      frame.cursor = { x = slide.toX, y = slide.toY }
      self._lastCursor = { x = slide.toX, y = slide.toY }
      self._cursorSlide = nil
    else
      slide.frames = slide.frames - 1
      slide.x = slide.x + (slide.xNegative and -slide.stepX or slide.stepX)
      slide.y = slide.y + (slide.yNegative and -slide.stepY or slide.stepY)
      frame.cursor = { x = slide.x, y = slide.y }
    end
  elseif cursor ~= nil then
    self._lastCursor = { x = cursor.x, y = cursor.y }
  end
  -- Mon move entries.
  if self._moves == nil then
    local entries = self:_diffMons(previous, view)
    if #entries > 0 then
      self:_startMoves(entries, view.transferGeneration)
      self._prev = view
    end
    self:_startItemFlight(previous, view)
  end
  if self._moves ~= nil then
    local icons = { box = {}, party = {} }
    local settled = true
    local transferGeneration = view.transferGeneration
    local movesTransferGeneration = self._movesTransferGeneration
    for _, move in ipairs(self._moves) do
      move.timer = move.timer + 1
      local t = math.min(move.timer, MOVE_TICKS)
      if move.timer < MOVE_TICKS then
        settled = false
      end
      local sourceSide = move.sourceSide or previous.tray
      local fromX, fromY = slotCenter(move.fromDomain, move.from, sourceSide)
      local destinationSide = view.transferSide or view.tray
      local toX, toY = slotCenter(move.toDomain, move.to, destinationSide)
      icons[move.toDomain][move.to] = {
        x = fromX + (toX - fromX) * t / MOVE_TICKS,
        y = fromY + (toY - fromY) * t / MOVE_TICKS,
        mon = move.mon,
      }
    end
    frame.icons = icons
    if settled then
      self._moves = nil
      if view.transferSide ~= nil and movesTransferGeneration == transferGeneration then
        frame.transferComplete = true
      end
      self._movesTransferGeneration = nil
    end
    -- A newer transfer arrived while this move group was in flight. Retain
    -- the old baseline so the next frame can diff and animate that transfer.
    if movesTransferGeneration ~= transferGeneration then
      self._prev = previous
    else
      self._prev = view
    end
  end
  -- The screen state owns the release timeline; this projector renders the
  -- phase and tick it publishes. The shrink's affine anchor sits 8 px below
  -- the slot centre (ManagedSprite_SetAffineTranslation(..., 0, 8)).
  local release = view.release
  if type(release) == "table" and type(release.address) == "table" then
    local address = release.address
    local domain = address.kind
    local x, y = slotCenter(domain, address.slot, view.tray)
    local scale
    if release.phase == "shrink" then
      scale = math.max(0, 1 - (release.tick + 1) * RELEASE_SHRINK_STEP)
    elseif release.phase == "grow" then
      scale = math.min(1, (release.tick + 1) * RELEASE_GROW_STEP)
    end
    if scale ~= nil then
      -- The affine pivot sits 8 px below the sprite
      -- (ManagedSprite_SetAffineTranslation(..., 0, 8)), so the scaled
      -- icon's centre slides from the sprite toward that pivot.
      frame.release = {
        { domain = domain, slot = address.slot, x = x, y = y + 8 - 8 * scale, mon = release.mon, scale = scale },
      }
    end
  end
  -- Held-item icon flight.
  if self._item ~= nil then
    local item = assert(self._item)
    item.timer = item.timer + 1
    local t = math.min(item.timer, ITEM_TICKS)
    frame.item = {
      iconKey = item.iconKey,
      x = item.fromX + (item.toX - item.fromX) * t / ITEM_TICKS,
      y = item.fromY + (item.toY - item.fromY) * t / ITEM_TICKS,
    }
    frame.itemFrom = { domain = item.fromDomain, slot = item.from }
    frame.itemTo = { domain = item.toDomain, slot = item.to }
    if item.timer >= ITEM_TICKS then
      self._item = nil
    end
  end
  -- Pick-up dip: only a tray pickup dips (PCBox_AnimateTrayPickUp) -- the
  -- tray was already open before this carry began and the pickup was not
  -- button-origin. Plain pickups attach the icon to the hand at once.
  local trayWasOpen = type(previous.boxTray) == "table" and previous.boxTray.mode == "box"
  if
    previous.carry == nil
    and view.carry ~= nil
    and trayWasOpen
    and not (type(view.carry) == "table" and view.carry.buttonOrigin == true)
  then
    self._dip = 1
  end
  if self._dip ~= nil then
    local offset = DIP[self._dip]
    if offset ~= nil then
      frame.cursor = { x = frame.cursor.x, y = frame.cursor.y + offset }
      if self._dip <= DIP_DESCENT then
        frame.cursorPose = "grab"
        frame.carryDrop = DIP_ICON_SLOT_OFFSET - offset
      end
      self._dip = self._dip + 1
    else
      self._dip = nil
    end
  end
  self:_stepHeldItemScale(previous, view, frame)
  self:_stepPanels(view, frame)
  self._prev = view
  self._frame = frame
  return frame
end

-- Eases every slide track one step toward the published visibility (the
-- first sighting starts placed so boot shows no motion) and publishes the
-- current offsets on the frame.
---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
function PcStorageAnimation:_stepPanels(view, frame)
  local targets = panelTargets(view, self._partySide or "left")
  if targets.partyY == PARTY_VISIBLE_Y then
    local traySide = view.tray ~= "closed" and view.tray or view.transferSide
    local side = traySide or (view.mode == 0 and "left") or nil
    if side ~= nil then
      self._partySide = side
    end
  end
  if self._panels == nil then
    self._panels = {}
  end
  local panels = {} ---@type table<string, number>
  for id, target in pairs(targets) do
    local current = self._panels[id]
    if current == nil then
      current = target
    elseif id == "trayUnfold" then
      current = current + math.max(-1, math.min(1, target - current))
    else
      current = current + math.max(-PANEL_RATE, math.min(PANEL_RATE, target - current))
    end
    self._panels[id] = current
    panels[id] = current
  end
  frame.panels = panels
  frame.panelSide = self._partySide
end

-- The Item-mode held-item sprite of the focused mon while its item menu is
-- open: the item key and the sprite position.
---@param view table<string, unknown>
---@return string? iconKey
---@return number? x
---@return number? y
local function selectedHeldItem(view)
  if view.mode ~= 3 or view.menu == nil or view.focus == nil then
    return nil
  end
  local focus = view.focus
  local domain = focus.domain == "party" and "party" or "box"
  local slots = domain == "party" and view.party or view.boxSlots
  local mon = slots and slots[focus.slot + 1]
  if type(mon) ~= "table" or mon.heldItem == nil or mon.heldItem == "NONE" then
    return nil
  end
  local x, y = slotCenter(domain, focus.slot, view.tray)
  return mon.itemIconKey, x + ITEM_SLOT_OFFSET, y + ITEM_SLOT_OFFSET
end

-- PCBox_WaitItemModeSelect/Deselect: opening an Item-mode list on a held
-- item grows its sprite; closing it without lifting the item shrinks it.
---@param previous table<string, unknown>
---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
function PcStorageAnimation:_stepHeldItemScale(previous, view, frame)
  local selectedKey = selectedHeldItem(view)
  local previousKey, previousX, previousY = selectedHeldItem(previous)
  if previous ~= view then
    if selectedKey ~= nil and previousKey == nil then
      self._itemGrow, self._itemShrink = 1, nil
    elseif selectedKey == nil and previousKey ~= nil and view.carry == nil and view.drag == nil then
      self._itemGrow = nil
      self._itemShrink = { iconKey = previousKey, x = assert(previousX), y = assert(previousY), tick = 1 }
    end
  end
  if self._itemGrow ~= nil then
    if selectedKey == nil then
      self._itemGrow = nil
    else
      frame.heldItemScale = ITEM_GROW[self._itemGrow]
      self._itemGrow = self._itemGrow < #ITEM_GROW and self._itemGrow + 1 or nil
    end
  end
  local shrink = self._itemShrink
  if shrink ~= nil then
    local scale = ITEM_SHRINK[shrink.tick]
    if scale == nil then
      self._itemShrink = nil
    else
      frame.heldItemShrink = { iconKey = shrink.iconKey, x = shrink.x, y = shrink.y, scale = scale }
      shrink.tick = shrink.tick + 1
    end
  end
end

---@return PcStorageAnimation.Frame
function PcStorageAnimation:frame()
  return self._frame
end

return PcStorageAnimation
