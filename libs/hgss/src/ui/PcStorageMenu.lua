-- The ordinary PC Storage workspace as typed menu components: one
-- resting plan declares every lower-screen control's source geometry,
-- semantic action and resting paint for all four modes, and sampled
-- animation facts replace only the affected paint layers of that same
-- composition. Source geometry is normalized once per open by
-- `prepare`; the retail grid remains the sole navigation authority (no
-- focus graph is declared here), custody destinations resolve through
-- `destinationAt`, and sprite raster work stays with the renderer's
-- leaf adapters. Top-screen info, prompts and child screens keep
-- their specialized paths outside this composition; the marking
-- editor is an admitted scope inside it (its toggles and OK/Cancel
-- plates are ordinary controls), while the wallpaper editor keeps
-- its raw hit routing.

local MenuSurface = require("libs.ui.src.MenuSurface")
local PcStorageAnimation = require("libs.hgss.src.ui.PcStorageAnimation")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PcStorageGrid = require("libs.hgss.src.ui.PcStorageGrid")

---@class PcStorageMenu
local PcStorageMenu = {}

-- PC-local paint layer order: the source draw order of the lower pane,
-- with the specialized marking panel, editor and message interleaved by
-- the renderer at their seams between these layers.
local LAYER_ORDER = {
  "background",
  "wallpaper",
  "boxIcons",
  "boxPane",
  "boxArrows",
  "partyPanel",
  "tray",
  "movingIcons",
  "partyIcons",
  "partyLabel",
  "dragPreview",
  "actionRows",
  "bottomButtons",
  "carried",
  "heldItem",
  "cursor",
}

-- The single PC-local layer ordering: composition builds plans in this
-- order and the renderer emits in this order, interleaving its
-- specialized overlays at their seams.
PcStorageMenu.LAYER_ORDER = LAYER_ORDER

-- The screen-owned command bindings every storage plan admits under:
-- a control naming any other kind, or carrying a malformed frozen
-- payload, fails plan admission instead of no-oping on touch. Slot
-- drags admit the drag gesture; every other command is a press.
local function validateSlotCommand(action, id)
  local address = action.address
  local prefix = "storage control " .. id .. " "
  assert(type(address) == "table", prefix .. "slot needs its address")
  assert(address.kind == "box" or address.kind == "party", prefix .. "slot address names its domain")
  assert(
    type(address.slot) == "number" and address.slot % 1 == 0 and address.slot >= 0,
    prefix .. "slot needs its slot"
  )
  assert(type(action.mode) == "number" and action.mode % 1 == 0, prefix .. "slot needs its mode")
  assert(type(action.sourceRevision) == "number", prefix .. "slot needs its source revision")
  assert(type(action.occupied) == "boolean", prefix .. "slot needs its occupancy")
  assert(
    action.dragAction == nil or type(action.dragAction) == "string",
    "storage control " .. id .. " slot drag action is a string"
  )
end

-- The closed semantic-event vocabulary storage command controls may
-- carry: a misspelled type fails admission here, never at dispatch.
-- Payloads are checked per type where the event carries data; the
-- wide tray plate's frozen subjects (summary address, staged box)
-- are validated as address/box shapes.
local COMMAND_EVENT_TYPES = {
  action = true,
  box_menu_title = true,
  box_next = true,
  box_prev = true,
  box_tab = true,
  box_title = true,
  box_tray_cancel = true,
  box_tray_change = true,
  box_tray_open = true,
  box_tray_page = true,
  box_tray_select = true,
  cancel = true,
  confirm = true,
  party = true,
  ["return"] = true,
  tray_close = true,
}

local function validateCommandEvent(action, id)
  local event = action.event
  local prefix = "storage control " .. id .. " command "
  assert(type(event) == "table", prefix .. "needs its semantic event")
  assert(COMMAND_EVENT_TYPES[event.type] == true, prefix .. "names a known semantic event " .. tostring(event.type))
  if event.type == "action" then
    assert(type(event.action) == "string" and event.action ~= "", prefix .. "action names its action")
    if event.subject ~= nil then
      local subject = event.subject --[[@as table<string, unknown>]]
      assert(type(subject) == "table", prefix .. "action subject is an address")
      assert(subject.kind == "box" or subject.kind == "party", prefix .. "action subject names its domain")
      assert(
        type(subject.slot) == "number" and subject.slot % 1 == 0 and subject.slot >= 0,
        prefix .. "action subject needs its slot"
      )
      assert(
        subject.box == nil or (type(subject.box) == "number" and subject.box % 1 == 0 and subject.box >= 0),
        prefix .. "action subject box is a box index"
      )
    end
  elseif event.type == "box_tray_select" then
    assert(
      type(event.column) == "number" and event.column % 1 == 0 and event.column >= 0 and event.column <= 5,
      prefix .. "box_tray_select needs its column"
    )
  elseif event.type == "box_tray_page" then
    assert(event.delta == 1 or event.delta == -1, prefix .. "box_tray_page needs its delta")
  elseif event.type == "box_tray_change" then
    assert(
      event.box == nil or (type(event.box) == "number" and event.box % 1 == 0 and event.box >= 0),
      prefix .. "box_tray_change box is a box index"
    )
  elseif event.type == "confirm" then
    -- The deposit OK plate is deliberately relative: it confirms the
    -- live staged box at dispatch (see the tray_confirm declaration).
    assert(event.relative == true, prefix .. "confirm declares its relative subject")
  end
end

local function validateMarkingChoice(action, id)
  assert(
    type(action.bit) == "number" and action.bit % 1 == 0 and action.bit >= 0 and action.bit <= 5,
    "storage control " .. id .. " markingChoice needs a mark bit"
  )
end

-- Executable storage command definitions built from the screen's
-- handlers: this module owns validators and gesture support, the
-- storage screen owns execution (custody begin/activate, semantic
-- command dispatch, marking operations). One builder produces both
-- the admission specs plans build under and the set the interaction
-- binds, so no kind is admissible without an executable handler.
---@param handlers table<string, unknown>
---@return table<string, MenuSurface.CommandSpec>
function PcStorageMenu.commandSpecs(handlers)
  assert(type(handlers) == "table", "storage command specs need the screen handlers")
  local function spec(kind, gestures, validate)
    local execute = handlers[kind]
    assert(type(execute) == "function", "storage command " .. kind .. " needs an executable handler")
    return {
      gestures = gestures,
      validate = validate,
      execute = execute --[[@as fun(action: table<string, unknown>, origin: string, event: table<string, unknown>?): unknown?]],
    }
  end
  return {
    slot = spec("slot", { drag = true, activateOnDown = true }, validateSlotCommand),
    command = spec("command", { activateOnDown = true }, validateCommandEvent),
    markingChoice = spec("markingChoice", { activateOnDown = true }, validateMarkingChoice),
    markingSubmit = spec("markingSubmit", { activateOnDown = true }),
    markingCancel = spec("markingCancel", { activateOnDown = true }),
  }
end

-- The closed custom-paint vocabulary the PC leaf painter executes:
-- composition and execution share this one list, so an unknown leaf
-- fails admission instead of at first paint.
local STORAGE_CUSTOM_OPS = {
  storageMonIcon = true,
  storageItemIcon = true,
  storageThumbnail = true,
  storageButton = true,
  storagePanelLabel = true,
  storageWindow = true,
  storageCursor = true,
  storageWallpaperName = true,
  storageDepositStrip = true,
  storageTrayText = true,
}

local DIMMED_ALPHA = 0.375
local BOX_ICON_SIZE = 32

---@class PcStorageMenu.Prepared
---@field commands table<string, MenuSurface.CommandSpec>? the one prepared executable binding shared with the interaction; nil composes plans without command admission (tests/paint only)
---@field background table<string, unknown>?
---@field wallpapers table<integer, table<string, unknown>>
---@field wallpaperGap table<string, unknown>?
---@field wallpaperNameColors table<integer, table<string, unknown>>?
---@field boxPane table<string, unknown>?
---@field arrows table<string, table<string, unknown>>?
---@field partyTray table<string, unknown>?
---@field partyTrayMove table<string, unknown>?
---@field boxTrayStrip table<string, unknown>?
---@field depositStrip table<string, unknown>?
---@field trayVisuals table<string, table<string, unknown>>?
---@field thumbnail table<string, unknown>?
---@field press table<string, { box: table<integer, MenuSurface.Rect>, party: table<integer, MenuSurface.Rect> }>
---@field restCursor PcStorageMenu.CursorPaint? the paint-only cursor anchor/pose baked into the last composed resting plan

local PRESS_LAYOUTS = {
  "deposit",
  "withdraw",
  "move",
  "moveParty",
  "item",
  "itemParty",
  "tray",
  "depositBox",
  "boxMenu",
}

-- Normalizes the source press geometry once per open: every grid
-- layout's box/party hit rects indexed by kind and slot, so composing a
-- plan never scans a layout per slot. Manifest art is borrowed
-- immutable; the record owns no session, resource or live state.
---@param manifest table<string, unknown>
---@param commands table<string, MenuSurface.CommandSpec>? the screen's one prepared executable binding (production composition always passes it)
---@return PcStorageMenu.Prepared
function PcStorageMenu.prepare(manifest, commands)
  assert(type(manifest) == "table" and type(manifest.storage) == "table", "Storage menu preparation needs its manifest")
  assert(commands == nil or type(commands) == "table", "Storage menu commands must be a record")
  local storage = manifest.storage --[[@as table<string, unknown>]]
  local ui = assert(storage.ui, "Storage manifest carries its ui records") --[[@as table<string, unknown>]]
  local press = {}
  for _, name in ipairs(PRESS_LAYOUTS) do
    local byKind = { box = {}, party = {} }
    for _, node in ipairs(PcStorageGrid.layout(name)) do
      if node.hit ~= nil and (node.kind == "box" or node.kind == "party") and node.index ~= nil then
        byKind[node.kind][node.index] =
          { x = node.hit.x, y = node.hit.y, width = node.hit.width, height = node.hit.height }
      end
    end
    press[name] = byKind
  end
  return {
    commands = commands,
    background = type(storage.backgrounds) == "table" and storage.backgrounds.default or nil,
    wallpapers = assert(storage.wallpapers, "Storage manifest carries its wallpapers"),
    wallpaperGap = ui.wallpaperGap,
    wallpaperNameColors = storage.wallpaperNameColors,
    boxPane = ui.boxPane,
    arrows = ui.arrows,
    partyTray = ui.partyTray,
    partyTrayMove = ui.partyTrayMove,
    boxTrayStrip = ui.boxTray,
    depositStrip = ui.depositBoxTray,
    trayVisuals = ui.tray,
    thumbnail = storage.boxThumbnail,
    press = press,
    restCursor = nil,
  }
end

-- The source compiles labels for the first 18 boxes; expansion boxes
-- format theirs from the manifest's expansion pattern.
local COMPILED_BOX_NAME_COUNT = 18

-- The title one box bears: its persisted custom name when one was
-- submitted, otherwise the compiled default label. Every reader that
-- shows a box name resolves it here.
---@param manifest table<string, unknown> the PC manifest
---@param box integer zero-based box
---@param customName string? the box's persisted name, nil when never renamed
---@return string
function PcStorageMenu.boxLabel(manifest, box, customName)
  if customName ~= nil then
    return customName
  end
  local storage = assert(manifest.storage, "box labels read the compiled storage manifest") --[[@as table<string, unknown>]]
  local boxNames = assert(storage.boxNames, "Storage manifest carries source box names") --[[@as string[] ]]
  if box < COMPILED_BOX_NAME_COUNT then
    return assert(boxNames[box + 1], "Storage manifest carries every compiled box name")
  end
  local format = assert(storage.expansionNameFormat, "Storage manifest carries its expansion name format") --[[@as table<string, unknown>]]
  return format.prefix .. tostring(format.firstNumber + box) .. format.suffix
end

-- Custody drop resolution (PCBox_IsPointInRect semantics preserved from
-- StorageScreenState): the visible party panel's drop rects, a tray
-- thumbnail's first empty slot, or the clamped box grid. A lowered party
-- panel is off-screen and drops only on the box grid; a deposit with the
-- panel raised drops back. Returns an address record, false for a named
-- full box, or nil when no destination accepts the point.
---@class PcStorageMenu.DestinationSpec
---@field source { kind: string, slot: integer, box: integer? }
---@field action string
---@field kind string
---@field tray string
---@field boxTray string
---@field boxTrayBefore string?
---@field trayBox integer
---@field activeBox integer
---@field panelLowered integer?
---@field partyCount integer
---@field firstEmptySlot fun(box: integer): integer?

---@param spec PcStorageMenu.DestinationSpec
---@param x number
---@param y number
---@return table<string, unknown>|false|nil
function PcStorageMenu.destinationAt(spec, x, y)
  local drag = spec
  if
    drag.source.kind == "party"
    and drag.boxTrayBefore == "closed"
    and drag.action ~= "withdraw"
    and (drag.panelLowered or 0) >= 1
  then
    local slot = PcStorageGeometry.boxDropSlot(x, y)
    if slot == nil then
      return nil
    end
    return { kind = "box", box = drag.activeBox, slot = slot }
  end
  local partySlot
  if drag.tray == "left" then
    partySlot = PcStorageGeometry.partyDropSlot(x, y, "left")
  elseif drag.tray == "right" then
    partySlot = PcStorageGeometry.partyDropSlot(x, y, "right")
  end
  if partySlot ~= nil then
    if drag.action == "deposit" then
      if drag.source.kind == "party" and drag.source.slot == partySlot then
        return { kind = "party", slot = partySlot }
      end
      return nil
    end
    return { kind = "party", slot = math.min(partySlot, drag.partyCount) }
  end
  if drag.action == "deposit" and drag.tray ~= "closed" then
    return nil
  end
  if drag.boxTray == "box" then
    local column = PcStorageGeometry.trayDropColumn(x, y, false)
    if column ~= nil then
      local page = math.floor(drag.trayBox / PcStorageGeometry.TRAY_PAGE_SIZE) * PcStorageGeometry.TRAY_PAGE_SIZE
      local box = page + column
      if box == drag.activeBox then
        return nil
      end
      if drag.kind == "items" then
        return nil
      end
      local slot = drag.firstEmptySlot(box)
      if slot == nil then
        return false
      end
      return { kind = "box", box = box, slot = slot }
    end
  end
  if drag.action == "withdraw" and drag.tray == "closed" then
    return nil
  end
  local slot = PcStorageGeometry.boxDropSlot(x, y)
  if slot == nil then
    return nil
  end
  return { kind = "box", box = drag.activeBox, slot = slot }
end

-- Reflects one published view's resting facts, folded from the same
-- predicates the renderer applied: dimmed icons, the selected outline,
-- and the carried/released resting suppressions. Pure over the view.
---@param view table<string, unknown>
---@param domain "box"|"party"
---@param slot integer
---@return boolean
local function dimmedIcon(view, domain, slot)
  if type(view.editor) == "table" and view.editor.kind == "markings" then
    local focus = view.focus
    return not (type(focus) == "table" and focus.domain == domain and focus.slot == slot)
  end
  if type(view.message) == "table" and view.message.yesNo == true then
    local subject = view.releaseSubject
    if subject == nil and type(view.release) == "table" then
      subject = view.release.address
    end
    if type(subject) == "table" and subject.kind == domain and (domain == "party" or subject.box == view.activeBox) then
      return slot ~= subject.slot
    end
    return true
  end
  if view.mode == 3 then
    local slots = domain == "party" and view.party or view.boxSlots
    local mon = type(slots) == "table" and slots[slot + 1] or nil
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

---@param view table<string, unknown>
---@param domain "box"|"party"
---@param slot integer
---@return boolean
local function outlinedCell(view, domain, slot)
  if view.mode == 3 then
    return false
  end
  if type(view.menu) == "table" then
    local focus = view.focus
    return type(focus) == "table" and focus.domain == domain and focus.slot == slot
  end
  return false
end

---@param view table<string, unknown>
---@param kind string
---@param slot integer
---@return boolean
local function carriedFrom(view, kind, slot)
  local carry = view.carry
  if type(carry) ~= "table" then
    return false
  end
  local source = carry.source
  if type(source) ~= "table" or source.kind ~= kind or source.slot ~= slot then
    return false
  end
  return kind == "party" or source.box == view.activeBox
end

---@param view table<string, unknown>
---@param domain string
---@param slot integer
---@return boolean
local function releasedSlot(view, domain, slot)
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

---@param view table<string, unknown>
---@return string?
local function logicalSide(view)
  if type(view.tray) == "string" and view.tray ~= "closed" then
    return view.tray
  end
  if type(view.transferSide) == "string" then
    return view.transferSide
  end
  return nil
end

-- Whether the sampled party panels differ from rest in a way that can
-- paint: an open (or transferring) panel compares both anchors, while a
-- logically closed panel only matters until its Y reaches the hidden
-- resting row -- the retained side's X is invisible there.
---@param view table<string, unknown>
---@param panels table<string, number>
---@param restPanels table<string, number>
---@return boolean
local function partyPaintDiffers(view, panels, restPanels)
  if logicalSide(view) ~= nil then
    return panels.partyX ~= restPanels.partyX or panels.partyY ~= restPanels.partyY
  end
  return panels.partyY ~= restPanels.partyY
end

---@param view table<string, unknown>
---@param panels table<string, number>
---@param restPanels table<string, number>
---@return boolean
local function showPartyFor(view, panels, restPanels)
  if view.partyPanelLowered == true then
    return false
  end
  if logicalSide(view) ~= nil then
    return true
  end
  return partyPaintDiffers(view, panels, restPanels)
end

---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return "left"|"right"
local function sideFor(view, frame)
  local side = logicalSide(view) or frame.panelSide or "left"
  if side ~= "left" and side ~= "right" then
    side = "left"
  end
  return side
end

---@param view table<string, unknown>
---@param domain "box"|"party"
---@param slot integer
---@return table<string, unknown>?
local function monAt(view, domain, slot)
  local slots = domain == "party" and view.party or view.boxSlots
  local mon = type(slots) == "table" and slots[slot + 1] or nil
  if type(mon) ~= "table" then
    return nil
  end
  return mon
end

-- The source pickup intent for one cell: a drag only where the mode and
-- carry state allow lifting this mon onto the stylus, otherwise an
-- immediate activation (cursor placement, held-carry drop, item list).
---@param view table<string, unknown>
---@param domain "box"|"party"
---@param mon table<string, unknown>?
---@return string?
local function slotDragAction(view, domain, mon)
  if mon == nil then
    return nil
  end
  if type(view.carry) == "table" and view.carry.holding == true then
    return nil
  end
  local mode = view.mode
  if mode == 0 then
    return domain == "party" and "deposit" or nil
  elseif mode == 1 then
    return domain == "box" and "withdraw" or nil
  elseif mode == 2 then
    return "move"
  elseif mode == 3 then
    if mon.heldItem == nil or mon.heldItem == "NONE" then
      return nil
    end
    return "swapItems"
  end
  return nil
end

---@class PcStorageMenu.MonIconProps
---@field layer string
---@field x number anchor point (the slot centre or the sampled centre)
---@field y number
---@field dx number anchor to sprite top-left
---@field dy number
---@field iconKey string
---@field size number
---@field alpha number
---@field outlined boolean

---@param p PcStorageMenu.MonIconProps
---@return MenuSurface.Node
local function MonIcon(p)
  return MenuSurface.custom({
    layer = p.layer,
    name = "storageMonIcon",
    anchor = { x = p.x, y = p.y },
    value = { iconKey = p.iconKey, size = p.size, alpha = p.alpha, outlined = p.outlined, dx = p.dx, dy = p.dy },
  })
end

---@class PcStorageMenu.ItemIconProps
---@field layer string
---@field x number
---@field y number
---@field dx number
---@field dy number
---@field iconKey string
---@field size number
---@field outlined boolean

---@param p PcStorageMenu.ItemIconProps
---@return MenuSurface.Node
local function ItemIcon(p)
  return MenuSurface.custom({
    layer = p.layer,
    name = "storageItemIcon",
    anchor = { x = p.x, y = p.y },
    value = { iconKey = p.iconKey, size = p.size, outlined = p.outlined, dx = p.dx, dy = p.dy },
  })
end

---@param view table<string, unknown>
---@param slot integer
---@param mon table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return MenuSurface.Node?
local function boxPaintNode(view, slot, mon, frame)
  if carriedFrom(view, "box", slot) or releasedSlot(view, "box", slot) then
    return nil
  end
  if PcStorageAnimation.iconAt(frame, "box", slot) ~= nil then
    return nil
  end
  local rect = PcStorageGeometry.boxSlotRect(slot)
  return MonIcon({
    layer = "boxIcons",
    x = rect.x + rect.width / 2,
    y = rect.y + rect.height / 2,
    dx = -BOX_ICON_SIZE / 2,
    dy = -BOX_ICON_SIZE / 2 - 4,
    iconKey = mon.iconKey,
    size = BOX_ICON_SIZE,
    alpha = dimmedIcon(view, "box", slot) and DIMMED_ALPHA or 1,
    outlined = outlinedCell(view, "box", slot),
  })
end

---@param view table<string, unknown>
---@param slot integer
---@param mon table<string, unknown>
---@param side "left"|"right"
---@param frame PcStorageAnimation.Frame
---@param showParty boolean
---@return MenuSurface.Node?
local function partyPaintNode(view, slot, mon, side, frame, showParty)
  if not showParty or type(view.editor) == "table" then
    return nil
  end
  if carriedFrom(view, "party", slot) or releasedSlot(view, "party", slot) then
    return nil
  end
  if PcStorageAnimation.iconAt(frame, "party", slot) ~= nil then
    return nil
  end
  local rect = PcStorageGeometry.partySlotRect(slot, side)
  local iconSize = PcStorageGeometry.PARTY_ICON_SIZE
  return MonIcon({
    layer = "partyIcons",
    x = rect.x + rect.width / 2,
    y = rect.y + rect.height / 2,
    dx = -iconSize / 2,
    dy = -iconSize / 2,
    iconKey = mon.iconKey,
    size = iconSize,
    alpha = dimmedIcon(view, "party", slot) and DIMMED_ALPHA or 1,
    outlined = outlinedCell(view, "party", slot),
  })
end

-- The one paint decision for a custody cell, shared by the resting
-- control and the sampled paint-only layer: suppressions (carried,
-- released, sampled override, hidden panel) live here and nowhere else.
---@param view table<string, unknown>
---@param domain "box"|"party"
---@param slot integer
---@param frame PcStorageAnimation.Frame
---@param showParty boolean
---@return MenuSurface.Node?
local function slotPaintNode(view, domain, slot, frame, showParty)
  local mon = monAt(view, domain, slot)
  if mon == nil then
    return nil
  end
  if domain == "box" then
    return boxPaintNode(view, slot, mon, frame)
  end
  return partyPaintNode(view, slot, mon, sideFor(view, frame), frame, showParty)
end

---@class PcStorageMenu.SlotProps
---@field id string
---@field identity string
---@field layer string
---@field action table<string, unknown>
---@field gesture string?
---@field touchable boolean
---@field pressRect MenuSurface.Rect?
---@field paint MenuSurface.Node?

-- One custody cell component: the resting control (full frozen source
-- address, mode and revision) with its sprite as paint child.
---@param p PcStorageMenu.SlotProps
---@return MenuSurface.Node
local function StorageSlot(p)
  local touchable = p.touchable and p.pressRect ~= nil
  return MenuSurface.control({
    id = p.id,
    identity = p.identity,
    layer = p.layer,
    hitRect = touchable and p.pressRect or nil,
    touchable = touchable,
    gesture = touchable and p.gesture or nil,
    action = p.action,
    children = MenuSurface.list(p.paint),
  })
end

---@param view table<string, unknown>
---@return string
local function boxLayoutName(view)
  if type(view.boxTray) == "table" then
    return view.boxTray.mode == "box" and "tray" or "depositBox"
  end
  local partyOpen = type(view.tray) == "string" and view.tray ~= "closed"
  return PcStorageGrid.browseLayout(assert(view.mode, "Storage views carry their mode"), partyOpen)
end

---@param view table<string, unknown>
---@return string?
local function partyLayoutName(view)
  if type(view.boxTray) == "table" and view.boxTray.mode == "deposit" then
    return nil
  end
  if view.tray == "left" then
    return view.mode == 0 and "deposit" or view.mode == 3 and "itemParty" or "moveParty"
  elseif view.tray == "right" then
    return "tray"
  end
  return nil
end

---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param revisions { box: integer, party: integer }
---@param domain "box"|"party"
---@param slot integer
---@param layoutName string?
---@param touchableBase boolean
---@param frame PcStorageAnimation.Frame
---@param showParty boolean
---@return MenuSurface.Node
local function slotNode(prepared, view, revisions, domain, slot, layoutName, touchableBase, frame, showParty)
  local mon = monAt(view, domain, slot)
  local occupied = mon ~= nil
  local pressRect = nil
  if layoutName ~= nil and prepared.press[layoutName] ~= nil then
    pressRect = prepared.press[layoutName][domain][slot]
  end
  local dragAction = slotDragAction(view, domain, mon)
  local revision = domain == "box" and revisions.box or revisions.party
  local id = domain == "box" and ("box:" .. tostring(view.activeBox or 0) .. ":" .. slot) or ("party:" .. slot)
  local action = {
    kind = "slot",
    address = domain == "box" and { kind = "box", box = view.activeBox or 0, slot = slot }
      or { kind = "party", slot = slot },
    mode = view.mode,
    sourceRevision = revision,
    occupied = occupied,
  }
  if dragAction ~= nil then
    action.dragAction = dragAction
  end
  local paint = slotPaintNode(view, domain, slot, frame, showParty)
  return StorageSlot({
    id = id,
    identity = id .. ":rev" .. tostring(revision) .. ":" .. (occupied and "occupied" or "empty"),
    layer = domain == "box" and "boxIcons" or "partyIcons",
    action = action,
    gesture = dragAction ~= nil and "drag" or "activateOnDown",
    touchable = touchableBase,
    pressRect = pressRect,
    paint = paint,
  })
end

-- Detaches one source-grid hit box into the rect shape menu controls
-- admit, so press geometry enters composition once, by value.
---@param hit PcStorageGrid.HitBox
---@return MenuSurface.Rect
local function hitRect(hit)
  return { x = hit.x, y = hit.y, width = hit.width, height = hit.height }
end

---@param id string
---@param rect MenuSurface.Rect
---@param event table<string, unknown>
---@param paint MenuSurface.Node?
---@param layer string
---@return MenuSurface.Node
local function commandControl(id, rect, event, paint, layer)
  -- Identity is the target id: these controls activate on down and
  -- hold no capture, and a changed frozen subject under the same id
  -- is detected by the structural action comparison capture/dispatch
  -- validity already performs -- never by a second hand-encoded
  -- discriminator that can drift from the descriptor it summarizes.
  return MenuSurface.control({
    id = id,
    layer = layer,
    hitRect = rect,
    touchable = true,
    gesture = "activateOnDown",
    action = { kind = "command", event = event },
    children = MenuSurface.list(paint),
  })
end

-- One ordinary marking-editor button: the six mark toggles and the
-- OK/Cancel plates are admitted controls over their source hit
-- rects (the marking grid's own geometry), activated on touch down
-- like the source's editor taps. Paint stays with the renderer's
-- editor leaf; the control owns hit admission and the command.
---@param suffix string
---@param rect MenuSurface.Rect
---@param action table<string, unknown>
---@return MenuSurface.Node
local function markingControl(suffix, rect, action)
  return MenuSurface.control({
    id = "editor:marking:" .. suffix,
    layer = "cursor",
    hitRect = rect,
    touchable = true,
    gesture = "activateOnDown",
    action = action,
  })
end

---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return MenuSurface.Node[]
local function wallpaperNodes(prepared, view, frame)
  local nodes = {}
  local layers = type(frame.wallpaper) == "table" and frame.wallpaper or { { id = view.wallpaperId or 0, x = 0 } }
  for _, layer in ipairs(layers) do
    local visual = prepared.wallpapers[layer.id]
    if visual ~= nil then
      nodes[#nodes + 1] = MenuSurface.image({
        layer = "wallpaper",
        visual = visual,
        at = { x = PcStorageGeometry.WALLPAPER.x + layer.x, y = PcStorageGeometry.WALLPAPER.y },
      })
    end
    if prepared.wallpaperGap ~= nil then
      nodes[#nodes + 1] = MenuSurface.image({
        layer = "wallpaper",
        visual = prepared.wallpaperGap,
        at = { x = PcStorageGeometry.WALLPAPER.x + layer.x + 168, y = 0 },
      })
    end
  end
  local boxName = view.boxName or ""
  local wallpaperId = view.wallpaperId or 0
  local nameColors = type(prepared.wallpaperNameColors) == "table" and prepared.wallpaperNameColors[wallpaperId] or nil
  if boxName ~= "" and type(nameColors) == "table" then
    nodes[#nodes + 1] = MenuSurface.custom({
      layer = "wallpaper",
      name = "storageWallpaperName",
      anchor = { x = 84, y = 20 },
      value = { text = boxName, wallpaperId = wallpaperId },
    })
  end
  return nodes
end

---@param panels table<string, number>
---@return MenuSurface.Node?
local function boxMenuTitleNode(panels)
  local rect = PcStorageGeometry.BOX_MENU_TITLE_RECT
  return MenuSurface.custom({
    layer = "actionRows",
    name = "storageWindow",
    rect = { x = rect.x + (panels.titleX or 0), y = rect.y, width = rect.width, height = rect.height },
    anchor = { x = rect.x + (panels.titleX or 0), y = rect.y },
    value = { messageId = 77 },
  })
end

---@param view table<string, unknown>
---@param panels table<string, number>
---@param index integer one-based row
---@param action string
---@return MenuSurface.Node
local function actionRowNode(view, panels, index, action)
  local count = #assert(view.menu.actions, "an open action list carries its actions")
  local rect = PcStorageGeometry.actionButtonRect(count, index - 1)
  local x = rect.x + (panels.menuX or 0)
  return MenuSurface.custom({
    layer = "actionRows",
    name = "storageButton",
    rect = { x = x, y = rect.y, width = rect.width, height = rect.height },
    anchor = { x = x, y = rect.y },
    value = { action = action, style = PcStorageGeometry.actionStyle(action) },
  })
end

---@param view table<string, unknown>
---@param panels table<string, number>
---@param button PcStorageButton
---@return MenuSurface.Node
local function bottomButtonNode(view, panels, button)
  local onTray = type(view.boxTray) == "table" and view.boxTray.mode == "box"
  local dy = onTray and (panels.trayY or 0) or (panels.buttonsY or 0)
  local rect = button.rect
  return MenuSurface.custom({
    layer = "bottomButtons",
    name = "storageButton",
    rect = { x = rect.x, y = rect.y + dy, width = rect.width, height = rect.height },
    anchor = { x = rect.x, y = rect.y + dy },
    value = { messageId = button.messageId, style = button.style },
  })
end

---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param column integer
---@param deposit boolean
---@param contentY number
---@return MenuSurface.Node?
local function thumbnailNode(prepared, view, column, deposit, contentY)
  local tray = view.boxTray
  local entry = type(tray) == "table" and type(tray.boxes) == "table" and tray.boxes[column + 1] or nil
  if type(entry) ~= "table" then
    return nil
  end
  local thumbnail = prepared.thumbnail
  local visual = nil
  if type(thumbnail) == "table" then
    local logical = entry.wallpaperId
    if type(logical) ~= "number" then
      logical = 0
    elseif logical >= 32 then
      logical = logical - 16
    end
    local unlocks = type(view.wallpaperUnlocks) == "table" and view.wallpaperUnlocks or {}
    local unlocked = logical < 16 or unlocks[logical - 15] == true
    if unlocked then
      visual = (type(thumbnail.variants) == "table" and thumbnail.variants[logical]) or thumbnail.locked
    else
      visual = thumbnail.locked
    end
  end
  local rect = PcStorageGeometry.traySlotRect(column, deposit)
  local placed = { x = rect.x, y = rect.y + contentY, width = rect.width, height = rect.height }
  return MenuSurface.custom({
    layer = "tray",
    name = "storageThumbnail",
    rect = placed,
    anchor = { x = placed.x, y = placed.y },
    value = { visual = visual, dots = entry.dots },
  })
end

---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param panels table<string, number>
---@return MenuSurface.Node?
local function trayStripNode(prepared, view, panels)
  local tray = view.boxTray
  if type(tray) ~= "table" then
    return nil
  end
  if tray.mode == "deposit" then
    local strip = prepared.depositStrip
    if type(strip) ~= "table" or type(strip.height) ~= "number" or type(strip.width) ~= "number" then
      return nil
    end
    local unfold = panels.trayUnfold or 6
    local height = math.floor(strip.height * unfold / 6)
    if height <= 0 then
      return nil
    end
    return MenuSurface.custom({
      layer = "tray",
      name = "storageDepositStrip",
      rect = { x = 0, y = 48, width = strip.width, height = height },
      anchor = { x = 0, y = 48 },
      value = { visual = strip, height = height },
    })
  end
  local visual = prepared.boxTrayStrip
  if visual == nil then
    return nil
  end
  return MenuSurface.image({ layer = "tray", visual = visual, at = { x = 0, y = panels.trayY or 0 } })
end

---@param visual table<string, unknown>?
---@param centerX number
---@param centerY number
---@param layer string
---@return MenuSurface.Node?
local function anchoredImage(visual, centerX, centerY, layer)
  if type(visual) ~= "table" then
    return nil
  end
  local ax = type(visual.anchorX) == "number" and visual.anchorX or 0
  local ay = type(visual.anchorY) == "number" and visual.anchorY or 0
  return MenuSurface.image({ layer = layer, visual = visual, at = { x = centerX + ax, y = centerY + ay } })
end

-- The tray paint after the thumbnails: page arrows, the current-box
-- marker, the selection cursor and triangle, the name/count line and
-- (for the deposit selector) the title window, in source order.
---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param panels table<string, number>
---@return MenuSurface.Node[]
local function traySuffixNodes(prepared, view, panels)
  local nodes = {}
  local tray = view.boxTray
  if type(tray) ~= "table" then
    return nodes
  end
  local deposit = tray.mode == "deposit"
  local unfold = panels.trayUnfold or 6
  if deposit and unfold < 6 then
    return nodes
  end
  local contentY = deposit and 0 or (panels.trayY or 0)
  local trayVisuals = prepared.trayVisuals or {}
  local arrowCenters = deposit and PcStorageGeometry.DEPOSIT_ARROW_CENTERS or PcStorageGeometry.TRAY_ARROW_CENTERS
  for _, side in ipairs({ "prev", "next" }) do
    local center = arrowCenters[side]
    local node = center ~= nil and anchoredImage(trayVisuals[side], center.x, center.y + contentY, "tray") or nil
    if node ~= nil then
      nodes[#nodes + 1] = node
    end
  end
  if type(tray.trayBox) == "number" and type(view.activeBox) == "number" then
    local pageSize = PcStorageGeometry.TRAY_PAGE_SIZE
    local trayPage = math.floor(tray.trayBox / pageSize)
    if math.floor(view.activeBox / pageSize) == trayPage then
      local column = view.activeBox % pageSize
      local centerX = PcStorageGeometry.TRAY_BOX_CENTERS[column + 1]
      local centerY = deposit and 84 or 27
      local node = anchoredImage(trayVisuals.marker, centerX, centerY + contentY, "tray")
      if node ~= nil then
        nodes[#nodes + 1] = node
      end
    end
  end
  if type(tray.trayBox) == "number" then
    local pageSize = PcStorageGeometry.TRAY_PAGE_SIZE
    local column = tray.trayBox % pageSize
    local cursorX = PcStorageGeometry.TRAY_CURSOR_X[column + 1]
    local plateY = deposit and PcStorageGeometry.DEPOSIT_PLATE_Y or PcStorageGeometry.TRAY_PLATE_Y
    local cursorVisual = trayVisuals.cursor
    if type(cursorVisual) == "table" and type(cursorX) == "number" then
      local node = anchoredImage(cursorVisual, cursorX, plateY + contentY, "tray")
      if node ~= nil then
        nodes[#nodes + 1] = node
      end
    end
    local boxCenterX = PcStorageGeometry.TRAY_BOX_CENTERS[column + 1] or cursorX
    local boxCenterY = deposit and 84 or 27
    local labelY = deposit and 77 or boxCenterY
    local labelNode = anchoredImage(trayVisuals.label, boxCenterX, labelY + contentY, "tray")
    if labelNode ~= nil then
      nodes[#nodes + 1] = labelNode
    end
    local selected = type(tray.boxes) == "table" and tray.boxes[column + 1] or nil
    if type(selected) == "table" and type(cursorX) == "number" then
      local textY = plateY + contentY + PcStorageGeometry.TRAY_NAME_OFFSET.y
      nodes[#nodes + 1] = MenuSurface.custom({
        layer = "tray",
        name = "storageTrayText",
        anchor = { x = cursorX, y = textY },
        value = {
          name = tostring(selected.name),
          count = tostring(selected.count) .. "/30",
          nameDx = PcStorageGeometry.TRAY_NAME_OFFSET.x + 48,
          countDx = PcStorageGeometry.TRAY_COUNT_OFFSET.x + 20,
        },
      })
    end
  end
  if deposit then
    local rect = PcStorageGeometry.DEPOSIT_TITLE_RECT
    nodes[#nodes + 1] = MenuSurface.custom({
      layer = "tray",
      name = "storageWindow",
      rect = rect,
      anchor = { x = rect.x, y = rect.y },
      value = { messageId = 79 },
    })
  end
  return nodes
end

---@param frame PcStorageAnimation.Frame
---@return MenuSurface.Node[]
local function movingNodes(frame)
  local nodes = {}
  local icons = frame.icons
  if type(icons) == "table" then
    for _, domain in ipairs({ "box", "party" }) do
      local slots = icons[domain]
      if type(slots) == "table" then
        local keys = {}
        for slot in pairs(slots) do
          keys[#keys + 1] = slot
        end
        table.sort(keys)
        for _, slot in ipairs(keys) do
          local entry = slots[slot]
          if
            type(entry) == "table"
            and type(entry.mon) == "table"
            and type(entry.x) == "number"
            and type(entry.y) == "number"
          then
            nodes[#nodes + 1] = MonIcon({
              layer = "movingIcons",
              x = entry.x,
              y = entry.y,
              dx = -16,
              dy = -16,
              iconKey = entry.mon.iconKey,
              size = 32,
              alpha = 1,
              outlined = false,
            })
          end
        end
      end
    end
  end
  if type(frame.item) == "table" and type(frame.item.x) == "number" and type(frame.item.y) == "number" then
    nodes[#nodes + 1] = ItemIcon({
      layer = "movingIcons",
      x = frame.item.x,
      y = frame.item.y,
      dx = -16,
      dy = -16,
      iconKey = frame.item.iconKey,
      size = 32,
      outlined = false,
    })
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
        local size = BOX_ICON_SIZE * entry.scale
        if size > 0 then
          nodes[#nodes + 1] = MonIcon({
            layer = "movingIcons",
            x = entry.x,
            y = entry.y,
            dx = -size / 2,
            dy = -size / 2,
            iconKey = entry.mon.iconKey,
            size = size,
            alpha = 1,
            outlined = false,
          })
        end
      end
    end
  end
  return nodes
end

---@param view table<string, unknown>
---@return MenuSurface.Node[]
local function dragNodes(view)
  local nodes = {}
  local drag = view.drag
  if type(drag) ~= "table" or type(drag.x) ~= "number" or type(drag.y) ~= "number" then
    return nodes
  end
  if drag.kind == "items" then
    local mon = drag.mon
    if type(mon) == "table" and mon.heldItem ~= "NONE" and mon.itemIconKey ~= nil then
      nodes[#nodes + 1] = ItemIcon({
        layer = "dragPreview",
        x = drag.x,
        y = drag.y,
        dx = -12,
        dy = -12,
        iconKey = mon.itemIconKey,
        size = 32,
        outlined = true,
      })
    end
  elseif type(drag.mon) == "table" then
    nodes[#nodes + 1] = MonIcon({
      layer = "dragPreview",
      x = drag.x,
      y = drag.y,
      dx = -16,
      dy = -24,
      iconKey = drag.mon.iconKey,
      size = 32,
      alpha = 1,
      outlined = true,
    })
  end
  return nodes
end

---@class PcStorageMenu.CursorPaint
---@field present boolean
---@field x number?
---@field y number?
---@field pose unknown

---@class PcStorageMenu.CursorProps
---@field x number
---@field y number
---@field pose unknown

---@param view table<string, unknown>
---@return PcStorageMenu.CursorPaint
local function restCursorPaint(view)
  local rest = PcStorageAnimation.restFrame(view)
  local cursor = view.cursor
  return {
    present = type(cursor) == "table",
    x = rest.cursor.x,
    y = rest.cursor.y,
    pose = type(cursor) == "table" and cursor.pose or nil,
  }
end

---@param frame PcStorageAnimation.Frame
---@return number? x
---@return number? y
local function frameCursorCoords(frame)
  local cursor = type(frame) == "table" and frame.cursor or nil
  if type(cursor) ~= "table" or type(cursor.x) ~= "number" or type(cursor.y) ~= "number" then
    return nil, nil
  end
  return cursor.x, cursor.y
end

---@param view table<string, unknown>
---@param present boolean
---@param x unknown
---@param y unknown
---@param pose unknown
---@return PcStorageMenu.CursorProps?
local function cursorProps(view, present, x, y, pose)
  if not present or view.drag ~= nil then
    return nil
  end
  if type(x) ~= "number" or type(y) ~= "number" then
    return nil
  end
  return { x = x, y = y, pose = pose }
end

---@param view table<string, unknown>
---@param paint PcStorageMenu.CursorPaint
---@return PcStorageMenu.CursorProps?
local function bakedCursorProps(view, paint)
  return cursorProps(view, paint.present, paint.x, paint.y, paint.pose)
end

---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return PcStorageMenu.CursorProps?
local function sampledCursorProps(view, frame)
  local present = type(view.cursor) == "table"
  local x, y = frameCursorCoords(frame)
  local pose = present and (frame.cursorPose or view.cursor.pose) or nil
  return cursorProps(view, present, x, y, pose)
end

---@param props PcStorageMenu.CursorProps?
---@return MenuSurface.Node?
local function cursorNodeFromProps(props)
  if props == nil then
    return nil
  end
  return MenuSurface.custom({
    layer = "cursor",
    name = "storageCursor",
    anchor = { x = props.x, y = props.y },
    -- The animation frame's pose wins during the pick-up dip (the open
    -- hand); the view's resting pose stands otherwise.
    value = { pose = props.pose },
  })
end

---@param view table<string, unknown>
---@param x unknown
---@param y unknown
---@param drop unknown
---@return PcStorageMenu.MonIconProps?
local function carriedPropsFor(view, x, y, drop)
  local carry = view.carry
  if type(carry) ~= "table" or type(carry.mon) ~= "table" or carry.kind == "items" or view.drag ~= nil then
    return nil
  end
  if type(x) ~= "number" or type(y) ~= "number" then
    return nil
  end
  return {
    layer = "carried",
    x = x,
    y = y,
    dx = -16,
    -- During the tray pick-up descent the icon holds its slot height
    -- while the dipping hand sinks around it (frame.carryDrop).
    dy = -12 + (type(drop) == "number" and drop or 0),
    iconKey = carry.mon.iconKey,
    size = 32,
    alpha = 1,
    outlined = false,
  }
end

---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return PcStorageMenu.MonIconProps?
local function sampledCarriedProps(view, frame)
  local x, y = frameCursorCoords(frame)
  return carriedPropsFor(view, x, y, frame.carryDrop)
end

---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return MenuSurface.Node?
local function carriedNode(view, frame)
  local props = sampledCarriedProps(view, frame)
  if props == nil then
    return nil
  end
  return MonIcon(props)
end

---@param view table<string, unknown>
---@param cursorX unknown
---@param cursorY unknown
---@param carryDrop unknown
---@param heldItemScale unknown
---@param heldItemShrink unknown
---@return PcStorageMenu.ItemIconProps[]
local function heldItemPropsFor(view, cursorX, cursorY, carryDrop, heldItemScale, heldItemShrink)
  local props = {}
  if view.mode ~= 3 or view.drag ~= nil then
    return props
  end
  local itemKey, anchorX, anchorY = nil, nil, nil
  local carry = view.carry
  if type(carry) == "table" and carry.kind == "items" and type(carry.mon) == "table" then
    if carry.mon.heldItem ~= "NONE" then
      itemKey = carry.mon.itemIconKey
    end
    if type(cursorX) == "number" and type(cursorY) == "number" then
      anchorX = cursorX
      anchorY = cursorY + 8 + (type(carryDrop) == "number" and carryDrop or 0)
    end
  elseif type(view.menu) == "table" then
    local focus = view.focus
    if type(focus) == "table" and type(focus.slot) == "number" then
      local mon = monAt(view, focus.domain == "party" and "party" or "box", focus.slot)
      if mon ~= nil and mon.heldItem ~= "NONE" then
        local iconX, iconY = nil, nil
        if focus.domain == "party" then
          if view.tray == "left" or view.tray == "right" then
            local rect = PcStorageGeometry.partySlotRect(focus.slot, view.tray)
            iconX, iconY = rect.x, rect.y
          end
        else
          local rect = PcStorageGeometry.boxSlotRect(focus.slot)
          iconX, iconY = rect.x + rect.width / 2 - 16, rect.y + rect.height / 2 - 4 - 16
        end
        if iconX ~= nil then
          itemKey, anchorX, anchorY = mon.itemIconKey, iconX + 24, iconY + 24
        end
      end
    end
  end
  local scale = type(heldItemScale) == "number" and heldItemScale or 1
  if itemKey ~= nil and anchorX ~= nil and anchorY ~= nil and scale > 0 then
    props[#props + 1] = {
      layer = "heldItem",
      x = anchorX,
      y = anchorY,
      dx = -12,
      dy = -12,
      iconKey = itemKey,
      size = 32 * scale,
      outlined = true,
    }
  end
  if
    type(heldItemShrink) == "table"
    and type(heldItemShrink.scale) == "number"
    and heldItemShrink.scale > 0
    and type(heldItemShrink.x) == "number"
  then
    props[#props + 1] = {
      layer = "heldItem",
      x = heldItemShrink.x,
      y = heldItemShrink.y,
      dx = -12,
      dy = -12,
      iconKey = heldItemShrink.iconKey,
      size = 32 * heldItemShrink.scale,
      outlined = true,
    }
  end
  return props
end

---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return PcStorageMenu.ItemIconProps[]
local function heldItemProps(view, frame)
  local x, y = frameCursorCoords(frame)
  return heldItemPropsFor(view, x, y, frame.carryDrop, frame.heldItemScale, frame.heldItemShrink)
end

---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return MenuSurface.Node[]
local function heldItemNodes(view, frame)
  local nodes = {}
  for _, props in ipairs(heldItemProps(view, frame)) do
    nodes[#nodes + 1] = ItemIcon(props)
  end
  return nodes
end

---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return MenuSurface.Node?
local function cursorNode(view, frame)
  return cursorNodeFromProps(sampledCursorProps(view, frame))
end

---@param a PcStorageMenu.MonIconProps|PcStorageMenu.ItemIconProps|PcStorageMenu.CursorProps|nil
---@param b PcStorageMenu.MonIconProps|PcStorageMenu.ItemIconProps|PcStorageMenu.CursorProps|nil
---@return boolean
local function samePaintFields(a, b)
  if a == nil or b == nil then
    return a == b
  end
  for key, value in pairs(a) do
    if b[key] ~= value then
      return false
    end
  end
  for key in pairs(b) do
    if a[key] == nil then
      return false
    end
  end
  return true
end

---@param a table[]
---@param b table[]
---@return boolean
local function samePaintList(a, b)
  if #a ~= #b then
    return false
  end
  for index = 1, #a do
    if not samePaintFields(a[index], b[index]) then
      return false
    end
  end
  return true
end

---@param label { x: integer, y: integer, width: integer, height: integer, messageId: integer, target: table<string, unknown> }
---@param dx number
---@param dy number
---@return MenuSurface.Node
local function panelLabelNode(label, dx, dy)
  local rect = { x = label.x + dx, y = label.y + dy, width = label.width, height = label.height }
  return MenuSurface.custom({
    layer = "partyLabel",
    name = "storagePanelLabel",
    rect = rect,
    anchor = { x = rect.x, y = rect.y },
    value = { messageId = label.messageId },
  })
end

---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param panels table<string, number>
---@return MenuSurface.Node?
local function partyChromeNode(prepared, view, panels)
  local visual
  if view.mode ~= nil and view.mode >= 2 then
    visual = prepared.partyTrayMove or prepared.partyTray
  else
    visual = prepared.partyTray or prepared.partyTrayMove
  end
  if visual == nil then
    return nil
  end
  return MenuSurface.image({
    layer = "partyPanel",
    visual = visual,
    at = { x = panels.partyX or 0, y = panels.partyY or 0 },
  })
end

---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@return MenuSurface.Node[]
local function boxArrowNodes(prepared, view)
  local nodes = {}
  local editing = type(view.editor) == "table"
  local traySide = logicalSide(view)
  local visible = not editing
    and (traySide == nil or view.keepBoxArrows == true)
    and view.boxTray == nil
    and (view.message == nil or view.mode == 1)
  if not visible or type(prepared.arrows) ~= "table" then
    return nodes
  end
  for _, side in ipairs({ "left", "right" }) do
    local center = PcStorageGeometry.BOX_ARROW_CENTERS[side]
    local node = anchoredImage(prepared.arrows[side], center.x, center.y, "boxArrows")
    if node ~= nil then
      nodes[#nodes + 1] = node
    end
  end
  return nodes
end

---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param revisions { box: integer, party: integer }
---@return MenuSurface.Node
local function composeRest(prepared, view, revisions)
  local frame = PcStorageAnimation.restFrame(view)
  local panels = assert(frame.panels, "the resting sample carries its panels")
  local showParty = showPartyFor(view, panels, panels)
  local editorOpen = type(view.editor) == "table"
  -- The marking editor is an admitted scope of its own: its controls
  -- are the only touchable ones while it is open (workspace paint
  -- remains beneath, granting no activation).
  local markingsOpen = editorOpen and view.editor.kind == "markings"
  local children = {}

  -- Action rows (and the box-menu title plate) own the first input
  -- precedence among the ordinary controls.
  local rowNodes = {}
  if not editorOpen and type(view.menu) == "table" and type(view.menu.actions) == "table" then
    if view.menu.address == nil then
      rowNodes[#rowNodes + 1] = boxMenuTitleNode(panels)
    end
    local count = #view.menu.actions
    for index, action in ipairs(view.menu.actions) do
      rowNodes[#rowNodes + 1] = commandControl(
        "action:" .. (index - 1) .. ":" .. tostring(action),
        PcStorageGeometry.actionButtonRect(count, index - 1),
        { type = "action", action = action },
        actionRowNode(view, panels, index, action),
        "actionRows"
      )
    end
    if view.menu.address == nil and type(view.boxTray) == "table" and view.boxTray.mode == "box" then
      rowNodes[#rowNodes + 1] = commandControl(
        "box_menu_title",
        PcStorageGeometry.BOX_MENU_TITLE_RECT,
        { type = "box_menu_title" },
        nil,
        "actionRows"
      )
    end
  end
  if #rowNodes > 0 then
    children[#children + 1] = MenuSurface.group({ inputAbove = true, children = rowNodes })
  end

  -- Ordinary controls next: tray strip controls, bottom buttons, the
  -- party panel label and the browse title/arrows.
  local ordinary = {}
  local strip = trayStripNode(prepared, view, panels)
  if strip ~= nil then
    ordinary[#ordinary + 1] = strip
  end
  -- The bottom bar is the one authority for the wide tray plate: its
  -- painted buttons are the only controls declared over the plate rect.
  local bottomButtons = PcStorageGeometry.bottomButtons(view)
  if type(view.boxTray) == "table" and not markingsOpen then
    local tray = view.boxTray
    local deposit = tray.mode == "deposit"
    local unfold = panels.trayUnfold or 6
    local contentY = deposit and 0 or (panels.trayY or 0)
    if not (deposit and unfold < 6) then
      local page = type(tray.trayBox) == "number"
          and math.floor(tray.trayBox / PcStorageGeometry.TRAY_PAGE_SIZE) * PcStorageGeometry.TRAY_PAGE_SIZE
        or 0
      for column = 0, PcStorageGeometry.TRAY_PAGE_SIZE - 1 do
        ordinary[#ordinary + 1] = commandControl(
          "tray_box:" .. (page + column),
          PcStorageGeometry.trayDropRect(column, deposit),
          { type = "box_tray_select", column = column },
          thumbnailNode(prepared, view, column, deposit, contentY),
          "tray"
        )
      end
    end
    local holding = type(view.carry) == "table" and view.carry.holding == true
    if not holding or deposit then
      local trayLayout = deposit and "depositBox" or "tray"
      ordinary[#ordinary + 1] = commandControl(
        "tray_page_prev",
        hitRect(assert(PcStorageGrid.node(trayLayout, deposit and 6 or 43).hit)),
        { type = "box_tray_page", delta = -1 },
        nil,
        "tray"
      )
      ordinary[#ordinary + 1] = commandControl(
        "tray_page_next",
        hitRect(assert(PcStorageGrid.node(trayLayout, deposit and 7 or 44).hit)),
        { type = "box_tray_page", delta = 1 },
        nil,
        "tray"
      )
    end
    if deposit then
      -- Deposit OK is a deliberately relative command: it confirms
      -- the box staged live at dispatch (a thumbnail tap earlier in
      -- the same batch restages it), unlike the tray wide plate
      -- whose subjects are frozen into its descriptors above.
      ordinary[#ordinary + 1] = commandControl(
        "tray_confirm",
        PcStorageGeometry.DEPOSIT_CONFIRM_RECT,
        { type = "confirm", relative = true },
        nil,
        "tray"
      )
    end
    for _, node in ipairs(traySuffixNodes(prepared, view, panels)) do
      ordinary[#ordinary + 1] = node
    end
  end
  if not markingsOpen then
    for _, button in ipairs(bottomButtons) do
      local target = button.target
      local id = "bottom:" .. tostring(target.type)
      if target.action ~= nil then
        id = id .. ":" .. tostring(target.action)
      end
      ordinary[#ordinary + 1] =
        commandControl(id, button.rect, target, bottomButtonNode(view, panels, button), "bottomButtons")
    end
  end
  local panelLabel = PcStorageGeometry.partyPanelLabel(view)
  if panelLabel ~= nil and not markingsOpen then
    local paint = nil
    if showParty and view.partyPanelLowered ~= true then
      paint = panelLabelNode(panelLabel, 0, 0)
    end
    ordinary[#ordinary + 1] =
      commandControl("party_panel_label", hitRect(panelLabel.hit), panelLabel.target, paint, "partyLabel")
  end
  if not editorOpen then
    -- A pick-one view that pages its party panel like a box keeps the
    -- browse title and arrows over the open panel (`keepBoxArrows`).
    local trayClosed = type(view.tray) == "string" and (view.tray == "closed" or view.keepBoxArrows == true)
    local browseVisible = view.carry == nil
      and view.menu == nil
      and view.boxTray == nil
      and trayClosed
      and view.transferSide == nil
    if browseVisible then
      ordinary[#ordinary + 1] =
        commandControl("box_title", PcStorageGeometry.BOX_TITLE_RECT, { type = "box_title" }, nil, "wallpaper")
      if view.message == nil then
        ordinary[#ordinary + 1] =
          commandControl("box_prev", PcStorageGeometry.BOX_ARROW_RECTS.left, { type = "box_prev" }, nil, "boxArrows")
        ordinary[#ordinary + 1] =
          commandControl("box_next", PcStorageGeometry.BOX_ARROW_RECTS.right, { type = "box_next" }, nil, "boxArrows")
      end
    end
  end
  children[#children + 1] = MenuSurface.group({ inputAbove = true, children = ordinary })

  if markingsOpen then
    local editorControls = {}
    for bit = 0, 5 do
      editorControls[#editorControls + 1] =
        markingControl(tostring(bit), PcStorageGeometry.markingRect(bit), { kind = "markingChoice", bit = bit })
    end
    editorControls[#editorControls + 1] =
      markingControl("ok", hitRect(assert(PcStorageGrid.node("marking", 6).hit)), { kind = "markingSubmit" })
    editorControls[#editorControls + 1] =
      markingControl("cancel", hitRect(assert(PcStorageGrid.node("marking", 7).hit)), { kind = "markingCancel" })
    children[#children + 1] = MenuSurface.group({ inputAbove = true, children = editorControls })
  end

  -- The party panel owns its overlap above the box grid; box sources
  -- stay declared (disabled) beneath it for held-source identity.
  local partyLayout = partyLayoutName(view)
  local partyNodes = {}
  for slot = 0, 5 do
    partyNodes[#partyNodes + 1] = slotNode(
      prepared,
      view,
      revisions,
      "party",
      slot,
      partyLayout,
      not editorOpen and partyLayout ~= nil,
      frame,
      showParty
    )
  end
  children[#children + 1] = MenuSurface.group({ inputAbove = true, children = partyNodes })

  local boxTouchable = not editorOpen
    and (view.boxTray == nil or (type(view.boxTray) == "table" and view.boxTray.mode == "box"))
    and (view.mode ~= 0 or view.carry ~= nil)
  local boxNodes = {}
  for slot = 0, 29 do
    boxNodes[#boxNodes + 1] =
      slotNode(prepared, view, revisions, "box", slot, boxLayoutName(view), boxTouchable, frame, showParty)
  end
  children[#children + 1] = MenuSurface.group({ children = boxNodes })

  -- Paint-only rest layers with no control of their own.
  local paintOnly = {}
  if prepared.background ~= nil then
    paintOnly[#paintOnly + 1] = MenuSurface.image({
      layer = "background",
      visual = prepared.background,
      at = { x = 0, y = 0 },
    })
  end
  for _, node in ipairs(wallpaperNodes(prepared, view, frame)) do
    paintOnly[#paintOnly + 1] = node
  end
  if prepared.boxPane ~= nil then
    paintOnly[#paintOnly + 1] = MenuSurface.image({
      layer = "boxPane",
      visual = prepared.boxPane,
      at = { x = 0, y = 0 },
    })
  end
  for _, node in ipairs(boxArrowNodes(prepared, view)) do
    paintOnly[#paintOnly + 1] = node
  end
  if showParty then
    local chrome = partyChromeNode(prepared, view, panels)
    if chrome ~= nil then
      paintOnly[#paintOnly + 1] = chrome
    end
  end
  local carried = carriedNode(view, frame)
  if carried ~= nil then
    paintOnly[#paintOnly + 1] = carried
  end
  for _, node in ipairs(heldItemNodes(view, frame)) do
    paintOnly[#paintOnly + 1] = node
  end
  local cursor = cursorNode(view, frame)
  if cursor ~= nil then
    paintOnly[#paintOnly + 1] = cursor
  end
  children[#children + 1] = MenuSurface.group({ children = paintOnly })

  return MenuSurface.group({ children = children })
end

-- The genuine resting workspace plan for one view in every mode:
-- beneath the marking editor it carries that editor's admitted
-- scope (workspace controls disabled); other specialized overlays
-- keep their own controls outside this plan. One admitted token
-- carrying both press admission and settled paint. Composition is pure
-- over the view; the prepared record retains the cursor paint baseline
-- so later samples can replace only the paint-only cursor layers.
---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param revisions { box: integer, party: integer }
---@return MenuSurface.Plan
function PcStorageMenu.planFor(prepared, view, revisions)
  assert(
    type(prepared) == "table" and type(prepared.press) == "table",
    "workspace plans compose from prepared source facts"
  )
  assert(type(view) == "table", "workspace plans compose from a storage view")
  assert(type(revisions) == "table", "workspace plans stamp their source revisions")
  local plan = MenuSurface.build(LAYER_ORDER, composeRest(prepared, view, revisions), {
    commands = prepared.commands,
    customOps = STORAGE_CUSTOM_OPS,
    strictHitRects = true,
  })
  prepared.restCursor = restCursorPaint(view)
  return plan
end

---@param value unknown
---@return string
local function encodeAddress(value)
  if type(value) ~= "table" then
    return "-"
  end
  return tostring(value.kind) .. ":" .. tostring(value.box) .. ":" .. tostring(value.slot)
end

---@param slots table<integer, unknown>?
---@param count integer
---@return string
local function encodeSlots(slots, count)
  local parts = {}
  for slot = 0, count - 1 do
    local mon = type(slots) == "table" and slots[slot + 1] or nil
    if type(mon) == "table" then
      parts[#parts + 1] = tostring(mon.iconKey) .. "|" .. tostring(mon.itemIconKey) .. "|" .. tostring(mon.heldItem)
    else
      parts[#parts + 1] = "-"
    end
  end
  return table.concat(parts, ",")
end

-- A compact fingerprint of every fact the resting composition reads:
-- mode, active box, custody revisions, tray and menu scope, carry and
-- drag existence (never drag coordinates), release address and subject,
-- editor and prompt gates, focus where it selects resting icon paint,
-- the tray cursor node where it selects the wide plate, and the occupied
-- visual identities. Frame ticks, pointer positions and display
-- measurement stay out.
---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param revisions { box: integer, party: integer }
---@return string
function PcStorageMenu.restKey(prepared, view, revisions)
  assert(type(prepared) == "table", "resting keys fingerprint prepared source facts")
  local parts = {
    "mode=" .. tostring(view.mode),
    "box=" .. tostring(view.activeBox),
    "wp=" .. tostring(view.wallpaperId),
    "name=" .. tostring(view.boxName),
    "tray=" .. tostring(view.tray),
    "arrows=" .. tostring(view.keepBoxArrows == true),
    "tside=" .. tostring(view.transferSide),
    "lowered=" .. tostring(view.partyPanelLowered == true),
    "rev=" .. tostring(revisions.box) .. "," .. tostring(revisions.party),
    "slots=" .. encodeSlots(view.boxSlots, 30),
    "party=" .. encodeSlots(view.party, 6),
  }
  local focus = view.focus
  local focusRelevant = (type(view.editor) == "table" and view.editor.kind == "markings") or type(view.menu) == "table"
  if focusRelevant then
    parts[#parts + 1] = "focus="
      .. (type(focus) == "table" and (tostring(focus.domain or focus.kind) .. ":" .. tostring(focus.slot)) or "-")
  else
    parts[#parts + 1] = "focus=-"
  end
  local boxTray = view.boxTray
  local trayCursor = "-"
  if type(boxTray) == "table" and boxTray.mode == "box" then
    local cursor = view.cursor
    local node = type(cursor) == "table" and cursor.node or nil
    if type(cursor) == "table" and cursor.layout == "tray" and type(node) == "number" then
      trayCursor = tostring(node)
    end
  end
  parts[#parts + 1] = "trayCursor=" .. trayCursor
  local menu = view.menu
  if type(menu) == "table" then
    parts[#parts + 1] = "menu="
      .. table.concat(type(menu.actions) == "table" and menu.actions or {}, ",")
      .. "@"
      .. tostring(menu.selected)
      .. ":"
      .. encodeAddress(menu.address)
  else
    parts[#parts + 1] = "menu=-"
  end
  local editor = view.editor
  parts[#parts + 1] = "editor="
    .. (
      type(editor) == "table"
        and (tostring(editor.kind) .. ":" .. tostring(editor.selected) .. ":" .. tostring(editor.mask))
      or "-"
    )
  local message = view.message
  parts[#parts + 1] = "message="
    .. (
      type(message) == "table"
        and (tostring(message.id) .. ":" .. tostring(message.window) .. ":" .. tostring(message.yesNo) .. ":" .. tostring(
          message.subject
        ))
      or "-"
    )
  local carry = view.carry
  if type(carry) == "table" then
    local mon = type(carry.mon) == "table" and carry.mon or {}
    parts[#parts + 1] = "carry="
      .. tostring(carry.kind)
      .. ":"
      .. tostring(carry.action)
      .. ":"
      .. tostring(carry.holding == true)
      .. ":"
      .. encodeAddress(carry.source)
      .. ":"
      .. tostring(mon.iconKey)
      .. "|"
      .. tostring(mon.itemIconKey)
      .. "|"
      .. tostring(mon.heldItem)
  else
    parts[#parts + 1] = "carry=-"
  end
  local drag = view.drag
  if type(drag) == "table" then
    local mon = type(drag.mon) == "table" and drag.mon or {}
    parts[#parts + 1] = "drag="
      .. tostring(drag.kind)
      .. ":"
      .. tostring(drag.action)
      .. ":"
      .. encodeAddress(drag.source)
      .. ":"
      .. tostring(mon.iconKey)
      .. "|"
      .. tostring(mon.itemIconKey)
  else
    parts[#parts + 1] = "drag=-"
  end
  local release = view.release
  parts[#parts + 1] = "release="
    .. (type(release) == "table" and (encodeAddress(release.address) .. ":" .. tostring(release.phase)) or "-")
    .. ":subject="
    .. encodeAddress(view.releaseSubject)
  if type(boxTray) == "table" then
    local encoded = {}
    for column = 1, PcStorageGeometry.TRAY_PAGE_SIZE do
      local entry = type(boxTray.boxes) == "table" and boxTray.boxes[column] or nil
      if type(entry) == "table" then
        local dots = {}
        if type(entry.dots) == "table" then
          local keys = {}
          for key in pairs(entry.dots) do
            keys[#keys + 1] = key
          end
          table.sort(keys)
          for _, key in ipairs(keys) do
            dots[#dots + 1] = tostring(key) .. "=" .. tostring(entry.dots[key])
          end
        end
        encoded[#encoded + 1] = tostring(entry.box)
          .. "|"
          .. tostring(entry.name)
          .. "|"
          .. tostring(entry.count)
          .. "|"
          .. tostring(entry.wallpaperId)
          .. "|"
          .. tostring(entry.active == true)
          .. "|"
          .. table.concat(dots, ";")
      else
        encoded[#encoded + 1] = "-"
      end
    end
    parts[#parts + 1] = "boxtray="
      .. tostring(boxTray.mode)
      .. ":"
      .. tostring(boxTray.trayBox)
      .. ":"
      .. tostring(boxTray.changeBox == true)
      .. ":"
      .. table.concat(encoded, ",")
  else
    parts[#parts + 1] = "boxtray=-"
  end
  local unlocks = type(view.wallpaperUnlocks) == "table" and view.wallpaperUnlocks or {}
  local bits = {}
  for index = 1, 32 do
    bits[#bits + 1] = unlocks[index] == true and "1" or "0"
  end
  parts[#parts + 1] = "unlocks=" .. table.concat(bits)
  return table.concat(parts, "\0")
end

---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@param replaced table<string, boolean>
---@return MenuSurface.Node
local function composePaintOnly(prepared, view, frame, replaced)
  local rest = PcStorageAnimation.restFrame(view)
  local restPanels = assert(rest.panels, "the resting sample carries its panels")
  local panels = frame.panels or restPanels
  local showParty = showPartyFor(view, panels, restPanels)
  local side = sideFor(view, frame)
  local children = {}

  -- An intentionally empty replacement needs no group: membership in
  -- `replaced` already selects this plan for the layer, and emitting
  -- nothing from it hides the resting paint.
  local function addGroup(nodes)
    if #nodes > 0 then
      children[#children + 1] = MenuSurface.group({ children = nodes })
    end
  end

  if replaced.wallpaper then
    addGroup(wallpaperNodes(prepared, view, frame))
  end
  if replaced.boxIcons then
    local nodes = {}
    if frame.scrolling ~= true then
      for slot = 0, 29 do
        local paint = slotPaintNode(view, "box", slot, frame, showParty)
        if paint ~= nil then
          nodes[#nodes + 1] = paint
        end
      end
    end
    addGroup(nodes)
  end
  if replaced.partyPanel then
    local nodes = {}
    if showParty then
      local chrome = partyChromeNode(prepared, view, panels)
      if chrome ~= nil then
        nodes[#nodes + 1] = chrome
      end
    end
    addGroup(nodes)
  end
  if replaced.tray then
    local nodes = {}
    local strip = trayStripNode(prepared, view, panels)
    if strip ~= nil then
      nodes[#nodes + 1] = strip
    end
    local tray = view.boxTray
    if type(tray) == "table" then
      local deposit = tray.mode == "deposit"
      local unfold = panels.trayUnfold or 6
      local contentY = deposit and 0 or (panels.trayY or 0)
      if not (deposit and unfold < 6) then
        for column = 0, PcStorageGeometry.TRAY_PAGE_SIZE - 1 do
          local node = thumbnailNode(prepared, view, column, deposit, contentY)
          if node ~= nil then
            nodes[#nodes + 1] = node
          end
        end
      end
      for _, node in ipairs(traySuffixNodes(prepared, view, panels)) do
        nodes[#nodes + 1] = node
      end
    end
    addGroup(nodes)
  end
  if replaced.movingIcons then
    addGroup(movingNodes(frame))
  end
  if replaced.partyIcons then
    local nodes = {}
    if showParty then
      for slot = 0, 5 do
        local paint = slotPaintNode(view, "party", slot, frame, showParty)
        if paint ~= nil then
          nodes[#nodes + 1] = paint
        end
      end
    end
    if #nodes > 0 then
      local origin = PcStorageGeometry.PARTY_TRAY_ORIGINS[side]
      children[#children + 1] = MenuSurface.group({
        offset = { x = (panels.partyX or origin.x) - origin.x, y = (panels.partyY or origin.y) - origin.y },
        children = nodes,
      })
    else
      addGroup(nodes)
    end
  end
  if replaced.partyLabel then
    local nodes = {}
    local label = PcStorageGeometry.partyPanelLabel(view)
    if label ~= nil and showParty and view.partyPanelLowered ~= true then
      local origin = PcStorageGeometry.PARTY_TRAY_ORIGINS[side]
      nodes[#nodes + 1] =
        panelLabelNode(label, (panels.partyX or origin.x) - origin.x, (panels.partyY or origin.y) - origin.y)
    end
    addGroup(nodes)
  end
  if replaced.dragPreview then
    addGroup(dragNodes(view))
  end
  if replaced.actionRows then
    local nodes = {}
    if type(view.menu) == "table" and type(view.menu.actions) == "table" then
      if view.menu.address == nil then
        nodes[#nodes + 1] = boxMenuTitleNode(panels)
      end
      for index, action in ipairs(view.menu.actions) do
        nodes[#nodes + 1] = actionRowNode(view, panels, index, action)
      end
    end
    addGroup(nodes)
  end
  if replaced.bottomButtons then
    local nodes = {}
    for _, button in ipairs(PcStorageGeometry.bottomButtons(view)) do
      nodes[#nodes + 1] = bottomButtonNode(view, panels, button)
    end
    addGroup(nodes)
  end
  if replaced.carried then
    local node = carriedNode(view, frame)
    addGroup(node ~= nil and { node } or {})
  end
  if replaced.heldItem then
    addGroup(heldItemNodes(view, frame))
  end
  if replaced.cursor then
    local node = cursorNode(view, frame)
    addGroup(node ~= nil and { node } or {})
  end
  return MenuSurface.group({ children = children })
end

---@param a PcStorageAnimation.Frame
---@param b PcStorageAnimation.Frame
---@return boolean
local function wallpaperDiffers(a, b)
  local aw, bw = a.wallpaper, b.wallpaper
  if type(aw) ~= "table" or type(bw) ~= "table" then
    return aw ~= bw
  end
  if #aw ~= #bw then
    return true
  end
  for index, layer in ipairs(aw) do
    local other = bw[index]
    if type(layer) ~= "table" or type(other) ~= "table" or layer.id ~= other.id or layer.x ~= other.x then
      return true
    end
  end
  return false
end

---@param slots table<integer, unknown>?
---@return boolean
local function hasEntries(slots)
  if type(slots) ~= "table" then
    return false
  end
  for _ in pairs(slots) do
    return true
  end
  return false
end

---@param restCursor PcStorageMenu.CursorPaint
---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return boolean
local function cursorPaintMatchesBaseline(restCursor, view, frame)
  local present = type(view.cursor) == "table"
  if present ~= restCursor.present then
    return false
  end
  local x, y = frameCursorCoords(frame)
  if x ~= restCursor.x or y ~= restCursor.y then
    return false
  end
  if present and (frame.cursorPose or view.cursor.pose) ~= restCursor.pose then
    return false
  end
  if type(frame.carryDrop) == "number" and frame.carryDrop ~= 0 then
    return false
  end
  if type(frame.heldItemScale) == "number" and frame.heldItemScale ~= 1 then
    return false
  end
  if frame.heldItemShrink ~= nil then
    return false
  end
  return true
end

-- Builds at most one transient paint-only plan for a sampled frame:
-- the replacement layers are chosen from the frame facts that differ
-- from the last resting plan sample (an intentionally empty replacement
-- hides the resting paint), and every node is paint, never input.
-- Paint-only cursor, carried and held-item layers compare against the
-- cursor baseline the resting plan baked, so a plan reused across
-- cursor movement still paints them at the latest frame's position.
-- Returns nil when the sample matches the resting paint.
---@param prepared PcStorageMenu.Prepared
---@param view table<string, unknown>
---@param frame PcStorageAnimation.Frame
---@return { plan: MenuSurface.Plan, replaced: table<string, boolean> }?
function PcStorageMenu.paintFrame(prepared, view, frame)
  assert(type(prepared) == "table", "sampled paint composes from prepared source facts")
  assert(type(view) == "table" and type(frame) == "table", "sampled paint needs one view and one frame sample")
  local rest = PcStorageAnimation.restFrame(view)
  local restPanels = assert(rest.panels, "the resting sample carries its panels")
  local panels = frame.panels or restPanels
  local replaced = {}

  if wallpaperDiffers(frame, rest) then
    replaced.wallpaper = true
  end
  local icons = frame.icons
  local boxOverride = frame.scrolling == true or (type(icons) == "table" and hasEntries(icons.box))
  local partyOverride = type(icons) == "table" and hasEntries(icons.party)
  local releaseBox, releaseParty = false, false
  if type(frame.release) == "table" then
    for _, entry in ipairs(frame.release) do
      if type(entry) == "table" then
        if entry.domain == "party" then
          releaseParty = true
        else
          releaseBox = true
        end
      end
    end
  end
  if boxOverride or releaseBox then
    replaced.boxIcons = true
  end
  if partyOverride or releaseParty then
    replaced.partyIcons = true
  end
  if boxOverride or partyOverride or releaseBox or releaseParty or frame.item ~= nil then
    replaced.movingIcons = true
  end
  if partyPaintDiffers(view, panels, restPanels) then
    replaced.partyPanel = true
    replaced.partyIcons = true
    replaced.partyLabel = true
  end
  if panels.trayY ~= restPanels.trayY or panels.trayUnfold ~= restPanels.trayUnfold then
    replaced.tray = true
    if type(view.boxTray) == "table" and view.boxTray.mode == "box" then
      replaced.bottomButtons = true
    end
  end
  if panels.menuX ~= restPanels.menuX or panels.titleX ~= restPanels.titleX then
    replaced.actionRows = true
  end
  if panels.buttonsY ~= restPanels.buttonsY then
    replaced.bottomButtons = true
  end
  if type(view.drag) == "table" then
    replaced.dragPreview = true
  end
  local restCursor = prepared.restCursor or restCursorPaint(view)
  if not cursorPaintMatchesBaseline(restCursor, view, frame) then
    local bakedCursor = bakedCursorProps(view, restCursor)
    local sampledCursor = sampledCursorProps(view, frame)
    if not samePaintFields(bakedCursor, sampledCursor) then
      replaced.cursor = true
    end
    local bakedCarried = carriedPropsFor(view, restCursor.x, restCursor.y, nil)
    local sampledCarried = sampledCarriedProps(view, frame)
    if not samePaintFields(bakedCarried, sampledCarried) then
      replaced.carried = true
    end
    local bakedHeld = heldItemPropsFor(view, restCursor.x, restCursor.y, nil, nil, nil)
    local sampledHeld = heldItemProps(view, frame)
    if not samePaintList(bakedHeld, sampledHeld) then
      replaced.heldItem = true
    end
  end

  local any = false
  for _ in pairs(replaced) do
    any = true
    break
  end
  if not any then
    return nil
  end
  local plan = MenuSurface.buildPaintOnly(LAYER_ORDER, composePaintOnly(prepared, view, frame, replaced), {
    customOps = STORAGE_CUSTOM_OPS,
  })
  return { plan = plan, replaced = replaced }
end

return PcStorageMenu
