-- Mart lower-pane composition over the shared typed menu surface:
-- browse slots, page/cancel controls, and the quantity/confirmation
-- panels are ordinary component functions of the controller status.
-- Static geometry is normalized once per manifest; per-status facts
-- (live stock, prices, balance, page, quantity, feedback art, semantic
-- identities) are lexical values the components capture. Declaration
-- order is the hit order (browse slots win overlaps over the page/cancel
-- buttons behind them); paint order is the layer order. This module only
-- reads the manifest and status; it owns no input, purchase, or rendering
-- resource state.

local MenuSurface = require("libs.ui.src.MenuSurface")

---@class MartMenuSurface.Prepared
---@field preparedMartMenuSurface true
---@field manifest table<string, unknown>
---@field slots table<integer, table<string, unknown>> normalized static browse-slot geometry
---@field commands table<string, MenuSurface.CommandSpec>? the one prepared executable binding shared with the interaction; nil composes paint-only plans without command admission

---@class MartMenuSurface
local MartMenuSurface = {}

-- The screen-owned command bindings every mart lower-pane plan
-- admits under: a control naming any other kind, or carrying a
-- malformed payload, fails plan admission instead of no-oping on
-- touch. Text roles are the renderer's closed palette vocabulary.
local function validateBrowseEntry(action, id)
  assert(
    type(action.slot) == "number" and action.slot % 1 == 0 and action.slot >= 0 and action.slot <= 5,
    "mart control " .. id .. " browseEntry needs a browse slot"
  )
  assert(
    action.entryKey == nil or type(action.entryKey) == "string",
    "mart control " .. id .. " browseEntry entryKey is a string"
  )
end

local function validateAdjust(action, id)
  local delta = action.delta
  assert(delta == 1 or delta == -1 or delta == 10 or delta == -10, "mart control " .. id .. " adjust needs its delta")
  local control = action.control
  assert(
    control == "increment1" or control == "decrement1" or control == "increment10" or control == "decrement10",
    "mart control " .. id .. " adjust needs its stepper identity"
  )
end

-- Executable command definitions for the mart lower pane, built from
-- the controller's handlers: this module owns the validators and
-- gesture support, the controller owns execution, and one builder
-- produces both the per-stage admission specs `build` validates
-- against and the union set the interaction binds for dispatch.
-- Every mart control is a release-policy press; browse and quantity
-- stages bind disjoint subsets, so a quantity-only kind on a browse
-- plan fails admission instead of dispatching into the wrong stage.
local BROWSE_KINDS = { "browseEntry", "pagePrevious", "pageNext", "cancel" }
local QUANTITY_KINDS = { "confirm", "cancel", "adjust" }

-- The stage allowlist for a lower-mode publication: browse and
-- quantity admit their own subsets of the bound union, while the
-- paint-only confirm stage admits no activatable command. Geometry
-- overrides may omit or relocate controls, but they cannot add a
-- command the stage does not admit; direct keyboard routes are
-- checked against the same scope.
---@param lowerMode string
---@return string[]
function MartMenuSurface.stageKinds(lowerMode)
  if lowerMode == "browse" then
    return { "browseEntry", "pagePrevious", "pageNext", "cancel" }
  end
  if lowerMode == "quantity" then
    return { "confirm", "cancel", "adjust" }
  end
  assert(lowerMode == "confirm", "mart stage scope names a known lower mode")
  return {}
end

---@param handlers table<string, fun(action: table<string, unknown>, origin: string, event: table<string, unknown>?): unknown?>
---@return table<string, MenuSurface.CommandSpec>
function MartMenuSurface.commandSpecs(handlers)
  assert(type(handlers) == "table", "mart command specs need the controller handlers")
  local function spec(kind, validate)
    local execute = handlers[kind]
    assert(type(execute) == "function", "mart command " .. kind .. " needs an executable handler")
    return { gestures = { sameTargetRelease = true }, validate = validate, execute = execute }
  end
  return {
    browseEntry = spec("browseEntry", validateBrowseEntry),
    pagePrevious = spec("pagePrevious"),
    pageNext = spec("pageNext"),
    cancel = spec("cancel"),
    confirm = spec("confirm"),
    adjust = spec("adjust", validateAdjust),
  }
end

---@param commands table<string, MenuSurface.CommandSpec>?
---@param kinds string[]
---@return table<string, MenuSurface.CommandSpec>|nil
local function stageSpecs(commands, kinds)
  if commands == nil then
    return nil
  end
  local subset = {}
  for _, kind in ipairs(kinds) do
    subset[kind] = assert(commands[kind], "mart command binding needs its " .. kind .. " definition")
  end
  return subset
end
local MART_TEXT_ROLES = { stock = true, system = true }

---@param rect table<string, unknown>
---@return table<string, unknown>
local function rectOf(rect)
  return { x = rect.x, y = rect.y, width = rect.width, height = rect.height }
end

---@param box table<string, unknown>
---@return table<string, unknown>
local function boxOf(box)
  -- Generated text boxes carry alignment and text offsets by schema;
  -- build validates them, so no local defaults stand in for a missing
  -- or mistyped field.
  return {
    x = box.x,
    y = box.y,
    width = box.width,
    height = box.height,
    alignment = box.alignment,
    textX = box.textX,
    textY = box.textY,
  }
end

---@param anchor table<string, unknown>
---@return table<string, unknown>
local function anchorOf(anchor)
  return { x = anchor.x, y = anchor.y }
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

-- One browse slot: icon and name paint only when occupied, price only
-- when the entry prices it; the hit target is always the slot cell.
---@class MartMenuSurface.BrowseSlotProps
---@field id string
---@field identity string
---@field action table<string, unknown>
---@field touchable boolean
---@field hitRect table<string, unknown>
---@field iconAnchor table<string, unknown>
---@field labelBox table<string, unknown>
---@field priceAt table<string, unknown>
---@field iconVisual table<string, unknown>?
---@field name string?
---@field price table<string, unknown>?

---@param props MartMenuSurface.BrowseSlotProps
---@return MenuSurface.Node
local function BrowseSlot(props)
  return MenuSurface.control({
    id = props.id,
    identity = props.identity,
    layer = "entries",
    hitRect = props.hitRect,
    touchable = props.touchable,
    action = props.action,
    children = MenuSurface.list(
      props.iconVisual ~= nil
          and MenuSurface.image({ layer = "entries", at = props.iconAnchor, visual = props.iconVisual })
        or nil,
      props.name ~= nil
          and MenuSurface.text({
            layer = "entries",
            placement = { mode = "box", box = props.labelBox },
            value = props.name,
            role = "stock",
          })
        or nil,
      props.price ~= nil
          and MenuSurface.text({
            layer = "entries",
            placement = { mode = "point", at = props.priceAt },
            value = props.price,
            role = "stock",
          })
        or nil
    ),
  })
end

-- A button whose only paint is one generated image at its anchor.
---@class MartMenuSurface.ImageButtonProps
---@field id string
---@field layer string
---@field identity string
---@field action table<string, unknown>
---@field hitRect table<string, unknown>
---@field anchor table<string, unknown>
---@field visual table<string, unknown>
---@field touchable boolean

---@param props MartMenuSurface.ImageButtonProps
---@return MenuSurface.Node
local function ImageButton(props)
  return MenuSurface.control({
    id = props.id,
    identity = props.identity,
    layer = props.layer,
    hitRect = props.hitRect,
    touchable = props.touchable,
    action = props.action,
    children = {
      MenuSurface.image({ at = props.anchor, visual = props.visual }),
    },
  })
end

-- A button painting its image plus one footer label.
---@class MartMenuSurface.LabeledButtonProps
---@field id string
---@field layer string
---@field identity string
---@field action table<string, unknown>
---@field hitRect table<string, unknown>
---@field anchor table<string, unknown>
---@field visual table<string, unknown>
---@field labelBox table<string, unknown>
---@field label string
---@field touchable boolean

---@param props MartMenuSurface.LabeledButtonProps
---@return MenuSurface.Node
local function LabeledButton(props)
  return MenuSurface.control({
    id = props.id,
    identity = props.identity,
    layer = props.layer,
    hitRect = props.hitRect,
    touchable = props.touchable,
    action = props.action,
    children = {
      MenuSurface.image({ at = props.anchor, visual = props.visual }),
      MenuSurface.text({
        layer = "footer",
        placement = { mode = "box", box = props.labelBox },
        value = props.label,
        role = "system",
      }),
    },
  })
end

-- The selected-item and owned-count panel shared by the quantity and
-- confirmation compositions: a plain node list the caller splices into
-- its group children.
---@param quantity table<string, unknown>
---@param owned table<string, unknown>
---@param labels table<string, unknown>
---@param entryRecord table<string, unknown>?
---@param ownedTokens table<string, unknown>
---@return MenuSurface.Node[]
local function SelectedItemAndOwned(quantity, owned, labels, entryRecord, ownedTokens)
  local nodes = {}
  if entryRecord ~= nil then
    nodes[#nodes + 1] = MenuSurface.image({
      layer = "content",
      at = anchorOf(assert(quantity.selectedItemAnchor) --[[@as table<string, unknown>]]),
      visual = {
        kind = "item-icon",
        key = entryRecord.displayItemKey --[[@as string]],
      },
    })
    nodes[#nodes + 1] = MenuSurface.text({
      layer = "content",
      placement = {
        mode = "box",
        box = boxOf(assert(quantity.itemBox) --[[@as table<string, unknown>]]),
      },
      value = entryName(entryRecord),
      role = "stock",
    })
  end
  nodes[#nodes + 1] = MenuSurface.text({
    layer = "content",
    placement = {
      mode = "box",
      box = boxOf(assert(owned.labelBox) --[[@as table<string, unknown>]]),
    },
    value = labelField(labels, "ownedLabel"),
    role = "stock",
  })
  nodes[#nodes + 1] = MenuSurface.text({
    layer = "content",
    placement = {
      mode = "box",
      box = boxOf(assert(owned.valueBox) --[[@as table<string, unknown>]]),
    },
    value = ownedTokens,
    role = "stock",
  })
  return nodes
end

---@param manifest table<string, unknown>
---@param commands table<string, MenuSurface.CommandSpec>? the controller's one prepared executable binding (production composition always passes it)
---@return MartMenuSurface.Prepared
function MartMenuSurface.prepare(manifest, commands)
  assert(type(manifest) == "table", "mart menu surface requires the validated manifest")
  local lower = assert(manifest.lower, "mart manifest carries its lower pane") --[[@as table<string, unknown>]]
  local slots = assert(lower.slots, "mart lower pane carries browse slots") --[[@as table<integer, unknown>]]

  -- Static browse-slot geometry normalized once from the manifest;
  -- compositions borrow these records instead of rebuilding six slot
  -- geometry tables per projection.
  local slotGeometry = {}
  for slotIndex = 1, 6 do
    local slot = assert(slots[slotIndex], "mart browse slot geometry is generated") --[[@as table<string, unknown>]]
    slotGeometry[slotIndex] = {
      iconAnchor = anchorOf(assert(slot.iconAnchor) --[[@as table<string, unknown>]]),
      labelBox = boxOf(assert(slot.labelBox) --[[@as table<string, unknown>]]),
      priceAt = anchorOf(
        assert(slot.priceAt, "mart browse slot carries its price anchor") --[[@as table<string, unknown>]]
      ),
      hitRect = rectOf(assert(slot.hitbox) --[[@as table<string, unknown>]]),
      focusAnchor = anchorOf(assert(slot.focusAnchor) --[[@as table<string, unknown>]]),
    }
  end

  if commands ~= nil then
    assert(type(commands) == "table", "mart menu surface commands must be a record")
  end
  return {
    preparedMartMenuSurface = true,
    manifest = manifest,
    slots = slotGeometry,
    commands = commands,
  }
end

---@param prepared MartMenuSurface.Prepared
---@param status table<string, unknown>
---@return MenuSurface.Plan
function MartMenuSurface.resolve(prepared, status)
  assert(
    type(prepared) == "table" and prepared.preparedMartMenuSurface == true,
    "mart menu surface requires a prepared surface"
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
    local preparedSlots = assert(prepared.slots, "mart menu surface carries normalized slot geometry") --[[@as table<integer, table<string, unknown>>]]

    local children = {}
    for slotIndex = 1, 6 do
      local slot = assert(preparedSlots[slotIndex], "mart browse slot geometry is generated")
      local id = "slot:" .. (slotIndex - 1)
      local entryValue = entryList[slotIndex]
      local entry = type(entryValue) == "table" and entryValue --[[@as table<string, unknown>]] or nil
      local entryKey = entry ~= nil and entry.entryKey or nil
      local occupied = entry ~= nil and entryKey ~= nil
      local iconVisual = nil
      local name = nil
      local price = nil
      if occupied and entry ~= nil then
        iconVisual = {
          kind = "item-icon",
          key = entry.displayItemKey --[[@as string]],
        }
        name = entryName(entry)
        if entry.priceVisible == true then
          price = tokensField(entry.priceTokens, "price")
        end
      end
      children[#children + 1] = BrowseSlot({
        id = id,
        identity = "browse:" .. pageNumber .. ":" .. id .. ":" .. (occupied and tostring(entryKey) or "empty"),
        action = { kind = "browseEntry", slot = slotIndex - 1, entryKey = entryKey },
        touchable = browseActive,
        hitRect = slot.hitRect,
        iconAnchor = slot.iconAnchor,
        labelBox = slot.labelBox,
        priceAt = slot.priceAt,
        iconVisual = iconVisual,
        name = name,
        price = price,
      })
    end

    local previousSource = assert(lower.pagePrevious) --[[@as table<string, unknown>]]
    local nextSource = assert(lower.pageNext) --[[@as table<string, unknown>]]
    local cancelSource = assert(lower.cancel) --[[@as table<string, unknown>]]
    local previousVisible = pageNumber > 0
    if previousVisible then
      children[#children + 1] = ImageButton({
        id = "pagePrevious",
        layer = "controls",
        identity = "browse:" .. pageNumber .. ":pagePrevious",
        action = { kind = "pagePrevious" },
        hitRect = rectOf(assert(previousSource.hitbox) --[[@as table<string, unknown>]]),
        anchor = anchorOf(assert(previousSource.anchor) --[[@as table<string, unknown>]]),
        visual = controlVisual(manifest, previousSource, "pagePrevious", status),
        touchable = browseActive,
      })
    end
    local nextVisible = pageNumber + 1 < pages
    if nextVisible then
      children[#children + 1] = ImageButton({
        id = "pageNext",
        layer = "controls",
        identity = "browse:" .. pageNumber .. ":pageNext",
        action = { kind = "pageNext" },
        hitRect = rectOf(assert(nextSource.hitbox) --[[@as table<string, unknown>]]),
        anchor = anchorOf(assert(nextSource.anchor) --[[@as table<string, unknown>]]),
        visual = controlVisual(manifest, nextSource, "pageNext", status),
        touchable = browseActive,
      })
    end
    children[#children + 1] = LabeledButton({
      id = "browseCancel",
      layer = "controls",
      identity = "browse:" .. pageNumber .. ":browseCancel",
      action = { kind = "cancel" },
      hitRect = rectOf(assert(cancelSource.hitbox) --[[@as table<string, unknown>]]),
      anchor = anchorOf(assert(cancelSource.anchor) --[[@as table<string, unknown>]]),
      visual = controlVisual(manifest, cancelSource, "cancel", status),
      labelBox = boxOf(assert(lower.cancelLabelBox) --[[@as table<string, unknown>]]),
      label = labelField(labels, "cancelLabel"),
      touchable = browseActive,
    })
    children[#children + 1] = MenuSurface.image({
      layer = "background",
      at = { x = 0, y = 0 },
      visual = assert(browseBackgrounds[visibleCount]) --[[@as table<string, unknown>]],
    })

    -- One focus image: the box-cursor visual at its live anchor. A
    -- selection-entry clip frame replaces the visual while it plays.
    local focusRecord = assert(lower.focus) --[[@as table<string, unknown>]]
    local focusVisual = nil
    local focusAnchor = nil
    local selection = status.selection
    if type(selection) == "number" and selection >= 0 and selection < 6 then
      local slot = assert(preparedSlots[selection + 1], "mart browse slot geometry is generated")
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
      focusAnchor = anchorOf(assert(cancelSource.anchor) --[[@as table<string, unknown>]])
      focusVisual = focusRecord.cancel --[[@as table<string, unknown>]]
    end
    if focusVisual ~= nil then
      children[#children + 1] = MenuSurface.image({
        layer = "focus",
        at = focusAnchor,
        visual = focusVisual,
      })
    end
    children[#children + 1] = MenuSurface.text({
      layer = "footer",
      placement = {
        mode = "box",
        box = boxOf(assert(lower.pageBox) --[[@as table<string, unknown>]]),
      },
      value = tokensField(status.pageTokens, "page"),
      role = "system",
    })
    local balance = assert(lower.balance) --[[@as table<string, unknown>]]
    children[#children + 1] = MenuSurface.text({
      layer = "footer",
      placement = {
        mode = "box",
        box = boxOf(assert(balance.labelBox) --[[@as table<string, unknown>]]),
      },
      value = status.currency == "athlete_points" and labelField(labels, "pointsLabel")
        or labelField(labels, "moneyLabel"),
      role = "system",
    })
    children[#children + 1] = MenuSurface.text({
      layer = "footer",
      placement = {
        mode = "box",
        box = boxOf(assert(balance.valueBox) --[[@as table<string, unknown>]]),
      },
      value = tokensField(status.balanceTokens, "balance"),
      role = "system",
    })

    return MenuSurface.build(
      { "background", "controls", "focus", "entries", "footer" },
      MenuSurface.group({ children = children }),
      { commands = stageSpecs(prepared.commands, BROWSE_KINDS), textRoles = MART_TEXT_ROLES }
    )
  end

  local quantity = assert(lower.quantity, "mart lower pane carries the quantity panel") --[[@as table<string, unknown>]]
  local owned = assert(quantity.owned, "mart quantity panel carries its owned count") --[[@as table<string, unknown>]]
  local currentEntry = status.currentEntry
  local entryRecord = type(currentEntry) == "table" and currentEntry --[[@as table<string, unknown>]] or nil
  local backgrounds = assert(lower.backgrounds, "mart manifest carries its backgrounds") --[[@as table<string, unknown>]]

  if mode == "confirm" then
    local children = {
      MenuSurface.image({
        layer = "background",
        at = { x = 0, y = 0 },
        visual = assert(backgrounds.confirm, "mart manifest carries the confirm backdrop"),
      }),
    }
    for _, node in
      ipairs(SelectedItemAndOwned(quantity, owned, labels, entryRecord, tokensField(status.ownedTokens, "owned")))
    do
      children[#children + 1] = node
    end
    return MenuSurface.build(
      { "background", "content" },
      MenuSurface.group({ children = children }),
      { textRoles = MART_TEXT_ROLES }
    )
  end

  local maximum = status.maxQuantity
  assert(type(maximum) == "number", "mart status carries its maximum quantity")
  local maxQuantity = maximum --[[@as integer]]
  local quantityActive = state == "quantity" and not busy
  local unitVisible = maxQuantity > 1
  local tenVisible = maxQuantity >= 10

  -- Quantity states always carry their selected entry; a missing one
  -- is a status contract breach, not a blank panel. (The confirm mode
  -- above composes its panel around a possibly absent entry instead.)
  assert(entryRecord ~= nil, "quantity states carry their selected entry")

  local children = {
    MenuSurface.image({
      layer = "background",
      at = { x = 0, y = 0 },
      visual = assert(backgrounds.quantity, "mart manifest carries the quantity backdrop"),
    }),
  }
  for _, node in
    ipairs(SelectedItemAndOwned(quantity, owned, labels, entryRecord, tokensField(status.ownedTokens, "owned")))
  do
    children[#children + 1] = node
  end
  local digitBoxes = assert(quantity.digitBoxes, "mart quantity panel carries its digit boxes") --[[@as table<integer, unknown>]]
  children[#children + 1] = MenuSurface.text({
    layer = "content",
    placement = {
      mode = "box",
      box = boxOf(assert(quantity.totalBox) --[[@as table<string, unknown>]]),
    },
    value = tokensField(status.totalTokens, "total"),
    role = "stock",
  })
  children[#children + 1] = MenuSurface.text({
    layer = "content",
    placement = {
      mode = "box",
      box = boxOf(assert(digitBoxes[1]) --[[@as table<string, unknown>]]),
    },
    value = string.format("%02d", status.quantity --[[@as number]]):sub(1, 1),
    role = "stock",
  })
  children[#children + 1] = MenuSurface.text({
    layer = "content",
    placement = {
      mode = "box",
      box = boxOf(assert(digitBoxes[2]) --[[@as table<string, unknown>]]),
    },
    value = string.format("%02d", status.quantity --[[@as number]]):sub(2, 2),
    role = "stock",
  })

  -- Stepper and confirm identities are scoped to the entry and quantity
  -- they were pressed at: a keyboard change between down and up makes
  -- the held gesture stale instead of activating the new value.
  local quantityValue = status.quantity
  assert(type(quantityValue) == "number", "mart status carries its quantity")
  local identityScope = "quantity:" .. tostring(entryRecord.entryKey) .. ":" .. tostring(quantityValue) .. ":"
  local steppers = {
    { id = "increment10", delta = 10, visible = tenVisible },
    { id = "increment1", delta = 1, visible = unitVisible },
    { id = "decrement10", delta = -10, visible = tenVisible },
    { id = "decrement1", delta = -1, visible = unitVisible },
  }
  for _, stepper in ipairs(steppers) do
    if stepper.visible then
      local source = assert(quantity[stepper.id]) --[[@as table<string, unknown>]]
      children[#children + 1] = ImageButton({
        id = stepper.id,
        layer = "controls",
        identity = identityScope .. stepper.id,
        action = { kind = "adjust", delta = stepper.delta, control = stepper.id },
        hitRect = rectOf(assert(source.hitbox) --[[@as table<string, unknown>]]),
        anchor = anchorOf(assert(source.anchor) --[[@as table<string, unknown>]]),
        visual = amountVisual(manifest, source, status, stepper.id),
        touchable = quantityActive,
      })
    end
  end
  local confirmSource = assert(quantity.confirm) --[[@as table<string, unknown>]]
  children[#children + 1] = LabeledButton({
    id = "confirm",
    layer = "controls",
    identity = identityScope .. "confirm",
    action = { kind = "confirm" },
    hitRect = rectOf(assert(confirmSource.hitbox) --[[@as table<string, unknown>]]),
    anchor = anchorOf(assert(confirmSource.anchor) --[[@as table<string, unknown>]]),
    visual = controlVisual(manifest, confirmSource, "confirm", status),
    labelBox = boxOf(assert(quantity.buyLabelBox) --[[@as table<string, unknown>]]),
    label = labelField(labels, "buyLabel"),
    touchable = quantityActive,
  })
  local quantityCancelSource = assert(quantity.cancel) --[[@as table<string, unknown>]]
  children[#children + 1] = LabeledButton({
    id = "cancel",
    layer = "controls",
    identity = identityScope .. "cancel",
    action = { kind = "cancel" },
    hitRect = rectOf(assert(quantityCancelSource.hitbox) --[[@as table<string, unknown>]]),
    anchor = anchorOf(assert(quantityCancelSource.anchor) --[[@as table<string, unknown>]]),
    visual = controlVisual(manifest, quantityCancelSource, "cancel", status),
    labelBox = boxOf(assert(lower.cancelLabelBox) --[[@as table<string, unknown>]]),
    label = labelField(labels, "cancelLabel"),
    touchable = quantityActive,
  })

  return MenuSurface.build(
    { "background", "content", "controls", "footer" },
    MenuSurface.group({ children = children }),
    { commands = stageSpecs(prepared.commands, QUANTITY_KINDS), textRoles = MART_TEXT_ROLES }
  )
end

return MartMenuSurface
