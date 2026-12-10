-- Lower browse, quantity, and confirmation surfaces resolved from the
-- validated mart manifest plus one controller status snapshot. Fixtures are
-- synthetic normalized records; paint is observed through a recording
-- painter and hits through the resolved plan itself.

local Assert = require("tests.support.Assert")
local MartFixture = require("tests.support.MartFixture")
local MenuSurface = require("libs.ui.src.MenuSurface")

local T = {}

local function martMenuSurfaceModule()
  local ok, mod = pcall(require, "libs.hgss.src.ui.MartMenuSurface")
  Assert.isTrue(ok, "the mart menu surface projection is missing: " .. tostring(mod))
  return mod
end

local function manifest()
  local result = MartFixture.manifest()
  result.text.labels.moneyLabel = "Money"
  result.text.labels.pointsLabel = "Points"
  result.text.labels.cancelLabel = "Cancel"
  result.text.labels.buyLabel = "Buy"
  result.text.labels.ownedLabel = "Owned"
  return result
end

local function tokens(label)
  return { { kind = "glyph", text = label } }
end

local function occupiedEntry(index, geometry)
  return {
    entryKey = "offer-" .. index,
    entryIndex = index,
    displayItemKey = "ITEM-" .. index,
    bindings = { itemName = "Name " .. index, pocketName = "Pocket" },
    priceTokens = tokens("price-" .. index),
    priceVisible = true,
    ownedQuantity = 3,
    maxQuantity = 99,
    iconAnchor = geometry and geometry.iconAnchor or nil,
    focusAnchor = geometry and geometry.focusAnchor or nil,
    labelBox = geometry and geometry.labelBox or nil,
    priceAt = geometry and geometry.priceAt or nil,
  }
end

local function pageEntries(firstIndex, occupiedCount)
  local slotGeometry = manifest().lower.slots
  local entries = {}
  for slot = 1, 6 do
    local entryIndex = firstIndex + slot - 1
    if slot <= occupiedCount then
      entries[slot] = occupiedEntry(entryIndex, slotGeometry[slot])
    else
      entries[slot] = { entryIndex = entryIndex }
    end
  end
  return entries
end

local function browseStatus(options)
  options = options or {}
  local page = options.page or 0
  local entryCount = options.entryCount or 8
  local pageCount = options.pageCount or math.ceil(entryCount / 6)
  local selection = options.selection or 0
  local firstIndex = page * 6 + 1
  local occupied = options.occupied
  if occupied == nil then
    occupied = math.min(6, math.max(0, entryCount - firstIndex + 1))
  end
  local entries = pageEntries(firstIndex, occupied)
  local selected = nil
  if selection >= 0 and selection < 6 then
    local candidate = entries[selection + 1]
    if candidate.entryKey ~= nil then
      selected = candidate
    end
  end
  return {
    open = true,
    state = options.state or "browse",
    lowerMode = "browse",
    page = page,
    pageCount = pageCount,
    selection = selection,
    entries = entries,
    entryCount = entryCount,
    currentEntry = selected,
    description = selected and "Description " .. selected.entryIndex or nil,
    balance = 1000,
    currency = options.currency or "money",
    presentationKind = "items",
    quantity = 1,
    maxQuantity = 99,
    ownedTokens = tokens("owned"),
    totalTokens = tokens("total"),
    balanceTokens = tokens("balance"),
    pageTokens = tokens("page"),
    controlFeedback = options.controlFeedback,
    amountAnimations = options.amountAnimations or {},
    animationFrame = options.animationFrame or 0,
    animationRemaining = 0,
    messageLines = {},
  }
end

local function panelStatus(options)
  options = options or {}
  local currentEntry = occupiedEntry(3)
  return {
    open = true,
    state = options.state or "quantity",
    lowerMode = options.lowerMode or "quantity",
    page = 0,
    pageCount = 1,
    selection = 2,
    entries = pageEntries(1, 6),
    entryCount = 6,
    currentEntry = currentEntry,
    description = "Description 3",
    balance = 1000,
    currency = options.currency or "money",
    presentationKind = "items",
    quantity = options.quantity or 5,
    maxQuantity = options.maxQuantity or 99,
    ownedTokens = tokens("owned"),
    totalTokens = tokens("total"),
    balanceTokens = tokens("balance"),
    pageTokens = tokens("page"),
    controlFeedback = options.controlFeedback,
    amountAnimations = options.amountAnimations or {},
    animationFrame = 0,
    animationRemaining = 0,
    messageLines = {},
  }
end

local function paint(plan)
  local calls = {}
  MenuSurface.draw(plan, {
    fill = function(rect, color)
      calls[#calls + 1] = { kind = "fill", rect = rect, color = color }
    end,
    image = function(visual, anchor)
      calls[#calls + 1] = { kind = "image", visual = visual, anchor = anchor }
    end,
    text = function(value, box, role)
      calls[#calls + 1] = { kind = "text", value = value, box = box, role = role }
    end,
  })
  return calls
end

local SLOT_CENTERS = {
  { 64, 53 },
  { 192, 53 },
  { 64, 96 },
  { 192, 96 },
  { 64, 136 },
  { 192, 136 },
}

local function findOp(calls, predicate)
  for index, call in ipairs(calls) do
    if predicate(call) then
      return index, call
    end
  end
  return 0, nil
end

local function isImage(visual)
  return function(call)
    return call.kind == "image" and call.visual == visual
  end
end

local function isText(value)
  return function(call)
    return call.kind == "text" and call.value == value
  end
end

function T.browse_plan_paints_and_hits_from_one_snapshot()
  local MartMenuSurface = martMenuSurfaceModule()
  local manifested = manifest()
  local status = browseStatus({ selection = 2 })
  local plan = MartMenuSurface.resolve(manifested, status)

  for slot = 0, 5 do
    local id = "slot:" .. slot
    Assert.notNil(plan.controls[id], id .. " is part of the browse surface")
    Assert.isTrue(plan.controls[id].visible)
    Assert.isTrue(plan.controls[id].touchable, id .. " stays touchable on the browse page")
    Assert.equal(
      MenuSurface.hitTest(plan, SLOT_CENTERS[slot + 1][1], SLOT_CENTERS[slot + 1][2]),
      id,
      id .. " hit region comes from the manifest slot geometry"
    )
  end
  Assert.equal(MenuSurface.hitTest(plan, 60, 180), "pageNext")
  Assert.equal(MenuSurface.hitTest(plan, 224, 180), "browseCancel")
  Assert.isNil(MenuSurface.hitTest(plan, 20, 180), "the previous-page region is inert on the first page")
  Assert.isFalse(plan.controls.pagePrevious.visible, "no previous-page affordance paints on the first page")
  Assert.isFalse(plan.controls.pagePrevious.touchable)

  for id, control in pairs(plan.controls) do
    Assert.isFalse(control.focusable, id .. " is not a generic focus node; keyboard routing stays source-owned")
  end
  Assert.isNil(next(plan.graph), "the mart keyboard topology is not fabricated as a focus graph")
  Assert.notNil(plan.controls.backdrop)
  Assert.isFalse(plan.controls.backdrop.touchable, "the backdrop never hits")
  Assert.isNil(MenuSurface.hitTest(plan, 8, 8), "decorative background art is not a hit target")

  local calls = paint(plan)
  local backgroundAt, background = findOp(calls, isImage(manifested.lower.backgrounds.browse[6]))
  Assert.equal(backgroundAt, 1, "the count-specific browse background paints first")
  Assert.deepEqual(background.anchor, { x = 0, y = 0 })

  local pageNextAt, pageNext = findOp(calls, isImage(manifested.controls["next.normal"].normal))
  Assert.isTrue(pageNextAt > backgroundAt, "page controls paint after the background")
  Assert.deepEqual(pageNext.anchor, manifested.lower.pageNext.anchor)
  local cancelAt = findOp(calls, isImage(manifested.controls["cancel.normal"].normal))
  Assert.isTrue(cancelAt > pageNextAt, "browse cancel paints with the browse controls")

  local focusAt, focus = findOp(calls, isImage(manifested.lower.focus.item))
  Assert.isTrue(focusAt > cancelAt, "focus art paints after the controls")
  Assert.deepEqual(focus.anchor, manifested.lower.slots[3].focusAnchor, "focus art follows the selected slot")

  local iconAt, icon = findOp(calls, function(call)
    return call.kind == "image" and type(call.visual) == "table" and call.visual.kind == "item-icon"
  end)
  Assert.isTrue(iconAt > focusAt, "entry icons paint after focus art")
  Assert.deepEqual(
    icon.visual,
    { kind = "item-icon", key = "ITEM-1" },
    "the painter receives only the feature-local item icon payload"
  )
  Assert.isNil(icon.visual.image, "the generic core never sees a provider image path")
  Assert.deepEqual(icon.anchor, manifested.lower.slots[1].iconAnchor)

  local labelAt, label = findOp(calls, isText("Name 1"))
  Assert.isTrue(labelAt > iconAt, "slot labels paint with their entry icon")
  Assert.equal(label.role, "stock")
  Assert.equal(label.box.x, manifested.lower.slots[1].labelBox.x)
  Assert.equal(label.box.y, manifested.lower.slots[1].labelBox.y)

  local priceAt, price = findOp(calls, isText(status.entries[1].priceTokens))
  Assert.isTrue(priceAt > labelAt, "the price tokens paint after their label")
  Assert.equal(price.role, "stock")
  Assert.equal(price.box.x, manifested.lower.slots[1].priceAt.x, "prices keep their source anchor")
  Assert.equal(price.box.y, manifested.lower.slots[1].priceAt.y)

  local lastIconAt = 0
  for index, call in ipairs(calls) do
    if call.kind == "image" and type(call.visual) == "table" and call.visual.kind == "item-icon" then
      lastIconAt = index
    end
  end
  local cancelLabelAt = findOp(calls, isText("Cancel"))
  Assert.isTrue(cancelLabelAt > lastIconAt, "footer labels paint after the entry art")
  local pageAt = findOp(calls, isText(status.pageTokens))
  Assert.isTrue(pageAt > cancelLabelAt, "the page readout paints in the footer")
  local balanceLabelAt = findOp(calls, isText("Money"))
  Assert.isTrue(balanceLabelAt > pageAt, "the balance label paints in the footer")
  local balanceAt, balance = findOp(calls, isText(status.balanceTokens))
  Assert.isTrue(balanceAt > balanceLabelAt, "the balance value paints last in the footer")
  Assert.equal(balance.role, "system")

  local cancelFocusPlan = MartMenuSurface.resolve(manifested, browseStatus({ selection = 8 }))
  local cancelFocusCalls = paint(cancelFocusPlan)
  local cancelFocusAt, cancelFocus = findOp(cancelFocusCalls, isImage(manifested.lower.focus.cancel))
  Assert.isTrue(cancelFocusAt > 0, "cancel selection shows the cancel focus art")
  Assert.deepEqual(cancelFocus.anchor, manifested.lower.cancel.anchor)

  local selectedPlan =
    MartMenuSurface.resolve(manifested, browseStatus({ controlFeedback = { key = "pageNext", phase = "selected" } }))
  local selectedCalls = paint(selectedPlan)
  Assert.isTrue(
    findOp(selectedCalls, isImage(manifested.controls["next.selected"].selected)) > 0,
    "the selected feedback phase binds the selected page art"
  )
  Assert.equal(
    findOp(selectedCalls, isImage(manifested.controls["next.normal"].normal)),
    0,
    "the normal page art is replaced while selected feedback shows"
  )
end

function T.browse_plan_hides_endpoint_pages_and_keeps_empty_cells_touchable()
  local MartMenuSurface = martMenuSurfaceModule()
  local manifested = manifest()

  local lastPage = MartMenuSurface.resolve(manifested, browseStatus({ page = 1, selection = 0 }))
  Assert.isTrue(lastPage.controls.pagePrevious.visible, "the previous page appears after the first page")
  Assert.isFalse(lastPage.controls.pageNext.visible, "no next-page affordance paints on the last page")
  Assert.isNil(MenuSurface.hitTest(lastPage, 60, 180), "the hidden next-page region does not hit")
  Assert.equal(MenuSurface.hitTest(lastPage, 20, 180), "pagePrevious")

  local calls = paint(lastPage)
  Assert.equal(
    findOp(calls, isImage(manifested.lower.backgrounds.browse[2])),
    1,
    "a partial page uses its own background"
  )
  Assert.equal(MenuSurface.hitTest(lastPage, 192, 53), "slot:1", "an empty cell still receives touch")
  Assert.isTrue(lastPage.controls["slot:1"].visible)
  Assert.isTrue(lastPage.controls["slot:1"].touchable)
  local iconCount = 0
  for _, call in ipairs(calls) do
    if call.kind == "image" and type(call.visual) == "table" and call.visual.kind == "item-icon" then
      iconCount = iconCount + 1
    end
  end
  Assert.equal(iconCount, 2, "only the two occupied cells on the partial page paint item icons")
  Assert.equal(findOp(calls, isText("Name 9")), 0, "empty cells paint no item name")
  Assert.isFalse(
    lastPage.controls["slot:0"].identity == lastPage.controls["slot:1"].identity,
    "an occupied cell and an empty cell carry different identities"
  )

  local firstPage = MartMenuSurface.resolve(manifested, browseStatus({ page = 0 }))
  Assert.isFalse(
    firstPage.controls["slot:0"].identity == lastPage.controls["slot:0"].identity,
    "the same box on another page carries another identity"
  )
  Assert.equal(
    MartMenuSurface.resolve(manifested, browseStatus({ page = 0 })).controls["slot:0"].identity,
    firstPage.controls["slot:0"].identity,
    "an unchanged semantic state resolves to the same identity"
  )

  local middle = MartMenuSurface.resolve(manifested, browseStatus({ page = 1, pageCount = 3, entryCount = 13 }))
  Assert.isTrue(middle.controls.pagePrevious.visible, "a middle page shows previous")
  Assert.isTrue(middle.controls.pageNext.visible, "a middle page shows next")

  local empty = MartMenuSurface.resolve(manifested, browseStatus({ entryCount = 0, pageCount = 0 }))
  local emptyCalls = paint(empty)
  Assert.equal(
    findOp(emptyCalls, isImage(manifested.lower.backgrounds.browse[0])),
    1,
    "empty stock uses the empty background"
  )
  Assert.isFalse(empty.controls.pagePrevious.visible)
  Assert.isFalse(empty.controls.pageNext.visible)
  Assert.equal(MenuSurface.hitTest(empty, 224, 180), "browseCancel", "cancel stays available with no stock")
  Assert.equal(MenuSurface.hitTest(empty, 64, 53), "slot:0", "empty cells stay touchable with no stock")
  for _, call in ipairs(emptyCalls) do
    Assert.isFalse(
      call.kind == "image" and type(call.visual) == "table" and call.visual.kind == "item-icon",
      "empty stock paints no item icon"
    )
  end
end

function T.browse_plan_selection_clip_and_busy_states_gate_touch_without_dropping_paint()
  local MartMenuSurface = martMenuSurfaceModule()
  local manifested = manifest()

  local clipping = MartMenuSurface.resolve(
    manifested,
    browseStatus({ state = "selection_feedback", selection = 1, animationFrame = 1 })
  )
  Assert.isFalse(clipping.controls["slot:1"].touchable, "slots do not accept touch during selection feedback")
  Assert.isNil(MenuSurface.hitTest(clipping, 192, 53))
  local clipCalls = paint(clipping)
  local clipAt, clip = findOp(clipCalls, isImage(manifested.animations.selectionEntry.frames[1].visual))
  Assert.isTrue(clipAt > 0, "selection feedback paints the generated clip frame")
  Assert.deepEqual(clip.anchor, manifested.lower.slots[2].focusAnchor)

  local busy = MartMenuSurface.resolve(manifested, browseStatus({ state = "success_ack" }))
  Assert.isTrue(busy.controls["slot:0"].visible, "the browse backdrop survives busy states")
  Assert.isFalse(busy.controls["slot:0"].touchable, "browse targets cannot act during a receipt state")
  Assert.isNil(MenuSurface.hitTest(busy, 64, 53))
end

function T.quantity_plan_gates_stepper_touch_and_paint_by_maximum()
  local MartMenuSurface = martMenuSurfaceModule()
  local manifested = manifest()
  local quantity = manifested.lower.quantity
  local centers = {
    increment10 = { 136, 100 },
    increment1 = { 168, 100 },
    decrement10 = { 136, 148 },
    decrement1 = { 168, 148 },
  }
  local idleVisuals = {
    increment10 = manifested.controls["inc10.normal"].normal,
    increment1 = manifested.controls["inc1.normal"].normal,
    decrement10 = manifested.controls["dec10.normal"].normal,
    decrement1 = manifested.controls["dec1.normal"].normal,
  }

  for _, maximum in ipairs({ 1, 5, 9, 10, 99 }) do
    local plan = MartMenuSurface.resolve(manifested, panelStatus({ maxQuantity = maximum }))
    local calls = paint(plan)
    local unitVisible = maximum > 1
    local tenVisible = maximum >= 10
    for _, id in ipairs({ "increment1", "decrement1" }) do
      Assert.equal(plan.controls[id].visible, unitVisible, id .. " visibility at maximum " .. maximum)
      Assert.equal(plan.controls[id].touchable, unitVisible, id .. " touchability at maximum " .. maximum)
      Assert.equal(
        MenuSurface.hitTest(plan, centers[id][1], centers[id][2]),
        unitVisible and id or nil,
        id .. " hit at maximum " .. maximum
      )
      Assert.equal(findOp(calls, isImage(idleVisuals[id])) > 0, unitVisible, id .. " paint at maximum " .. maximum)
    end
    for _, id in ipairs({ "increment10", "decrement10" }) do
      Assert.equal(plan.controls[id].visible, tenVisible, id .. " visibility at maximum " .. maximum)
      Assert.equal(plan.controls[id].touchable, tenVisible, id .. " touchability at maximum " .. maximum)
      Assert.equal(
        MenuSurface.hitTest(plan, centers[id][1], centers[id][2]),
        tenVisible and id or nil,
        id .. " hit at maximum " .. maximum
      )
      Assert.equal(findOp(calls, isImage(idleVisuals[id])) > 0, tenVisible, id .. " paint at maximum " .. maximum)
    end
    Assert.isTrue(plan.controls.confirm.visible, "confirm paints at maximum " .. maximum)
    Assert.isTrue(plan.controls.confirm.touchable)
    Assert.isTrue(plan.controls.cancel.visible, "quantity cancel paints at maximum " .. maximum)
    Assert.isTrue(plan.controls.cancel.touchable)
    Assert.equal(MenuSurface.hitTest(plan, 135, 180), "confirm")
    Assert.equal(MenuSurface.hitTest(plan, 217, 180), "cancel")
    Assert.deepEqual(quantity.increment10.hitbox, { x = 120, y = 88, width = 32, height = 24 })
  end

  local busy = MartMenuSurface.resolve(manifested, panelStatus({ state = "confirm_prompt", maxQuantity = 99 }))
  Assert.isTrue(busy.controls.increment1.visible, "the quantity panel stays painted under the confirmation prompt")
  Assert.isTrue(busy.controls.increment10.visible)
  Assert.isFalse(busy.controls.increment1.touchable, "steppers cannot act while the prompt owns input")
  Assert.isFalse(busy.controls.confirm.touchable)
  Assert.isNil(MenuSurface.hitTest(busy, 168, 100), "a painted stepper is not a touch target while busy")
end

function T.quantity_plan_paints_digits_owned_total_and_amount_clip_frames()
  local MartMenuSurface = martMenuSurfaceModule()
  local manifested = manifest()
  local quantity = manifested.lower.quantity

  local resolvedStatus = panelStatus({
    quantity = 5,
    amountAnimations = {
      increment10 = { family = "increment", frame = 2 },
      decrement1 = { family = "decrement", frame = 1 },
    },
  })
  local plan = MartMenuSurface.resolve(manifested, resolvedStatus)
  local calls = paint(plan)
  Assert.equal(findOp(calls, isImage(manifested.lower.backgrounds.quantity)), 1, "the quantity background paints first")

  local iconAt, icon = findOp(calls, function(call)
    return call.kind == "image" and type(call.visual) == "table" and call.visual.kind == "item-icon"
  end)
  Assert.isTrue(iconAt > 1, "the selected item paints after the background")
  Assert.deepEqual(icon.visual, { kind = "item-icon", key = "ITEM-3" })
  Assert.deepEqual(icon.anchor, quantity.selectedItemAnchor)

  local nameAt = findOp(calls, isText("Name 3"))
  Assert.isTrue(nameAt > iconAt, "the selected item name paints with its icon")

  local ownedLabelAt, ownedLabel = findOp(calls, isText("Owned"))
  Assert.isTrue(ownedLabelAt > nameAt, "the owned readout paints after the item name")
  Assert.equal(ownedLabel.role, "stock")
  Assert.equal(ownedLabel.box.x, quantity.owned.labelBox.x)
  Assert.equal(ownedLabel.box.y, quantity.owned.labelBox.y)

  local status = resolvedStatus
  local ownedAt, owned = findOp(calls, isText(status.ownedTokens))
  Assert.isTrue(ownedAt > ownedLabelAt, "the owned value paints after its label")
  Assert.equal(owned.role, "stock")
  Assert.equal(owned.box.x, quantity.owned.valueBox.x)
  Assert.equal(owned.box.y, quantity.owned.valueBox.y)
  Assert.equal(owned.box.alignment, "right")

  local totalAt, total = findOp(calls, isText(status.totalTokens))
  Assert.isTrue(totalAt > ownedAt, "the total paints after the owned value")
  Assert.equal(total.box.x, quantity.totalBox.x)
  Assert.equal(total.box.y, quantity.totalBox.y)

  local tensAt, tens = findOp(calls, isText("0"))
  Assert.isTrue(tensAt > totalAt, "the leading-zero tens digit paints in the digit pair")
  Assert.equal(tens.box.x, quantity.digitBoxes[1].x)
  Assert.equal(tens.box.y, quantity.digitBoxes[1].y)
  local unitsAt, units = findOp(calls, isText("5"))
  Assert.isTrue(unitsAt > tensAt, "the units digit paints after the tens digit")
  Assert.equal(units.box.x, quantity.digitBoxes[2].x)
  Assert.equal(units.box.y, quantity.digitBoxes[2].y)
  Assert.equal(units.role, "stock")

  local clipAt, clip = findOp(calls, isImage(manifested.animations.increment.frames[2].visual))
  Assert.isTrue(clipAt > unitsAt, "amount clip art paints after the digits")
  Assert.deepEqual(clip.anchor, quantity.increment10.anchor)
  local decrementAt, decrement = findOp(calls, isImage(manifested.animations.decrement.frames[1].visual))
  Assert.isTrue(decrementAt > clipAt, "each stepper paints its own clip frame")
  Assert.deepEqual(decrement.anchor, quantity.decrement1.anchor)

  local confirmAt = findOp(calls, isImage(manifested.controls["buy.normal"].normal))
  Assert.isTrue(confirmAt > decrementAt, "confirmation art paints with the steppers")
  local buyLabelAt = findOp(calls, isText("Buy"))
  Assert.isTrue(buyLabelAt > confirmAt, "the buy label paints in the footer")
  local cancelLabelAt = findOp(calls, isText("Cancel"))
  Assert.isTrue(cancelLabelAt > buyLabelAt, "the cancel label closes the quantity footer")

  local tenPlan = MartMenuSurface.resolve(manifested, panelStatus({ quantity = 10 }))
  local tenCalls = paint(tenPlan)
  Assert.isTrue(findOp(tenCalls, isText("1")) > 0, "quantity ten paints a one in the tens box")
  Assert.isTrue(findOp(tenCalls, function(call)
    return call.kind == "text" and call.value == "0" and call.box.x == quantity.digitBoxes[2].x
  end) > 0, "quantity ten paints a zero in the units box")
end

function T.confirm_plan_keeps_only_the_confirmation_backdrop_subset()
  local MartMenuSurface = martMenuSurfaceModule()
  local manifested = manifest()
  local quantity = manifested.lower.quantity

  for _, state in ipairs({ "confirm_prompt", "confirm", "success_ack" }) do
    local status = panelStatus({ lowerMode = "confirm", state = state, quantity = 1, maxQuantity = 1 })
    local plan = MartMenuSurface.resolve(manifested, status)
    local calls = paint(plan)
    Assert.equal(
      findOp(calls, isImage(manifested.lower.backgrounds.confirm)),
      1,
      state .. " keeps the confirmation background first"
    )
    Assert.isTrue(findOp(calls, isText("Name 3")) > 0, state .. " keeps the selected item name")
    Assert.isTrue(findOp(calls, isText("Owned")) > 0, state .. " keeps the owned label")
    Assert.isTrue(findOp(calls, isText(status.ownedTokens)) > 0, state .. " keeps the owned value")
    Assert.equal(findOp(calls, function(call)
      return call.kind == "image" and type(call.visual) == "table" and call.visual.kind == "item-icon"
    end) > 0, true, state .. " keeps the selected item icon")
    Assert.equal(findOp(calls, isText(status.totalTokens)), 0, state .. " does not become a quantity panel")
    Assert.equal(findOp(calls, isText("Buy")), 0, state .. " paints no buy button label")
    Assert.equal(findOp(calls, isText("Cancel")), 0, state .. " paints no cancel button label")
    Assert.equal(
      findOp(calls, isImage(manifested.controls["buy.normal"].normal)),
      0,
      state .. " paints no confirm button"
    )
    Assert.equal(
      findOp(calls, function(call)
        return call.kind == "text" and call.box.x == quantity.digitBoxes[1].x and call.box.y == quantity.digitBoxes[1].y
      end),
      0,
      state .. " paints no quantity digits"
    )
    Assert.isNil(MenuSurface.hitTest(plan, 135, 180), state .. " has no confirm touch target")
    Assert.isNil(MenuSurface.hitTest(plan, 217, 180), state .. " has no cancel touch target")
    Assert.isNil(MenuSurface.hitTest(plan, 136, 100), state .. " has no stepper touch target")
  end
end

function T.overlapping_targets_keep_slots_before_pages_and_steppers_before_confirmation()
  local MartMenuSurface = martMenuSurfaceModule()

  local overlapped = manifest()
  overlapped.lower.slots[2].hitbox = { x = 0, y = 32, width = 128, height = 42 }
  overlapped.lower.pageNext.hitbox = { x = 0, y = 32, width = 128, height = 42 }
  local browsePlan = MartMenuSurface.resolve(overlapped, browseStatus({}))
  Assert.equal(
    MenuSurface.hitTest(browsePlan, 64, 53),
    "slot:0",
    "slots resolve before later slots and page controls at the same point"
  )

  local pageOverlap = manifest()
  pageOverlap.lower.slots[2].hitbox = { x = 200, y = 0, width = 56, height = 20 }
  pageOverlap.lower.pageNext.hitbox = { x = 200, y = 0, width = 56, height = 20 }
  local pagePlan = MartMenuSurface.resolve(pageOverlap, browseStatus({ selection = 1 }))
  Assert.equal(
    MenuSurface.hitTest(pagePlan, 210, 10),
    "slot:1",
    "a slot resolves before a page control at the same point"
  )

  local quantityOverlap = manifest()
  quantityOverlap.lower.quantity.confirm.hitbox = { x = 120, y = 88, width = 32, height = 24 }
  quantityOverlap.lower.quantity.cancel.hitbox = { x = 152, y = 88, width = 32, height = 24 }
  local quantityPlan = MartMenuSurface.resolve(quantityOverlap, panelStatus({ maxQuantity = 99 }))
  Assert.equal(
    MenuSurface.hitTest(quantityPlan, 136, 100),
    "increment10",
    "steppers resolve before confirmation at the same point"
  )
  Assert.equal(
    MenuSurface.hitTest(quantityPlan, 168, 100),
    "increment1",
    "steppers resolve before cancel at the same point"
  )
end

function T.resolved_surface_detaches_from_later_status_and_manifest_edits()
  local MartMenuSurface = martMenuSurfaceModule()
  local manifested = manifest()
  local status = browseStatus({})
  local plan = MartMenuSurface.resolve(manifested, status)

  status.entries[1].displayItemKey = "ITEM-OTHER"
  manifested.lower.slots[1].hitbox = { x = 200, y = 0, width = 56, height = 20 }

  Assert.equal(MenuSurface.hitTest(plan, 64, 53), "slot:0", "the snapshot keeps its resolved hit geometry")
  local calls = paint(plan)
  local _, icon = findOp(calls, function(call)
    return call.kind == "image" and type(call.visual) == "table" and call.visual.kind == "item-icon"
  end)
  Assert.notNil(icon)
  Assert.equal(icon.visual.key, "ITEM-1", "the snapshot keeps its resolved icon payload")
end

return { tests = T }
