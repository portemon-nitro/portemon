-- Feature-local projection of the validated mart manifest and one
-- controller status snapshot into the shared declarative menu surface for
-- the lower browse, quantity, and confirmation backdrops. Static geometry
-- and static paint (backdrops, footer labels) are admitted once per
-- manifest with `prepare`; each resolve only binds live stock, prices,
-- balance, page, quantity, feedback art, and semantic identities. The
-- projection only reads the manifest and status; it owns no input,
-- purchase, or rendering resource state.

local MenuSurface = require("libs.ui.src.MenuSurface")

---@class MartMenuSurface.Prepared
---@field preparedMartMenuSurface true
---@field manifest table<string, unknown>
---@field browse MenuSurface.Prepared
---@field quantity MenuSurface.Prepared
---@field confirm MenuSurface.Prepared

---@class MartMenuSurface
local MartMenuSurface = {}

---@param box table<string, unknown>
---@return MenuSurface.TextBox
local function textBox(box)
  -- Generated text boxes carry alignment and text offsets by schema;
  -- MenuSurface.prepare validates them, so no local defaults stand in
  -- for a missing or mistyped field.
  return {
    x = box.x --[[@as number]],
    y = box.y --[[@as number]],
    width = box.width --[[@as number]],
    height = box.height --[[@as number]],
    alignment = box.alignment --[[@as string]],
    textX = box.textX --[[@as number]],
    textY = box.textY --[[@as number]],
  }
end

---@param id string
---@param pass string
---@param anchor table<string, unknown>
---@param visual table<string, unknown>?
---@return MenuSurface.ImagePart
local function imagePart(id, pass, anchor, visual)
  ---@type MenuSurface.ImagePart
  local part = {
    id = id,
    pass = pass,
    kind = "image",
    anchor = {
      x = anchor.x --[[@as number]],
      y = anchor.y --[[@as number]],
    },
  }
  if visual ~= nil then
    part.visual = visual
  end
  return part
end

---@param id string
---@param pass string
---@param box table<string, unknown>
---@param value string?
---@param role string?
---@return MenuSurface.TextPart
local function textPart(id, pass, box, value, role)
  ---@type MenuSurface.TextPart
  local part = { id = id, pass = pass, kind = "text", box = textBox(box) }
  if value ~= nil then
    part.value = value
    part.role = assert(role, "static mart text carries its role")
  end
  return part
end

---@param id string
---@param hitRect table<string, unknown>?
---@param parts MenuSurface.Part[]
---@return MenuSurface.ControlDefinition
local function control(id, hitRect, parts)
  ---@type MenuSurface.ControlDefinition
  local definition = { id = id, parts = parts }
  if hitRect ~= nil then
    definition.hitRect = {
      x = hitRect.x --[[@as number]],
      y = hitRect.y --[[@as number]],
      width = hitRect.width --[[@as number]],
      height = hitRect.height --[[@as number]],
    }
  end
  return definition
end

---@param identity string
---@param visible boolean
---@param touchable boolean
---@param parts table<string, MenuSurface.PartBinding>
---@return MenuSurface.ControlBinding
local function binding(identity, visible, touchable, parts)
  return { identity = identity, visible = visible, touchable = touchable, focusable = false, parts = parts }
end

---@param parts table<string, MenuSurface.PartBinding>
---@return MenuSurface.ControlBinding paint-only binding: no identity or interaction flags
local function paintBinding(parts)
  return { parts = parts }
end

---@param manifest table<string, unknown>
---@param source table<string, unknown>
---@param feedbackKey string
---@param status table<string, unknown>
---@return table<string, unknown>
local function controlVisual(manifest, source, feedbackKey, status)
  local controls = assert(manifest.controls, "mart manifest carries generated controls") --[[@as table<string, unknown>]]
  local normalPair = assert(
    controls[
      source.normalVisualKey --[[@as string]]
    ],
    "mart control normal visual is generated"
  ) --[[@as table<string, unknown>]]
  local selectedPair = assert(
    controls[
      source.selectedVisualKey --[[@as string]]
    ],
    "mart control selected visual is generated"
  ) --[[@as table<string, unknown>]]
  local feedback = status.controlFeedback
  local pressed = type(feedback) == "table"
    and feedback --[[@as table<string, unknown>]]
    and feedback.key == feedbackKey
    and feedback.phase == "selected"
  if pressed then
    return assert(selectedPair.selected, "mart control selected visual is generated") --[[@as table<string, unknown>]]
  end
  return assert(normalPair.normal, "mart control normal visual is generated") --[[@as table<string, unknown>]]
end

---@param manifest table<string, unknown>
---@param source table<string, unknown>
---@param status table<string, unknown>
---@param key string
---@return table<string, unknown>
local function amountVisual(manifest, source, status, key)
  local animationsStatus = status.amountAnimations
  local animation = type(animationsStatus) == "table"
    and animationsStatus --[[@as table<string, unknown>]]
    and animationsStatus[key]
  if type(animation) == "table" then
    local record = animation --[[@as table<string, unknown>]]
    local animations = assert(manifest.animations, "mart manifest carries generated animations") --[[@as table<string, unknown>]]
    local clip = assert(
      animations[
        record.family --[[@as string]]
      ],
      "mart amount animation family is generated"
    ) --[[@as table<string, unknown>]]
    local frames = assert(clip.frames, "mart amount animation carries frames") --[[@as table<integer, unknown>]]
    local frame = assert(
      frames[
        record.frame --[[@as integer]]
      ],
      "mart amount animation frame is generated"
    ) --[[@as table<string, unknown>]]
    return assert(frame.visual, "mart amount animation frame carries a visual") --[[@as table<string, unknown>]]
  end
  local controls = assert(manifest.controls, "mart manifest carries generated controls") --[[@as table<string, unknown>]]
  local pair = assert(
    controls[
      source.normalVisualKey --[[@as string]]
    ],
    "mart amount idle visual is generated"
  ) --[[@as table<string, unknown>]]
  return assert(pair.normal, "mart amount idle visual is generated") --[[@as table<string, unknown>]]
end

---@param value unknown
---@param fieldName string
---@return table<string, unknown>
local function tokensField(value, fieldName)
  assert(type(value) == "table", "mart status carries its " .. fieldName .. " tokens")
  return value --[[@as table<string, unknown>]]
end

---@param labels table<string, unknown>
---@param key string
---@return string
local function labelField(labels, key)
  local value = labels[key]
  assert(type(value) == "string", "mart manifest carries its " .. key .. " label")
  return value --[[@as string]]
end

---@param entry table<string, unknown>
---@return string
local function entryName(entry)
  local bindings = entry.bindings
  assert(type(bindings) == "table", "mart entries carry their generated bindings")
  local name = bindings --[[@as table<string, unknown>]].itemName
  assert(type(name) == "string", "mart entries carry their item name")
  return name --[[@as string]]
end

-- The selected-item and owned-count panel shared by the quantity and
-- confirmation definitions. Both are paint-only controls; the icon,
-- item name, and owned value are the only dynamic parts.
---@param controls MenuSurface.ControlDefinition[]
---@param quantity table<string, unknown>
---@param owned table<string, unknown>
---@param labels table<string, unknown>
local function appendSelectedItemAndOwned(controls, quantity, owned, labels)
  controls[#controls + 1] = control("selectedItem", nil, {
    imagePart("icon", "content", assert(quantity.selectedItemAnchor) --[[@as table<string, unknown>]]),
    textPart("name", "content", assert(quantity.itemBox) --[[@as table<string, unknown>]]),
  })
  controls[#controls + 1] = control("owned", nil, {
    textPart(
      "label",
      "content",
      assert(owned.labelBox) --[[@as table<string, unknown>]],
      labelField(labels, "ownedLabel"),
      "stock"
    ),
    textPart("value", "content", assert(owned.valueBox) --[[@as table<string, unknown>]]),
  })
end

---@param manifest table<string, unknown>
---@return MartMenuSurface.Prepared
function MartMenuSurface.prepare(manifest)
  assert(type(manifest) == "table", "mart menu surface requires the validated manifest")
  local lower = assert(manifest.lower, "mart manifest carries its lower pane") --[[@as table<string, unknown>]]
  local textRecord = assert(manifest.text, "mart manifest carries its text section") --[[@as table<string, unknown>]]
  local labels = assert(textRecord.labels, "mart manifest carries generated labels") --[[@as table<string, unknown>]]
  local backgrounds = assert(lower.backgrounds, "mart manifest carries its backgrounds") --[[@as table<string, unknown>]]
  local quantity = assert(lower.quantity, "mart lower pane carries the quantity panel") --[[@as table<string, unknown>]]
  local owned = assert(quantity.owned, "mart quantity panel carries its owned count") --[[@as table<string, unknown>]]
  local slots = assert(lower.slots, "mart lower pane carries browse slots") --[[@as table<integer, unknown>]]

  -- Browse definition: slot and page controls are touch-only (hitRect,
  -- no neighbors); backdrop, focus, page, and balance are paint-only.
  -- Declaration order is the hit order: slots win overlaps over pages.
  local browseControls = {} ---@type MenuSurface.ControlDefinition[]
  local previousSource = assert(lower.pagePrevious) --[[@as table<string, unknown>]]
  local nextSource = assert(lower.pageNext) --[[@as table<string, unknown>]]
  local cancelSource = assert(lower.cancel) --[[@as table<string, unknown>]]
  for slotIndex = 1, 6 do
    local slot = assert(slots[slotIndex], "mart browse slot geometry is generated") --[[@as table<string, unknown>]]
    local id = "slot:" .. (slotIndex - 1)
    local priceAt = assert(slot.priceAt, "mart browse slot carries its price anchor") --[[@as table<string, unknown>]]
    local labelBox = assert(slot.labelBox, "mart browse slot carries its label box") --[[@as table<string, unknown>]]
    local priceBox = {
      x = priceAt.x,
      y = priceAt.y,
      width = labelBox.width,
      height = 16,
      alignment = "left",
      textX = 0,
      textY = 0,
    }
    browseControls[#browseControls + 1] = control(id, slot.hitbox --[[@as table<string, unknown>]], {
      imagePart("icon", "entries", assert(slot.iconAnchor) --[[@as table<string, unknown>]]),
      textPart("name", "entries", labelBox),
      textPart("price", "entries", priceBox --[[@as table<string, unknown>]]),
    })
  end
  browseControls[#browseControls + 1] =
    control("pagePrevious", previousSource.hitbox --[[@as table<string, unknown>]], {
      imagePart("art", "controls", previousSource.anchor --[[@as table<string, unknown>]]),
    })
  browseControls[#browseControls + 1] = control("pageNext", nextSource.hitbox --[[@as table<string, unknown>]], {
    imagePart("art", "controls", nextSource.anchor --[[@as table<string, unknown>]]),
  })
  browseControls[#browseControls + 1] = control("browseCancel", cancelSource.hitbox --[[@as table<string, unknown>]], {
    imagePart("art", "controls", cancelSource.anchor --[[@as table<string, unknown>]]),
    textPart(
      "label",
      "footer",
      assert(lower.cancelLabelBox) --[[@as table<string, unknown>]],
      labelField(labels, "cancelLabel"),
      "system"
    ),
  })
  browseControls[#browseControls + 1] = control("backdrop", nil, {
    imagePart("art", "background", { x = 0, y = 0 }),
  })
  -- One focus part per slot plus cancel, each with its static anchor;
  -- the binding paints at most one of them.
  local focusParts = {} ---@type MenuSurface.Part[]
  for slotIndex = 1, 6 do
    local slot = assert(slots[slotIndex], "mart browse slot geometry is generated") --[[@as table<string, unknown>]]
    focusParts[#focusParts + 1] =
      imagePart("slot:" .. (slotIndex - 1), "focus", assert(slot.focusAnchor) --[[@as table<string, unknown>]])
  end
  focusParts[#focusParts + 1] =
    imagePart("cancel", "focus", assert(cancelSource.anchor) --[[@as table<string, unknown>]])
  browseControls[#browseControls + 1] = control("focus", nil, focusParts)
  browseControls[#browseControls + 1] = control("page", nil, {
    textPart("value", "footer", assert(lower.pageBox) --[[@as table<string, unknown>]]),
  })
  local balance = assert(lower.balance) --[[@as table<string, unknown>]]
  browseControls[#browseControls + 1] = control("balance", nil, {
    textPart("label", "footer", assert(balance.labelBox) --[[@as table<string, unknown>]]),
    textPart("value", "footer", assert(balance.valueBox) --[[@as table<string, unknown>]]),
  })
  local browse = MenuSurface.prepare({
    order = "byPass",
    passes = { "background", "controls", "focus", "entries", "footer" },
    controls = browseControls,
  })

  -- Quantity definition: steppers and confirm/cancel are touch-only;
  -- the backdrop is fully static paint.
  local quantityControls = {} ---@type MenuSurface.ControlDefinition[]
  quantityControls[#quantityControls + 1] = control("backdrop", nil, {
    imagePart(
      "art",
      "background",
      { x = 0, y = 0 },
      assert(backgrounds.quantity, "mart manifest carries the quantity backdrop") --[[@as table<string, unknown>]]
    ),
  })
  appendSelectedItemAndOwned(quantityControls, quantity, owned, labels)
  quantityControls[#quantityControls + 1] = control("total", nil, {
    textPart("value", "content", assert(quantity.totalBox) --[[@as table<string, unknown>]]),
  })
  local digitBoxes = assert(quantity.digitBoxes, "mart quantity panel carries its digit boxes") --[[@as table<integer, unknown>]]
  quantityControls[#quantityControls + 1] = control("digits", nil, {
    textPart("tens", "content", assert(digitBoxes[1]) --[[@as table<string, unknown>]]),
    textPart("units", "content", assert(digitBoxes[2]) --[[@as table<string, unknown>]]),
  })
  for _, stepperId in ipairs({ "increment10", "increment1", "decrement10", "decrement1" }) do
    local source = assert(quantity[stepperId]) --[[@as table<string, unknown>]]
    quantityControls[#quantityControls + 1] = control(stepperId, source.hitbox --[[@as table<string, unknown>]], {
      imagePart("art", "controls", assert(source.anchor) --[[@as table<string, unknown>]]),
    })
  end
  local confirmSource = assert(quantity.confirm) --[[@as table<string, unknown>]]
  quantityControls[#quantityControls + 1] = control("confirm", confirmSource.hitbox --[[@as table<string, unknown>]], {
    imagePart("art", "controls", assert(confirmSource.anchor) --[[@as table<string, unknown>]]),
    textPart(
      "label",
      "footer",
      assert(quantity.buyLabelBox) --[[@as table<string, unknown>]],
      labelField(labels, "buyLabel"),
      "system"
    ),
  })
  local quantityCancelSource = assert(quantity.cancel) --[[@as table<string, unknown>]]
  quantityControls[#quantityControls + 1] =
    control("cancel", quantityCancelSource.hitbox --[[@as table<string, unknown>]], {
      imagePart("art", "controls", assert(quantityCancelSource.anchor) --[[@as table<string, unknown>]]),
      textPart(
        "label",
        "footer",
        assert(lower.cancelLabelBox) --[[@as table<string, unknown>]],
        labelField(labels, "cancelLabel"),
        "system"
      ),
    })
  local quantityPrepared = MenuSurface.prepare({
    order = "byPass",
    passes = { "background", "content", "controls", "footer" },
    controls = quantityControls,
  })

  -- Confirmation definition: static backdrop plus the shared panel.
  local confirmControls = {} ---@type MenuSurface.ControlDefinition[]
  confirmControls[#confirmControls + 1] = control("backdrop", nil, {
    imagePart(
      "art",
      "background",
      { x = 0, y = 0 },
      assert(backgrounds.confirm, "mart manifest carries the confirm backdrop") --[[@as table<string, unknown>]]
    ),
  })
  appendSelectedItemAndOwned(confirmControls, quantity, owned, labels)
  local confirmPrepared = MenuSurface.prepare({
    order = "byPass",
    passes = { "background", "content" },
    controls = confirmControls,
  })

  return {
    preparedMartMenuSurface = true,
    manifest = manifest,
    browse = browse,
    quantity = quantityPrepared,
    confirm = confirmPrepared,
  }
end

---@param controls table<string, MenuSurface.ControlBinding>
---@param entryRecord table<string, unknown>?
---@param status table<string, unknown>
local function bindSelectedItemAndOwned(controls, entryRecord, status)
  if entryRecord ~= nil then
    controls.selectedItem = paintBinding({
      icon = {
        visual = {
          kind = "item-icon",
          key = entryRecord.displayItemKey --[[@as string]],
        },
      },
      name = { value = entryName(entryRecord), role = "stock" },
    })
  else
    controls.selectedItem = paintBinding({ icon = { skip = true }, name = { skip = true } })
  end
  controls.owned = paintBinding({
    value = { value = tokensField(status.ownedTokens, "owned"), role = "stock" },
  })
end

---@param prepared MartMenuSurface.Prepared
---@param status table<string, unknown>
---@return MenuSurface.Plan
function MartMenuSurface.resolvePrepared(prepared, status)
  assert(
    type(prepared) == "table" and prepared.preparedMartMenuSurface == true,
    "mart menu surface requires a prepared definition"
  )
  assert(type(status) == "table", "mart menu surface requires the controller status")
  local manifest = prepared.manifest
  local lower = assert(manifest.lower, "mart manifest carries its lower pane") --[[@as table<string, unknown>]]
  local textRecord = assert(manifest.text, "mart manifest carries its text section") --[[@as table<string, unknown>]]
  local labels = assert(textRecord.labels, "mart manifest carries generated labels") --[[@as table<string, unknown>]]
  local mode = status.lowerMode
  assert(mode == "quantity" or mode == "confirm" or mode == "browse", "mart status carries a known lower mode")
  local state = status.state
  assert(type(state) == "string", "mart status carries its state")
  local page = status.page
  assert(type(page) == "number", "mart status carries its page")
  local pageNumber = page --[[@as integer]]
  local busy = status.controlFeedback ~= nil

  ---@type table<string, MenuSurface.ControlBinding>
  local bindings = {}

  if mode == "browse" then
    local entryCount = status.entryCount
    assert(type(entryCount) == "number", "mart status carries its entry count")
    local count = entryCount --[[@as integer]]
    local visibleCount = math.min(6, math.max(0, count - pageNumber * 6))
    local pageCount = status.pageCount
    assert(type(pageCount) == "number", "mart status carries its page count")
    local pages = pageCount --[[@as integer]]
    local entries = status.entries
    assert(type(entries) == "table", "mart status carries its entries")
    local entryList = entries --[[@as table<integer, unknown>]]
    local browseActive = state == "browse" and not busy
    local backgrounds = assert(lower.backgrounds) --[[@as table<string, unknown>]]
    local browseBackgrounds = assert(backgrounds.browse) --[[@as table<integer, unknown>]]

    bindings.backdrop = paintBinding({
      art = {
        visual = assert(browseBackgrounds[visibleCount]) --[[@as table<string, unknown>]],
      },
    })

    for slotIndex = 1, 6 do
      local id = "slot:" .. (slotIndex - 1)
      local entryValue = entryList[slotIndex]
      local entry = type(entryValue) == "table" and entryValue --[[@as table<string, unknown>]] or nil
      local entryKey = entry ~= nil and entry.entryKey or nil
      local occupied = entry ~= nil and entryKey ~= nil
      ---@type table<string, MenuSurface.PartBinding>
      local parts
      if occupied and entry ~= nil then
        ---@type MenuSurface.PartBinding
        local pricePart
        if entry.priceVisible == true then
          pricePart = { value = tokensField(entry.priceTokens, "price"), role = "stock" }
        else
          pricePart = { skip = true }
        end
        parts = {
          icon = {
            visual = {
              kind = "item-icon",
              key = entry.displayItemKey --[[@as string]],
            },
          },
          name = { value = entryName(entry), role = "stock" },
          price = pricePart,
        }
      else
        parts = { icon = { skip = true }, name = { skip = true }, price = { skip = true } }
      end
      local identity = "browse:" .. pageNumber .. ":" .. id .. ":" .. (occupied and tostring(entryKey) or "empty")
      bindings[id] = binding(identity, true, browseActive, parts)
    end

    local previousSource = assert(lower.pagePrevious) --[[@as table<string, unknown>]]
    local nextSource = assert(lower.pageNext) --[[@as table<string, unknown>]]
    local cancelSource = assert(lower.cancel) --[[@as table<string, unknown>]]
    local previousVisible = pageNumber > 0
    bindings.pagePrevious = binding(
      "browse:" .. pageNumber .. ":pagePrevious",
      previousVisible,
      previousVisible and browseActive,
      { art = { visual = controlVisual(manifest, previousSource, "pagePrevious", status) } }
    )
    local nextVisible = pageNumber + 1 < pages
    bindings.pageNext = binding(
      "browse:" .. pageNumber .. ":pageNext",
      nextVisible,
      nextVisible and browseActive,
      { art = { visual = controlVisual(manifest, nextSource, "pageNext", status) } }
    )
    bindings.browseCancel = binding(
      "browse:" .. pageNumber .. ":browseCancel",
      true,
      browseActive,
      { art = { visual = controlVisual(manifest, cancelSource, "cancel", status) } }
    )

    -- Focus paints at most one part: the focused slot's anchor, the
    -- cancel anchor, or the selection-entry animation frame.
    local focusRecord = assert(lower.focus) --[[@as table<string, unknown>]]
    local focusVisual = nil
    local focusPartId = nil
    local selection = status.selection
    if type(selection) == "number" and selection >= 0 and selection < 6 then
      focusPartId = "slot:" .. selection
      if state == "selection_feedback" then
        local animations = manifest.animations
        local clip = type(animations) == "table" and animations --[[@as table<string, unknown>]].selectionEntry
        if type(clip) == "table" then
          local frames = clip --[[@as table<string, unknown>]].frames
          local frameIndex = status.animationFrame
          if type(frames) == "table" and type(frameIndex) == "number" then
            local chosen = frames --[[@as table<integer, unknown>]][
              frameIndex --[[@as integer]]
            ]
            if type(chosen) == "table" then
              focusVisual = chosen --[[@as table<string, unknown>]].visual --[[@as table<string, unknown>]]
            end
          end
        end
      elseif state == "browse" then
        focusVisual = focusRecord.item --[[@as table<string, unknown>]]
      end
    elseif selection == 8 then
      focusVisual = focusRecord.cancel --[[@as table<string, unknown>]]
      focusPartId = "cancel"
    end
    local focusBindingParts = {} ---@type table<string, MenuSurface.PartBinding>
    for slotIndex = 0, 5 do
      local partId = "slot:" .. slotIndex
      if focusPartId == partId and focusVisual ~= nil then
        focusBindingParts[partId] = { visual = focusVisual }
      else
        focusBindingParts[partId] = { skip = true }
      end
    end
    if focusPartId == "cancel" and focusVisual ~= nil then
      focusBindingParts.cancel = { visual = focusVisual }
    else
      focusBindingParts.cancel = { skip = true }
    end
    bindings.focus = paintBinding(focusBindingParts)

    bindings.page = paintBinding({
      value = { value = tokensField(status.pageTokens, "page"), role = "system" },
    })
    local balanceLabel = status.currency == "athlete_points" and labelField(labels, "pointsLabel")
      or labelField(labels, "moneyLabel")
    bindings.balance = paintBinding({
      label = { value = balanceLabel, role = "system" },
      value = { value = tokensField(status.balanceTokens, "balance"), role = "system" },
    })

    return MenuSurface.resolve(prepared.browse, { controls = bindings })
  end

  local quantity = assert(lower.quantity, "mart lower pane carries the quantity panel") --[[@as table<string, unknown>]]
  local currentEntry = status.currentEntry
  local entryRecord = type(currentEntry) == "table" and currentEntry --[[@as table<string, unknown>]] or nil

  if mode == "confirm" then
    bindSelectedItemAndOwned(bindings, entryRecord, status)
    return MenuSurface.resolve(prepared.confirm, { controls = bindings })
  end

  local maximum = status.maxQuantity
  assert(type(maximum) == "number", "mart status carries its maximum quantity")
  local maxQuantity = maximum --[[@as integer]]
  local quantityActive = state == "quantity" and not busy
  local unitVisible = maxQuantity > 1
  local tenVisible = maxQuantity >= 10

  -- Quantity states always carry their selected entry; a missing one
  -- is a status contract breach, not a blank panel. (The confirm mode
  -- above binds its panel around a possibly absent entry instead.)
  assert(entryRecord ~= nil, "quantity states carry their selected entry")
  bindSelectedItemAndOwned(bindings, entryRecord, status)

  bindings.total = paintBinding({
    value = { value = tokensField(status.totalTokens, "total"), role = "stock" },
  })

  local quantityValue = status.quantity
  assert(type(quantityValue) == "number", "mart status carries its quantity")
  local digits = string.format("%02d", quantityValue --[[@as integer]])
  bindings.digits = paintBinding({
    tens = { value = digits:sub(1, 1), role = "stock" },
    units = { value = digits:sub(2, 2), role = "stock" },
  })

  -- Stepper and confirm identities are scoped to the entry and quantity
  -- they were pressed at: a keyboard change between down and up makes
  -- the held gesture stale instead of activating the new value.
  local identityScope = "quantity:" .. tostring(entryRecord.entryKey) .. ":" .. tostring(quantityValue) .. ":"
  local steppers = {
    { id = "increment10", visible = tenVisible },
    { id = "increment1", visible = unitVisible },
    { id = "decrement10", visible = tenVisible },
    { id = "decrement1", visible = unitVisible },
  }
  for _, stepper in ipairs(steppers) do
    local source = assert(quantity[stepper.id]) --[[@as table<string, unknown>]]
    bindings[stepper.id] = binding(
      identityScope .. stepper.id,
      stepper.visible,
      stepper.visible and quantityActive,
      { art = { visual = amountVisual(manifest, source, status, stepper.id) } }
    )
  end

  local confirmSource = assert(quantity.confirm) --[[@as table<string, unknown>]]
  bindings.confirm = binding(identityScope .. "confirm", true, quantityActive, {
    art = { visual = controlVisual(manifest, confirmSource, "confirm", status) },
  })
  local quantityCancelSource = assert(quantity.cancel) --[[@as table<string, unknown>]]
  bindings.cancel = binding(identityScope .. "cancel", true, quantityActive, {
    art = { visual = controlVisual(manifest, quantityCancelSource, "cancel", status) },
  })

  return MenuSurface.resolve(prepared.quantity, { controls = bindings })
end

---@param manifest table<string, unknown>
---@param status table<string, unknown>
---@return MenuSurface.Plan one-off convenience: prepares the manifest
---definition fresh. Hot paths prepare once and use `resolvePrepared`.
function MartMenuSurface.resolve(manifest, status)
  return MartMenuSurface.resolvePrepared(MartMenuSurface.prepare(manifest), status)
end

return MartMenuSurface
