-- PC Storage Move-mode slice over the shared typed menu surface: the
-- box grid and party panel as one component tree (box group; party group
-- with explicit input precedence above the box and its own clip). The
-- admitted plan owns press admission for the slice; custody destination
-- resolution stays with PcStorageGeometry (`destinationAt` below, the
-- resolver injected into MenuInteraction) rather than a second copy of
-- the drop geometry in the plan, and the retail PcStorageGrid remains
-- the sole stateful navigation authority -- no focus mirror is kept
-- here. Animated paint (closing/transfer/scroll icon motion) likewise
-- stays with PcStorageRenderer's specialized loops, which own the
-- animation displacement the static plan cannot express. Domain custody
-- (what may move where, and when it commits) stays with
-- StorageScreenState. Other modes, editors, trays, and sub-applications
-- keep their existing paths.

local MenuSurface = require("libs.ui.src.MenuSurface")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PcStorageGrid = require("libs.hgss.src.ui.PcStorageGrid")

---@class PcStorageMenu
local PcStorageMenu = {}

-- One custody slot component: structural id ("box:12"/"party:3"),
-- identity validity stamp (domain revision + occupant identity, so a
-- held drag whose source occupant changed is stale at release), press
-- rect (source grid hit box when the layout carries the node, visual
-- rect otherwise), drag gesture only on occupied cells. Drop admission
-- is not duplicated here: the custody resolver reads PcStorageGeometry.
---@class PcStorageMenu.SlotProps
---@field domain "box"|"party"
---@field slot integer
---@field identity string
---@field box integer?
---@field occupied boolean
---@field pressRect MenuSurface.Rect
---@field visualRect MenuSurface.Rect
---@field layer string
---@field touchable boolean

---@param props PcStorageMenu.SlotProps
---@return MenuSurface.Node
local function StorageSlot(props)
  ---@type table<string, unknown>
  local action = { kind = "slot", domain = props.domain, slot = props.slot, occupied = props.occupied }
  if props.domain == "box" then
    action.box = props.box
  end
  return MenuSurface.control({
    id = props.domain .. ":" .. props.slot,
    identity = props.identity,
    layer = props.layer,
    rect = props.visualRect,
    hitRect = props.pressRect,
    touchable = props.touchable,
    focusable = true,
    gesture = props.occupied and "drag" or nil,
    action = action,
  })
end

-- Press-rect lookup from a grid layout (source touch rects), falling back
-- to the visual rect for domains the layout does not carry as focus
-- nodes (box cells while the moveParty panel owns the grid).
---@param layoutName string
---@param domain "box"|"party"
---@param slot integer
---@param visualRect MenuSurface.Rect
---@return MenuSurface.Rect
local function pressRect(layoutName, domain, slot, visualRect)
  for _, node in ipairs(PcStorageGrid.layout(layoutName)) do
    if node.kind == domain and node.index == slot then
      local hit = node.hit
      return { x = hit.x, y = hit.y, width = hit.width, height = hit.height }
    end
  end
  return visualRect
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

-- The admitted Move-mode plan for one published view, or nil outside the
-- slice (non-Move modes, editors, the box tray strip, child apps). The
-- screen publishes it directly: replacement swaps the plan while the
-- interaction validates a held drag by source identity at the next
-- edge, so panel transitions keep the drag and occupant/box changes
-- cancel it. Navigation focus does not ride this plan; the retail grid
-- is the sole navigation authority.
---@param view table<string, unknown>
---@param revisions { box: integer, party: integer }
---@return MenuSurface.Plan?
function PcStorageMenu.planFor(view, revisions)
  if view.mode ~= 2 or view.editor ~= nil or view.boxTray ~= nil then
    return nil
  end
  local tray = view.tray
  local boxLayout = PcStorageGrid.browseLayout(2, tray ~= "closed")
  local boxSlots = {}
  local viewBoxSlots = assert(view.boxSlots, "storage views carry their box slots") --[[@as table<integer, unknown>]]
  for slot = 0, 29 do
    local mon = viewBoxSlots[slot + 1] --[[@as table<string, unknown>?]]
    local occupied = type(mon) == "table"
    local occupantStamp = "empty"
    if type(mon) == "table" then
      occupantStamp = tostring(mon.iconKey)
    end
    local visual = PcStorageGeometry.boxSlotRect(slot)
    boxSlots[#boxSlots + 1] = StorageSlot({
      domain = "box",
      slot = slot,
      identity = "box:" .. revisions.box .. ":" .. slot .. ":" .. occupantStamp,
      box = view.activeBox,
      occupied = occupied,
      pressRect = pressRect(boxLayout, "box", slot, visual),
      visualRect = visual,
      layer = "boxIcons",
      touchable = tray == "closed",
    })
  end
  local children = {
    MenuSurface.group({
      clip = { x = 8, y = 40, width = 152, height = 120 },
      children = boxSlots,
    }),
  }
  if tray == "left" or tray == "right" then
    local partyLayout = tray == "right" and "tray" or "moveParty"
    local partySlots = {}
    local viewParty = assert(view.party, "storage views carry their party") --[[@as table<integer, unknown>]]
    for slot = 0, 5 do
      local mon = viewParty[slot + 1] --[[@as table<string, unknown>?]]
      local occupied = type(mon) == "table"
      local occupantStamp = "empty"
      if type(mon) == "table" then
        occupantStamp = tostring(mon.iconKey)
      end
      local visual = PcStorageGeometry.partySlotRect(slot, tray)
      partySlots[#partySlots + 1] = StorageSlot({
        domain = "party",
        slot = slot,
        identity = "party:" .. revisions.party .. ":" .. slot .. ":" .. occupantStamp,
        occupied = occupied,
        pressRect = pressRect(partyLayout, "party", slot, visual),
        visualRect = visual,
        layer = "partyIcons",
        touchable = true,
      })
    end
    local origin = PcStorageGeometry.PARTY_TRAY_ORIGINS[tray]
    children[#children + 1] = MenuSurface.group({
      inputAbove = true,
      clip = { x = origin.x, y = origin.y, width = 88, height = 144 },
      children = partySlots,
    })
  end
  return MenuSurface.build({ "boxIcons", "partyIcons" }, MenuSurface.group({ children = children }))
end

return PcStorageMenu
