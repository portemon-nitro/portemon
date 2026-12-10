-- Party context-menu surface projection: static per-kind/count geometry
-- is admitted once with `prepare` (touch rects, directional links, frame
-- anchors, text boxes, frame visuals, and per-treatment ink colors),
-- then each live menu state resolves only focus/press appearance,
-- labels, and row identities against it. Text boxes use the shared
-- box-relative convention: textX is 0 and textY carries the source
-- four-pixel cancel-label adjustment. Pure module: no love, no asset
-- loads, no action policy; the plan borrows generated frame records by
-- reference and copies geometry.

local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local MenuSurface = require("libs.ui.src.MenuSurface")

---@class PartyMenuSurface.Entry
---@field kind string
---@field label string

---@class PartyMenuSurface.Pressed
---@field index integer
---@field phase string

---@class PartyMenuSurface.Spec
---@field kind "topLevel"|"subcontext"
---@field entries PartyMenuSurface.Entry[]
---@field focused integer
---@field pressed PartyMenuSurface.Pressed?
---@field slot integer
---@field revision integer

---@class PartyMenuSurface.TouchRect
---@field top number
---@field bottom number
---@field left number
---@field right number

---@class PartyMenuSurface.PreparedEntry
---@field style string
---@field visuals table<string, table<string, unknown>>
---@field colors table<string, MenuSurface.Color>

---@class PartyMenuSurface.Prepared
---@field preparedPartyMenuSurface true
---@field kind string
---@field count integer
---@field surface MenuSurface.Prepared
---@field entries PartyMenuSurface.PreparedEntry[]

local PartyMenuSurface = {}

local PANE_EDGE = 256

---@param value unknown
---@return boolean
local function isInteger(value)
  if type(value) ~= "number" then
    return false
  end
  local number = value --[[@as number]]
  return number == number and number > -math.huge and number < math.huge and number % 1 == 0
end

---@param record table<string, unknown>
---@param field string
---@param context string
---@return number
local function numberField(record, field, context)
  local value = record[field]
  assert(type(value) == "number", context .. " carries a numeric " .. field)
  return value --[[@as number]]
end

---@param value unknown
---@param context string
---@return MenuSurface.Rect
local function copyRect(value, context)
  assert(type(value) == "table", context .. " is a rectangle")
  local record = value --[[@as table<string, unknown>]]
  return LayoutGeometry.rect({
    x = numberField(record, "x", context),
    y = numberField(record, "y", context),
    width = numberField(record, "width", context),
    height = numberField(record, "height", context),
  }, context)
end

---@param touch PartyMenuSurface.TouchRect
---@return MenuSurface.Rect
local function touchToRect(touch)
  local right = touch.right
  if right == 0 then
    right = PANE_EDGE
  end
  return {
    x = touch.left,
    y = touch.top,
    width = right - touch.left,
    height = touch.bottom - touch.top,
  }
end

---@param record table<string, unknown>
---@param direction string
---@param count integer
---@param context string
---@return string[]
local function directionIds(record, direction, count, context)
  local link = record[direction]
  if link == nil then
    return {}
  end
  assert(isInteger(link), context .. " " .. direction .. " link addresses a real entry")
  local index = link --[[@as integer]]
  assert(index >= 1 and index <= count, context .. " " .. direction .. " link addresses a real entry")
  return { "entry:" .. index }
end

---@param focused boolean
---@param phase string?
---@return string frameState
---@return string treatment
local function artFor(focused, phase)
  if phase == "pressed" then
    return "pressed", "raised"
  end
  if phase == "selected" or phase == "armed" then
    return "selected", "depressed"
  end
  if focused then
    return "selected", "depressed"
  end
  return "raised", "raised"
end

---@param kind string
---@param slot integer
---@param revision integer
---@param index integer
---@param entryKind string
---@return string
local function rowIdentity(kind, slot, revision, index, entryKind)
  return table.concat({ kind, tostring(slot), tostring(revision), tostring(index), entryKind }, ":")
end

---@param manifest table<string, unknown> the validated party presentation manifest
---@param kind string "topLevel" or "subcontext"
---@param count integer the entry count this variant serves
---@return PartyMenuSurface.Prepared
function PartyMenuSurface.prepare(manifest, kind, count)
  assert(type(manifest) == "table", "the party menu surface requires its manifest")
  assert(kind == "topLevel" or kind == "subcontext", "party menus stay in the top-level/subcontext set")
  assert(isInteger(count) and count >= 1, "party menu surfaces carry at least one entry")
  local entryCount = count --[[@as integer]]
  local contextMenu = assert(manifest.contextMenu, "the party manifest carries context menus")
  assert(type(contextMenu) == "table", "the party manifest carries context menus")
  local section = assert(contextMenu[kind], "the party manifest carries the " .. kind .. " menu section")
  assert(type(section) == "table", "the party manifest carries the " .. kind .. " menu section")
  local records = assert(section[entryCount], "unsupported " .. kind .. " menu count " .. tostring(entryCount))
  assert(type(records) == "table", "unsupported " .. kind .. " menu count " .. tostring(entryCount))
  local frames = assert(contextMenu.frames, "context menus carry button frames")
  assert(type(frames) == "table", "context menus carry button frames")
  local textRoles = assert(contextMenu.textRoles, "context menus carry semantic text roles")
  assert(type(textRoles) == "table", "context menus carry semantic text roles")

  ---@type MenuSurface.ControlDefinition[]
  local controls = {}
  ---@type PartyMenuSurface.PreparedEntry[]
  local entries = {}
  for index = 1, entryCount do
    local context = "party menu entry " .. index
    local record = records[index]
    assert(type(record) == "table", context .. " carries its generated record")
    local generated = record --[[@as table<string, unknown>]]
    local textRect = copyRect(generated.textRect, context .. " text rectangle")
    local frameRect = copyRect(generated.frameRect, context .. " frame rectangle")
    local frameShape = generated.frameShape
    assert(type(frameShape) == "string" and frameShape ~= "", context .. " names its frame shape")
    local style = generated.style
    assert(type(style) == "string" and style ~= "", context .. " names its style")
    local touchValue = assert(generated.touch, context .. " carries its touch target")
    assert(type(touchValue) == "table", context .. " carries its touch target")
    local touchRecord = touchValue --[[@as table<string, unknown>]]
    ---@type PartyMenuSurface.TouchRect
    local touch = {
      top = numberField(touchRecord, "top", context .. " touch target"),
      bottom = numberField(touchRecord, "bottom", context .. " touch target"),
      left = numberField(touchRecord, "left", context .. " touch target"),
      right = numberField(touchRecord, "right", context .. " touch target"),
    }

    local frameGroup = frames[frameShape]
    assert(type(frameGroup) == "table", "context menus carry the " .. frameShape .. " frame")
    ---@type table<string, table<string, unknown>>
    local visuals = {}
    for _, frameState in ipairs({ "pressed", "selected", "raised" }) do
      local visual = frameGroup[frameState]
      assert(type(visual) == "table", "context menus carry the " .. frameState .. " frame")
      visuals[frameState] = visual --[[@as table<string, unknown>]]
    end
    local styleRoles = textRoles[style]
    assert(type(styleRoles) == "table", "context menus carry the " .. tostring(style) .. " role")
    ---@type table<string, MenuSurface.Color>
    local colors = {}
    for _, treatment in ipairs({ "raised", "depressed" }) do
      local roleRecord = styleRoles[treatment]
      assert(type(roleRecord) == "table", "context " .. tostring(style) .. " carries the " .. treatment .. " role")
      local roleTable = roleRecord --[[@as table<string, unknown>]]
      local backgroundValue = assert(roleTable.background, "context roles carry their background")
      assert(type(backgroundValue) == "table", "context roles carry their background")
      local background = backgroundValue --[[@as table<string, unknown>]]
      colors[treatment] = {
        r = numberField(background, "r", "context role background") / 255,
        g = numberField(background, "g", "context role background") / 255,
        b = numberField(background, "b", "context role background") / 255,
        a = 1,
      }
    end

    local isCancel = style == "cancel"
    controls[index] = {
      id = "entry:" .. index,
      hitRect = touchToRect(touch),
      neighbors = {
        up = directionIds(generated, "up", entryCount, context),
        down = directionIds(generated, "down", entryCount, context),
        left = directionIds(generated, "left", entryCount, context),
        right = directionIds(generated, "right", entryCount, context),
      },
      parts = {
        { id = "ink", pass = "fill", kind = "fill", rect = textRect },
        { id = "button", pass = "frame", kind = "image", anchor = { x = frameRect.x, y = frameRect.y } },
        {
          id = "caption",
          pass = "label",
          kind = "text",
          box = {
            x = textRect.x,
            y = textRect.y,
            width = textRect.width,
            height = textRect.height,
            alignment = isCancel and "center" or "left",
            textX = 0,
            textY = isCancel and 4 or 0,
          },
        },
      },
    }
    entries[index] = { style = style, visuals = visuals, colors = colors }
  end

  return {
    preparedPartyMenuSurface = true,
    kind = kind,
    count = entryCount,
    surface = MenuSurface.prepare({
      order = "byControl",
      passes = { "fill", "frame", "label" },
      controls = controls,
    }),
    entries = entries,
  }
end

---@param prepared PartyMenuSurface.Prepared
---@param spec PartyMenuSurface.Spec the live open-menu facts
---@return MenuSurface.Plan
function PartyMenuSurface.resolvePrepared(prepared, spec)
  assert(
    type(prepared) == "table" and prepared.preparedPartyMenuSurface == true,
    "the party menu surface requires a prepared variant"
  )
  assert(type(spec) == "table", "the party menu surface requires its specification")
  local kind = spec.kind
  assert(kind == "topLevel" or kind == "subcontext", "party menus stay in the top-level/subcontext set")
  assert(kind == prepared.kind, "party menu spec kind matches the prepared variant")
  local entries = spec.entries
  assert(type(entries) == "table" and #entries > 0, "party menu surfaces carry at least one entry")
  local count = #entries
  assert(count == prepared.count, "party menu spec count matches the prepared variant")
  assert(isInteger(spec.focused) and spec.focused >= 1 and spec.focused <= count, "party menus focus a real entry")
  assert(isInteger(spec.slot) and spec.slot >= 0, "party menu surfaces address a real slot")
  assert(isInteger(spec.revision), "party menu surfaces carry their revision")
  local pressed = spec.pressed
  if pressed ~= nil then
    assert(type(pressed) == "table", "party menu presses are records")
    assert(
      isInteger(pressed.index) and pressed.index >= 1 and pressed.index <= count,
      "party menu presses address a real entry"
    )
    assert(
      pressed.phase == "armed" or pressed.phase == "pressed" or pressed.phase == "selected",
      "party menu presses carry a named phase"
    )
  end

  ---@type MenuSurface.Bindings
  local bindings = { controls = {} }
  for index = 1, count do
    local entry = entries[index]
    assert(type(entry) == "table", "party menu entry " .. index .. " is a record")
    assert(type(entry.kind) == "string" and entry.kind ~= "", "party menu entry " .. index .. " carries its kind")
    assert(type(entry.label) == "string", "party menu entry " .. index .. " carries its label")
    local phase = nil
    if pressed ~= nil and pressed.index == index then
      phase = pressed.phase
    end
    local frameState, treatment = artFor(index == spec.focused, phase)
    local metadata = prepared.entries[index]
    local style = metadata.style
    bindings.controls["entry:" .. index] = {
      identity = rowIdentity(kind, spec.slot, spec.revision, index, entry.kind),
      visible = true,
      touchable = true,
      focusable = true,
      parts = {
        ink = { color = metadata.colors[treatment] },
        button = { visual = metadata.visuals[frameState] },
        caption = { value = entry.label, role = style .. ":" .. treatment },
      },
    }
  end

  return MenuSurface.resolve(prepared.surface, bindings)
end

---@param manifest table<string, unknown> the validated party presentation manifest
---@param spec PartyMenuSurface.Spec the live open-menu facts
---@return MenuSurface.Plan
function PartyMenuSurface.resolve(manifest, spec)
  assert(type(spec) == "table", "the party menu surface requires its specification")
  local entries = spec.entries
  assert(type(entries) == "table" and #entries > 0, "party menu surfaces carry at least one entry")
  local prepared = PartyMenuSurface.prepare(manifest, spec.kind, #entries)
  return PartyMenuSurface.resolvePrepared(prepared, spec)
end

-- The one status-to-spec extraction shared by the field and battle
-- owners: nil outside the menu states, otherwise the live facts the
-- prepared variant resolves from.
---@param view table<string, unknown> a party controller snapshot
---@return PartyMenuSurface.Spec?
function PartyMenuSurface.specFromStatus(view)
  assert(type(view) == "table", "party views carry their projection")
  local state = view.state
  if state ~= "context" and state ~= "item_context" and state ~= "mail_context" then
    return nil
  end
  local nested = assert(view.view, "party views carry their projection")
  assert(type(nested) == "table", "party views carry their projection")
  local nestedRecord = nested --[[@as table<string, unknown>]]
  ---@type PartyMenuSurface.Spec
  return {
    kind = state == "context" and "topLevel" or "subcontext",
    entries = assert(view.menu, "open menu views carry their entries"),
    focused = assert(view.menuIndex, "open menu views carry their focus"),
    pressed = view.menuPress,
    slot = assert(view.menuSlot, "open menu views carry their slot"),
    revision = assert(nestedRecord["revision"], "party views carry their revision"),
  }
end

return PartyMenuSurface
