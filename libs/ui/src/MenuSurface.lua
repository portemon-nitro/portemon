-- Author-facing menu composition over a private resolved paint/hit/focus
-- plan. Authors write ordinary Lua: component functions return typed nodes
-- built by the constructors below, composed with `group` (local offset,
-- clips, and input ownership), `each` (keyed repetition over a Lua-visible
-- list), `list`, and `when`. There is no string-binding schema: dynamic
-- facts are lexical values captured by the component closures.
--
-- `build(layers, root, opts?)` is the admission boundary for the layer
-- list and focus graph. Nodes themselves are admitted exactly once, by
-- the constructors below: they validate the static shape and detach
-- owned records where written, and return opaque tokens whose records
-- stay private to this module, so later mutation of props, child lists
-- or the token itself cannot change admitted facts. `build` compiles
-- private records only (raw hand-assembled records are rejected),
-- applying group offsets and clip algebra without re-validating props.
-- It validates the whole tree once -- present-payload companions (a text
-- with a value needs
-- its role and placement), shared gesture policies, geometry, layers,
-- duplicate ids, focus links -- applies group offsets and clip algebra,
-- and resolves input order: paint follows layer order then
-- declaration order, while hit/drop admission follows the scoped input
-- order (a group's `inputAbove` subtree precedes its earlier siblings). The resolved plan is the only snapshot painters and
-- hit tests read; it stays opaque behind this module's queries.
-- `buildPaintOnly(layers, root, opts?)` is the lighter admission for
-- transient paint trees (groups and paint leaves only): it applies the
-- same layer, clip, offset and skin-vocabulary admission without any
-- input surface (controls, targets, focus, hit audit, commands).
--
-- Asset payloads (`visual`, text/custom `value`) are borrowed immutable
-- records; everything else (geometry, colors, actions, neighbor links)
-- is copied at construction. Neither construction nor build
-- acquires resources or graphics state. `draw` requires a clip-capable
-- painter for clipped ops; `emit` hands each command its exact effective
-- clip for compositor-owned clipping; `emitTrusted` dispatches the same
-- layers to a trusted sink that treats plan-owned ops as read-only,
-- while `emit` and `draw` detach fresh op records for untrusted sinks.
-- See MENU_USAGE.md beside this file.

local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local MenuGesture = require("libs.ui.src.MenuGesture")

---@class MenuSurface.Rect
---@field x number
---@field y number
---@field width number
---@field height number

---@class MenuSurface.Anchor
---@field x number
---@field y number

---@class MenuSurface.TextBox
---@field x number
---@field y number
---@field width number
---@field height number
---@field alignment string
---@field textX number
---@field textY number

---@class MenuSurface.Color
---@field r number
---@field g number
---@field b number
---@field a number

---@class MenuSurface.Placement
---@field mode "point"|"box"
---@field at MenuSurface.Anchor?
---@field box MenuSurface.TextBox?
---@field alignment string

-- Author input before admission: alignment defaults during
-- normalization (box alignment for box placements, "left" for point
-- placements), so resolved placements above always carry it.
---@class MenuSurface.PlacementInput
---@field mode "point"|"box"
---@field at MenuSurface.Anchor?
---@field box MenuSurface.TextBox?
---@field alignment string?

---@class MenuSurface.Op
---@field kind string
---@field layer string
---@field rect MenuSurface.Rect?
---@field anchor MenuSurface.Anchor?
---@field color MenuSurface.Color?
---@field visual unknown?
---@field value unknown?
---@field role string?
---@field placement MenuSurface.Placement?
---@field name string?
---@field clip MenuSurface.Rect?

---@class MenuSurface.Target: MenuGesture.Target
---@field id string
-- The effective touch rectangle (source hitRect intersected with the
-- effective hit clip), present exactly when `touchable` is true. A
-- focus-only target carries no hitRect.
---@field hitRect MenuSurface.Rect?
-- The effective drop rectangle (source dropRect at group offsets,
-- intersected with enclosing group clips), independent of hitRect:
-- destination regions are source-defined separately from press regions.
---@field dropRect MenuSurface.Rect?
---@field touchable boolean
---@field focusable boolean

---@class MenuSurface.Plan
-- Opaque resolved snapshot token; query it through this module.

---@class MenuSurface.Node
-- Opaque constructor token; its backing record is private to this module.

---@class MenuSurface.GroupProps
---@field layer string?
---@field offset MenuSurface.Anchor?
---@field clip MenuSurface.Rect?
---@field hitClip MenuSurface.Rect?
---@field inputAbove boolean?
---@field visible boolean?
---@field children MenuSurface.Node[]?

---@class MenuSurface.ControlProps
---@field id string
---@field layer string?
---@field rect MenuSurface.Rect?
---@field hitRect MenuSurface.Rect?
---@field dropRect MenuSurface.Rect?
---@field hitClip MenuSurface.Rect?
---@field clip MenuSurface.Rect?
---@field action table<string, unknown>
---@field identity string?
---@field gesture string?
---@field touchable boolean?
---@field focusable boolean?
---@field visible boolean?
---@field neighbors table<string, string[]>?
---@field children MenuSurface.Node[]?

---@alias MenuSurface.ImageProps { layer: string?, visual: unknown, at: MenuSurface.Anchor?, anchor: MenuSurface.Anchor?, clip: MenuSurface.Rect?, visible: boolean?, id: string? }
---@alias MenuSurface.FillProps { layer: string?, rect: MenuSurface.Rect, color: MenuSurface.Color, clip: MenuSurface.Rect?, visible: boolean?, id: string? }
---@alias MenuSurface.TextProps { layer: string?, value: unknown, role: string, placement: MenuSurface.PlacementInput, clip: MenuSurface.Rect?, visible: boolean?, id: string? }
---@alias MenuSurface.CustomProps { layer: string?, name: string, rect: MenuSurface.Rect?, anchor: MenuSurface.Anchor?, value: unknown?, clip: MenuSurface.Rect?, visible: boolean?, id: string? }

local MenuSurface = {}

local ALIGNMENTS = { left = true, center = true, right = true }
local DIRECTIONS = { "up", "down", "left", "right" }

-- Resolved plans are opaque tokens by convention: the resolved state
-- lives only in this weak side table, so consumers cannot depend on (or
-- mutate) the lowering representation.
local planByToken = setmetatable({}, { __mode = "k" })

-- Constructor-produced nodes: token -> private owned record. The token
-- handed to authors carries no fields at all, so nothing a caller does
-- to it (or to the props and child lists it was built from) can rewrite
-- the admitted record the compiler reads.
---@type table<table, table<string, unknown>>
local nodeRecordByToken = setmetatable({}, { __mode = "k" })

---@param record table<string, unknown>
---@return MenuSurface.Node
local function admitNode(record)
  local token = {}
  nodeRecordByToken[token] = record
  return token --[[@as MenuSurface.Node]]
end

-- Plain detached copies for compile-time use over already-admitted
-- constructor records: field selection only, no re-validation.
---@param rect MenuSurface.Rect
---@return MenuSurface.Rect
local function plainRect(rect)
  return { x = rect.x, y = rect.y, width = rect.width, height = rect.height }
end

---@param color MenuSurface.Color
---@return MenuSurface.Color
local function plainColor(color)
  return { r = color.r, g = color.g, b = color.b, a = color.a }
end

---@param value unknown
---@return boolean
local function isFinite(value)
  return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

---@param value table<string, unknown>
---@param allowed table<string, boolean>
---@param name string
local function checkKeys(value, allowed, name)
  for key in pairs(value) do
    assert(allowed[key] == true, name .. " has unknown field " .. tostring(key))
  end
end

---@param value unknown
---@param name string
---@param allowEmpty boolean
local function checkArray(value, name, allowEmpty)
  assert(type(value) == "table", name .. " must be a table")
  local list = value --[[@as table<integer, unknown>]]
  local count = 0
  for key in pairs(list) do
    assert(type(key) == "number" and key % 1 == 0 and key >= 1, name .. " must be a dense array")
    count = count + 1
  end
  assert(count == #list, name .. " must be a dense array")
  assert(allowEmpty or count > 0, name .. " must be nonempty")
end

---@param value unknown
---@param name string
---@return MenuSurface.Rect
local function copyRectValue(value, name)
  assert(type(value) == "table", name .. " must be a rectangle")
  local record = value --[[@as table<string, unknown>]]
  checkKeys(record, { x = true, y = true, width = true, height = true }, name)
  return LayoutGeometry.rect(value --[[@as MenuSurface.Rect]], name)
end

---@param value unknown
---@param name string
---@return MenuSurface.Anchor
local function copyAnchorValue(value, name)
  assert(type(value) == "table", name .. " must be an anchor")
  local record = value --[[@as MenuSurface.Anchor]]
  checkKeys(record --[[@as table<string, unknown>]], { x = true, y = true }, name)
  assert(isFinite(record.x) and isFinite(record.y), name .. " fields must be finite numbers")
  return { x = record.x, y = record.y }
end

---@param value unknown
---@param name string
---@return MenuSurface.Color
local function copyColorValue(value, name)
  assert(type(value) == "table", name .. " must be a color record")
  local record = value --[[@as MenuSurface.Color]]
  checkKeys(record --[[@as table<string, unknown>]], { r = true, g = true, b = true, a = true }, name)
  assert(
    isFinite(record.r) and isFinite(record.g) and isFinite(record.b) and isFinite(record.a),
    name .. " fields must be finite numbers"
  )
  return { r = record.r, g = record.g, b = record.b, a = record.a }
end

---@param value unknown
---@param name string
---@param fallbackAlignment string?
---@return MenuSurface.TextBox
local function copyBoxValue(value, name, fallbackAlignment)
  assert(type(value) == "table", name .. " must be a text box")
  local record = value --[[@as table<string, unknown>]]
  checkKeys(
    record,
    { x = true, y = true, width = true, height = true, alignment = true, textX = true, textY = true },
    name
  )
  local box = value --[[@as MenuSurface.TextBox]]
  assert(
    isFinite(box.x)
      and isFinite(box.y)
      and isFinite(box.width)
      and isFinite(box.height)
      and (box.textX == nil or isFinite(box.textX))
      and (box.textY == nil or isFinite(box.textY)),
    name .. " fields must be finite numbers"
  )
  assert(box.width > 0 and box.height > 0, name .. " must have positive dimensions")
  local alignment = box.alignment or fallbackAlignment or "left"
  assert(ALIGNMENTS[alignment] == true, name .. ".alignment must be left, center, or right")
  return {
    x = box.x,
    y = box.y,
    width = box.width,
    height = box.height,
    alignment = alignment,
    textX = box.textX or 0,
    textY = box.textY or 0,
  }
end

-- Detached copy of a plain-data structural record (action payload,
-- neighbor links): nested records and arrays are copied so later mutation
-- of the author's table cannot change an admitted plan. Values must be
-- scalars or plain records; functions and userdata are rejected.
---@param value unknown
---@param name string
---@return unknown
local function copyPlainValue(value, name)
  local valueType = type(value)
  if valueType == "table" then
    local copy = {}
    for key, fieldValue in
      pairs(value --[[@as table<string, unknown>]])
    do
      copy[key] = copyPlainValue(fieldValue, name)
    end
    return copy
  end
  assert(
    valueType == "string" or valueType == "number" or valueType == "boolean" or valueType == "nil",
    name .. " carries only plain data values"
  )
  return value
end

---@param value unknown
---@param name string
---@return table<string, unknown> a detached copy of the action record
local function copyActionValue(value, name)
  assert(type(value) == "table", name .. " must be a semantic action record")
  local record = value --[[@as table<string, unknown>]]
  assert(type(record.kind) == "string" and record.kind ~= "", name .. " needs a nonempty kind")
  return copyPlainValue(value, name) --[[@as table<string, unknown>]]
end

---@param value unknown
---@param name string
---@return MenuSurface.Placement
local function copyPlacementValue(value, name)
  assert(type(value) == "table", name .. " must be a placement record")
  local record = value --[[@as table<string, unknown>]]
  checkKeys(record, { mode = true, at = true, box = true, alignment = true }, name)
  local alignment = record.alignment
  if alignment ~= nil then
    assert(ALIGNMENTS[
      alignment --[[@as string]]
    ] == true, name .. " alignment must be left, center, or right")
  end
  if record.mode == "point" then
    assert(record.box == nil, name .. " point placement carries no box")
    assert(record.at ~= nil, name .. " point placement needs an anchor")
    return { mode = "point", at = copyAnchorValue(record.at, name .. " at"), alignment = alignment or "left" }
  end
  assert(record.mode == "box", name .. " mode must be point or box")
  assert(record.at == nil, name .. " box placement carries no point anchor")
  assert(record.box ~= nil, name .. " box placement needs a box")
  local box = copyBoxValue(record.box, name .. " box", alignment --[[@as string?]])
  local align = alignment or box.alignment
  box.alignment = align
  return { mode = "box", box = box, alignment = align }
end

-- Measured horizontal origin for placed text: the single alignment
-- calculation every painter shares. Point placement aligns against the
-- anchor (left edge, center, or right edge at the point); box placement
-- aligns the measured advance inside the box span from its text origin.
-- The result is exact; owners that snap (floor, round) pass their snap
-- function for the final coordinate only.
---@param placement MenuSurface.Placement
---@param measuredWidth number
---@param snap (fun(x: number): number)?
---@return number
function MenuSurface.alignedTextX(placement, measuredWidth, snap)
  assert(type(placement) == "table", "menu placement is required")
  assert(isFinite(measuredWidth) and measuredWidth >= 0, "menu measured text width must be a finite nonnegative number")
  local x
  if placement.mode == "point" then
    local at = assert(placement.at, "menu point placement needs an anchor").x
    if placement.alignment == "center" then
      x = at - measuredWidth / 2
    elseif placement.alignment == "right" then
      x = at - measuredWidth
    else
      x = at
    end
  else
    assert(placement.mode == "box", "menu placement needs a point or a box")
    local box = assert(placement.box, "menu box placement needs a box")
    local origin = box.x + box.textX
    if placement.alignment == "center" then
      x = origin + (box.width - measuredWidth) / 2
    elseif placement.alignment == "right" then
      x = origin + box.width - measuredWidth
    else
      x = origin
    end
  end
  if snap ~= nil then
    return snap(x)
  end
  return x
end

-- Clip scope algebra shared by paint and hit admission. A clip value is
-- a resolved rectangle, nil for "no restriction", or false for "fully
-- clipped". Enclosing clips intersect; they never replace.
---@param own MenuSurface.Rect?
---@param inherited MenuSurface.Rect|false|nil
---@return MenuSurface.Rect|false|nil
local function intersectClip(own, inherited)
  if inherited == false then
    return false
  end
  if own == nil then
    return inherited
  end
  if inherited == nil then
    return own
  end
  return LayoutGeometry.intersect(own, inherited) or false
end

---@param rect MenuSurface.Rect?
---@param offset MenuSurface.Anchor
---@return MenuSurface.Rect?
local function offsetRect(rect, offset)
  if rect == nil then
    return nil
  end
  if offset.x == 0 and offset.y == 0 then
    return { x = rect.x, y = rect.y, width = rect.width, height = rect.height }
  end
  return { x = rect.x + offset.x, y = rect.y + offset.y, width = rect.width, height = rect.height }
end

---@param anchor MenuSurface.Anchor?
---@param offset MenuSurface.Anchor
---@return MenuSurface.Anchor?
local function offsetAnchor(anchor, offset)
  if anchor == nil then
    return nil
  end
  return { x = anchor.x + offset.x, y = anchor.y + offset.y }
end

---@param placement MenuSurface.Placement
---@param offset MenuSurface.Anchor
---@return MenuSurface.Placement
local function offsetPlacement(placement, offset)
  if placement.mode == "point" then
    return {
      mode = "point",
      at = assert(offsetAnchor(placement.at, offset)),
      alignment = placement.alignment,
    }
  end
  local box = assert(placement.box)
  return {
    mode = "box",
    box = {
      x = box.x + offset.x,
      y = box.y + offset.y,
      width = box.width,
      height = box.height,
      alignment = box.alignment,
      textX = box.textX,
      textY = box.textY,
    },
    alignment = placement.alignment,
  }
end

-- Node constructors. They are the single admission boundary for node
-- records: each validates the static shape immediately (so a malformed
-- component fails where it was written), detaches owned records, and
-- registers the result; `build` compiles registered nodes only.

---@param node table<string, unknown>
---@param name string
local function checkNodeKeyAlphabet(node, name)
  for key in pairs(node) do
    assert(type(key) == "string", name .. " field names are strings")
  end
end

-- Admitted children are copied into a fresh dense array of tokens at
-- construction: the caller's list stays theirs to mutate, and every
-- entry must already be a constructor token.
---@param children MenuSurface.Node[]
---@param name string
---@return MenuSurface.Node[]
local function copyChildren(children, name)
  checkArray(children, name .. " children", true)
  local copy = {}
  for index, child in
    ipairs(children --[[@as table<integer, unknown>]])
  do
    assert(nodeRecordByToken[
      child --[[@as table]]
    ] ~= nil, name .. " children are constructor-produced nodes")
    copy[index] = child
  end
  return copy
end

-- The shared interaction admits only these policies. Raw region and
-- tolerance policies stay in `MenuGesture` for owners that route raw
-- events themselves; they are not shared control policies.
local SHARED_GESTURES = { sameTargetRelease = true, activateOnDown = true, drag = true }

---@param props MenuSurface.GroupProps
---@return MenuSurface.Node
function MenuSurface.group(props)
  assert(type(props) == "table", "menu group props are required")
  checkNodeKeyAlphabet(props, "menu group")
  checkKeys(props, {
    layer = true,
    offset = true,
    clip = true,
    hitClip = true,
    inputAbove = true,
    visible = true,
    children = true,
  }, "menu group")
  assert(props.layer == nil or (type(props.layer) == "string" and props.layer ~= ""), "menu group layer names itself")
  assert(props.inputAbove == nil or type(props.inputAbove) == "boolean", "menu group inputAbove must be a boolean")
  assert(props.visible == nil or type(props.visible) == "boolean", "menu group visible must be a boolean")
  local children = copyChildren(props.children or {}, "menu group")
  return admitNode({
    kind = "group",
    layer = props.layer,
    offset = props.offset ~= nil and copyAnchorValue(props.offset, "menu group offset") or nil,
    clip = props.clip ~= nil and copyRectValue(props.clip, "menu group clip") or nil,
    hitClip = props.hitClip ~= nil and copyRectValue(props.hitClip, "menu group hitClip") or nil,
    inputAbove = props.inputAbove,
    visible = props.visible,
    children = children,
  })
end

---@param props MenuSurface.ControlProps
---@return MenuSurface.Node
function MenuSurface.control(props)
  assert(type(props) == "table", "menu control props are required")
  checkNodeKeyAlphabet(props, "menu control")
  checkKeys(props, {
    id = true,
    layer = true,
    rect = true,
    hitRect = true,
    dropRect = true,
    hitClip = true,
    clip = true,
    action = true,
    identity = true,
    gesture = true,
    touchable = true,
    focusable = true,
    visible = true,
    neighbors = true,
    children = true,
  }, "menu control")
  assert(type(props.id) == "string" and props.id ~= "", "menu control " .. tostring(props.id) .. " needs a nonempty id")
  local name = "menu control " .. props.id
  assert(
    props.identity == nil or (type(props.identity) == "string" and props.identity ~= ""),
    name .. " identity must be a nonempty string"
  )
  assert(props.touchable == nil or type(props.touchable) == "boolean", name .. " touchable must be a boolean")
  assert(props.focusable == nil or type(props.focusable) == "boolean", name .. " focusable must be a boolean")
  assert(props.visible == nil or type(props.visible) == "boolean", name .. " visible must be a boolean")
  -- Shared policies only, rejected here so an unsupported policy fails
  -- where it was written, never at the first press. Raw tolerance and
  -- region policies remain available through `MenuGesture` directly.
  assert(
    props.gesture == nil or SHARED_GESTURES[props.gesture] == true,
    name .. " names an unsupported shared gesture policy " .. tostring(props.gesture)
  )
  local children = copyChildren(props.children or {}, name)
  return admitNode({
    kind = "control",
    id = props.id,
    layer = props.layer,
    rect = props.rect ~= nil and copyRectValue(props.rect, name .. " rect") or nil,
    hitRect = props.hitRect ~= nil and copyRectValue(props.hitRect, name .. " hitRect") or nil,
    dropRect = props.dropRect ~= nil and copyRectValue(props.dropRect, name .. " dropRect") or nil,
    hitClip = props.hitClip ~= nil and copyRectValue(props.hitClip, name .. " hitClip") or nil,
    clip = props.clip ~= nil and copyRectValue(props.clip, name .. " clip") or nil,
    action = copyActionValue(props.action, name .. " action"),
    identity = props.identity,
    gesture = props.gesture,
    touchable = props.touchable,
    focusable = props.focusable,
    visible = props.visible,
    neighbors = props.neighbors ~= nil and copyPlainValue(props.neighbors, name .. " neighbors") or nil,
    children = children,
  })
end

---@param props MenuSurface.ImageProps
---@return MenuSurface.Node
function MenuSurface.image(props)
  assert(type(props) == "table", "menu image props are required")
  checkKeys(
    props,
    { layer = true, visual = true, at = true, anchor = true, clip = true, visible = true, id = true },
    "menu image"
  )
  assert(props.visual ~= nil, "menu image needs a visual")
  local at = props.at or props.anchor
  assert(at ~= nil, "menu image needs an anchor")
  return admitNode({
    kind = "image",
    layer = props.layer,
    visual = props.visual,
    at = copyAnchorValue(at, "menu image anchor"),
    clip = props.clip ~= nil and copyRectValue(props.clip, "menu image clip") or nil,
    visible = props.visible,
    id = props.id,
  })
end

---@param props MenuSurface.FillProps
---@return MenuSurface.Node
function MenuSurface.fill(props)
  assert(type(props) == "table", "menu fill props are required")
  checkKeys(props, { layer = true, rect = true, color = true, clip = true, visible = true, id = true }, "menu fill")
  assert(props.rect ~= nil and props.color ~= nil, "menu fill needs a rect and a color")
  return admitNode({
    kind = "fill",
    layer = props.layer,
    rect = copyRectValue(props.rect, "menu fill rect"),
    color = copyColorValue(props.color, "menu fill color"),
    clip = props.clip ~= nil and copyRectValue(props.clip, "menu fill clip") or nil,
    visible = props.visible,
    id = props.id,
  })
end

---@param props MenuSurface.TextProps
---@return MenuSurface.Node
function MenuSurface.text(props)
  assert(type(props) == "table", "menu text props are required")
  checkKeys(
    props,
    { layer = true, value = true, role = true, placement = true, clip = true, visible = true, id = true },
    "menu text"
  )
  -- A present value demands its companions: an absent role or placement
  -- is an authoring error at construction, never a silently missing label.
  assert(props.value ~= nil, "menu text needs a value (omit the node to omit the text)")
  assert(type(props.role) == "string" and props.role ~= "", "menu text needs a nonempty role")
  assert(props.placement ~= nil, "menu text needs a placement")
  return admitNode({
    kind = "text",
    layer = props.layer,
    value = props.value,
    role = props.role,
    placement = copyPlacementValue(props.placement, "menu text placement"),
    clip = props.clip ~= nil and copyRectValue(props.clip, "menu text clip") or nil,
    visible = props.visible,
    id = props.id,
  })
end

---@param props MenuSurface.CustomProps
---@return MenuSurface.Node
function MenuSurface.custom(props)
  assert(type(props) == "table", "menu custom props are required")
  checkKeys(
    props,
    { layer = true, name = true, rect = true, anchor = true, value = true, clip = true, visible = true, id = true },
    "menu custom"
  )
  assert(type(props.name) == "string" and props.name ~= "", "menu custom needs a nonempty name")
  return admitNode({
    kind = "custom",
    layer = props.layer,
    name = props.name,
    rect = props.rect ~= nil and copyRectValue(props.rect, "menu custom rect") or nil,
    anchor = props.anchor ~= nil and copyAnchorValue(props.anchor, "menu custom anchor") or nil,
    value = props.value,
    clip = props.clip ~= nil and copyRectValue(props.clip, "menu custom clip") or nil,
    visible = props.visible,
    id = props.id,
  })
end

-- Dense node list from the given nodes: nil and false entries are omitted
-- structurally (the author writes conditionals in Lua), nested lists are
-- flattened one level at a time until dense. Accepts varargs (nil holes
-- preserved by arity, so a hole may sit at any position) or one dense
-- array of nodes. Token identity comes from the private side table, so
-- a list entry is never identified by fields a caller could forge.
---@param ... MenuSurface.Node|MenuSurface.Node[]|false|nil
---@return MenuSurface.Node[]
function MenuSurface.list(...)
  local out = {}
  local function append(value)
    if value == nil or value == false then
      return
    end
    if type(value) == "table" and nodeRecordByToken[value] == nil then
      checkArray(value, "menu node list", true)
      for _, child in
        ipairs(value --[[@as table<integer, unknown>]])
      do
        append(child)
      end
      return
    end
    assert(nodeRecordByToken[
      value --[[@as table]]
    ] ~= nil, "menu list entries are constructor-produced nodes or node lists")
    out[#out + 1] = value
  end
  local args = { ... }
  local count = select("#", ...)
  if count == 1 and type(args[1]) == "table" and nodeRecordByToken[args[1]] == nil then
    append(args[1])
  else
    for index = 1, count do
      append(args[index])
    end
  end
  return out
end

-- Keyed repetition: `fn(item, index)` returns a node or nil per item of a
-- dense Lua list. The returned dense list composes anywhere children go;
-- identity stability comes from each node's own id/key, not list position.
---@param items table<integer, unknown>
---@param fn fun(item: unknown, index: integer): MenuSurface.Node?
---@return MenuSurface.Node[]
function MenuSurface.each(items, fn)
  assert(type(fn) == "function", "menu each needs its component function")
  checkArray(items, "menu each items", true)
  local out = {}
  for index, item in ipairs(items) do
    local node = fn(item, index)
    if node ~= nil and node ~= false then
      assert(nodeRecordByToken[
        node --[[@as table]]
      ] ~= nil, "menu each components return constructor-produced nodes")
      out[#out + 1] = node
    end
  end
  return out
end

---@param condition boolean
---@param node MenuSurface.Node?
---@return MenuSurface.Node?
function MenuSurface.when(condition, node)
  assert(type(condition) == "boolean", "menu when needs a boolean condition")
  if not condition then
    return nil
  end
  return node
end

---@param plan unknown
---@return table<string, unknown>
local function planState(plan)
  assert(type(plan) == "table", "menu plan is required")
  local state = planByToken[plan]
  assert(state ~= nil, "menu plan was not produced by MenuSurface.build or buildPaintOnly")
  return state
end

---@param state table<string, unknown>
---@param layer unknown
---@param fallback string?
---@param name string
---@return string
local function resolveLayer(state, layer, fallback, name)
  local resolved = layer or fallback
  assert(type(resolved) == "string" and resolved ~= "", name .. " needs a layer")
  local layerIndex = state.layerIndex --[[@as table<string, integer>]]
  assert(layerIndex[resolved] ~= nil, name .. " names an unknown layer " .. tostring(resolved))
  return resolved
end

---@param layers unknown
---@return string[], table<string, integer>
local function compileLayers(layers)
  checkArray(layers, "menu layers", false)
  ---@type string[]
  local layerList = {}
  ---@type table<string, integer>
  local layerIndex = {}
  for index, layer in
    ipairs(layers --[[@as string[]|table<integer, unknown>]])
  do
    assert(type(layer) == "string" and layer ~= "", "menu layer " .. index .. " must be a nonempty string")
    assert(layerIndex[layer] == nil, "menu layer " .. layer .. " is duplicated")
    layerIndex[layer] = index
    layerList[index] = layer
  end
  return layerList, layerIndex
end

---@param vocabulary unknown
---@param field string
local function checkVocabulary(vocabulary, field)
  if vocabulary == nil then
    return
  end
  assert(type(vocabulary) == "table", "menu build " .. field .. " must be a record")
  for word, admitted in
    pairs(vocabulary --[[@as table<string, unknown>]])
  do
    assert(
      type(word) == "string" and word ~= "" and admitted == true,
      "menu build " .. field .. " names admitted words only"
    )
  end
end

---@param root unknown
---@return MenuSurface.Node[]
local function compileRoots(root)
  if type(root) == "table" and nodeRecordByToken[root] ~= nil then
    return {
      root --[[@as MenuSurface.Node]],
    }
  end
  assert(type(root) == "table", "menu root is required")
  checkArray(root, "menu root nodes", true)
  return root --[[@as MenuSurface.Node[] ]]
end

---@param out table<string, unknown>
---@param op table<string, unknown>
local function appendOp(out, op)
  local opsByLayer = out.opsByLayer --[[@as table<string, table<integer, table<string, unknown>>>]]
  local bucket = opsByLayer[
    op.layer --[[@as string]]
  ]
  bucket[#bucket + 1] = op
end

---@param out table<string, unknown>
---@param id unknown
---@param name string
local function registerId(out, id, name)
  assert(type(id) == "string" and id ~= "", name .. " id must be a nonempty string")
  local nodeId = id --[[@as string]]
  local ids = out.ids --[[@as table<string, boolean>]]
  assert(ids[nodeId] ~= true, "menu element id " .. nodeId .. " is duplicated")
  ids[nodeId] = true
end

---@class MenuSurface.CompileCtx
---@field offset MenuSurface.Anchor
---@field paintClip MenuSurface.Rect|false|nil
---@field hitClip MenuSurface.Rect|false|nil
---@field layer string?

-- The one sibling traversal for roots, groups and control children:
-- paint compiles in declaration order (each child compiles as visited),
-- while targets collect `inputAbove` subtrees before ordinary siblings,
-- declaration order kept within each bucket. Assigned below, after
-- `compileNode`.
---@type fun(ctx: MenuSurface.CompileCtx, children: MenuSurface.Node[], state: table<string, unknown>, out: table<string, unknown>): table<integer, table<string, unknown>>
local compileChildren

-- Composes one group's accumulated offset, paint clip and hit clip from
-- the enclosing compile context. Group clips and hitClips are written in
-- the group's own local coordinates, so they translate by the accumulated
-- offset (including this group's own) before intersecting inherited clips.
---@param ctx MenuSurface.CompileCtx
---@param node table<string, unknown>
---@param state table<string, unknown>
---@return MenuSurface.CompileCtx
local function childGroupContext(ctx, node, state)
  local offset = ctx.offset
  if node.offset ~= nil then
    offset = assert(offsetAnchor(node.offset --[[@as MenuSurface.Anchor]], ctx.offset))
  end
  local ownClip = node.clip ~= nil and offsetRect(node.clip --[[@as MenuSurface.Rect]], offset) or nil
  local paintClip = intersectClip(ownClip, ctx.paintClip)
  local hitClip = ctx.hitClip
  if ownClip ~= nil then
    -- A group clip constrains descendants' paint and default hit
    -- admission; a group hitClip constrains hit admission only.
    hitClip = intersectClip(ownClip, hitClip)
  end
  if node.hitClip ~= nil then
    hitClip = intersectClip(offsetRect(node.hitClip --[[@as MenuSurface.Rect]], offset), hitClip)
  end
  local layer = node.layer or ctx.layer
  if layer ~= nil then
    -- validate now if named
    resolveLayer(state, layer, nil, "menu group")
  end
  return { offset = offset, paintClip = paintClip, hitClip = hitClip, layer = layer }
end

-- Compiles one paint leaf (image, fill, text, custom) from its admitted
-- private record into a resolved op under the current context.
---@param ctx MenuSurface.CompileCtx
---@param node table<string, unknown>
---@param kind string
---@param name string
---@param state table<string, unknown>
---@param out table<string, unknown>
local function compilePaintLeaf(ctx, node, kind, name, state, out)
  -- Paint primitives: image, fill, text, custom.
  assert(kind == "image" or kind == "fill" or kind == "text" or kind == "custom", name .. " has unsupported kind")
  if node.id ~= nil then
    registerId(out, node.id, name)
  end
  local layer = resolveLayer(state, node.layer, ctx.layer, name)
  local clip = ctx.paintClip
  if node.clip ~= nil then
    clip = intersectClip(offsetRect(node.clip --[[@as MenuSurface.Rect]], ctx.offset), clip)
  end
  if clip == false then
    return
  end
  -- A rect-bearing leaf wholly outside its effective clip paints
  -- nothing: disjoint geometry produces no admitted paint.
  if type(clip) == "table" and (kind == "fill" or (kind == "custom" and node.rect ~= nil)) then
    local placed = offsetRect(node.rect --[[@as MenuSurface.Rect]], ctx.offset)
    if
      LayoutGeometry.intersect(placed --[[@as MenuSurface.Rect]], clip --[[@as MenuSurface.Rect]]) == nil
    then
      return
    end
  end
  ---@type MenuSurface.Op
  local op = { kind = kind, layer = layer }
  if clip ~= nil then
    op.clip = clip --[[@as MenuSurface.Rect]]
  end
  if kind == "image" then
    op.visual = node.visual
    op.anchor = offsetAnchor(node.at --[[@as MenuSurface.Anchor]], ctx.offset)
  elseif kind == "fill" then
    op.color = plainColor(node.color --[[@as MenuSurface.Color]])
    op.rect = offsetRect(node.rect --[[@as MenuSurface.Rect]], ctx.offset)
  elseif kind == "text" then
    -- The constructor admitted the value/role/placement bundle;
    -- compilation only offsets it. A build that binds its skin
    -- vocabulary rejects a role outside it here, at admission.
    local textRoles = state.textRoles --[[@as table<string, boolean>?]]
    if textRoles ~= nil then
      assert(textRoles[
        node.role --[[@as string]]
      ] == true, name .. " names unbound text role " .. tostring(node.role))
    end
    op.value = node.value
    op.role = node.role --[[@as string]]
    op.placement = offsetPlacement(node.placement --[[@as MenuSurface.Placement]], ctx.offset)
  else
    local customOps = state.customOps --[[@as table<string, boolean>?]]
    if customOps ~= nil then
      assert(customOps[
        node.name --[[@as string]]
      ] == true, name .. " names unbound custom operation " .. tostring(node.name))
    end
    op.name = node.name --[[@as string]]
    if node.rect ~= nil then
      op.rect = offsetRect(node.rect --[[@as MenuSurface.Rect]], ctx.offset)
    end
    if node.anchor ~= nil then
      op.anchor = offsetAnchor(node.anchor --[[@as MenuSurface.Anchor]], ctx.offset)
    end
    if node.value ~= nil then
      op.value = node.value
    end
  end
  appendOp(out, op)
end

---@param ctx MenuSurface.CompileCtx
---@param token MenuSurface.Node
---@param state table<string, unknown>
---@param out table<string, unknown>
---@return table<integer, table<string, unknown>> targets in scoped input order for this subtree
local function compileNode(ctx, token, state, out)
  local node = nodeRecordByToken[
    token --[[@as table]]
  ]
  assert(node ~= nil, "menu nodes must be built by the MenuSurface constructors")
  local kind = node.kind --[[@as string]]
  local name = "menu " .. kind
  if node.visible == false then
    return {}
  end
  if kind == "group" then
    return compileChildren(childGroupContext(ctx, node, state), node.children --[[@as MenuSurface.Node[] ]], state, out)
  end
  if kind == "control" then
    local id = node.id
    assert(type(id) == "string" and id ~= "", name .. " needs a nonempty id")
    local controlName = "menu control " .. id
    registerId(out, id, controlName)
    name = controlName
    if node.layer ~= nil then
      resolveLayer(state, node.layer, nil, name)
    end
    local identity = node.identity or id
    -- The private record's action is shared into the plan record;
    -- query copies detach it, so plan state can never be rewritten
    -- through a returned target.
    local action = node.action --[[@as table<string, unknown>]]
    local gesture = node.gesture
    -- Hit admission: own clip is paint-only; the effective hit clip is
    -- the enclosing group hit clip intersected with the control's own
    -- hitClip (written in local coordinates, translated by the
    -- accumulated ancestor offset).
    local effectiveHitClip = ctx.hitClip
    if node.hitClip ~= nil then
      effectiveHitClip =
        intersectClip(offsetRect(node.hitClip --[[@as MenuSurface.Rect]], ctx.offset), effectiveHitClip)
    end
    local touchable = node.touchable
    if touchable == nil then
      touchable = node.hitRect ~= nil or node.rect ~= nil
    end
    local focusable = node.focusable
    if focusable == nil then
      local focusSpec = state.focus --[[@as table<string, unknown>?]]
      focusable = node.neighbors ~= nil or (focusSpec ~= nil and focusSpec[id] ~= nil) or false
    end
    local hitRect = nil
    local touchAdmitted = false
    if touchable then
      local source = node.hitRect or node.rect
      assert(source ~= nil, name .. " is touchable without a hitRect or rect")
      local placed = offsetRect(source --[[@as MenuSurface.Rect]], ctx.offset)
      if effectiveHitClip == false then
        hitRect = nil
      elseif type(effectiveHitClip) == "table" then
        hitRect = LayoutGeometry.intersect(placed --[[@as MenuSurface.Rect]], effectiveHitClip)
      else
        hitRect = placed
      end
      touchAdmitted = hitRect ~= nil
    end
    -- Drop rects are independent source geometry: group offsets and
    -- enclosing group clips apply, the control's own hitClip does not.
    local dropRect = nil
    if node.dropRect ~= nil then
      local placed = offsetRect(node.dropRect --[[@as MenuSurface.Rect]], ctx.offset)
      if ctx.hitClip == false then
        dropRect = nil
      elseif type(ctx.hitClip) == "table" then
        dropRect = LayoutGeometry.intersect(placed --[[@as MenuSurface.Rect]], ctx.hitClip)
      else
        dropRect = placed
      end
    end
    -- Every visible declared control registers a by-id descriptor,
    -- including disabled ones, so a held source stays addressable by
    -- identity alone. Only press/focus/drop-eligible records join the
    -- interactive admission sets below; a disabled record carries no
    -- hitRect and grants no hit, drop, focus or activation admission.
    local record = {
      id = id,
      identity = identity,
      action = action,
      hitRect = hitRect,
      dropRect = dropRect,
      touchable = touchAdmitted,
      focusable = focusable,
      gesture = gesture,
    }
    local byId = out.byId --[[@as table<string, table<string, unknown>>]]
    byId[id] = record
    local eligible = touchAdmitted or focusable or dropRect ~= nil
    if eligible then
      local interactive = out.interactive --[[@as table<integer, table<string, unknown>>]]
      interactive[#interactive + 1] = record
    end
    if focusable then
      local focusNodes = out.focusNodes --[[@as table<string, unknown>]]
      -- false sentinel: a nil store would delete the focus node entirely.
      focusNodes[id] = node.neighbors or false
    end
    -- Paint children compile under this control's layer fallback; the
    -- control's own clip is paint-only and never cuts hit admission
    -- (its hitClip restricts only the control's own press, above).
    local childPaintClip = ctx.paintClip
    if node.clip ~= nil then
      childPaintClip = intersectClip(offsetRect(node.clip --[[@as MenuSurface.Rect]], ctx.offset), childPaintClip)
    end
    local childCtx = {
      offset = ctx.offset,
      paintClip = childPaintClip,
      hitClip = ctx.hitClip,
      layer = node.layer or ctx.layer,
    }
    -- Nested interactive children precede their parent in input order:
    -- a child inside the parent's region wins the overlap.
    local ordered = compileChildren(childCtx, node.children --[[@as MenuSurface.Node[] ]], state, out)
    if eligible then
      ordered[#ordered + 1] = record
    end
    return ordered
  end
  compilePaintLeaf(ctx, node, kind, name, state, out)
  return {}
end

function compileChildren(ctx, children, state, out)
  local above = {}
  local ordinary = {}
  for _, child in ipairs(children) do
    local childRecord = nodeRecordByToken[
      child --[[@as table]]
    ]
    assert(childRecord ~= nil, "menu nodes must be built by the MenuSurface constructors")
    local ordered = compileNode(ctx, child, state, out)
    local bucket = (childRecord.kind == "group" and childRecord.inputAbove == true) and above or ordinary
    for _, target in ipairs(ordered) do
      bucket[#bucket + 1] = target
    end
  end
  local combined = {}
  for _, target in ipairs(above) do
    combined[#combined + 1] = target
  end
  for _, target in ipairs(ordinary) do
    combined[#combined + 1] = target
  end
  return combined
end

-- Paint-only traversal for transient paint trees: groups and paint
-- leaves only. It keeps layer/clip/offset and skin-vocabulary admission
-- while omitting every input surface (controls, targets, focus, hit
-- audit), because a transient paint plan can never receive input.
---@type fun(ctx: MenuSurface.CompileCtx, children: MenuSurface.Node[], state: table<string, unknown>, out: table<string, unknown>)
local compilePaintChildren

---@param ctx MenuSurface.CompileCtx
---@param token MenuSurface.Node
---@param state table<string, unknown>
---@param out table<string, unknown>
local function compilePaintNode(ctx, token, state, out)
  local node = nodeRecordByToken[
    token --[[@as table]]
  ]
  assert(node ~= nil, "menu nodes must be built by the MenuSurface constructors")
  local kind = node.kind --[[@as string]]
  local name = "menu " .. kind
  if node.visible == false then
    return
  end
  if kind == "group" then
    compilePaintChildren(childGroupContext(ctx, node, state), node.children --[[@as MenuSurface.Node[] ]], state, out)
    return
  end
  assert(kind ~= "control", name .. " cannot compile in a paint-only build")
  compilePaintLeaf(ctx, node, kind, name, state, out)
end

function compilePaintChildren(ctx, children, state, out)
  for _, child in ipairs(children) do
    compilePaintNode(ctx, child, state, out)
  end
end

---@param state table<string, unknown>
---@param out table<string, unknown>
---@return table<string, table<string, string[]>>
local function resolveGraph(state, out)
  local raw = state.focus --[[@as table<string, unknown>?]]
  local ids = out.ids --[[@as table<string, boolean>]]
  local function validatedLinks(links, owner)
    assert(type(links) == "table", owner .. " focus links must be a record")
    for direction in
      pairs(links --[[@as table<string, unknown>]])
    do
      assert(
        direction == "up" or direction == "down" or direction == "left" or direction == "right",
        owner .. " focus links name unknown direction " .. tostring(direction)
      )
    end
    local copy = {}
    for _, direction in ipairs(DIRECTIONS) do
      local targets = links --[[@as table<string, unknown>]][direction]
      local copied = {}
      if targets ~= nil then
        checkArray(targets, owner .. " focus " .. direction .. " links", true)
        for position, targetId in
          ipairs(targets --[[@as table<integer, unknown>]])
        do
          assert(
            type(targetId) == "string" and ids[targetId] == true,
            owner .. " focus link names unknown element " .. tostring(targetId)
          )
          copied[position] = targetId
        end
      end
      copy[direction] = copied
    end
    return copy
  end
  if raw ~= nil then
    assert(type(raw) == "table", "menu focus graph must be a record")
    for nodeId in pairs(raw) do
      assert(ids[tostring(nodeId)] == true, "menu focus graph names unknown element " .. tostring(nodeId))
    end
  end
  local graph = {}
  local focusNodes = out.focusNodes --[[@as table<string, unknown>]]
  for nodeId, elementNeighbors in pairs(focusNodes) do
    local links = nil
    if raw ~= nil and raw[nodeId] ~= nil then
      links = raw[nodeId]
    else
      links = elementNeighbors or nil
    end
    if links ~= nil then
      graph[nodeId] = validatedLinks(links, "menu element " .. nodeId)
    else
      graph[nodeId] = { up = {}, down = {}, left = {}, right = {} }
    end
  end
  return graph
end

-- Painters and sinks are trusted read-only consumers of admitted ops:
-- execution hands each op as a fresh shallow record (so a consumer's own
-- bookkeeping cannot scribble on the plan's op list) sharing the
-- already-validated geometry records. No geometry is re-validated or
-- deep-copied at paint time.
---@param op table<string, unknown>
---@return table<string, unknown>
local function copyOp(op)
  local copy = {}
  for key, value in pairs(op) do
    copy[key] = value
  end
  return copy
end

---@param target table<string, unknown>
---@return table<string, unknown>
local function copyTarget(target)
  local copy = {}
  for key, value in pairs(target) do
    copy[key] = value
  end
  copy.action = copyPlainValue(target.action, "menu target action")
  if type(target.hitRect) == "table" then
    copy.hitRect = plainRect(target.hitRect --[[@as MenuSurface.Rect]])
  end
  if type(target.dropRect) == "table" then
    copy.dropRect = plainRect(target.dropRect --[[@as MenuSurface.Rect]])
  end
  return copy
end

-- Cheap admission check for plan owners: token membership only, no
-- target copies constructed or discarded.
---@param plan unknown
---@return boolean
function MenuSurface.isPlan(plan)
  return type(plan) == "table" and planByToken[plan] ~= nil
end

-- One bound command kind: an executable screen-owned definition.
-- `execute` is required — admission and dispatch consume the same
-- definition, so a whitelisted kind with no executable handler fails
-- at build, never on first touch. `gestures` restricts the supported
-- shared gesture policies (absent admits any shared policy),
-- `validate` asserts on malformed frozen payloads at admission (and
-- again before execution), and `draggedCancels` opts release-policy
-- controls into rejecting a host-dragged release. The execute
-- signature is `(action, origin, event)` where origin is `"pointer"`,
-- `"keyboard"`, `"focused"`, or `"semantic"` and event is the
-- normalized interaction event (nil for non-pointer routes); it
-- returns an optional outcome the dispatch reports to its caller.
---@alias MenuSurface.CommandSpec { gestures: table<string, boolean>?, validate: (fun(action: table<string, unknown>, id: string))?, draggedCancels: boolean?, execute: fun(action: table<string, unknown>, origin: string, event: table<string, unknown>?): unknown? }

---@class MenuSurface.BuildOptions
---@field focus table<string, table<string, string[]>>?
-- Screen-owned executable command bindings keyed by action kind.
-- When present, every compiled control's action kind must be bound
-- with an executable definition (and its gesture supported / payload
-- valid), so a misspelled kind fails admission instead of doing
-- nothing on first touch. The same definitions are bound into the
-- owning MenuInteraction, which refuses to publish a plan whose
-- admitted contract its binding does not cover.
---@field commands table<string, MenuSurface.CommandSpec>?
-- Closed skin vocabularies for this build: text roles and custom
-- operation names outside the set fail admission instead of being
-- discovered at paint time.
---@field textRoles table<string, boolean>?
---@field customOps table<string, boolean>?
-- When true, exact-duplicate effective press rectangles carrying
-- different actions fail admission (see `hitConflicts`); screens whose
-- source geometry relies on declared precedence leave it off.
---@field strictHitRects boolean?

-- Validates one screen-owned executable command set and returns its
-- detached plain-data contract (per kind: supported gestures, or
-- false for any shared policy, plus the dragged-release policy).
-- `build` admits plans against the definitions and `MenuInteraction`
-- binds the same set for execution; both call this one validator so
-- the admission view and the executable set can never drift apart.
---@param commands unknown
---@return table<string, { gestures: table<string, boolean>|false, draggedCancels: boolean }>
function MenuSurface.checkCommands(commands)
  assert(type(commands) == "table", "menu commands must be a record")
  local record = commands --[[@as table<string, unknown>]]
  local contract = {}
  for kind, spec in pairs(record) do
    assert(type(kind) == "string" and kind ~= "", "menu command kinds are nonempty strings")
    assert(type(spec) == "table", "menu command " .. kind .. " binding must be an executable record")
    local definition = spec --[[@as table<string, unknown>]]
    checkKeys(
      definition,
      { gestures = true, validate = true, draggedCancels = true, execute = true },
      "menu command " .. kind
    )
    assert(
      type(definition.execute) == "function",
      "menu command " .. kind .. " needs an executable handler: admission without execution is not a binding"
    )
    assert(
      definition.validate == nil or type(definition.validate) == "function",
      "menu command " .. kind .. " validate must be a function"
    )
    assert(
      definition.draggedCancels == nil or type(definition.draggedCancels) == "boolean",
      "menu command " .. kind .. " draggedCancels must be a boolean"
    )
    ---@type table<string, boolean>|false
    local gestures = false
    if definition.gestures ~= nil then
      assert(type(definition.gestures) == "table", "menu command " .. kind .. " gestures must be a record")
      local gestureRecord = definition.gestures --[[@as table<string, unknown>]]
      gestures = {}
      for gesture, admitted in pairs(gestureRecord) do
        assert(
          type(gesture) == "string" and MenuGesture.isPolicy(gesture) and gesture ~= "releaseWithinTolerance",
          "menu command " .. kind .. " gestures name shared policies only"
        )
        assert(admitted == true, "menu command " .. kind .. " gestures name admitted policies only")
        gestures --[[@as table<string, boolean>]][gesture] = true
      end
    end
    contract[kind] = {
      gestures = gestures,
      draggedCancels = definition.draggedCancels == true,
    }
  end
  return contract
end

-- The detached plain-data command contract a plan was admitted
-- under, or nil when the build bound no commands. Interactions
-- compare their bound set against this contract before adoption.
---@param plan MenuSurface.Plan
---@return table<string, { gestures: table<string, boolean>|false, draggedCancels: boolean }>|nil
function MenuSurface.commandContract(plan)
  local state = planByToken[plan]
  assert(state ~= nil, "menu command contract needs an admitted plan")
  local contract = state.commandContract --[[@as table<string, { gestures: table<string, boolean>|false, draggedCancels: boolean }>|nil]]
  if contract == nil then
    return nil
  end
  local copy = {}
  for kind, entry in pairs(contract) do
    ---@type table<string, boolean>|false
    local gestures = false
    if entry.gestures ~= false then
      gestures = {}
      for gesture in
        pairs(entry.gestures --[[@as table<string, boolean>]])
      do
        gestures[gesture] = true
      end
    end
    copy[kind] = { gestures = gestures, draggedCancels = entry.draggedCancels }
  end
  return copy
end

-- Validates and compiles one component tree into an opaque resolved
-- plan. `root` is one node or a dense list of nodes (for example the
-- result of `each`/`list`). Admission failure raises before any plan is
-- published, so a rejected tree never displaces a retained plan.
---@param layers string[]
---@param root MenuSurface.Node|MenuSurface.Node[]
---@param opts MenuSurface.BuildOptions?
---@return MenuSurface.Plan
function MenuSurface.build(layers, root, opts)
  local layerList, layerIndex = compileLayers(layers)
  assert(opts == nil or type(opts) == "table", "menu build options must be a record")
  local commandContract = nil
  if opts ~= nil then
    checkKeys(
      opts --[[@as table<string, unknown>]],
      { focus = true, commands = true, textRoles = true, customOps = true, strictHitRects = true },
      "menu build options"
    )
    if opts.commands ~= nil then
      commandContract = MenuSurface.checkCommands(opts.commands)
    end
    checkVocabulary(opts.textRoles, "textRoles")
    checkVocabulary(opts.customOps, "customOps")
  end
  local roots = compileRoots(root)
  local opsByLayer = {}
  for _, layer in ipairs(layerList) do
    opsByLayer[layer] = {}
  end
  local state = {
    layers = layerList,
    layerIndex = layerIndex,
    focus = opts ~= nil and opts.focus or nil,
    commands = opts ~= nil and opts.commands or nil,
    textRoles = opts ~= nil and opts.textRoles or nil,
    customOps = opts ~= nil and opts.customOps or nil,
  }
  local out = {
    opsByLayer = opsByLayer,
    ids = {},
    interactive = {},
    byId = {},
    focusNodes = {},
  }
  local ctx = { offset = { x = 0, y = 0 }, paintClip = nil, hitClip = nil, layer = nil }
  local ordered = compileChildren(ctx, roots --[[@as MenuSurface.Node[] ]], state, out)
  -- Command binding admission: a build that binds its screen-owned
  -- commands rejects every control whose action kind is unbound, whose
  -- gesture the binding does not support, or whose frozen payload the
  -- binding's validator refuses -- before any plan is published.
  local commands = state.commands --[[@as table<string, MenuSurface.CommandSpec>?]]
  if commands ~= nil then
    for id, record in
      pairs(out.byId --[[@as table<string, table<string, unknown>> ]])
    do
      local action = record.action --[[@as table<string, unknown>]]
      local kind = action.kind --[[@as string]]
      local entry = assert(commandContract)[kind]
      assert(entry ~= nil, "menu control " .. id .. " names unbound command kind " .. tostring(kind))
      local gesture = record.gesture or "sameTargetRelease"
      -- Gesture support binds activatable controls; a disabled record
      -- retained for identity carries no executable gesture.
      local activatable = record.touchable == true or record.focusable == true
      if activatable and entry.gestures ~= false then
        assert(
          entry.gestures[gesture] == true,
          "menu control " .. id .. " command " .. kind .. " does not support gesture " .. tostring(gesture)
        )
      end
      local spec = commands[kind] --[[@as MenuSurface.CommandSpec]]
      if spec.validate ~= nil then
        spec.validate(action, id)
      end
    end
  end
  -- Hit audit: two touchable controls over the exact same effective
  -- press rectangle with different actions are recorded as conflicts
  -- (queryable via `hitConflicts`); a strict build refuses them at
  -- admission instead. Partial overlaps keep declared precedence.
  local hitConflictsList = {}
  local pressRects = {}
  for _, target in ipairs(ordered) do
    if target.touchable == true and target.hitRect ~= nil then
      local rect = target.hitRect --[[@as MenuSurface.Rect]]
      local key = rect.x .. "," .. rect.y .. "," .. rect.width .. "," .. rect.height
      local first = pressRects[key]
      if first ~= nil then
        if not MenuGesture.actionsEqual(first.action, target.action) then
          hitConflictsList[#hitConflictsList + 1] = {
            firstId = first.id,
            secondId = target.id,
            rect = plainRect(rect),
          }
          assert(
            opts == nil or opts.strictHitRects ~= true,
            "menu controls "
              .. tostring(first.id)
              .. " and "
              .. tostring(target.id)
              .. " share one exact press rectangle with different actions"
          )
        end
      else
        pressRects[key] = target
      end
    end
  end
  local ops = {}
  for _, layer in ipairs(layerList) do
    for _, op in ipairs(opsByLayer[layer]) do
      ops[#ops + 1] = op
    end
  end
  local token = {}
  planByToken[token] = {
    ops = ops,
    opsByLayer = opsByLayer,
    layers = layerList,
    layerIndex = layerIndex,
    ordered = ordered,
    interactive = out.interactive,
    byId = out.byId,
    graph = resolveGraph(state, out),
    hitConflicts = hitConflictsList,
    commandContract = commandContract,
  }
  return token --[[@as MenuSurface.Plan]]
end

---@class MenuSurface.PaintOnlyBuildOptions
-- Closed skin vocabularies for the compiled paint leaves: a leaf whose
-- role or custom operation is outside the set fails admission.
---@field textRoles table<string, boolean>?
---@field customOps table<string, boolean>?

-- Lightweight admission for transient paint trees: compiles groups and
-- paint leaves into an opaque plan with the same ops, layer order, clip
-- and offset algebra as `build`, while admitting no controls and
-- resolving no targets, focus graph, command contract or hit audit.
-- Options are restricted to the paint skin vocabularies; input-related
-- options belong only to full `build`.
---@param layers string[]
---@param root MenuSurface.Node|MenuSurface.Node[]
---@param opts MenuSurface.PaintOnlyBuildOptions?
---@return MenuSurface.Plan
function MenuSurface.buildPaintOnly(layers, root, opts)
  local layerList, layerIndex = compileLayers(layers)
  assert(opts == nil or type(opts) == "table", "menu paint-only build options must be a record")
  if opts ~= nil then
    checkKeys(
      opts --[[@as table<string, unknown>]],
      { textRoles = true, customOps = true },
      "menu paint-only build options"
    )
    checkVocabulary(opts.textRoles, "textRoles")
    checkVocabulary(opts.customOps, "customOps")
  end
  local roots = compileRoots(root)
  local opsByLayer = {}
  for _, layer in ipairs(layerList) do
    opsByLayer[layer] = {}
  end
  local state = {
    layers = layerList,
    layerIndex = layerIndex,
    textRoles = opts ~= nil and opts.textRoles or nil,
    customOps = opts ~= nil and opts.customOps or nil,
  }
  local out = { opsByLayer = opsByLayer, ids = {} }
  local ctx = { offset = { x = 0, y = 0 }, paintClip = nil, hitClip = nil, layer = nil }
  compilePaintChildren(ctx, roots --[[@as MenuSurface.Node[] ]], state, out)
  local ops = {}
  for _, layer in ipairs(layerList) do
    for _, op in ipairs(opsByLayer[layer]) do
      ops[#ops + 1] = op
    end
  end
  local token = {}
  planByToken[token] = {
    ops = ops,
    opsByLayer = opsByLayer,
    layers = layerList,
    layerIndex = layerIndex,
    ordered = {},
    interactive = {},
    byId = {},
    graph = {},
    hitConflicts = {},
    commandContract = nil,
  }
  return token --[[@as MenuSurface.Plan]]
end

---@param plan MenuSurface.Plan
---@param x number
---@param y number
---@return MenuSurface.Target? the first touchable target in scoped input order containing the point
function MenuSurface.hitTest(plan, x, y)
  local state = planState(plan)
  assert(isFinite(x) and isFinite(y), "menu hit point must be finite")
  local ordered = state.ordered --[[@as table<integer, table<string, unknown>>]]
  for _, target in ipairs(ordered) do
    if target.touchable == true and target.hitRect ~= nil then
      if
        LayoutGeometry.containsPoint(target.hitRect --[[@as MenuSurface.Rect]], x, y)
      then
        return copyTarget(target)
      end
    end
  end
  return nil
end

-- Destination admission, independent of press hit testing: the first
-- target in scoped input order whose effective drop rect contains the
-- point. Drag owners resolve drops through here (or an injected resolver
-- over the same admitted geometry), never through hitRect.
---@param plan MenuSurface.Plan
---@param x number
---@param y number
---@return MenuSurface.Target?
function MenuSurface.dropTest(plan, x, y)
  local state = planState(plan)
  assert(isFinite(x) and isFinite(y), "menu drop point must be finite")
  local ordered = state.ordered --[[@as table<integer, table<string, unknown>>]]
  for _, target in ipairs(ordered) do
    if
      target.dropRect ~= nil and LayoutGeometry.containsPoint(target.dropRect --[[@as MenuSurface.Rect]], x, y)
    then
      return copyTarget(target)
    end
  end
  return nil
end

---@param plan MenuSurface.Plan
---@return MenuSurface.Target[] resolved interactive targets in declaration order
function MenuSurface.targets(plan)
  local state = planState(plan)
  local result = {}
  local interactive = state.interactive --[[@as table<integer, table<string, unknown>>]]
  for index, target in ipairs(interactive) do
    result[index] = copyTarget(target)
  end
  return result
end

---@param plan MenuSurface.Plan
---@param id string
---@return MenuSurface.Target? the descriptor of a compiled visible control with this id, when present;
-- disabled controls answer with `touchable = false` and no hitRect
function MenuSurface.targetById(plan, id)
  local state = planState(plan)
  assert(type(id) == "string" and id ~= "", "menu target lookup needs an id")
  local byId = state.byId --[[@as table<string, table<string, unknown>>]]
  local target = byId[id]
  if target == nil then
    return nil
  end
  return copyTarget(target)
end

-- Semantic lookup without copying every target: the unique
-- press/focus-activatable target whose action carries every named
-- field with the given scalar value (the action `kind` plus, for
-- example, an entry index or kind). Disabled, drop-only and drag-only
-- controls never match: they are not semantically activatable. Two
-- distinct controls matching one query fails loudly instead of
-- silently activating the first; callers that know the row use
-- `targetById`.
---@param plan MenuSurface.Plan
---@param action table<string, unknown> action fields to match
---@return MenuSurface.Target?
function MenuSurface.targetForAction(plan, action)
  local state = planState(plan)
  assert(type(action) == "table" and type(action.kind) == "string", "menu target lookup needs an action kind")
  local found = nil
  local interactive = state.interactive --[[@as table<integer, table<string, unknown>>]]
  for _, target in ipairs(interactive) do
    if (target.touchable == true or target.focusable == true) and target.gesture ~= "drag" then
      local targetAction = target.action --[[@as table<string, unknown>]]
      local matches = true
      for key, value in pairs(action) do
        if targetAction[key] ~= value then
          matches = false
          break
        end
      end
      if matches then
        assert(
          found == nil,
          "menu action ambiguously matches controls " .. tostring(found and found.id) .. " and " .. tostring(target.id)
        )
        found = target
      end
    end
  end
  if found == nil then
    return nil
  end
  return copyTarget(found)
end

-- Exact-duplicate press-rectangle conflicts recorded at admission:
-- pairs of touchable controls over one effective press rectangle
-- with different actions, naming both ids and the shared rectangle.
-- Empty for plans without such pairs (partial overlaps are declared
-- precedence, not conflicts).
---@class MenuSurface.HitConflict
---@field firstId string
---@field secondId string
---@field rect MenuSurface.Rect
---@param plan MenuSurface.Plan
---@return MenuSurface.HitConflict[]
function MenuSurface.hitConflicts(plan)
  local state = planState(plan)
  local result = {}
  for index, conflict in
    ipairs(state.hitConflicts --[[@as MenuSurface.HitConflict[] ]])
  do
    result[index] = {
      firstId = conflict.firstId,
      secondId = conflict.secondId,
      rect = plainRect(conflict.rect),
    }
  end
  return result
end

---@param plan MenuSurface.Plan
---@return table<string, table<string, string[]>> focus graph over element ids
function MenuSurface.focusGraph(plan)
  local state = planState(plan)
  local source = state.graph --[[@as table<string, table<string, string[]>>]]
  local copy = {}
  for nodeId, links in pairs(source) do
    local linkCopy = {}
    for _, direction in ipairs(DIRECTIONS) do
      local targets = {}
      for position, targetId in ipairs(links[direction] or {}) do
        targets[position] = targetId
      end
      linkCopy[direction] = targets
    end
    copy[nodeId] = linkCopy
  end
  return copy
end

---@param plan MenuSurface.Plan
---@param layer string
---@param sink table<string, fun(op: table<string, unknown>)>
function MenuSurface.emit(plan, layer, sink)
  local state = planState(plan)
  assert(type(sink) == "table", "menu emit sink is required")
  local layerIndex = state.layerIndex --[[@as table<string, integer>]]
  assert(layerIndex[layer] ~= nil, "menu plan has no layer " .. tostring(layer))
  local opsByLayer = state.opsByLayer --[[@as table<string, table<integer, table<string, unknown>>>]]
  for _, op in ipairs(opsByLayer[layer]) do
    local fn = sink[
      op.kind --[[@as string]]
    ]
    assert(type(fn) == "function", "menu sink is missing the " .. op.kind .. " operation")
    fn(copyOp(op))
  end
end

-- Trusted read-only emit: same layer/sink admission and dispatch order
-- as `emit`, but hands the sink each plan-owned op directly without
-- detaching a fresh record. Sink callbacks must treat the op and its
-- borrowed payload/geometry records as read-only and never retain or
-- rewrite them; untrusted sinks that own or rewrite records use `emit`
-- or `draw`, which detach fresh op records.
---@param plan MenuSurface.Plan
---@param layer string
---@param sink table<string, fun(op: table<string, unknown>)>
function MenuSurface.emitTrusted(plan, layer, sink)
  local state = planState(plan)
  assert(type(sink) == "table", "menu emit sink is required")
  local layerIndex = state.layerIndex --[[@as table<string, integer>]]
  assert(layerIndex[layer] ~= nil, "menu plan has no layer " .. tostring(layer))
  local opsByLayer = state.opsByLayer --[[@as table<string, table<integer, table<string, unknown>>>]]
  for _, op in ipairs(opsByLayer[layer]) do
    local fn = sink[
      op.kind --[[@as string]]
    ]
    assert(type(fn) == "function", "menu sink is missing the " .. op.kind .. " operation")
    fn(op)
  end
end

---@param plan MenuSurface.Plan
---@param painter table<string, unknown> with a `clip(rect, draw)` callback when an op is clipped
function MenuSurface.draw(plan, painter)
  local state = planState(plan)
  assert(type(painter) == "table", "menu painter is required")
  local ops = state.ops --[[@as table<integer, table<string, unknown>>]]
  for _, op in ipairs(ops) do
    assert(type(painter[
      op.kind --[[@as string]]
    ]) == "function", "menu painter is missing the " .. op.kind .. " operation")
    if op.clip ~= nil then
      assert(
        type(painter.clip) == "function",
        "menu painter must provide clip to draw clipped operations (or use emit with a clipping sink)"
      )
    end
  end
  for _, op in ipairs(ops) do
    local fn = painter[
      op.kind --[[@as string]]
    ] --[[@as fun(op: table<string, unknown>)]]
    local clipped = op.clip
    if clipped ~= nil then
      local clipFn = painter.clip --[[@as fun(rect: MenuSurface.Rect, draw: fun())]]
      clipFn(clipped --[[@as MenuSurface.Rect]], function()
        fn(copyOp(op))
      end)
    else
      fn(copyOp(op))
    end
  end
end

return MenuSurface
