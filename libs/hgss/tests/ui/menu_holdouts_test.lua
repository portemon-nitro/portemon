-- Narrow comparison slice for the author-facing menu contract at a real
-- feature boundary: Bag action/quantity geometry through BagLayout,
-- composed through component functions and built per arrangement. The
-- quantity composition is rebuilt under changing stack maxima, comparing
-- every control against BagLayout.hitTest (including its sale ten-step
-- gating) rather than baking the gate into separate compositions.
--
-- The Pokedex and Pokegear-phone slices need game-layer owners
-- (PokedexInterface, PhoneController/PokegearInterface), so their real
-- comparisons live in the game test suites that already carry those
-- fixtures. This file stays at the libs/hgss boundary it can import.

local Assert = require("tests.support.Assert")
local BagLayout = require("libs.hgss.src.ui.BagLayout")
local MenuSurface = require("libs.ui.src.MenuSurface")

local T = {}

local function rect(x, y, width, height)
  return { x = x, y = y, width = width, height = height }
end

local function bagManifest()
  local tabs = {}
  for index = 1, 8 do
    tabs[index] = rect((index - 1) * 32, 0, 32, 32)
  end
  local slotRects = {
    rect(0, 32, 128, 42),
    rect(128, 32, 128, 42),
    rect(0, 74, 128, 44),
    rect(128, 74, 128, 44),
    rect(0, 118, 128, 36),
    rect(128, 118, 128, 36),
  }
  local slots = {}
  for index, slotRect in ipairs(slotRects) do
    slots[index] = { rect = slotRect }
  end
  local function quantityControls(y)
    return {
      { delta = 100, role = "increment", hitRect = rect(0, y, 32, 32) },
      { delta = 10, role = "increment", hitRect = rect(32, y, 32, 32) },
      { delta = 1, role = "increment", hitRect = rect(64, y, 32, 32) },
      { delta = -100, role = "decrement", hitRect = rect(0, y + 32, 32, 32) },
      { delta = -10, role = "decrement", hitRect = rect(32, y + 32, 32, 32) },
      { delta = -1, role = "decrement", hitRect = rect(64, y + 32, 32, 32) },
    }
  end
  return {
    interactive = {
      pocketTabs = { rects = tabs },
      itemSlots = { slots = slots },
      cancel = { rect = rect(192, 168, 64, 24) },
      pageArrows = {
        previous = { hitRect = rect(0, 168, 40, 24) },
        next = { hitRect = rect(40, 168, 40, 24) },
      },
      overlays = {
        descriptionFallback = { frame = rect(0, 144, 256, 48), textRect = rect(20, 144, 236, 48) },
        actionMenu = {
          slots = {
            { hitRect = rect(8, 136, 80, 16) },
            { hitRect = rect(104, 136, 80, 16) },
            { hitRect = rect(8, 168, 80, 16) },
            { hitRect = rect(104, 168, 80, 16) },
          },
        },
        quantity = {
          controls = quantityControls(128),
          pressTicks = 2,
          cancelHitRect = rect(178, 168, 78, 24),
          confirm = { hitRect = rect(112, 160, 64, 32) },
        },
      },
      sale = {
        controls = quantityControls(128),
        confirm = { hitRect = rect(112, 160, 64, 32) },
        cancel = { hitRect = rect(178, 168, 78, 24) },
        pressTicks = 2,
      },
    },
  }
end

local FACE = { r = 0.1, g = 0.1, b = 0.1, a = 1 }

local function BagAction(props)
  return MenuSurface.control({
    id = props.id,
    identity = props.identity,
    layer = "faces",
    rect = props.rect,
    action = props.action,
    children = {
      MenuSurface.fill({ layer = "faces", rect = props.rect, color = FACE }),
      MenuSurface.text({
        layer = "labels",
        placement = { mode = "box", box = props.rect, alignment = "center" },
        value = props.label,
        role = "bagAction",
      }),
    },
  })
end

local function Stepper(props)
  return MenuSurface.control({
    id = props.id,
    identity = props.identity,
    layer = "controls",
    hitRect = props.hitRect,
    touchable = props.touchable,
    action = props.action,
    children = {
      MenuSurface.image({ at = { x = props.hitRect.x, y = props.hitRect.y }, visual = "stepper-art" }),
    },
  })
end

function T.bag_action_overlay_reuses_one_composition_for_two_action_sets()
  local manifested = bagManifest()
  local layout = BagLayout.resolve({ manifest = manifested, heroVisible = true })
  local slots = manifested.interactive.overlays.actionMenu.slots

  local function actionsFor(labels)
    local actions = {}
    for index, label in ipairs(labels) do
      actions[index] = {
        id = "action:" .. (index - 1),
        identity = "action:" .. label,
        rect = slots[index].hitRect,
        label = label,
        action = { kind = "bagAction", index = index - 1 },
      }
    end
    return actions
  end

  local function buildPlan(labels, showFocus)
    local children = MenuSurface.each(actionsFor(labels), BagAction)
    if showFocus then
      children[#children + 1] = MenuSurface.image({
        layer = "focus",
        at = { x = slots[1].hitRect.x, y = slots[1].hitRect.y },
        visual = "bag-focus",
      })
    end
    return MenuSurface.build({ "faces", "focus", "labels" }, MenuSurface.group({ children = children }))
  end

  for _, labels in ipairs({ { "Use" }, { "Use", "Give", "Toss" } }) do
    local plan = buildPlan(labels, true)
    for index = 1, #labels do
      local hitRect = slots[index].hitRect
      local centerX = hitRect.x + 4
      local centerY = hitRect.y + 4
      local layoutHit = layout.hitTest(centerX, centerY, { state = "action_menu" })
      Assert.notNil(layoutHit, "BagLayout resolves the action slot")
      Assert.equal(layoutHit.kind, "action")
      local target = MenuSurface.hitTest(plan, centerX, centerY)
      Assert.notNil(target)
      Assert.equal(target.action.kind, "bagAction")
      Assert.equal(
        target.action.index,
        layoutHit.actionNode,
        "the composition agrees with BagLayout on the action node"
      )
    end
  end

  -- Face and label order stay separated even though rows are authored once.
  local plan = buildPlan({ "Use", "Give" }, false)
  local calls = {}
  MenuSurface.draw(plan, {
    fill = function(op)
      calls[#calls + 1] = op
    end,
    image = function(op)
      calls[#calls + 1] = op
    end,
    text = function(op)
      calls[#calls + 1] = op
    end,
  })
  Assert.equal(calls[1].layer, "faces")
  Assert.equal(calls[2].layer, "faces")
  Assert.equal(calls[3].layer, "labels")
  Assert.equal(calls[3].value, "Use")
end

function T.bag_quantity_composition_matches_baglayout_under_changing_maxima()
  local manifested = bagManifest()
  local layout = BagLayout.resolve({ manifest = manifested, heroVisible = true })
  local toss = manifested.interactive.overlays.quantity
  local sale = manifested.interactive.sale

  -- One composition for every arrangement: the ten-step gate is a
  -- per-row `touchable` fact derived from the presented maximum,
  -- exactly the fact BagLayout gates on, never a build-time fork.
  local function controlsFor(source, gateTens, quantityMax, identity)
    local items = {}
    for index, control in ipairs(source) do
      local tensGated = gateTens
        and (control.delta == 10 or control.delta == -10)
        and (quantityMax == nil or quantityMax < 10)
      items[#items + 1] = Stepper({
        id = "step:" .. index,
        identity = identity .. ":" .. index,
        hitRect = control.hitRect,
        touchable = not tensGated,
        action = { kind = "adjust", delta = control.delta },
      })
    end
    return items
  end

  local function buildArrangement(source, confirmRect, cancelRect, gateTens, quantityMax, identity)
    local children = controlsFor(source, gateTens, quantityMax, identity)
    children[#children + 1] = MenuSurface.control({
      id = "confirm",
      layer = "controls",
      hitRect = confirmRect,
      action = { kind = "confirm" },
    })
    children[#children + 1] = MenuSurface.control({
      id = "cancel",
      layer = "controls",
      hitRect = cancelRect,
      action = { kind = "cancel" },
    })
    return MenuSurface.build({ "controls" }, MenuSurface.group({ children = children }))
  end

  local function assertAgreement(plan, source, controllerState, label)
    for _, control in ipairs(source) do
      local centerX = control.hitRect.x + 16
      local centerY = control.hitRect.y + 16
      local layoutHit = layout.hitTest(centerX, centerY, controllerState)
      local target = MenuSurface.hitTest(plan, centerX, centerY)
      if layoutHit == nil then
        Assert.isNil(target, label .. ": a BagLayout-gated stepper does not hit the composition")
      else
        Assert.notNil(target, label .. ": an admitted stepper hits the composition")
        Assert.equal(target.action.delta, layoutHit.delta, label .. ": deltas agree")
      end
    end
  end

  -- Toss arrangement: no gating at any maximum.
  local tossPlan = buildArrangement(toss.controls, toss.confirm.hitRect, toss.cancelHitRect, false, nil, "toss:1")
  assertAgreement(tossPlan, toss.controls, { state = "toss_quantity" }, "toss")

  -- Sale arrangement is composed twice: below a maximum of ten the
  -- ten-steps are gated off in both BagLayout and the composition; at
  -- ten and above they admit.
  local gatedPlan = buildArrangement(sale.controls, sale.confirm.hitRect, sale.cancel.hitRect, true, 5, "sale:5")
  assertAgreement(gatedPlan, sale.controls, { state = "sale_quantity", quantityMax = 5 }, "sale max 5")
  Assert.isNil(MenuSurface.hitTest(gatedPlan, 48, 144), "no sale +10 below a maximum of ten")
  Assert.notNil(MenuSurface.hitTest(gatedPlan, 80, 144), "the ungated sale +1 still hits")

  local enabledPlan = buildArrangement(sale.controls, sale.confirm.hitRect, sale.cancel.hitRect, true, 12, "sale:12")
  assertAgreement(enabledPlan, sale.controls, { state = "sale_quantity", quantityMax = 12 }, "sale max 12")

  -- Confirm and cancel admit through the same composition in every state.
  local confirmPoint = { x = sale.confirm.hitRect.x + 16, y = sale.confirm.hitRect.y + 16 }
  local cancelPoint = { x = sale.cancel.hitRect.x + 16, y = sale.cancel.hitRect.y + 16 }
  for _, plan in ipairs({ tossPlan, gatedPlan, enabledPlan }) do
    local confirm = MenuSurface.hitTest(plan, confirmPoint.x, confirmPoint.y)
    Assert.notNil(confirm)
    Assert.equal(confirm.action.kind, "confirm")
    local cancel = MenuSurface.hitTest(plan, cancelPoint.x, cancelPoint.y)
    Assert.notNil(cancel)
    Assert.equal(cancel.action.kind, "cancel")
  end
  Assert.equal(
    layout.hitTest(confirmPoint.x, confirmPoint.y, { state = "sale_quantity", quantityMax = 5 }).kind,
    "confirm",
    "BagLayout admits the same confirm point"
  )
end

return { tests = T }
