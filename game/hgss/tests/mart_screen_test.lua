-- A real MartScreenState purchase journey over a live MartService session.
-- This owns the child boundary directly; field-host/opcode routing belongs
-- to the later field composition.

local Assert = require("tests.support.Assert")
local BagSave = require("libs.hgss.src.save.BagSave")
local FieldDialogueFixture = require("tests.support.FieldDialogueFixture")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local ItemFixture = require("libs.items.tests.item_fixture")
local MartAssetSchema = require("libs.assets.src.MartAssetSchema")
local MartCache = require("libs.assets.src.MartCache")
local MartSave = require("libs.hgss.src.save.MartSave")
local MartService = require("libs.hgss.src.items.MartService")
local MenuSurface = require("libs.ui.src.MenuSurface")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local MESSAGE_ROLES = {
  "insufficientMoney",
  "quantityPrompt",
  "moneyConfirm",
  "itemReceived",
  "noRoom",
  "cancelLabel",
  "moneyPrice",
  "pointsPrice",
  "premierBonus",
  "sealReceived",
  "sealFull",
  "boughtToday",
  "alreadyOwned",
  "moneyLabel",
  "moneyBalance",
  "pointsBalance",
  "pointsLabel",
  "ownedLabel",
  "ownedCount",
  "quantityTotal",
  "buyLabel",
  "pageNumber",
  "tensDigit",
  "unitsDigit",
  "pointsConfirm",
  "insufficientPoints",
  "pointsReceived",
}

local function visual(name)
  return {
    image = MartCache.assetDir() .. "/" .. name .. ".g4im",
    width = 8,
    height = 8,
    offsetX = 0,
    offsetY = 0,
  }
end

local function textBox()
  return {
    x = 0,
    y = 0,
    width = 8,
    height = 8,
    fontId = 0,
    textX = 0,
    textY = 0,
    alignment = "left",
    paletteRole = "foreground",
  }
end

local function control(name)
  return {
    anchor = { x = 0, y = 0 },
    hitbox = { x = 0, y = 0, width = 8, height = 8 },
    normalVisualKey = name,
    selectedVisualKey = name .. "Selected",
  }
end

local function manifest()
  local controls = {}
  for _, name in ipairs({
    "pagePrevious",
    "pageNext",
    "cancel",
    "increment10",
    "increment1",
    "decrement10",
    "decrement1",
    "confirm",
    "quantityCancel",
  }) do
    controls[name] = { normal = visual(name), selected = visual(name .. "Selected") }
    controls[name .. "Selected"] = {
      normal = visual(name .. "SelectedNormal"),
      selected = visual(name .. "Selected"),
    }
  end

  local slots = {}
  for slot = 1, 6 do
    slots[slot] = {
      hitbox = { x = 0, y = 0, width = 8, height = 8 },
      iconAnchor = { x = 0, y = 0 },
      labelBox = textBox(),
      priceAt = { x = 0, y = 0 },
      focusAnchor = { x = 0, y = 0 },
    }
  end
  local templates = {}
  for _, role in ipairs(MESSAGE_ROLES) do
    templates[role] = { parts = { { kind = "literal", value = "A" } } }
  end
  local function clip(name)
    return {
      playback = "once",
      frames = { { visual = visual(name), ticks = 1 } },
      totalTicks = 1,
    }
  end
  local result = {
    schema = MartCache.SCHEMA,
    upper = {
      backgrounds = { items = visual("upper-items"), legacy = visual("upper-legacy") },
      description = { items = textBox(), legacy = textBox() },
      itemAnchor = { x = 0, y = 0 },
      visibleRect = { x = 0, y = 141, width = 256, height = 51 },
      padColor = { items = { r = 16, g = 82, b = 189 }, legacy = { r = 8, g = 58, b = 173 } },
    },
    lower = {
      backgrounds = {
        browse = {},
        quantity = visual("quantity"),
        confirm = visual("confirm"),
      },
      focus = { item = visual("focus-item"), cancel = visual("focus-cancel") },
      slots = slots,
      pagePrevious = control("pagePrevious"),
      pageNext = control("pageNext"),
      cancel = control("cancel"),
      cancelLabelBox = textBox(),
      quantity = {
        selectedItemAnchor = { x = 0, y = 0 },
        itemBox = textBox(),
        owned = { labelBox = textBox(), valueBox = textBox() },
        totalBox = textBox(),
        digitBoxes = { textBox(), textBox() },
        buyLabelBox = textBox(),
        increment10 = control("increment10"),
        increment1 = control("increment1"),
        decrement10 = control("decrement10"),
        decrement1 = control("decrement1"),
        confirm = control("confirm"),
        cancel = control("quantityCancel"),
      },
      balance = { labelBox = textBox(), valueBox = textBox() },
      pageBox = textBox(),
      messages = { short = textBox(), tall = textBox(), confirm = textBox() },
      yesNo = { anchor = { x = 0, y = 0 }, shape = "compact", initialChoice = "yes" },
    },
    controls = controls,
    animations = { selectionEntry = clip("selection"), increment = clip("increment"), decrement = clip("decrement") },
    feedback = { selectedTicks = 1, restoredTicks = 1, dispatchTicks = 1 },
    text = {
      palettes = { foreground = { 0, 0, 0, 255 } },
      labels = {
        buyLabel = "Buy",
        cancelLabel = "Cancel",
        ownedLabel = "Owned",
        moneyLabel = "Money",
        pointsLabel = "Points",
      },
      templates = templates,
    },
  }
  for count = 0, 6 do
    result.lower.backgrounds.browse[count] = visual("browse-" .. count)
  end
  MartAssetSchema.assertManifest(result)
  return result
end

local function serviceFixture(entryCount)
  local itemCatalog = ItemFixture.makeCatalog()
  local bag = HgssBagService.new({ catalog = itemCatalog, bag = BagSave.empty() })
  local catalog = {
    cards = {},
    apricorns = { RED_APRICORN = "red" },
    seals = {},
    decorations = {},
  }
  for index = 0, 26 do
    local key = "CARD_" .. index
    catalog.cards[key] = { itemKey = key, ownershipIndex = index }
  end
  local profile = { money = 500, badges = {}, nationalDex = false }
  local service = MartService.new({
    profile = profile,
    bag = bag,
    itemCatalog = itemCatalog,
    catalog = catalog,
    bucket = MartSave.empty(),
  })
  local entries = {}
  for index = 1, entryCount or 1 do
    entries[index] = {
      key = index == 1 and "potion-offer" or ("offer-" .. index),
      displayItemKey = "POTION",
      description = { kind = "item" },
      unitPrice = 25,
      destination = { kind = "bag", key = "POTION" },
    }
  end
  local session = service:openBuy({
    key = "purchase-journey",
    currency = "money",
    presentationKind = "items",
    quantityMode = "multiple",
    bonusPolicy = "none",
    entries = entries,
  })
  return { bag = bag, profile = profile, service = service, session = session }
end

local function displayMeasurement(width, height)
  width, height = width or 256, height or 192
  local topology = ScreenTopology.oneDisplay({
    id = "interaction",
    rect = { x = 0, y = 0, width = width, height = height },
    role = "world",
    touch = false,
  })
  return {
    width = width,
    height = height,
    topology = topology,
    pixelRatio = 1,
    signature = "mart-screen-acceptance:" .. width .. "x" .. height,
  }
end

function T.live_resize_cancels_pointer_capture_and_disposal_is_idempotent()
  local loaded, MartScreenState = pcall(require, "game.hgss.src.mart.MartScreenState")
  Assert.isTrue(loaded, "the purchase screen lifecycle is required")

  local resources = serviceFixture()
  local width, height = 256, 192
  local state = MartScreenState.new({
    session = resources.session,
    manifest = manifest(),
    uiManifest = FieldUiFixture.manifest(),
    fontDef = FieldDialogueFixture.fontDef(),
    textPolicy = { interGlyphDelay = 2, glyphBudget = 1, abAcceleration = true },
    effect = function(_) end,
    measureDisplay = function()
      return displayMeasurement(width, height)
    end,
    frameIndex = 0,
  })

  Assert.equal(state:status().state, "browse", "the purchase child begins open")
  state:step({ { type = "pointer_down", pointerId = "mart-touch", x = 4, y = 4 } })
  width, height = 800, 400
  state:refreshPresentation()
  local resized = state:status()
  Assert.equal(#resized.presentation.panes, 2, "the live wide display publishes both mart panes")
  state:step({ { type = "pointer_up", pointerId = "mart-touch", x = 4, y = 4 } })
  Assert.equal(state:status().state, "browse", "a pre-resize touch release cannot activate the selected offer")
  Assert.isNil(state:takeResult(), "a stale release does not close the purchase child")

  state:step({ { type = "pointer_down", pointerId = "mart-cancel", x = 4, y = 4 } })
  state:cancelPointerCapture()
  state:step({ { type = "pointer_up", pointerId = "mart-cancel", x = 4, y = 4 } })
  Assert.equal(state:status().state, "browse", "explicit capture cancellation discards its matching release")
  Assert.isNil(state:takeResult(), "capture cancellation has no transaction result")

  state:dispose()
  state:dispose()
  resources.session:close()
end

-- The screen publishes the admitted application plan's menu surface
-- into the shared interaction, and input consumes exactly that plan:
-- an interface override that moves the cancel target governs taps,
-- and the default coordinates stop responding.
function T.overridden_menu_plan_governs_pointer_input()
  local loaded, MartScreenState = pcall(require, "game.hgss.src.mart.MartScreenState")
  Assert.isTrue(loaded, "the purchase screen lifecycle is required: " .. tostring(MartScreenState))
  local MartInterface = require("game.hgss.src.mart.MartInterface")
  local resources = serviceFixture()
  local martManifest = manifest()
  local defaults = MartInterface.defaults(martManifest)
  local function shiftedPlan()
    return MenuSurface.build({ "rows" }, MenuSurface.group({
      children = {
        MenuSurface.control({
          id = "cancel",
          identity = "browse:cancel",
          layer = "rows",
          rect = { x = 100, y = 100, width = 24, height = 24 },
          action = { kind = "cancel" },
        }),
      },
    }))
  end
  local overrides = {
    nativeLike = function(context, view)
      local plan = defaults.nativeLike(context, view)
      plan.content.menuSurface = shiftedPlan()
      return plan
    end,
  }
  local state = MartScreenState.new({
    session = resources.session,
    manifest = martManifest,
    uiManifest = FieldUiFixture.manifest(),
    fontDef = FieldDialogueFixture.fontDef(),
    textPolicy = { interGlyphDelay = 2, glyphBudget = 1, abAcceleration = true },
    effect = function(_) end,
    measureDisplay = function()
      return displayMeasurement(256, 192)
    end,
    frameIndex = 0,
    overrides = overrides,
  })
  Assert.equal(state:status().state, "browse", "setup opens in browse")
  -- The fixture's default cancel sits at the origin; the override
  -- moved it, so the origin no longer responds...
  state:step({ { type = "pointer_down", pointerId = "mart-touch", x = 4, y = 4 } })
  state:step({ { type = "pointer_up", pointerId = "mart-touch", x = 4, y = 4 } })
  for _ = 1, 6 do
    state:step({})
  end
  Assert.equal(state:status().state, "browse", "the default cancel position is inert under the override")
  Assert.isNil(state:takeResult(), "the default position closes nothing")
  -- ...and the moved target activates through the published plan.
  state:step({ { type = "pointer_down", pointerId = "mart-touch", x = 112, y = 112 } })
  state:step({ { type = "pointer_up", pointerId = "mart-touch", x = 112, y = 112 } })
  for _ = 1, 6 do
    state:step({})
  end
  Assert.deepEqual(state:takeResult(), { kind = "close" }, "the moved cancel target closes the purchase child")
  state:dispose()
  resources.session:close()
end

function T.composed_layouts_clip_the_upper_pane_and_carry_the_compact_description()
  local loaded, MartScreenState = pcall(require, "game.hgss.src.mart.MartScreenState")
  Assert.isTrue(loaded, "the purchase screen composition is required")

  local resources = serviceFixture()
  local width, height = 256, 192
  local state = MartScreenState.new({
    session = resources.session,
    manifest = manifest(),
    uiManifest = FieldUiFixture.manifest(),
    fontDef = FieldDialogueFixture.fontDef(),
    textPolicy = { interGlyphDelay = 2, glyphBudget = 1, abAcceleration = true },
    effect = function(_) end,
    measureDisplay = function()
      return displayMeasurement(width, height)
    end,
    frameIndex = 0,
  })
  local ok, failure = xpcall(function()
    local compact = state:status()
    Assert.equal(compact.state, "browse", "the child opens in browse")
    Assert.equal(#compact.presentation.panes, 1, "the compact display keeps only the lower pane")
    Assert.notNil(compact.descriptionBox, "the compact composition carries the flipping description box")
    Assert.equal(compact.descriptionBox.y, 141, "the top-row compact box keeps the source strip rows")
    width, height = 1280, 720
    state:refreshPresentation()
    local wide = state:status()
    local upper, lower
    for _, pane in ipairs(wide.presentation.panes) do
      if pane.id == "upper" then
        upper = pane
      elseif pane.id == "lower" then
        lower = pane
      end
    end
    Assert.notNil(upper, "the wide composition pairs the upper pane")
    Assert.notNil(lower, "the wide composition pairs the lower pane")
    Assert.equal(
      upper.placement.frame.height,
      56 * lower.placement.pixelScale,
      "the composed upper slot spans strip plus blue padding"
    )
    Assert.equal(
      lower.placement.frame.y,
      upper.placement.frame.y + 56 * lower.placement.pixelScale,
      "the composed lower pane stacks below the padded slot"
    )
    Assert.equal(#wide.presentation.frames, 1, "the clipped pair keeps one outer frame")
  end, debug.traceback)
  state:dispose()
  resources.session:close()
  if not ok then
    error(failure, 0)
  end
end

-- The field mart host paints through the shared outer-frame pipeline
-- like every other application: content first, then one selected frame
-- per resolved frame record. A frameless plan paints no extra chrome.
-- This is a synthetic pipeline check, so it lives with the cheap
-- composition tests instead of the ROM graphics suite.
function T.draw_mart_paints_the_resolved_outer_frames()
  local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")
  local draws = {}
  local framed = {}
  local owner = {
    martRenderer = {
      draw = function(_, status, plan, collaborators)
        draws[#draws + 1] = { status = status, plan = plan, collaborators = collaborators }
      end,
    },
    itemIconProvider = { id = "test-icons" },
    windowRenderer = {
      drawApplicationFrame = function(_, box, frameIndex)
        framed[#framed + 1] = { box = box, frameIndex = frameIndex }
      end,
    },
    applicationFrameIndex = 3,
  }
  local function placement()
    return {
      frame = { x = 100, y = 60, width = 512, height = 486 },
      origin = { x = 100, y = 60 },
      scale = 2,
      logicalWidth = 256,
      logicalHeight = 243,
      clipRect = { x = 100, y = 60, width = 512, height = 486 },
      pixelScale = 2,
      pixelRatio = 1,
    }
  end
  local contentBox = { x = 8, y = 7, width = 256, height = 248 }
  local plan = {
    panes = { { id = "lower", placement = placement(), interactive = true } },
    frames = { { placement = placement(), contentBox = contentBox } },
    content = {},
    inputKey = "mart",
    render = function() end,
    mapInput = function() end,
  }
  local status = { martKind = "buy", open = true, presentation = plan }
  local host = {
    status = function()
      return status
    end,
  }
  FieldPresentationResources.drawMart(owner, host)
  Assert.equal(#draws, 1, "the mart host draws content before chrome")
  Assert.equal(#framed, 1, "the mart host paints the resolved outer frame")
  Assert.deepEqual(framed[1].box, contentBox, "the outer frame hugs the resolved content box")
  Assert.equal(framed[1].frameIndex, 3, "the outer frame uses the player-selected frame")
  local bare = {
    panes = plan.panes,
    frames = {},
    content = {},
    inputKey = "mart",
    render = function() end,
    mapInput = function() end,
  }
  local bareStatus = { martKind = "buy", open = true, presentation = bare }
  FieldPresentationResources.drawMart(owner, {
    status = function()
      return bareStatus
    end,
  })
  Assert.equal(#draws, 2, "the frameless plan still draws its content")
  Assert.equal(#framed, 1, "a frameless plan paints no extra chrome")
end

local function advanceUntil(state, label, expectedState, limit)
  for _ = 1, limit or 400 do
    local status = state:status()
    if status.state == expectedState then
      return status
    end
    Assert.isNil(state:takeResult(), label .. " must keep the child open")
    local printerActive = status.state == "quantity_prompt"
      or status.state == "confirm_prompt"
      or status.state == "success_print"
      or status.state == "bonus_print"
      or status.state == "error_print"
    state:step(printerActive and { { type = "confirm" } } or {})
  end
  error(label .. " did not reach " .. expectedState, 2)
end

function T.real_screen_and_session_commit_only_after_success_printing()
  local loaded, MartScreenState = pcall(require, "game.hgss.src.mart.MartScreenState")
  Assert.isTrue(loaded, "the purchase child is required for the customer flow")

  local resources = serviceFixture()
  local state = MartScreenState.new({
    session = resources.session,
    manifest = manifest(),
    uiManifest = FieldUiFixture.manifest(),
    fontDef = FieldDialogueFixture.fontDef(),
    textPolicy = { interGlyphDelay = 2, glyphBudget = 1, abAcceleration = true },
    effect = function(_) end,
    measureDisplay = displayMeasurement,
    frameIndex = 0,
  })

  local ok, failure = xpcall(function()
    Assert.equal(state:status().state, "browse", "the child opens in browse")
    state:step({ { type = "confirm" } })
    advanceUntil(state, "selection entry", "quantity", 400)
    Assert.equal(resources.profile.money, 500, "selection and quantity prompt do not spend money")
    Assert.equal(resources.bag:quantity("POTION"), 0, "selection and quantity prompt do not mutate Bag")

    state:step({ { type = "confirm" } })
    advanceUntil(state, "quantity confirmation", "confirm", 400)
    Assert.equal(resources.profile.money, 500, "staging confirmation does not spend money")

    state:step({ { type = "confirm" } })
    advanceUntil(state, "Yes/No prompt", "confirm", 400)
    state:step({ { type = "confirm" } })
    local printing = advanceUntil(state, "success printing", "success_print", 400)
    Assert.equal(printing.state, "success_print")
    Assert.equal(resources.profile.money, 500, "choosing Yes does not commit before success text finishes")
    Assert.equal(resources.bag:quantity("POTION"), 0, "success text owns the pre-commit boundary")

    advanceUntil(state, "success print completion", "success_ack", 400)
    Assert.equal(resources.profile.money, 475, "print completion commits the quoted price once")
    Assert.equal(resources.bag:quantity("POTION"), 1, "print completion delivers exactly one item")
    Assert.isNil(state:takeResult(), "receipt acknowledgement is a child state, not field completion")

    state:step({ { type = "confirm" } })
    advanceUntil(state, "receipt acknowledgement", "browse", 400)
    Assert.equal(resources.profile.money, 475, "acknowledgement does not charge again")
    Assert.equal(resources.bag:quantity("POTION"), 1, "acknowledgement does not deliver again")
    Assert.isNil(state:takeResult(), "the purchase child remains open for another purchase")
  end, debug.traceback)

  state:dispose()
  resources.session:close()
  if not ok then
    error(failure, 0)
  end
end

function T.live_screen_publishes_a_lower_surface_for_the_open_shop()
  local loaded, MartScreenState = pcall(require, "game.hgss.src.mart.MartScreenState")
  Assert.isTrue(loaded, "the purchase screen composition is required")
  local resources = serviceFixture()
  local state = MartScreenState.new({
    session = resources.session,
    manifest = manifest(),
    uiManifest = FieldUiFixture.manifest(),
    fontDef = FieldDialogueFixture.fontDef(),
    textPolicy = { interGlyphDelay = 2, glyphBudget = 1, abAcceleration = true },
    effect = function(_) end,
    measureDisplay = displayMeasurement,
    frameIndex = 0,
  })
  local ok, failure = xpcall(function()
    local status = state:status()
    Assert.equal(status.state, "browse", "the child opens in browse")
    local surface = status.presentation.content.menuSurface
    Assert.notNil(surface, "the open shop publishes its lower menu surface")
    local slotTarget = nil
    for _, target in ipairs(MenuSurface.targets(surface)) do
      if target.id == "slot:0" then
        slotTarget = target
      end
    end
    Assert.notNil(slotTarget, "the published surface carries the first browse slot")
    local hit = MenuSurface.hitTest(surface, 4, 4)
    Assert.notNil(hit)
    Assert.equal(hit.id, "slot:0", "the slot hits at its manifest hitbox")
    Assert.isNil(MenuSurface.hitTest(surface, 200, 100), "decorative lower art is not a touch target")
  end, debug.traceback)
  state:dispose()
  resources.session:close()
  if not ok then
    error(failure, 0)
  end
end

function T.release_after_a_page_change_activates_no_stock_row()
  local loaded, MartScreenState = pcall(require, "game.hgss.src.mart.MartScreenState")
  Assert.isTrue(loaded, "the purchase screen composition is required")
  local resources = serviceFixture(8)
  local state = MartScreenState.new({
    session = resources.session,
    manifest = manifest(),
    uiManifest = FieldUiFixture.manifest(),
    fontDef = FieldDialogueFixture.fontDef(),
    textPolicy = { interGlyphDelay = 2, glyphBudget = 1, abAcceleration = true },
    effect = function(_) end,
    measureDisplay = displayMeasurement,
    frameIndex = 0,
  })
  local ok, failure = xpcall(function()
    Assert.equal(state:status().state, "browse", "the child opens in browse")
    state:step({ { type = "pointer_down", pointerId = "mart-touch", x = 4, y = 4 } })
    state:step({ { type = "navigate", direction = "right" } })
    state:step({ { type = "navigate", direction = "right" } })
    for _ = 1, 20 do
      if state:status().page == 1 then
        break
      end
      state:step({})
    end
    Assert.equal(state:status().page, 1, "navigation reached the second page while the press was held")
    state:step({ { type = "pointer_up", pointerId = "mart-touch", x = 4, y = 4 } })
    Assert.equal(state:status().state, "browse", "the held release activates no row after the page changed")
    Assert.isNil(state:takeResult(), "the stale release produces no result")
    Assert.equal(resources.profile.money, 500, "the stale release spends nothing")
    Assert.equal(resources.bag:quantity("POTION"), 0, "the stale release delivers nothing")
    state:step({ { type = "pointer_down", pointerId = "mart-touch", x = 4, y = 4 } })
    state:step({ { type = "pointer_up", pointerId = "mart-touch", x = 4, y = 4 } })
    Assert.equal(
      state:status().state,
      "selection_feedback",
      "a fresh press and release on the new page activates its row"
    )
  end, debug.traceback)
  state:dispose()
  resources.session:close()
  if not ok then
    error(failure, 0)
  end
end

function T.live_projection_change_republishes_status_and_plan_together()
  local loaded, MartScreenState = pcall(require, "game.hgss.src.mart.MartScreenState")
  Assert.isTrue(loaded, "the purchase screen composition is required")
  local resources = serviceFixture()
  local state = MartScreenState.new({
    session = resources.session,
    manifest = manifest(),
    uiManifest = FieldUiFixture.manifest(),
    fontDef = FieldDialogueFixture.fontDef(),
    textPolicy = { interGlyphDelay = 2, glyphBudget = 1, abAcceleration = true },
    effect = function(_) end,
    measureDisplay = displayMeasurement,
    frameIndex = 0,
  })
  local ok, failure = xpcall(function()
    local before = state:status()
    Assert.equal(before.balance, 500)
    resources.profile.money = 999
    local after = state:status()
    Assert.equal(after.balance, 999, "status reflects the live balance change without a step")
    local surface = after.presentation.content.menuSurface
    local FieldMessageText = require("libs.assets.src.field.FieldMessageText")
    local balanceText = FieldMessageText.tokensToText(after.balanceTokens)
    local painted = nil
    MenuSurface.emit(surface, "footer", {
      text = function(op)
        if type(op.value) == "table" then
          local _, text = pcall(FieldMessageText.tokensToText, op.value)
          if text == balanceText then
            painted = op
          end
        end
      end,
    })
    Assert.notNil(painted, "the published plan paints the current balance tokens, not the stale ones")
  end, debug.traceback)
  state:dispose()
  resources.session:close()
  if not ok then
    error(failure, 0)
  end
end

-- Gated composition helper: a default-delegating override whose gate
-- can drop the menu token, substitute a table-shaped fake, or strip
-- every pane while keeping the genuine token.
local function openGatedMart(resources, gate)
  local loaded, MartScreenState = pcall(require, "game.hgss.src.mart.MartScreenState")
  Assert.isTrue(loaded, "the purchase screen composition is required")
  local MartInterface = require("game.hgss.src.mart.MartInterface")
  local martManifest = manifest()
  local defaults = MartInterface.defaults(martManifest)
  local function gated(key)
    return function(context, view)
      local plan = defaults[key](context, view)
      if gate.mode == "missing" then
        plan.content.menuSurface = nil
      elseif gate.mode == "fake" then
        plan.content.menuSurface = {}
      elseif gate.mode == "incompatible" then
        plan.content.menuSurface = MenuSurface.build({ "rows" }, MenuSurface.group({
          children = {
            MenuSurface.control({
              id = "bogus",
              layer = "rows",
              rect = { x = 0, y = 0, width = 40, height = 20 },
              action = { kind = "bogusKind" },
            }),
          },
        }), { commands = { bogusKind = { execute = function() end } } })
      elseif gate.mode == "zeroPane" then
        plan.panes = {}
      end
      return plan
    end
  end
  return MartScreenState.new({
    session = resources.session,
    manifest = martManifest,
    uiManifest = FieldUiFixture.manifest(),
    fontDef = FieldDialogueFixture.fontDef(),
    textPolicy = { interGlyphDelay = 2, glyphBudget = 1, abAcceleration = true },
    effect = function(_) end,
    measureDisplay = displayMeasurement,
    frameIndex = 0,
    overrides = {
      dualDisplay = gated("dualDisplay"),
      nativeLike = gated("nativeLike"),
      wide = gated("wide"),
      tall = gated("tall"),
    },
  })
end

-- Completes the open purchase exactly once from the quantity prompt,
-- asserting the pre-commit boundaries the live journey already owns.
local function completePurchaseExactlyOnce(state, resources, label)
  advanceUntil(state, label .. " selection entry", "quantity", 400)
  Assert.equal(resources.profile.money, 500, label .. " selection settles without spending")
  Assert.equal(resources.bag:quantity("POTION"), 0, label .. " selection delivers nothing yet")
  state:step({ { type = "confirm" } })
  advanceUntil(state, label .. " quantity confirmation", "confirm", 400)
  state:step({ { type = "confirm" } })
  advanceUntil(state, label .. " yes/no prompt", "confirm", 400)
  state:step({ { type = "confirm" } })
  advanceUntil(state, label .. " success printing", "success_print", 400)
  Assert.equal(resources.profile.money, 500, label .. " printing owns the pre-commit boundary")
  advanceUntil(state, label .. " print completion", "success_ack", 400)
  Assert.equal(resources.profile.money, 475, label .. " the purchase commits exactly once")
  Assert.equal(resources.bag:quantity("POTION"), 1, label .. " exactly one item is delivered")
  state:step({ { type = "confirm" } })
  advanceUntil(state, label .. " receipt acknowledgement", "browse", 400)
  Assert.equal(resources.profile.money, 475, label .. " acknowledgement never charges again")
  Assert.equal(resources.bag:quantity("POTION"), 1, label .. " acknowledgement never delivers again")
end

-- A live candidate without a genuine surface — missing or merely
-- table-shaped — is rejected before adoption even while control
-- feedback is armed: the accepted pair and the pending action survive,
-- a zero-pane candidate carrying the genuine surface stays valid, and
-- the original feedback later settles the purchase exactly once. An
-- initially invalid live candidate rejects at open.
function T.an_invalid_live_candidate_cannot_strand_an_armed_control_feedback()
  local resources = serviceFixture()
  local gate = { mode = nil }
  local state = openGatedMart(resources, gate)
  local ok, failure = xpcall(function()
    local before = state:status()
    Assert.isTrue(MenuSurface.isPlan(before.presentation.content.menuSurface), "setup publishes a genuine menu surface")
    state:step({ { type = "pointer_down", pointerId = "mart-touch", x = 4, y = 4 } })
    state:step({ { type = "pointer_up", pointerId = "mart-touch", x = 4, y = 4 } })
    Assert.equal(state:status().state, "selection_feedback", "setup arms the control feedback")
    -- The accepted pair at rejection time: the arming steps above
    -- legitimately publish newer plans, so identity anchors here.
    local accepted = state:status().presentation
    local acceptedToken = accepted.content.menuSurface
    for _, mode in ipairs({ "missing", "fake", "incompatible" }) do
      gate.mode = mode
      Assert.throws(function()
        state:refreshPresentation()
      end, "a live candidate without a compatible genuine surface is rejected before adoption")
      Assert.isTrue(state:status().presentation == accepted, "rejection keeps the accepted plan identity")
      Assert.isTrue(
        state:status().presentation.content.menuSurface == acceptedToken,
        "rejection keeps the accepted menu token"
      )
    end
    gate.mode = "zeroPane"
    state:refreshPresentation()
    Assert.equal(#state:status().presentation.panes, 0, "the zero-pane candidate publishes no panes")
    Assert.isTrue(
      MenuSurface.isPlan(state:status().presentation.content.menuSurface),
      "the zero-pane candidate still carries its genuine surface"
    )
    gate.mode = nil
    state:refreshPresentation()
    completePurchaseExactlyOnce(state, resources, "the rescued purchase")
  end, debug.traceback)
  state:dispose()
  resources.session:close()
  if not ok then
    error(failure, 0)
  end
  for _, mode in ipairs({ "missing", "fake", "incompatible" }) do
    local badResources = serviceFixture()
    local constructed, stance = pcall(openGatedMart, badResources, { mode = mode })
    if constructed then
      stance:dispose()
    end
    Assert.isFalse(constructed, "an initially invalid live candidate rejects at open")
    badResources.session:close()
  end
end

-- A post-step candidate rejected after a controller-only change (the
-- session projection unchanged) leaves the accepted pair intact;
-- status and the next step retry before any new input maps, and the
-- armed feedback still settles the purchase exactly once.
function T.a_post_step_rejection_after_a_controller_only_change_retries_before_the_next_input()
  local resources = serviceFixture()
  local gate = { mode = nil }
  local state = openGatedMart(resources, gate)
  local ok, failure = xpcall(function()
    local accepted = state:status().presentation
    Assert.isTrue(MenuSurface.isPlan(accepted.content.menuSurface), "setup publishes a genuine menu surface")
    state:step({ { type = "pointer_down", pointerId = "mart-touch", x = 4, y = 4 } })
    state:step({ { type = "pointer_up", pointerId = "mart-touch", x = 4, y = 4 } })
    Assert.equal(state:status().state, "selection_feedback", "setup arms the control feedback")
    gate.mode = "missing"
    Assert.throws(function()
      state:step({})
    end, "the post-step candidate without a genuine surface is rejected before adoption")
    Assert.throws(function()
      return state:status()
    end, "status retries against the still-invalid candidate instead of serving a mismatched pair")
    gate.mode = nil
    state:step({})
    Assert.isTrue(
      MenuSurface.isPlan(state:status().presentation.content.menuSurface),
      "the retry republishes a genuine surface before further input"
    )
    completePurchaseExactlyOnce(state, resources, "the retried purchase")
  end, debug.traceback)
  state:dispose()
  resources.session:close()
  if not ok then
    error(failure, 0)
  end
end

-- A valid union command from another stage cannot publish as an
-- activatable target merely because the override carries no
-- contract: a browse override containing a quantity-stage confirm
-- rejects before adoption, whether geometry-only or
-- contract-bearing, while the accepted pair survives.
function T.wrong_stage_override_rejects_before_adoption()
  local loaded, MartScreenState = pcall(require, "game.hgss.src.mart.MartScreenState")
  Assert.isTrue(loaded, "the purchase screen lifecycle is required")
  local MartInterface = require("game.hgss.src.mart.MartInterface")
  local resources = serviceFixture()
  local martManifest = manifest()
  local defaults = MartInterface.defaults(martManifest)
  local function wrongStagePlan(contract)
    local controlProps = {
      id = "confirm",
      layer = "rows",
      rect = { x = 0, y = 0, width = 24, height = 24 },
      action = { kind = "confirm" },
    }
    local node = MenuSurface.control(controlProps)
    local opts = nil
    if contract then
      opts = { commands = { confirm = { execute = function() end } } }
    end
    return MenuSurface.build({ "rows" }, MenuSurface.group({ children = { node } }), opts)
  end
  local gate = { mode = nil }
  local overrides = {
    nativeLike = function(context, view)
      local plan = defaults.nativeLike(context, view)
      if gate.mode == "geometry" then
        plan.content.menuSurface = wrongStagePlan(false)
      elseif gate.mode == "contract" then
        plan.content.menuSurface = wrongStagePlan(true)
      end
      return plan
    end,
  }
  local state = MartScreenState.new({
    session = resources.session,
    manifest = martManifest,
    uiManifest = FieldUiFixture.manifest(),
    fontDef = FieldDialogueFixture.fontDef(),
    textPolicy = { interGlyphDelay = 2, glyphBudget = 1, abAcceleration = true },
    effect = function(_) end,
    measureDisplay = function()
      return displayMeasurement(256, 192)
    end,
    frameIndex = 0,
    overrides = overrides,
  })
  local ok, failure = xpcall(function()
    Assert.equal(state:status().state, "browse", "setup opens in browse")
    local accepted = state:status().presentation
    Assert.isTrue(MenuSurface.isPlan(accepted.content.menuSurface), "setup publishes a genuine menu surface")
    for _, mode in ipairs({ "geometry", "contract" }) do
      gate.mode = mode
      Assert.throws(function()
        state:refreshPresentation()
      end, "a browse candidate carrying a quantity-stage confirm rejects before adoption")
      Assert.isTrue(state:status().presentation == accepted, "rejection keeps the accepted plan identity")
    end
    gate.mode = nil
    state:refreshPresentation()
    Assert.isTrue(
      MenuSurface.isPlan(state:status().presentation.content.menuSurface),
      "clearing the override republishes a genuine surface"
    )
  end, debug.traceback)
  state:dispose()
  resources.session:close()
  if not ok then
    error(failure, 0)
  end
end

return { tests = T }
