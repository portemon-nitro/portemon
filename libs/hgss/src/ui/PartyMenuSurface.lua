-- Party context-menu composition over the shared typed menu surface: one
-- reusable row component over the generated per-kind/count geometry,
-- built per spec into an admitted plan. Static generated records are
-- normalized once per kind/count; dynamic facts (frame state, ink
-- treatment, label, identity) are ordinary Lua values captured by the
-- component. Construction is pure with respect to every live owner:
-- callers compare specs with `key`, build a candidate with `resolve`,
-- and publish the candidate into their own per-open interaction only
-- after their wider candidate validates. Pure module: no love, no
-- asset loads, no action policy; the plan borrows generated frame
-- records by reference.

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

---@class PartyMenuSurface.Prepared
---@field preparedPartyMenuSurface true
---@field manifest table<string, unknown>
---@field commands table<string, MenuSurface.CommandSpec>? the one prepared executable binding shared with the interaction; nil composes paint-only plans without command admission
---@field cache table<string, table<integer, table<string, unknown>>> per-kind/count normalized static records
---@field lastKey string? fingerprint of the last built candidate
---@field lastPlan MenuSurface.Plan? the last built candidate (build memo only, never publication)

local PartyMenuSurface = {}

local PANE_EDGE = 256

---@param value unknown
---@return boolean
local function isInteger(value)
  if type(value) ~= "number" then
    return false
  end
  return value == value and value > -math.huge and value < math.huge and value % 1 == 0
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

-- One context-menu row: the control owns hit/focus/action; its children
-- paint the ink fill, frame image, and label in the row layer. Components
-- are plain functions of typed props, reusable wherever rows appear.
---@class PartyMenuSurface.RowProps
---@field id string
---@field identity string
---@field index integer
---@field entryKind string
---@field label string
---@field hitRect MenuSurface.Rect
---@field textRect MenuSurface.Rect
---@field frameAnchor MenuSurface.Anchor
---@field textBox MenuSurface.TextBox
---@field frameVisual unknown
---@field inkColor MenuSurface.Color
---@field textRole string

---@param props PartyMenuSurface.RowProps
---@return MenuSurface.Node
local function MenuRow(props)
  return MenuSurface.control({
    id = props.id,
    identity = props.identity,
    layer = "rows",
    hitRect = props.hitRect,
    focusable = true,
    action = { kind = "chooseEntry", index = props.index, entryKind = props.entryKind },
    children = {
      MenuSurface.fill({ layer = "rows", rect = props.textRect, color = props.inkColor }),
      MenuSurface.image({ layer = "rows", at = props.frameAnchor, visual = props.frameVisual }),
      MenuSurface.text({
        layer = "rows",
        placement = { mode = "box", box = props.textBox },
        value = props.label,
        role = props.textRole,
      }),
    },
  })
end

---@param manifest table<string, unknown> the validated party presentation manifest
---@param commands table<string, MenuSurface.CommandSpec>? the controller's one prepared executable binding (production composition always passes it)
---@return PartyMenuSurface.Prepared
function PartyMenuSurface.prepare(manifest, commands)
  assert(type(manifest) == "table", "the party menu surface requires its manifest")
  assert(commands == nil or type(commands) == "table", "party menu surface commands must be a record")
  return {
    preparedPartyMenuSurface = true,
    manifest = manifest,
    commands = commands,
    cache = {},
    lastKey = nil,
    lastPlan = nil,
  }
end

-- The executable chooseEntry definition: release-policy rows whose
-- host-dragged releases cancel (the source Party menu policy). The
-- controller binds this set for dispatch; `resolve` admits plans
-- under the same definition with its spec-matched validator.
-- The shared binding carries the stage-independent shape every
-- payload must satisfy (an entry index and kind); the per-plan
-- validator stays an additional liveness constraint (index range and
-- kind correspondence), never a replacement.
---@param handlers table<string, unknown>
---@param validate (fun(action: table<string, unknown>, id: string))?
---@return table<string, MenuSurface.CommandSpec>
function PartyMenuSurface.commandSpecs(handlers, validate)
  assert(type(handlers) == "table", "party command specs need the controller handlers")
  local execute = handlers.chooseEntry
  assert(type(execute) == "function", "party command chooseEntry needs an executable handler")
  local function validateShape(action, id)
    assert(
      type(action.index) == "number" and action.index % 1 == 0 and action.index >= 1,
      "party menu control " .. id .. " chooseEntry needs an entry index"
    )
    assert(
      type(action.entryKind) == "string" and action.entryKind ~= "",
      "party menu control " .. id .. " chooseEntry needs an entry kind"
    )
    if validate ~= nil then
      validate(action, id)
    end
  end
  return {
    chooseEntry = {
      gestures = { sameTargetRelease = true },
      validate = validateShape,
      draggedCancels = true,
      execute = execute --[[@as fun(action: table<string, unknown>, origin: string, event: table<string, unknown>?): unknown?]],
    },
  }
end

-- Static generated records for one kind/count, normalized once and
-- reused by every later resolve.
---@param manifest table<string, unknown>
---@param kind string
---@param count integer
---@return table<integer, table<string, unknown>>
local function normalizedRecords(manifest, kind, count)
  local contextMenu = assert(manifest.contextMenu, "the party manifest carries context menus")
  local section = assert(contextMenu[kind], "the party manifest carries the " .. kind .. " menu section")
  assert(type(section) == "table", "the party manifest carries the " .. kind .. " menu section")
  local records = assert(section[count], "unsupported " .. kind .. " menu count " .. tostring(count))
  assert(type(records) == "table", "unsupported " .. kind .. " menu count " .. tostring(count))
  local frames = assert(contextMenu.frames, "context menus carry button frames")
  local textRoles = assert(contextMenu.textRoles, "context menus carry semantic text roles")
  assert(type(frames) == "table", "context menus carry button frames")
  assert(type(textRoles) == "table", "context menus carry semantic text roles")

  local normalized = {}
  for index = 1, count do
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
    local frameGroup = assert(frames[frameShape], "context menus carry the " .. frameShape .. " frame")
    assert(type(frameGroup) == "table", "context menus carry the " .. frameShape .. " frame")
    local styleRoles = assert(textRoles[style], "context menus carry the " .. tostring(style) .. " role")
    assert(type(styleRoles) == "table", "context menus carry the " .. tostring(style) .. " role")
    local isCancel = style == "cancel"
    normalized[index] = {
      textRect = textRect,
      frameAnchor = { x = frameRect.x, y = frameRect.y },
      textBox = {
        x = textRect.x,
        y = textRect.y,
        width = textRect.width,
        height = textRect.height,
        alignment = isCancel and "center" or "left",
        textX = 0,
        textY = isCancel and 4 or 0,
      },
      hitRect = touchToRect(touch),
      frameGroup = frameGroup,
      styleRoles = styleRoles,
      style = style,
      links = {
        up = directionIds(generated, "up", count, context),
        down = directionIds(generated, "down", count, context),
        left = directionIds(generated, "left", count, context),
        right = directionIds(generated, "right", count, context),
      },
    }
  end
  return normalized
end

-- The spec fingerprint: every fact a published surface is built from.
-- Pure: comparing keys never builds, publishes, or mutates an owner.
---@param spec PartyMenuSurface.Spec
---@return string
local function fingerprint(spec)
  local parts = { spec.kind, tostring(spec.slot), tostring(spec.revision), tostring(spec.focused) }
  if spec.pressed ~= nil then
    parts[#parts + 1] = tostring(spec.pressed.index)
    parts[#parts + 1] = spec.pressed.phase
  end
  for _, entry in ipairs(spec.entries) do
    parts[#parts + 1] = entry.kind
    parts[#parts + 1] = entry.label
  end
  return table.concat(parts, "\0")
end

-- The pure key owners compare against their last accepted key: nil for
-- an absent menu scope, otherwise the fingerprint of every fact the
-- surface is built from.
---@param spec PartyMenuSurface.Spec?
---@return string?
function PartyMenuSurface.key(spec)
  if spec == nil then
    return nil
  end
  return fingerprint(spec)
end

---@param prepared PartyMenuSurface.Prepared
---@param spec PartyMenuSurface.Spec the live open-menu facts
---@return MenuSurface.Plan
function PartyMenuSurface.resolve(prepared, spec)
  assert(
    type(prepared) == "table" and prepared.preparedPartyMenuSurface == true,
    "the party menu surface requires a prepared recipe"
  )
  assert(type(spec) == "table", "the party menu surface requires its specification")
  local kind = spec.kind
  assert(kind == "topLevel" or kind == "subcontext", "party menus stay in the topLevel/subcontext set")
  local entries = spec.entries
  assert(type(entries) == "table" and #entries > 0, "party menus carry at least one entry")
  local count = #entries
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

  local key = fingerprint(spec)
  if prepared.lastKey == key and prepared.lastPlan ~= nil then
    return prepared.lastPlan
  end
  local cacheKey = kind .. ":" .. count
  local normalized = prepared.cache[cacheKey]
  if normalized == nil then
    normalized = normalizedRecords(prepared.manifest, kind, count)
    prepared.cache[cacheKey] = normalized
  end

  local rows = {}
  local graph = {}
  for index = 1, count do
    local entry = entries[index]
    assert(type(entry) == "table", "party menu entry " .. index .. " is a record")
    assert(type(entry.kind) == "string" and entry.kind ~= "", "party menu entry " .. index .. " carries its kind")
    assert(type(entry.label) == "string", "party menu entry " .. index .. " carries its label")
    local record = normalized[index]

    local phase = nil
    if pressed ~= nil and pressed.index == index then
      phase = pressed.phase
    end
    local frameState, treatment = artFor(index == spec.focused, phase)
    local frameVisual = record.frameGroup[frameState]
    assert(type(frameVisual) == "table", "context menus carry the " .. frameState .. " frame")
    local styleRoles = record.styleRoles --[[@as table<string, unknown>]]
    local roleRecord = styleRoles[treatment]
    assert(type(roleRecord) == "table", "context " .. tostring(record.style) .. " carries the " .. treatment .. " role")
    local backgroundValue = assert(roleRecord.background, "context roles carry their background")
    assert(type(backgroundValue) == "table", "context roles carry their background")
    local background = backgroundValue --[[@as table<string, unknown>]]

    local id = "entry:" .. index
    rows[index] = MenuRow({
      id = id,
      identity = rowIdentity(kind, spec.slot, spec.revision, index, entry.kind),
      index = index,
      entryKind = entry.kind,
      label = entry.label,
      hitRect = record.hitRect --[[@as MenuSurface.Rect]],
      textRect = record.textRect --[[@as MenuSurface.Rect]],
      frameAnchor = record.frameAnchor --[[@as MenuSurface.Anchor]],
      textBox = record.textBox --[[@as MenuSurface.TextBox]],
      frameVisual = frameVisual,
      inkColor = {
        r = numberField(background, "r", "context role background") / 255,
        g = numberField(background, "g", "context role background") / 255,
        b = numberField(background, "b", "context role background") / 255,
        a = 1,
      },
      textRole = record.style --[[@as string]] .. ":" .. treatment,
    })
    graph[id] = record.links
  end

  local function validateChooseEntry(action, id)
    local base = assert(prepared.commands, "party command binding needs its chooseEntry definition").chooseEntry
    if base ~= nil and base.validate ~= nil then
      base.validate(action, id)
    end
    assert(
      type(action.index) == "number" and action.index % 1 == 0 and action.index >= 1 and action.index <= count,
      "party menu control " .. id .. " chooseEntry needs a real entry index"
    )
    local index = action.index --[[@as integer]]
    assert(
      action.entryKind == entries[index].kind,
      "party menu control " .. id .. " chooseEntry kind must match the entry at its index"
    )
  end
  -- The spec-relative row validator stays local to this plan; the
  -- executable definition itself is the prepared binding's, shared
  -- with the interaction that dispatches it.
  local commands = nil
  if prepared.commands ~= nil then
    local base = assert(prepared.commands.chooseEntry, "party command binding needs its chooseEntry definition")
    commands = {
      chooseEntry = {
        gestures = base.gestures,
        validate = validateChooseEntry,
        draggedCancels = base.draggedCancels,
        execute = base.execute,
      },
    }
  end
  local plan = MenuSurface.build({ "rows" }, MenuSurface.group({ children = rows }), {
    focus = graph,
    commands = commands,
  })
  prepared.lastKey = key
  prepared.lastPlan = plan
  return plan
end

-- The one status-to-spec extraction shared by the field and battle
-- owners: nil outside the menu states, otherwise the live facts the
-- composition resolves from.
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
