-- Canonical logical geometry for the field bag: the generated tab, slot,
-- cancel, and fallback rectangles with one logical hit test. Host
-- composition (which panes exist, where they sit, how they scale) belongs
-- to the leaf interface through the shared presentation contracts; this
-- module never sees topology or host dimensions. The interaction pane is
-- always 256x192 logical units. Pure module: no love, no I/O.

local BagSave = require("libs.hgss.src.save.BagSave")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")

---@class BagLayout
local BagLayout = {}

BagLayout.PANE_WIDTH = 256
BagLayout.PANE_HEIGHT = 192

---@param value unknown
---@param what string
local function checkRect(value, what)
  assert(type(value) == "table", what .. " must be a rectangle")
  for _, axis in ipairs({ "x", "y", "width", "height" }) do
    assert(type(value[axis]) == "number", what .. "." .. axis .. " must be a number")
  end
end

-- The canonical interactive geometry the hit test maps through. The full
-- manifest is validated once by the application state; the layout needs
-- only the tab, slot, cancel, and fallback rectangles it retains here.
---@param manifest table<string, unknown>
---@return table<string, unknown>
local function checkManifest(manifest)
  assert(type(manifest) == "table", "bag layout requires the validated bag manifest")
  local interactive = assert(manifest.interactive, "the bag manifest must carry its interactive pane")
  assert(type(interactive) == "table", "the bag manifest must carry its interactive pane")
  local tabs =
    assert(interactive.pocketTabs and interactive.pocketTabs.rects, "the manifest must carry eight tab rectangles")
  assert(#tabs == 8, "the manifest must carry eight tab rectangles")
  local slots =
    assert(interactive.itemSlots and interactive.itemSlots.slots, "the manifest must carry six slot records")
  assert(#slots == 6, "the manifest must carry six slot records")
  for _, slot in ipairs(slots) do
    checkRect(assert(slot.rect, "every slot needs its rectangle"), "slot")
  end
  checkRect(assert(interactive.cancel.rect, "the manifest must carry its cancel control rectangle"), "cancel")
  local pageArrows = assert(interactive.pageArrows, "the manifest must carry its page arrows")
  checkRect(assert(pageArrows.previous.hitRect, "the previous page arrow needs its hit rect"), "previous page arrow")
  checkRect(assert(pageArrows.next.hitRect, "the next page arrow needs its hit rect"), "next page arrow")
  local fallback = assert(
    interactive.overlays and interactive.overlays.descriptionFallback,
    "the manifest must carry its description fallback"
  )
  checkRect(assert(fallback.frame, "the fallback needs its frame"), "description fallback")
  checkRect(assert(fallback.textRect, "the fallback needs its text rectangle"), "description fallback text")
  return interactive --[[@as table<string, unknown>]]
end

---@param state table<string, unknown>?
---@return boolean
local function overlayOpen(state)
  if type(state) ~= "table" or state.state ~= "description_overlay" then
    return false
  end
  return true
end

-- The generated action-menu button rectangles. The validated manifest
-- always carries the four compiled buttons; layout treats them as strict
-- geometry rather than an optional affordance.
---@param interactive table<string, unknown>
---@return table<integer, table<string, unknown>>
local function getActionSlots(interactive)
  local overlays = assert(interactive.overlays, "the manifest must carry its overlay geometry")
  assert(type(overlays) == "table", "the manifest must carry its overlay geometry")
  local menu = assert(overlays.actionMenu, "the manifest must carry its action button geometry")
  assert(type(menu) == "table", "the manifest must carry its action button geometry")
  local slots = assert(menu.slots, "the manifest must carry its four action slots")
  assert(type(slots) == "table" and #slots == 4, "the manifest must carry its four action slots")
  for _, slot in ipairs(slots) do
    checkRect(assert(slot.hitRect, "action slots carry hit rectangles"), "action slot hit")
  end
  return slots
end

---@param interactive table<string, unknown>
---@return table<integer, table<string, unknown>>, integer, table<string, number>, table<string, number>
local function quantityControls(interactive)
  local quantity = assert(interactive.overlays.quantity, "the manifest must carry quantity geometry")
  local controls = assert(quantity.controls, "the manifest must carry six quantity controls")
  assert(type(controls) == "table" and #controls == 6, "the manifest must carry six quantity controls")
  for _, control in ipairs(controls) do
    checkRect(assert(control.hitRect, "quantity controls carry hit rectangles"), "quantity control hit")
    assert(
      control.delta == -100
        or control.delta == -10
        or control.delta == -1
        or control.delta == 1
        or control.delta == 10
        or control.delta == 100,
      "quantity controls carry source deltas"
    )
    assert(control.role == "increment" or control.role == "decrement", "quantity controls carry source roles")
  end
  checkRect(assert(quantity.cancelHitRect, "quantity carries its cancel hit rectangle"), "quantity cancel")
  local confirm = assert(quantity.confirm, "quantity carries its confirm control")
  checkRect(assert(confirm.hitRect, "quantity confirm carries its hit rectangle"), "quantity confirm")
  return controls, assert(quantity.pressTicks, "quantity carries press ticks"), quantity.cancelHitRect, confirm.hitRect
end

---@param visibleSlots table<integer, BagLayout.VisibleSlot>?
---@param index integer
---@return boolean
local function cellOccupied(visibleSlots, index)
  if type(visibleSlots) ~= "table" then
    return true
  end
  local cell = visibleSlots[index]
  return cell ~= nil and cell.empty ~= true
end

---@class BagLayout.VisibleSlot
---@field empty boolean?

---@class BagLayout.ControllerState
---@field state string?
---@field visibleSlots table<integer, BagLayout.VisibleSlot>?
---@field quantityMax integer?
---@field singlePocket string?

---@class BagLayout.Hit
---@field kind "description"|"pocket"|"item"|"cancel"|"action"|"quantity_delta"|"confirm"|"page_previous"|"page_next"
---@field pocket string?
---@field visibleIndex integer?
---@field actionNode integer?
---@field quantityControlIndex integer?
---@field delta integer?

-- Admits one tap against a presented quantity control row: the row's
-- controls in source order, then its confirm and cancel targets. Toss and
-- sale share this admission with distinct control rows; only the sale row
-- gates its ten-step controls on the presented stack maximum. Anything
-- outside the row admits nothing, keeping quantity states closed over the
-- browsing targets underneath.
---@param controls table<integer, table<string, unknown>>
---@param quantityMax integer?
---@param gateTens boolean
---@param confirmRect LayoutGeometry.Rect
---@param cancelRect LayoutGeometry.Rect
---@param logicalX number
---@param logicalY number
---@return BagLayout.Hit?
local function hitQuantityControls(controls, quantityMax, gateTens, confirmRect, cancelRect, logicalX, logicalY)
  for index, control in ipairs(controls) do
    local tensDisabled = gateTens
      and (control.delta == 10 or control.delta == -10)
      and (type(quantityMax) ~= "number" or quantityMax < 10)
    if not tensDisabled and LayoutGeometry.containsPoint(control.hitRect, logicalX, logicalY) then
      return { kind = "quantity_delta", quantityControlIndex = index - 1, delta = control.delta }
    end
  end
  if LayoutGeometry.containsPoint(confirmRect, logicalX, logicalY) then
    return { kind = "confirm" }
  end
  if LayoutGeometry.containsPoint(cancelRect, logicalX, logicalY) then
    return { kind = "cancel" }
  end
  return nil
end

---@class BagLayout.Spec
---@field manifest table<string, unknown> the validated bag manifest carrying canonical interactive geometry
---@field heroVisible boolean true when the hero pane is composed beside the interaction pane

---@class BagLayoutResolved
---@field heroVisible boolean the leaf capability selecting the hero pane and its compact fallbacks
---@field descriptionFallback LayoutGeometry.Rect? canonical overlay frame (lower-only compositions only)
---@field descriptionTextRect LayoutGeometry.Rect? generated fallback text rectangle (lower-only compositions only)
---@field hitTest fun(logicalX: number, logicalY: number, controllerState: BagLayout.ControllerState?): BagLayout.Hit?

---@param spec BagLayout.Spec
---@return BagLayoutResolved
function BagLayout.resolve(spec)
  assert(type(spec) == "table", "bag layout requires a specification")
  local interactive = checkManifest(assert(spec.manifest, "bag layout requires the bag manifest"))
  local heroVisible = spec.heroVisible
  assert(type(heroVisible) == "boolean", "bag layout requires its hero visibility")

  local tabs = interactive.pocketTabs.rects
  local slots = interactive.itemSlots.slots
  local cancelRect = interactive.cancel.rect
  local fallback = interactive.overlays.descriptionFallback
  local fallbackFrame = fallback.frame
  local fallbackTextRect = fallback.textRect
  local actionSlotRecords
  local quantity
  local quantityPressTicks = interactive.overlays.quantity and interactive.overlays.quantity.pressTicks
  local quantityCancelRect
  local quantityConfirmRect

  ---@param logicalX number
  ---@param logicalY number
  ---@param controllerState BagLayout.ControllerState?
  ---@return BagLayout.Hit?
  local function hitTest(logicalX, logicalY, controllerState)
    assert(
      type(logicalX) == "number" and logicalX == logicalX and type(logicalY) == "number" and logicalY == logicalY,
      "bag hit testing needs finite logical coordinates"
    )
    if overlayOpen(controllerState) then
      if
        logicalX >= fallbackFrame.x
        and logicalX < fallbackFrame.x + fallbackFrame.width
        and logicalY >= fallbackFrame.y
        and logicalY < fallbackFrame.y + fallbackFrame.height
      then
        return { kind = "description" }
      end
    end
    -- The open action menu layers its buttons over the lower pane: a tap
    -- on a button carries the zero-based button position and the
    -- controller resolves it against the offered actions. Nested states
    -- reuse the same generated rectangles as responsive controls before
    -- normal browsing targets; toss states own input modally while move
    -- keeps its item cells alongside the explicit confirm.
    local buttonState = nil
    if type(controllerState) == "table" and type(controllerState.state) == "string" then
      buttonState = controllerState.state
    end
    if buttonState == "action_menu" then
      actionSlotRecords = actionSlotRecords or getActionSlots(interactive)
      for index, slot in ipairs(actionSlotRecords) do
        if LayoutGeometry.containsPoint(slot.hitRect, logicalX, logicalY) then
          return { kind = "action", actionNode = index - 1 }
        end
      end
    elseif buttonState == "toss_quantity" then
      if quantity == nil then
        quantity, quantityPressTicks, quantityCancelRect, quantityConfirmRect = quantityControls(interactive)
      end
      return hitQuantityControls(quantity, nil, false, quantityConfirmRect, quantityCancelRect, logicalX, logicalY)
    elseif buttonState == "sale_quantity" then
      local sale = assert(interactive.sale, "the sale state carries its presentation")
      local saleControls = assert(sale.controls, "sale has four quantity controls")
      local quantityMax = type(controllerState) == "table" and controllerState.quantityMax or nil
      return hitQuantityControls(
        saleControls,
        quantityMax,
        true,
        sale.confirm.hitRect,
        sale.cancel.hitRect,
        logicalX,
        logicalY
      )
    elseif
      buttonState == "sale_offer"
      or buttonState == "sale_result"
      or buttonState == "sale_refusal"
      or buttonState == "sale_ack"
    then
      return nil
    elseif buttonState == "toss_confirm" or buttonState == "toss_ack" then
      -- The modal Yes/No prompt owns toss confirmation input through its
      -- own source geometry, so neither modal state exposes a Bag-owned
      -- target or falls through to the browsing controls underneath.
      return nil
    elseif buttonState == "move_select" then
      actionSlotRecords = actionSlotRecords or getActionSlots(interactive)
      -- The page arrows own their retail touch rects inside the confirm
      -- button's wider tap zone; the rest of that zone still confirms.
      local movePageArrows = assert(interactive.pageArrows, "the manifest must carry its page arrows")
      if LayoutGeometry.containsPoint(movePageArrows.previous.hitRect, logicalX, logicalY) then
        return { kind = "page_previous" }
      end
      if LayoutGeometry.containsPoint(movePageArrows.next.hitRect, logicalX, logicalY) then
        return { kind = "page_next" }
      end
      if LayoutGeometry.containsPoint(actionSlotRecords[3].hitRect, logicalX, logicalY) then
        return { kind = "confirm" }
      end
      for index, slot in ipairs(slots) do
        if LayoutGeometry.containsPoint(slot.rect, logicalX, logicalY) then
          if cellOccupied(controllerState and controllerState.visibleSlots, index) then
            return { kind = "item", visibleIndex = index - 1 }
          end
          return nil
        end
      end
      if LayoutGeometry.containsPoint(cancelRect, logicalX, logicalY) then
        return { kind = "cancel" }
      end
      return nil
    end
    local pageArrows = assert(interactive.pageArrows, "the manifest must carry its page arrows")
    if LayoutGeometry.containsPoint(pageArrows.previous.hitRect, logicalX, logicalY) then
      return { kind = "page_previous" }
    end
    if LayoutGeometry.containsPoint(pageArrows.next.hitRect, logicalX, logicalY) then
      return { kind = "page_next" }
    end
    local singlePocket = type(controllerState) == "table" and controllerState.singlePocket or nil
    for index, tab in ipairs(tabs) do
      local pocket = BagSave.POCKET_ORDER[index]
      if (singlePocket == nil or pocket == singlePocket) and LayoutGeometry.containsPoint(tab, logicalX, logicalY) then
        return { kind = "pocket", pocket = pocket }
      end
    end
    -- Plain browsing exposes every visible cell to the pointer, occupied
    -- or empty, so keyboard and pointer focus stay aligned. Move-target
    -- selection keeps its occupancy gate in its own branch above.
    for index, slot in ipairs(slots) do
      if LayoutGeometry.containsPoint(slot.rect, logicalX, logicalY) then
        return { kind = "item", visibleIndex = index - 1 }
      end
    end
    if LayoutGeometry.containsPoint(cancelRect, logicalX, logicalY) then
      return { kind = "cancel" }
    end
    return nil
  end

  if heroVisible then
    return {
      heroVisible = true,
      descriptionFallback = nil,
      descriptionTextRect = nil,
      hitTest = hitTest,
      quantityPressTicks = quantityPressTicks,
      salePressTicks = interactive.sale and interactive.sale.pressTicks,
    }
  end
  return {
    heroVisible = false,
    descriptionFallback = {
      x = fallbackFrame.x,
      y = fallbackFrame.y,
      width = fallbackFrame.width,
      height = fallbackFrame.height,
    },
    descriptionTextRect = {
      x = fallbackTextRect.x,
      y = fallbackTextRect.y,
      width = fallbackTextRect.width,
      height = fallbackTextRect.height,
    },
    hitTest = hitTest,
    quantityPressTicks = quantityPressTicks,
    salePressTicks = interactive.sale and interactive.sale.pressTicks,
  }
end

return BagLayout
