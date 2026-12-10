-- Feature-local projection of the validated mart manifest and one
-- controller status snapshot into the shared declarative menu surface for
-- the lower browse, quantity, and confirmation backdrops. The projection
-- only reads the manifest and status; it owns no input, purchase, or
-- rendering resource state.

local MenuSurface = require("libs.ui.src.MenuSurface")

---@class MartMenuSurface
local MartMenuSurface = {}

---@return MenuSurface.Neighbors
local function emptyNeighbors()
  return { up = {}, down = {}, left = {}, right = {} }
end

---@param box table<string, unknown>
---@return MenuSurface.TextBox
local function textBox(box)
  -- Generated text boxes carry alignment and text offsets by schema;
  -- MenuSurface.resolve validates them, so no local defaults stand in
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
---@return MenuSurface.ImagePart
local function imagePart(id, pass, anchor)
  return {
    id = id,
    pass = pass,
    kind = "image",
    anchor = {
      x = anchor.x --[[@as number]],
      y = anchor.y --[[@as number]],
    },
  }
end

---@param id string
---@param pass string
---@param box table<string, unknown>
---@return MenuSurface.TextPart
local function textPart(id, pass, box)
  return { id = id, pass = pass, kind = "text", box = textBox(box) }
end

---@param id string
---@param hitRect table<string, unknown>?
---@param parts MenuSurface.Part[]
---@return MenuSurface.ControlDefinition
local function control(id, hitRect, parts)
  ---@type MenuSurface.ControlDefinition
  local definition = { id = id, neighbors = emptyNeighbors(), parts = parts }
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
-- confirmation backdrops. A nil entryRecord paints neither part; the
-- quantity caller asserts its entry before reaching this helper.
---@param controls MenuSurface.ControlDefinition[]
---@param bindings table<string, MenuSurface.ControlBinding>
---@param mode string
---@param entryRecord table<string, unknown>?
---@param quantity table<string, unknown>
---@param owned table<string, unknown>
---@param labels table<string, unknown>
---@param status table<string, unknown>
local function appendSelectedItemAndOwned(controls, bindings, mode, entryRecord, quantity, owned, labels, status)
  controls[#controls + 1] = control("selectedItem", nil, {
    imagePart("icon", "content", assert(quantity.selectedItemAnchor) --[[@as table<string, unknown>]]),
    textPart("name", "content", assert(quantity.itemBox) --[[@as table<string, unknown>]]),
  })
  if entryRecord ~= nil then
    bindings.selectedItem = binding(mode .. ":selectedItem", true, false, {
      icon = {
        visual = {
          kind = "item-icon",
          key = entryRecord.displayItemKey --[[@as string]],
        },
      },
      name = { value = entryName(entryRecord), role = "stock" },
    })
  else
    bindings.selectedItem =
      binding(mode .. ":selectedItem", true, false, { icon = { skip = true }, name = { skip = true } })
  end

  controls[#controls + 1] = control("owned", nil, {
    textPart("label", "content", assert(owned.labelBox) --[[@as table<string, unknown>]]),
    textPart("value", "content", assert(owned.valueBox) --[[@as table<string, unknown>]]),
  })
  bindings.owned = binding(mode .. ":owned", true, false, {
    label = { value = labelField(labels, "ownedLabel"), role = "stock" },
    value = { value = tokensField(status.ownedTokens, "owned"), role = "stock" },
  })
end

---@param manifest table<string, unknown>
---@param status table<string, unknown>
---@return MenuSurface.Plan
function MartMenuSurface.resolve(manifest, status)
  assert(type(manifest) == "table", "mart menu surface requires the validated manifest")
  assert(type(status) == "table", "mart menu surface requires the controller status")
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

  ---@type MenuSurface.ControlDefinition[]
  local controls = {}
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
    local slots = assert(lower.slots, "mart lower pane carries browse slots") --[[@as table<integer, unknown>]]
    local entries = status.entries
    assert(type(entries) == "table", "mart status carries its entries")
    local entryList = entries --[[@as table<integer, unknown>]]
    local browseActive = state == "browse"

    for slotIndex = 1, 6 do
      local slot = assert(slots[slotIndex], "mart browse slot geometry is generated") --[[@as table<string, unknown>]]
      local id = "slot:" .. (slotIndex - 1)
      local geometry = slot
      local priceAt = assert(geometry.priceAt, "mart browse slot carries its price anchor") --[[@as table<string, unknown>]]
      local labelBox = assert(geometry.labelBox, "mart browse slot carries its label box") --[[@as table<string, unknown>]]
      local priceBox = {
        x = priceAt.x,
        y = priceAt.y,
        width = labelBox.width,
        height = 16,
        alignment = "left",
        textX = 0,
        textY = 0,
      }
      controls[#controls + 1] = control(id, geometry.hitbox --[[@as table<string, unknown>]], {
        imagePart("icon", "entries", assert(geometry.iconAnchor) --[[@as table<string, unknown>]]),
        textPart("name", "entries", labelBox),
        textPart("price", "entries", priceBox --[[@as table<string, unknown>]]),
      })
      local entryValue = entryList[slotIndex]
      local entry = type(entryValue) == "table" and entryValue --[[@as table<string, unknown>]] or nil
      local entryKey = entry ~= nil and entry.entryKey or nil
      local occupied = entry ~= nil and entryKey ~= nil
      ---@type table<string, MenuSurface.PartBinding>
      local parts
      if occupied and entry ~= nil then
        local pricePart ---@type MenuSurface.PartBinding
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

    controls[#controls + 1] = control("pagePrevious", previousSource.hitbox --[[@as table<string, unknown>]], {
      imagePart("art", "controls", previousSource.anchor --[[@as table<string, unknown>]]),
    })
    local previousVisible = pageNumber > 0
    bindings.pagePrevious = binding(
      "browse:pagePrevious",
      previousVisible,
      previousVisible and browseActive,
      { art = { visual = controlVisual(manifest, previousSource, "pagePrevious", status) } }
    )

    controls[#controls + 1] = control("pageNext", nextSource.hitbox --[[@as table<string, unknown>]], {
      imagePart("art", "controls", nextSource.anchor --[[@as table<string, unknown>]]),
    })
    local nextVisible = pageNumber + 1 < pages
    bindings.pageNext = binding(
      "browse:pageNext",
      nextVisible,
      nextVisible and browseActive,
      { art = { visual = controlVisual(manifest, nextSource, "pageNext", status) } }
    )

    controls[#controls + 1] = control("browseCancel", cancelSource.hitbox --[[@as table<string, unknown>]], {
      imagePart("art", "controls", cancelSource.anchor --[[@as table<string, unknown>]]),
      textPart("label", "footer", assert(lower.cancelLabelBox) --[[@as table<string, unknown>]]),
    })
    bindings.browseCancel = binding("browse:browseCancel", true, browseActive, {
      art = { visual = controlVisual(manifest, cancelSource, "cancel", status) },
      label = { value = labelField(labels, "cancelLabel"), role = "system" },
    })

    local backgrounds = assert(lower.backgrounds) --[[@as table<string, unknown>]]
    local browseBackgrounds = assert(backgrounds.browse) --[[@as table<integer, unknown>]]
    controls[#controls + 1] = control("backdrop", nil, {
      imagePart("art", "background", { x = 0, y = 0 }),
    })
    bindings.backdrop = binding("browse:backdrop", true, false, {
      art = {
        visual = assert(browseBackgrounds[visibleCount]) --[[@as table<string, unknown>]],
      },
    })

    local focusRecord = assert(lower.focus) --[[@as table<string, unknown>]]
    local focusVisual = nil
    local focusAnchor = nil
    local selection = status.selection
    if type(selection) == "number" and selection >= 0 and selection < 6 then
      local slot = assert(slots[selection + 1]) --[[@as table<string, unknown>]]
      focusAnchor = slot.focusAnchor --[[@as table<string, unknown>]]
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
      focusAnchor = cancelSource.anchor --[[@as table<string, unknown>]]
    end
    controls[#controls + 1] = control("focus", nil, {
      imagePart("art", "focus", focusAnchor or { x = 0, y = 0 }),
    })
    if focusVisual ~= nil and focusAnchor ~= nil then
      bindings.focus = binding("browse:focus", true, false, { art = { visual = focusVisual } })
    else
      bindings.focus = binding("browse:focus", false, false, { art = { skip = true } })
    end

    controls[#controls + 1] = control("page", nil, {
      textPart("value", "footer", assert(lower.pageBox) --[[@as table<string, unknown>]]),
    })
    bindings.page = binding(
      "browse:page",
      true,
      false,
      { value = { value = tokensField(status.pageTokens, "page"), role = "system" } }
    )

    local balance = assert(lower.balance) --[[@as table<string, unknown>]]
    controls[#controls + 1] = control("balance", nil, {
      textPart("label", "footer", assert(balance.labelBox) --[[@as table<string, unknown>]]),
      textPart("value", "footer", assert(balance.valueBox) --[[@as table<string, unknown>]]),
    })
    local balanceLabel = status.currency == "athlete_points" and labelField(labels, "pointsLabel")
      or labelField(labels, "moneyLabel")
    bindings.balance = binding("browse:balance", true, false, {
      label = { value = balanceLabel, role = "system" },
      value = { value = tokensField(status.balanceTokens, "balance"), role = "system" },
    })

    return MenuSurface.resolve({
      order = "byPass",
      passes = { "background", "controls", "focus", "entries", "footer" },
      controls = controls,
    }, { controls = bindings })
  end

  local quantity = assert(lower.quantity, "mart lower pane carries the quantity panel") --[[@as table<string, unknown>]]
  local backgrounds = assert(lower.backgrounds) --[[@as table<string, unknown>]]
  local currentEntry = status.currentEntry
  local entryRecord = type(currentEntry) == "table" and currentEntry --[[@as table<string, unknown>]] or nil
  local owned = assert(quantity.owned) --[[@as table<string, unknown>]]

  if mode == "confirm" then
    controls[#controls + 1] = control("backdrop", nil, {
      imagePart("art", "background", { x = 0, y = 0 }),
    })
    bindings.backdrop = binding("confirm:backdrop", true, false, {
      art = {
        visual = assert(backgrounds.confirm) --[[@as table<string, unknown>]],
      },
    })

    appendSelectedItemAndOwned(controls, bindings, "confirm", entryRecord, quantity, owned, labels, status)

    return MenuSurface.resolve({
      order = "byPass",
      passes = { "background", "content" },
      controls = controls,
    }, { controls = bindings })
  end

  local maximum = status.maxQuantity
  assert(type(maximum) == "number", "mart status carries its maximum quantity")
  local maxQuantity = maximum --[[@as integer]]
  local quantityActive = state == "quantity"
  local unitVisible = maxQuantity > 1
  local tenVisible = maxQuantity >= 10

  controls[#controls + 1] = control("backdrop", nil, {
    imagePart("art", "background", { x = 0, y = 0 }),
  })
  bindings.backdrop = binding("quantity:backdrop", true, false, {
    art = {
      visual = assert(backgrounds.quantity) --[[@as table<string, unknown>]],
    },
  })

  -- Quantity states always carry their selected entry; a missing one
  -- is a status contract breach, not a blank panel.
  assert(entryRecord ~= nil, "quantity states carry their selected entry")
  appendSelectedItemAndOwned(controls, bindings, "quantity", entryRecord, quantity, owned, labels, status)

  controls[#controls + 1] = control("total", nil, {
    textPart("value", "content", assert(quantity.totalBox) --[[@as table<string, unknown>]]),
  })
  bindings.total = binding(
    "quantity:total",
    true,
    false,
    { value = { value = tokensField(status.totalTokens, "total"), role = "stock" } }
  )

  local quantityValue = status.quantity
  assert(type(quantityValue) == "number", "mart status carries its quantity")
  local digits = string.format("%02d", quantityValue --[[@as integer]])
  local digitBoxes = assert(quantity.digitBoxes) --[[@as table<integer, unknown>]]
  controls[#controls + 1] = control("digits", nil, {
    textPart("tens", "content", assert(digitBoxes[1]) --[[@as table<string, unknown>]]),
    textPart("units", "content", assert(digitBoxes[2]) --[[@as table<string, unknown>]]),
  })
  bindings.digits = binding("quantity:digits", true, false, {
    tens = { value = digits:sub(1, 1), role = "stock" },
    units = { value = digits:sub(2, 2), role = "stock" },
  })

  local steppers = {
    { id = "increment10", visible = tenVisible },
    { id = "increment1", visible = unitVisible },
    { id = "decrement10", visible = tenVisible },
    { id = "decrement1", visible = unitVisible },
  }
  for _, stepper in ipairs(steppers) do
    local source = assert(quantity[stepper.id]) --[[@as table<string, unknown>]]
    controls[#controls + 1] = control(stepper.id, source.hitbox --[[@as table<string, unknown>]], {
      imagePart("art", "controls", assert(source.anchor) --[[@as table<string, unknown>]]),
    })
    bindings[stepper.id] = binding(
      "quantity:" .. stepper.id,
      stepper.visible,
      stepper.visible and quantityActive,
      { art = { visual = amountVisual(manifest, source, status, stepper.id) } }
    )
  end

  local confirmSource = assert(quantity.confirm) --[[@as table<string, unknown>]]
  controls[#controls + 1] = control("confirm", confirmSource.hitbox --[[@as table<string, unknown>]], {
    imagePart("art", "controls", assert(confirmSource.anchor) --[[@as table<string, unknown>]]),
    textPart("label", "footer", assert(quantity.buyLabelBox) --[[@as table<string, unknown>]]),
  })
  bindings.confirm = binding("quantity:confirm", true, quantityActive, {
    art = { visual = controlVisual(manifest, confirmSource, "confirm", status) },
    label = { value = labelField(labels, "buyLabel"), role = "system" },
  })

  local quantityCancelSource = assert(quantity.cancel) --[[@as table<string, unknown>]]
  controls[#controls + 1] = control("cancel", quantityCancelSource.hitbox --[[@as table<string, unknown>]], {
    imagePart("art", "controls", assert(quantityCancelSource.anchor) --[[@as table<string, unknown>]]),
    textPart("label", "footer", assert(lower.cancelLabelBox) --[[@as table<string, unknown>]]),
  })
  bindings.cancel = binding("quantity:cancel", true, quantityActive, {
    art = { visual = controlVisual(manifest, quantityCancelSource, "cancel", status) },
    label = { value = labelField(labels, "cancelLabel"), role = "system" },
  })

  return MenuSurface.resolve({
    order = "byPass",
    passes = { "background", "content", "controls", "footer" },
    controls = controls,
  }, { controls = bindings })
end

return MartMenuSurface
