-- Original solo blend workshop menu surface: one declarative MenuSurface
-- plan per stage over the detached workshop view, with the stage command
-- allowlist, stable action identities and the primitive fill/text painter
-- over the shared field text renderer. No domain state or input lives here.

local Aprijuice = require("libs.hgss.src.items.Aprijuice")
local FocusGraph = require("libs.ui.src.FocusGraph")
local LogicalSurface = require("libs.ui.src.LogicalSurface")
local MenuPainter = require("libs.hgss.src.ui.MenuPainter")
local MenuSurface = require("libs.ui.src.MenuSurface")

local LAYER_BACKGROUND = "background"
local LAYER_PANELS = "panels"
local LAYER_CONTENT = "content"
local LAYER_CONTROLS = "controls"
local LAYERS = { LAYER_BACKGROUND, LAYER_PANELS, LAYER_CONTENT, LAYER_CONTROLS }

local TEXT_ROLES = { title = true, label = true, value = true, action = true, muted = true }

local STAGE_KIND_LIST = {
  dashboard = { "add", "inspect", "ownServe", "openSupply", "close" },
  readyNotice = { "acknowledge", "close" },
  inspect = { "back" },
  supply = { "selectPreset", "back" },
  recipient = { "selectRecipient", "back" },
  confirm = { "commit", "back" },
  result = { "continue", "back" },
}

local FILL = {
  background = { r = 0.04, g = 0.11, b = 0.15, a = 1 },
  bar = { r = 0.07, g = 0.23, b = 0.29, a = 1 },
  panel = { r = 0.07, g = 0.21, b = 0.25, a = 1 },
  panelAlt = { r = 0.09, g = 0.27, b = 0.31, a = 1 },
  meter = { r = 0.04, g = 0.13, b = 0.17, a = 1 },
  accent = { r = 0.16, g = 0.55, b = 0.45, a = 1 },
  accentBright = { r = 0.24, g = 0.72, b = 0.58, a = 1 },
  disabled = { r = 0.11, g = 0.20, b = 0.23, a = 1 },
  focus = { r = 0.95, g = 0.78, b = 0.22, a = 1 },
  warning = { r = 0.55, g = 0.30, b = 0.18, a = 1 },
}

local STOCK_COLORS = {
  RED_APRICORN = { r = 0.78, g = 0.31, b = 0.27, a = 1 },
  YLW_APRICORN = { r = 0.86, g = 0.78, b = 0.31, a = 1 },
  BLU_APRICORN = { r = 0.31, g = 0.51, b = 0.82, a = 1 },
  GRN_APRICORN = { r = 0.35, g = 0.67, b = 0.39, a = 1 },
  PNK_APRICORN = { r = 0.86, g = 0.47, b = 0.63, a = 1 },
  WHT_APRICORN = { r = 0.90, g = 0.92, b = 0.92, a = 1 },
  BLK_APRICORN = { r = 0.31, g = 0.31, b = 0.35, a = 1 },
}

-- Original ink palettes over transparent glyph backgrounds: byte-valued
-- components shared with the field text mask shader.
local PALETTES = {
  title = {
    foreground = { r = 236, g = 250, b = 245 },
    shadow = { r = 18, g = 56, b = 54 },
    background = { r = 0, g = 0, b = 0, a = 0 },
  },
  label = {
    foreground = { r = 214, g = 242, b = 238 },
    shadow = { r = 14, g = 46, b = 50 },
    background = { r = 0, g = 0, b = 0, a = 0 },
  },
  value = {
    foreground = { r = 255, g = 242, b = 190 },
    shadow = { r = 40, g = 60, b = 60 },
    background = { r = 0, g = 0, b = 0, a = 0 },
  },
  action = {
    foreground = { r = 244, g = 255, b = 250 },
    shadow = { r = 10, g = 42, b = 36 },
    background = { r = 0, g = 0, b = 0, a = 0 },
  },
  muted = {
    foreground = { r = 155, g = 198, b = 198 },
    shadow = { r = 12, g = 36, b = 40 },
    background = { r = 0, g = 0, b = 0, a = 0 },
  },
}

local STAT_ROWS = {
  { key = "power", label = "Power" },
  { key = "skill", label = "Skill" },
  { key = "speed", label = "Speed" },
  { key = "jump", label = "Jump" },
  { key = "stamina", label = "Stamina" },
}
local STAT_LABELS = {
  power = "Power",
  skill = "Skill",
  speed = "Speed",
  jump = "Jump",
  stamina = "Stam",
}

local function rect(x, y, width, height)
  return { x = x, y = y, width = width, height = height }
end

local function box(x, y, width, height, alignment)
  return {
    x = x,
    y = y,
    width = width,
    height = height,
    alignment = alignment or "left",
    textX = 0,
    textY = 0,
  }
end

local function fill(layer, x, y, width, height, color)
  return MenuSurface.fill({
    layer = layer,
    rect = rect(x, y, width, height),
    color = color,
  })
end

local function text(layer, x, y, width, height, value, role, alignment)
  return MenuSurface.text({
    layer = layer,
    placement = { mode = "box", box = box(x, y, width, height, alignment) },
    value = tostring(value),
    role = role,
  })
end

local function controlFill(x, y, width, height, color)
  return MenuSurface.fill({ rect = rect(x, y, width, height), color = color })
end

local function controlText(x, y, width, height, value, role, alignment)
  return MenuSurface.text({
    placement = { mode = "box", box = box(x, y, width, height, alignment) },
    value = tostring(value),
    role = role,
  })
end

local function revisionScope(view)
  return tostring(view.mixer.revision)
end

local function flavorLines(flavors)
  return {
    "P" .. tostring(flavors.power) .. " Sk" .. tostring(flavors.skill) .. " Sp" .. tostring(flavors.speed),
    "J" .. tostring(flavors.jump) .. " St" .. tostring(flavors.stamina),
  }
end

local function flavorSummaryCompact(flavors)
  local lines = flavorLines(flavors)
  return lines[1] .. " " .. lines[2]
end

local function queueLines(queue)
  local codes = {}
  for index, key in ipairs(queue) do
    codes[index] = string.sub(key, 1, 3)
  end
  if #codes == 0 then
    return { "Nothing queued" }
  end
  local lines = {}
  local index = 1
  while index <= #codes do
    local last = math.min(#codes, index + 2)
    local chunk = {}
    for position = index, last do
      chunk[#chunk + 1] = codes[position]
    end
    lines[#lines + 1] = table.concat(chunk, " ")
    index = last + 1
  end
  return lines
end

local function rankName(stat)
  if type(stat) == "string" then
    return STAT_LABELS[stat] or stat
  end
  if stat == Aprijuice.MIXED then
    return "Mixed"
  end
  return "None"
end

---@param stage string
---@return string[]
local function stageKinds(stage)
  local kinds = STAGE_KIND_LIST[stage]
  assert(kinds ~= nil, "workshop stage " .. tostring(stage) .. " has no command allowlist")
  local copy = {}
  for index, kind in ipairs(kinds) do
    copy[index] = kind
  end
  return copy
end

local BlendWorkshopMenuSurface = {}
BlendWorkshopMenuSurface.stageKinds = stageKinds

local function assertExactKeys(action, allowed, id)
  assert(type(action) == "table", "workshop action on " .. id .. " must be a record")
  for key in pairs(action) do
    assert(allowed[key] == true, "workshop action on " .. id .. " has unknown field " .. tostring(key))
  end
end

local function assertIntegerField(value, name, id, minimum, maximum)
  assert(
    type(value) == "number" and value % 1 == 0 and value >= minimum and value <= maximum,
    "workshop action on " .. id .. " needs a valid " .. name
  )
end

local function assertStageField(action, id)
  assert(
    type(action.stage) == "string" and action.stage ~= "",
    "workshop action on " .. id .. " needs its stage identity"
  )
end

local function validateAdd(action, id)
  assertExactKeys(action, { kind = true, ingredientKey = true, revision = true }, id)
  assert(
    type(action.ingredientKey) == "string" and action.ingredientKey ~= "",
    "workshop action on " .. id .. " needs an ingredient key"
  )
  assertIntegerField(action.revision, "mixer revision", id, 0, 4294967295)
end

local function validateNavigation(action, id)
  assertExactKeys(action, { kind = true, revision = true }, id)
  assertIntegerField(action.revision, "mixer revision", id, 0, 4294967295)
end

local function validateStageNavigation(action, id)
  assertExactKeys(action, { kind = true, stage = true }, id)
  assertStageField(action, id)
end

local function validateAcknowledge(action, id)
  assertExactKeys(action, { kind = true, notice = true, revision = true }, id)
  assert(
    type(action.notice) == "string" and action.notice ~= "",
    "workshop action on " .. id .. " needs its notice identity"
  )
  assertIntegerField(action.revision, "mixer revision", id, 0, 4294967295)
end

local function validateSelectPreset(action, id)
  assertExactKeys(action, { kind = true, offerIndex = true, revision = true, price = true }, id)
  assertIntegerField(action.offerIndex, "preset index", id, 0, Aprijuice.PRESET_COUNT - 1)
  assertIntegerField(action.revision, "mixer revision", id, 0, 4294967295)
  assertIntegerField(action.price, "preset price", id, 0, 999999)
end

local function validateSelectRecipient(action, id)
  assertExactKeys(action, { kind = true, slot = true, partyRevision = true, revision = true, offerIndex = true }, id)
  assertIntegerField(action.slot, "party slot", id, 0, 5)
  assertIntegerField(action.partyRevision, "party revision", id, 0, 4294967295)
  assertIntegerField(action.revision, "mixer revision", id, 0, 4294967295)
  assertIntegerField(action.offerIndex, "offer index", id, 0, Aprijuice.OWN_INDEX)
end

local function validateCommit(action, id)
  assertExactKeys(action, {
    kind = true,
    offerIndex = true,
    slot = true,
    partyRevision = true,
    mixerRevision = true,
    price = true,
    confirmationId = true,
  }, id)
  assertIntegerField(action.offerIndex, "offer index", id, 0, Aprijuice.OWN_INDEX)
  assertIntegerField(action.slot, "party slot", id, 0, 5)
  assertIntegerField(action.partyRevision, "party revision", id, 0, 4294967295)
  assertIntegerField(action.mixerRevision, "mixer revision", id, 0, 4294967295)
  assertIntegerField(action.price, "review price", id, 0, 999999)
  assert(
    type(action.confirmationId) == "string" and action.confirmationId ~= "",
    "workshop action on " .. id .. " needs its confirmation identity"
  )
end

---@param handlers table<string, fun(action: table<string, unknown>, origin: string, event: table<string, unknown>?): unknown?>
---@return table<string, MenuSurface.CommandSpec>
local function commandSpecs(handlers)
  assert(type(handlers) == "table", "workshop command specs need their handlers")
  local function spec(kind, validate)
    local execute = handlers[kind]
    assert(type(execute) == "function", "workshop command " .. kind .. " needs an executable handler")
    return {
      gestures = { sameTargetRelease = true },
      validate = validate,
      execute = execute,
      draggedCancels = true,
    }
  end
  return {
    add = spec("add", validateAdd),
    inspect = spec("inspect", validateNavigation),
    ownServe = spec("ownServe", validateNavigation),
    openSupply = spec("openSupply", validateNavigation),
    close = spec("close", validateStageNavigation),
    acknowledge = spec("acknowledge", validateAcknowledge),
    back = spec("back", validateStageNavigation),
    selectPreset = spec("selectPreset", validateSelectPreset),
    selectRecipient = spec("selectRecipient", validateSelectRecipient),
    commit = spec("commit", validateCommit),
    continue = spec("continue", validateStageNavigation),
  }
end

local PREFERRED_FOCUS = {
  dashboard = { "inspect" },
  readyNotice = { "acknowledge", "close" },
  inspect = { "back" },
  supply = {},
  recipient = {},
  confirm = { "back" },
  result = { "continue" },
}

---@param stage string
---@param focusSet table<string, boolean>
---@param focusIds string[]
---@param currentId unknown
---@return string?
local function chooseFocus(stage, focusSet, focusIds, currentId)
  if type(currentId) == "string" and focusSet[currentId] == true then
    return currentId
  end
  for _, id in ipairs(PREFERRED_FOCUS[stage] or {}) do
    if focusSet[id] == true then
      return id
    end
  end
  return focusIds[1]
end

---@param view table<string, unknown>
---@param commands table<string, MenuSurface.CommandSpec>
---@return MenuSurface.Plan
---@return string? focusedId the selected focus against this candidate graph
local function resolvePlan(view, commands)
  assert(type(view) == "table", "workshop surface needs its detached view")
  assert(type(commands) == "table", "workshop surface needs the screen command binding")
  local stage = assert(view.stage, "workshop view carries its stage")
  local mixer = assert(view.mixer, "workshop view carries its mixer projection")
  local allowedKinds = stageKinds(stage)
  local subset = {}
  for _, kind in ipairs(allowedKinds) do
    subset[kind] = assert(commands[kind], "workshop stage binding needs its " .. kind .. " command")
  end

  local nodes = {}
  local focusIds = {}
  local focusRects = {}
  local function push(node)
    nodes[#nodes + 1] = node
  end
  local function addControl(props)
    local enabled = props.enabled ~= false
    local record = {
      id = props.id,
      identity = props.identity,
      layer = LAYER_CONTROLS,
      hitRect = props.rect,
      touchable = enabled,
      focusable = enabled,
      gesture = "sameTargetRelease",
      action = props.action,
      children = props.children,
    }
    nodes[#nodes + 1] = { control = record, rect = props.rect }
    if enabled then
      focusIds[#focusIds + 1] = props.id
      focusRects[props.id] = props.rect
    end
    return record
  end
  local function addButton(id, identity, action, r, label, color, enabled)
    local active = enabled ~= false
    return addControl({
      id = id,
      identity = identity,
      rect = r,
      action = action,
      enabled = active,
      children = {
        controlFill(r.x, r.y, r.width, r.height, active and (color or FILL.accent) or FILL.disabled),
        controlText(r.x, r.y, r.width, r.height, label, active and "action" or "muted", "center"),
      },
    })
  end
  local function addBackButton(stageName)
    local r = rect(96, 174, 64, 16)
    addButton("back", stageName .. ":back:" .. revisionScope(view), {
      kind = "back",
      stage = stageName,
    }, r, "Back", FILL.accent)
  end
  local function addHeader(title, rightText, message)
    push(fill(LAYER_PANELS, 0, 0, 256, 20, FILL.bar))
    if type(message) == "string" and message ~= "" then
      push(text(LAYER_CONTENT, 8, 2, 240, 16, message, "label", "left"))
      return
    end
    push(text(LAYER_CONTENT, 8, 2, 132, 16, title, "title", "left"))
    if type(rightText) == "string" and rightText ~= "" then
      push(text(LAYER_CONTENT, 136, 2, 112, 16, rightText, "value", "right"))
    end
  end
  push(fill(LAYER_BACKGROUND, 0, 0, 256, 192, FILL.background))

  if stage == "dashboard" then
    addHeader("Blend Workshop", "", view.message)
    local stock = assert(view.stock, "dashboard view carries stock rows")
    local queue = assert(mixer.queue, "dashboard mixer carries its pending queue")
    local flavors = assert(mixer.flavors, "dashboard mixer carries flavors")
    local queueFull = view.queueFull == true
    local capacity = assert(mixer.queueCapacity, "dashboard mixer carries its queue capacity")
    local queueText = queueFull and ("Queue full " .. #queue .. "/" .. tostring(capacity))
      or ("Pending " .. #queue .. "/" .. tostring(capacity))
    local flavorsText = flavorLines(flavors)

    push(fill(LAYER_PANELS, 4, 22, 112, 150, FILL.panel))
    push(fill(LAYER_PANELS, 4, 22, 112, 20, FILL.panelAlt))
    push(text(LAYER_CONTENT, 8, 24, 104, 15, "Ingredients", "label", "left"))
    local rowY = 44
    for _, row in ipairs(stock) do
      local dot = assert(STOCK_COLORS[row.key], "stock row " .. tostring(row.key) .. " has a workshop color")
      push(fill(LAYER_CONTENT, 8, rowY + 3, 8, 8, dot))
      push(text(LAYER_CONTENT, 18, rowY, 30, 14, row.label, "label", "left"))
      push(text(LAYER_CONTENT, 50, rowY, 20, 14, tostring(row.quantity), "value", "right"))
      local buttonRect = rect(74, rowY, 40, 14)
      addButton("add:" .. row.key, stage .. ":add:" .. row.key .. ":" .. revisionScope(view), {
        kind = "add",
        ingredientKey = row.key,
        revision = mixer.revision,
      }, buttonRect, "Add", FILL.accent, row.canAdd == true)
      rowY = rowY + 17
    end

    push(fill(LAYER_PANELS, 120, 22, 132, 150, FILL.panel))
    push(fill(LAYER_PANELS, 120, 22, 132, 20, FILL.panelAlt))
    push(text(LAYER_CONTENT, 124, 24, 120, 15, "Blend", "label", "left"))
    push(text(LAYER_CONTENT, 124, 44, 128, 14, queueText, "value", "left"))
    local lines = queueLines(queue)
    push(text(LAYER_CONTENT, 124, 58, 128, 14, lines[1] or "", "label", "left"))
    if lines[2] ~= nil then
      push(text(LAYER_CONTENT, 124, 72, 128, 14, lines[2], "muted", "left"))
    end
    local meterWidth = 128
    local progress = math.max(0, math.min(mixer.mixProgress, mixer.mixThreshold))
    local progressWidth = math.floor(meterWidth * progress / mixer.mixThreshold + 0.5)
    push(fill(LAYER_CONTENT, 124, 88, meterWidth, 7, FILL.meter))
    if progressWidth > 0 then
      push(fill(LAYER_CONTENT, 124, 88, progressWidth, 7, FILL.accentBright))
    end
    push(
      text(LAYER_CONTENT, 124, 97, 128, 14, "Step " .. mixer.mixProgress .. "/" .. mixer.mixThreshold, "muted", "left")
    )
    push(text(LAYER_CONTENT, 124, 111, 128, 14, "Servings " .. mixer.servings, "value", "left"))
    push(text(LAYER_CONTENT, 124, 125, 128, 14, "Mildness " .. mixer.mildness, "value", "left"))
    push(text(LAYER_CONTENT, 124, 139, 128, 14, flavorsText[1], "muted", "left"))
    push(text(LAYER_CONTENT, 124, 153, 128, 14, flavorsText[2], "muted", "left"))

    local bottomY = 174
    local bottomHeight = 16
    addButton("inspect", stage .. ":inspect:" .. revisionScope(view), {
      kind = "inspect",
      revision = mixer.revision,
    }, rect(4, bottomY, 64, bottomHeight), "Inspect", FILL.accent)
    addButton("ownServe", stage .. ":ownServe:" .. revisionScope(view), {
      kind = "ownServe",
      revision = mixer.revision,
    }, rect(70, bottomY, 58, bottomHeight), "Serve", FILL.accent, mixer.servings > 0)
    addButton("openSupply", stage .. ":openSupply:" .. revisionScope(view), {
      kind = "openSupply",
      revision = mixer.revision,
    }, rect(130, bottomY, 58, bottomHeight), "Supply", FILL.accent)
    addButton("close", stage .. ":close:" .. revisionScope(view), {
      kind = "close",
      stage = stage,
    }, rect(190, bottomY, 58, bottomHeight), "Close", FILL.accent)
  elseif stage == "readyNotice" then
    addHeader("Blend Ready", "", view.message)
    push(fill(LAYER_PANELS, 28, 44, 200, 98, FILL.panelAlt))
    push(text(LAYER_CONTENT, 36, 52, 184, 16, "Blend ready", "title", "left"))
    local noticeText = mixer.notice == "revised" and "Blend revised." or "Fresh blend ready."
    push(text(LAYER_CONTENT, 36, 72, 184, 16, noticeText, "label", "left"))
    push(
      text(
        LAYER_CONTENT,
        36,
        90,
        184,
        14,
        "Servings " .. mixer.servings .. "  Mild " .. mixer.mildness,
        "muted",
        "left"
      )
    )
    addButton("acknowledge", stage .. ":acknowledge:" .. tostring(mixer.notice) .. ":" .. revisionScope(view), {
      kind = "acknowledge",
      notice = assert(mixer.notice, "a ready notice carries its discriminator"),
      revision = mixer.revision,
    }, rect(40, 116, 88, 16), "Dismiss", FILL.accent)
    addButton("close", stage .. ":close:" .. tostring(mixer.notice) .. ":" .. revisionScope(view), {
      kind = "close",
      stage = stage,
    }, rect(136, 116, 80, 16), "Close", FILL.accent)
  elseif stage == "inspect" then
    addHeader("Inspect", "", view.message)
    local inspect = assert(view.inspect, "inspect view carries the live inspection record")
    local flavors = assert(inspect.flavors, "inspection carries flavors")
    local rank = assert(inspect.rank, "inspection carries the project ranking")
    push(fill(LAYER_PANELS, 4, 22, 248, 146, FILL.panel))
    push(text(LAYER_CONTENT, 10, 26, 120, 15, "Flavors", "label", "left"))
    local rowY = 46
    for _, stat in ipairs(STAT_ROWS) do
      local value = assert(flavors[stat.key], "inspection flavor " .. stat.key .. " is present")
      push(text(LAYER_CONTENT, 8, rowY, 64, 14, stat.label, "label", "left"))
      push(text(LAYER_CONTENT, 72, rowY, 20, 14, tostring(value), "value", "right"))
      local barWidth = 52
      local filledWidth = math.floor(barWidth * math.max(0, math.min(63, value)) / 63 + 0.5)
      push(fill(LAYER_CONTENT, 96, rowY + 4, barWidth, 8, FILL.meter))
      if filledWidth > 0 then
        push(fill(LAYER_CONTENT, 96, rowY + 4, filledWidth, 8, FILL.accentBright))
      end
      rowY = rowY + 18
    end
    push(fill(LAYER_PANELS, 156, 36, 88, 116, FILL.panelAlt))
    push(text(LAYER_CONTENT, 160, 40, 80, 14, "Ranking", "label", "left"))
    for index = 1, 3 do
      local entry = assert(rank.entries[index], "ranking carries entry " .. index)
      push(
        text(
          LAYER_CONTENT,
          160,
          58 + (index - 1) * 24,
          80,
          14,
          rankName(entry.stat) .. " " .. entry.amount,
          "label",
          "left"
        )
      )
      push(text(LAYER_CONTENT, 160, 72 + (index - 1) * 24, 80, 14, "Rank " .. entry.strength, "value", "left"))
    end
    push(text(LAYER_CONTENT, 10, 138, 120, 14, "Mildness " .. inspect.mildness, "value", "left"))
    push(text(LAYER_CONTENT, 140, 138, 104, 14, "Servings " .. inspect.servings, "value", "left"))
    push(
      text(
        LAYER_CONTENT,
        10,
        152,
        236,
        14,
        "Pending " .. #inspect.queue .. "  Step " .. inspect.mixProgress .. "/" .. tostring(mixer.mixThreshold),
        "muted",
        "left"
      )
    )
    addBackButton(stage)
  elseif stage == "supply" then
    addHeader("Supply", "Wallet " .. tostring(view.wallet))
    local offers = assert(view.offers, "supply view carries preset quotes")
    local rowY = 24
    for _, quote in ipairs(offers) do
      local rowRect = rect(6, rowY, 244, 26)
      local offer = assert(quote.offer, "preset quote carries its domain offer")
      local flavors = assert(offer.flavors, "preset offer carries flavors")
      addControl({
        id = "preset:" .. quote.index,
        identity = stage .. ":preset:" .. quote.index .. ":" .. quote.revision .. ":" .. quote.price,
        rect = rowRect,
        action = {
          kind = "selectPreset",
          offerIndex = quote.index,
          revision = quote.revision,
          price = quote.price,
        },
        children = {
          controlFill(rowRect.x, rowRect.y, rowRect.width, rowRect.height, FILL.panelAlt),
          controlText(
            10,
            rowY,
            170,
            14,
            "Preset " .. (quote.index + 1) .. "  Mild " .. offer.mildness,
            "label",
            "left"
          ),
          controlText(10, rowY + 12, 230, 14, flavorSummaryCompact(flavors), "muted", "left"),
          controlText(188, rowY, 56, 14, tostring(quote.price), "value", "right"),
        },
      })
      rowY = rowY + 27
    end
    local hint = type(view.message) == "string" and view.message ~= "" and view.message or "Choose a preset drink."
    push(text(LAYER_CONTENT, 10, 159, 236, 14, hint, "muted", "left"))
    addBackButton(stage)
  elseif stage == "recipient" then
    local sourceIndex = assert(view.sourceOfferIndex, "recipient view names its source offer")
    local sourceText = sourceIndex == Aprijuice.OWN_INDEX and "Own blend" or ("Preset " .. (sourceIndex + 1))
    addHeader("Recipient", sourceText)
    local recipients = assert(view.recipients, "recipient view lists party recipients")
    push(fill(LAYER_PANELS, 4, 22, 248, 130, FILL.panel))
    if #recipients == 0 then
      push(text(LAYER_CONTENT, 14, 52, 228, 16, "No party members available.", "label", "left"))
    end
    local rowY = 26
    for _, recipient in ipairs(recipients) do
      local rowRect = rect(8, rowY, 240, 16)
      local name = tostring(recipient.name)
      local eligible = recipient.eligible == true
      addControl({
        id = "recipient:" .. recipient.slot,
        identity = stage .. ":recipient:" .. recipient.slot .. ":" .. tostring(view.partyRevision) .. ":" .. tostring(
          mixer.revision
        ) .. ":" .. tostring(sourceIndex),
        rect = rowRect,
        enabled = eligible,
        action = {
          kind = "selectRecipient",
          slot = recipient.slot,
          partyRevision = view.partyRevision,
          revision = mixer.revision,
          offerIndex = sourceIndex,
        },
        children = {
          controlFill(rowRect.x, rowRect.y, rowRect.width, rowRect.height, eligible and FILL.panelAlt or FILL.disabled),
          controlText(14, rowY, 150, 15, (recipient.slot + 1) .. ". " .. name, eligible and "label" or "muted", "left"),
          controlText(190, rowY, 54, 15, eligible and "Ready" or "Egg", eligible and "action" or "muted", "right"),
        },
      })
      rowY = rowY + 20
    end
    local hint = type(view.message) == "string" and view.message ~= "" and view.message or "Choose a recipient."
    push(text(LAYER_CONTENT, 10, 155, 236, 14, hint, "muted", "left"))
    addBackButton(stage)
  elseif stage == "confirm" then
    addHeader("Review", "Wallet " .. tostring(view.wallet))
    local confirmation = assert(view.confirmation, "confirm view carries its captured review")
    local offer = assert(confirmation.offer, "review carries the selected offer record")
    local flavors = assert(offer.flavors, "review offer carries flavors")
    local sourceText = confirmation.offerIndex == Aprijuice.OWN_INDEX and "Own blend"
      or ("Preset " .. (confirmation.offerIndex + 1))
    push(fill(LAYER_PANELS, 4, 22, 248, 130, FILL.panel))
    push(text(LAYER_CONTENT, 10, 26, 236, 14, sourceText, "label", "left"))
    push(
      text(
        LAYER_CONTENT,
        10,
        42,
        236,
        14,
        "To " .. tostring(confirmation.recipientName) .. " (slot " .. (confirmation.slot + 1) .. ")",
        "label",
        "left"
      )
    )
    push(
      text(
        LAYER_CONTENT,
        10,
        58,
        236,
        14,
        "Mild " .. offer.mildness .. "  Own servings " .. confirmation.servings,
        "value",
        "left"
      )
    )
    push(text(LAYER_CONTENT, 10, 74, 236, 14, flavorSummaryCompact(flavors), "muted", "left"))
    local costText = confirmation.offerIndex == Aprijuice.OWN_INDEX and "Own serving - no charge"
      or ("Cost " .. confirmation.price .. "  Wallet " .. tostring(view.wallet))
    push(text(LAYER_CONTENT, 10, 92, 236, 14, costText, "value", "left"))
    if type(confirmation.reason) == "string" and confirmation.reason ~= "" then
      push(text(LAYER_CONTENT, 10, 110, 236, 14, confirmation.reason, "label", "left"))
    end
    local hint = type(view.message) == "string" and view.message ~= "" and view.message or "Confirm or go back."
    push(text(LAYER_CONTENT, 10, 132, 236, 14, hint, "muted", "left"))
    local backRect = rect(24, 174, 72, 16)
    addButton("back", stage .. ":back:" .. tostring(confirmation.confirmationId), {
      kind = "back",
      stage = stage,
    }, backRect, "Back", FILL.accent)
    local commitRect = rect(160, 174, 72, 16)
    local blocked = type(confirmation.reason) == "string" and confirmation.reason ~= ""
    addButton("commit", stage .. ":commit:" .. tostring(confirmation.confirmationId), {
      kind = "commit",
      offerIndex = confirmation.offerIndex,
      slot = confirmation.slot,
      partyRevision = confirmation.partyRevision,
      mixerRevision = confirmation.mixerRevision,
      price = confirmation.price,
      confirmationId = confirmation.confirmationId,
    }, commitRect, "Confirm", FILL.accentBright, not blocked)
  elseif stage == "result" then
    addHeader("Result", "", view.message)
    local result = assert(view.result, "result view carries its committed result")
    local modifiers = assert(result.aprijuice, "result carries committed modifiers")
    local sourceText = result.offerIndex == Aprijuice.OWN_INDEX and "Own blend served"
      or ("Preset " .. (result.offerIndex + 1) .. " served")
    push(fill(LAYER_PANELS, 4, 22, 248, 146, FILL.panel))
    push(text(LAYER_CONTENT, 10, 28, 236, 14, sourceText, "label", "left"))
    push(
      text(
        LAYER_CONTENT,
        10,
        46,
        236,
        14,
        "Served " .. tostring(result.recipientName) .. " (slot " .. (result.slot + 1) .. ")",
        "label",
        "left"
      )
    )
    local chargeText = result.charged ~= nil and result.charged > 0 and ("Charged " .. result.charged) or "No charge"
    push(text(LAYER_CONTENT, 10, 64, 236, 14, chargeText, "value", "left"))
    push(text(LAYER_CONTENT, 10, 82, 236, 14, "Own servings left " .. result.servings, "value", "left"))
    push(text(LAYER_CONTENT, 10, 100, 236, 14, "Recipient effect", "label", "left"))
    push(
      text(
        LAYER_CONTENT,
        10,
        116,
        236,
        14,
        "P" .. modifiers.power .. " St" .. modifiers.stamina .. " Sk" .. modifiers.skill,
        "muted",
        "left"
      )
    )
    push(text(LAYER_CONTENT, 10, 132, 236, 14, "J" .. modifiers.jump .. " Sp" .. modifiers.speed, "muted", "left"))
    addButton("back", stage .. ":back:" .. result.offerIndex .. ":" .. result.slot, {
      kind = "back",
      stage = stage,
    }, rect(24, 174, 72, 16), "Back", FILL.accent)
    addButton("continue", stage .. ":continue:" .. result.offerIndex .. ":" .. result.slot, {
      kind = "continue",
      stage = stage,
    }, rect(160, 174, 72, 16), "Continue", FILL.accentBright)
  else
    error("workshop surface has no stage " .. tostring(stage), 0)
  end

  local focusSet = {}
  for _, id in ipairs(focusIds) do
    focusSet[id] = true
  end
  local focusedId = chooseFocus(stage, focusSet, focusIds, view.focusId)
  local children = {}
  for _, entry in ipairs(nodes) do
    if type(entry) == "table" and entry.control ~= nil then
      local props = entry.control
      local childNodes = props.children or {}
      if props.id == focusedId then
        local focusedChildren = {}
        for _, child in ipairs(childNodes) do
          focusedChildren[#focusedChildren + 1] = child
        end
        local borderRect = assert(entry.rect, "focused control carries its rectangle")
        local thickness = 2
        focusedChildren[#focusedChildren + 1] =
          controlFill(borderRect.x, borderRect.y, borderRect.width, thickness, FILL.focus)
        focusedChildren[#focusedChildren + 1] = controlFill(
          borderRect.x,
          borderRect.y + borderRect.height - thickness,
          borderRect.width,
          thickness,
          FILL.focus
        )
        focusedChildren[#focusedChildren + 1] =
          controlFill(borderRect.x, borderRect.y, thickness, borderRect.height, FILL.focus)
        focusedChildren[#focusedChildren + 1] = controlFill(
          borderRect.x + borderRect.width - thickness,
          borderRect.y,
          thickness,
          borderRect.height,
          FILL.focus
        )
        childNodes = focusedChildren
      end
      children[#children + 1] = MenuSurface.control({
        id = props.id,
        identity = props.identity,
        layer = props.layer,
        hitRect = props.hitRect,
        touchable = props.touchable,
        focusable = props.focusable,
        gesture = props.gesture,
        action = props.action,
        children = childNodes,
      })
    else
      children[#children + 1] = entry
    end
  end

  local candidates = {}
  for index, id in ipairs(focusIds) do
    candidates[index] = { id = id, rect = assert(focusRects[id]), order = index }
  end
  local focus = {}
  for _, id in ipairs(focusIds) do
    local links = {}
    for _, direction in ipairs({ "up", "down", "left", "right" }) do
      local nextId = FocusGraph.spatialCandidate(assert(focusRects[id]), candidates, direction)
      links[direction] = nextId ~= nil and { nextId } or {}
    end
    focus[id] = links
  end

  local plan = MenuSurface.build(LAYERS, MenuSurface.group({ children = children }), {
    focus = focus,
    commands = subset,
    textRoles = TEXT_ROLES,
    strictHitRects = true,
  })
  return plan, focusedId
end

---@param view table<string, unknown>
---@param plan MenuSurface.Plan
---@return string?
function BlendWorkshopMenuSurface.effectiveFocusId(view, plan)
  assert(type(view) == "table", "workshop focus resolution needs its semantic view")
  assert(MenuSurface.isPlan(plan), "workshop focus resolution needs its admitted plan")
  local focusIds = {}
  local focusSet = {}
  for _, target in ipairs(MenuSurface.targets(plan)) do
    if target.focusable == true then
      focusIds[#focusIds + 1] = target.id
      focusSet[target.id] = true
    end
  end
  return chooseFocus(assert(view.stage, "workshop view carries its stage"), focusSet, focusIds, view.focusId)
end

---@param resources table<string, unknown>
---@param _ table<string, unknown>|nil
---@param plan table<string, unknown>
local function renderPlan(resources, _, plan)
  assert(type(resources) == "table", "workshop drawing needs its borrowed resources")
  assert(type(plan) == "table" and type(plan.content) == "table", "workshop drawing needs its accepted plan")
  local surface = assert(plan.content.menuSurface, "workshop painting needs its admitted menu surface")
  assert(MenuSurface.isPlan(surface), "workshop painting requires its admitted menu surface")
  local graphics = assert(resources.graphics, "workshop drawing borrows the host graphics namespace")
  local renderer = assert(resources.textRenderer, "workshop drawing borrows the shared field text renderer")
  assert(
    type(renderer.drawTextWithPalette) == "function" and type(renderer.textWidth) == "function",
    "workshop drawing needs the shared field text renderer"
  )
  local function drawText(value, role, placement)
    assert(type(value) == "string" and value ~= "", "workshop text op carries its label")
    local line = value --[[@as string]]
    local palette = assert(PALETTES[role], "workshop text role " .. tostring(role) .. " has a palette")
    local width = renderer:textWidth(line)
    local snap = placement.alignment == "center" and math.floor or nil
    local x = MenuSurface.alignedTextX(placement, width, snap)
    local y
    if placement.mode == "box" then
      y = placement.box.y + placement.box.textY
    else
      y = assert(placement.at, "workshop point text carries its anchor").y
    end
    renderer:drawTextWithPalette(line, x, y, palette)
  end
  local function drawClip(clipRect, draw)
    LogicalSurface.clip(graphics, clipRect, draw)
  end
  local painter = MenuPainter.new(graphics, {
    text = drawText,
    clip = drawClip,
  })
  MenuSurface.draw(surface, painter)
end

BlendWorkshopMenuSurface.commandSpecs = commandSpecs
BlendWorkshopMenuSurface.resolve = resolvePlan
BlendWorkshopMenuSurface.render = renderPlan

return BlendWorkshopMenuSurface
