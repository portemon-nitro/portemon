-- Declarative menu surface resolution: turns a data-only control definition
-- plus live feature bindings into a caller-owned snapshot plan carrying the
-- hit order, focus graph, and ordered paint operations for one displayed
-- state. The plan copies scalar and geometry data and borrows immutable
-- payload records by reference; it owns no resources, graphics state, or
-- input/session state. Drawing dispatches the resolved operations to a
-- borrowed painter supplied by the caller at render time.

local LayoutGeometry = require("libs.ui.src.LayoutGeometry")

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

---@class MenuSurface.FillPart
---@field id string
---@field pass string
---@field kind "fill"
---@field rect MenuSurface.Rect

---@class MenuSurface.ImagePart
---@field id string
---@field pass string
---@field kind "image"
---@field anchor MenuSurface.Anchor

---@class MenuSurface.TextPart
---@field id string
---@field pass string
---@field kind "text"
---@field box MenuSurface.TextBox

---@alias MenuSurface.Part MenuSurface.FillPart|MenuSurface.ImagePart|MenuSurface.TextPart

---@class MenuSurface.Neighbors
---@field up string[]
---@field down string[]
---@field left string[]
---@field right string[]

---@class MenuSurface.ControlDefinition
---@field id string
---@field hitRect MenuSurface.Rect?
---@field neighbors MenuSurface.Neighbors
---@field parts MenuSurface.Part[]

---@class MenuSurface.Definition
---@field order "byControl"|"byPass"
---@field passes string[]
---@field controls MenuSurface.ControlDefinition[]

---@class MenuSurface.SkipBinding
---@field skip boolean

---@class MenuSurface.FillBinding
---@field color MenuSurface.Color

---@class MenuSurface.ImageBinding
---@field visual table<string, unknown>

---@class MenuSurface.TextBinding
---@field value string|table<string, unknown>
---@field role string

---@alias MenuSurface.PartBinding MenuSurface.SkipBinding|MenuSurface.FillBinding|MenuSurface.ImageBinding|MenuSurface.TextBinding

---@class MenuSurface.ControlBinding
---@field identity string
---@field visible boolean
---@field touchable boolean
---@field focusable boolean
---@field parts table<string, MenuSurface.PartBinding>

---@class MenuSurface.Bindings
---@field controls table<string, MenuSurface.ControlBinding>

---@class MenuSurface.ResolvedControl
---@field identity string
---@field visible boolean
---@field touchable boolean
---@field focusable boolean
---@field hitRect MenuSurface.Rect?

---@class MenuSurface.DrawOp
---@field kind string
---@field rect MenuSurface.Rect?
---@field color MenuSurface.Color?
---@field visual table<string, unknown>?
---@field anchor MenuSurface.Anchor?
---@field value string|table<string, unknown>?
---@field box MenuSurface.TextBox?
---@field role string?

---@class MenuSurface.Plan
---@field controls table<string, MenuSurface.ResolvedControl>
---@field graph table<string, MenuSurface.Neighbors>
---@field hitOrder string[]
---@field drawOps MenuSurface.DrawOp[]

---@class MenuSurface.Painter
---@field fill (fun(rect: MenuSurface.Rect, color: MenuSurface.Color))?
---@field image (fun(visual: table<string, unknown>, anchor: MenuSurface.Anchor))?
---@field text (fun(value: string|table<string, unknown>, box: MenuSurface.TextBox, role: string))?

---@class MenuSurface.ResolvedPart
---@field id string
---@field pass string
---@field kind string
---@field rect MenuSurface.Rect?
---@field anchor MenuSurface.Anchor?
---@field box MenuSurface.TextBox?

---@class MenuSurface.ResolvedDefinitionControl
---@field id string
---@field hitRect MenuSurface.Rect?
---@field neighbors MenuSurface.Neighbors
---@field parts MenuSurface.ResolvedPart[]

local MenuSurface = {}

local PART_KINDS = { fill = true, image = true, text = true }
local ALIGNMENTS = { left = true, center = true, right = true }

---@param value unknown
---@return boolean
local function isFinite(value)
  if type(value) ~= "number" then
    return false
  end
  local number = value --[[@as number]]
  return number == number and number > -math.huge and number < math.huge
end

---@param value unknown
---@param name string
---@param allowEmpty boolean
local function checkDense(value, name, allowEmpty)
  assert(type(value) == "table", name .. " must be a table")
  local list = value --[[@as table<integer, unknown>]]
  local count = 0
  for key in pairs(list) do
    assert(type(key) == "number" and key % 1 == 0 and key >= 1, name .. " must be a dense array")
    count = count + 1
  end
  assert(count == #list, name .. " must be a dense array")
  if not allowEmpty then
    assert(count > 0, name .. " must be nonempty")
  end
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
---@return MenuSurface.Rect
local function copyRect(value, name)
  assert(type(value) == "table", name .. " must be a rectangle")
  checkKeys(value, { x = true, y = true, width = true, height = true }, name)
  local rect = value --[[@as MenuSurface.Rect]]
  assert(
    isFinite(rect.x) and isFinite(rect.y) and isFinite(rect.width) and isFinite(rect.height),
    name .. " fields must be finite numbers"
  )
  assert(rect.width > 0 and rect.height > 0, name .. " must have positive dimensions")
  return { x = rect.x, y = rect.y, width = rect.width, height = rect.height }
end

---@param value unknown
---@param name string
---@return MenuSurface.Anchor
local function copyAnchor(value, name)
  assert(type(value) == "table", name .. " must be an anchor")
  checkKeys(value, { x = true, y = true }, name)
  local anchor = value --[[@as MenuSurface.Anchor]]
  assert(isFinite(anchor.x) and isFinite(anchor.y), name .. " fields must be finite numbers")
  return { x = anchor.x, y = anchor.y }
end

---@param value unknown
---@param name string
---@return MenuSurface.TextBox
local function copyTextBox(value, name)
  assert(type(value) == "table", name .. " must be a text box")
  checkKeys(
    value,
    { x = true, y = true, width = true, height = true, alignment = true, textX = true, textY = true },
    name
  )
  local box = value --[[@as MenuSurface.TextBox]]
  assert(
    isFinite(box.x)
      and isFinite(box.y)
      and isFinite(box.width)
      and isFinite(box.height)
      and isFinite(box.textX)
      and isFinite(box.textY),
    name .. " fields must be finite numbers"
  )
  assert(box.width > 0 and box.height > 0, name .. " must have positive dimensions")
  assert(ALIGNMENTS[box.alignment] == true, name .. ".alignment must be left, center, or right")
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

---@param value unknown
---@param name string
---@return MenuSurface.Color the borrowed color record, validated but not copied
local function checkColor(value, name)
  assert(type(value) == "table", name .. " must be a color record")
  checkKeys(value, { r = true, g = true, b = true, a = true }, name)
  local color = value --[[@as MenuSurface.Color]]
  assert(
    isFinite(color.r) and isFinite(color.g) and isFinite(color.b) and isFinite(color.a),
    name .. " fields must be finite numbers"
  )
  return color
end

---@param value unknown
---@param validIds table<string, boolean>
---@param name string
---@return string[]
local function copyIdArray(value, validIds, name)
  checkDense(value, name, true)
  local list = value --[[@as string[] ]]
  local copy = {}
  for index, entry in ipairs(list) do
    assert(
      type(entry) == "string" and entry ~= "" and validIds[entry] == true,
      name .. " entry " .. index .. " must reference a defined control"
    )
    copy[index] = entry
  end
  return copy
end

---@param values string[]
---@return string[]
local function copyStringArray(values)
  local copy = {}
  for index, value in ipairs(values) do
    copy[index] = value
  end
  return copy
end

---@param part MenuSurface.ResolvedPart
---@param payload unknown
---@param controlId string
---@return MenuSurface.DrawOp?
local function resolvePartOp(part, payload, controlId)
  local name = "control " .. controlId .. " part " .. part.id
  assert(type(payload) == "table", name .. " binding must be a record")
  local record = payload --[[@as table<string, unknown>]]
  if record.skip ~= nil then
    assert(record.skip == true, name .. " skip flag must be true when present")
    checkKeys(record, { skip = true }, name .. " binding")
    return nil
  end
  if part.kind == "fill" then
    checkKeys(record, { color = true }, name .. " binding")
    local color = checkColor(record.color, name .. " color")
    assert(part.rect ~= nil, name .. " needs a fill rectangle")
    return { kind = "fill", rect = part.rect, color = color }
  elseif part.kind == "image" then
    checkKeys(record, { visual = true }, name .. " binding")
    assert(type(record.visual) == "table", name .. " binding needs a visual record")
    assert(part.anchor ~= nil, name .. " needs an anchor")
    return {
      kind = "image",
      visual = record.visual --[[@as table<string, unknown>]],
      anchor = part.anchor,
    }
  else
    checkKeys(record, { value = true, role = true }, name .. " binding")
    assert(type(record.value) == "string" or type(record.value) == "table", name .. " binding needs a text value")
    assert(type(record.role) == "string" and record.role ~= "", name .. " binding needs a nonempty role")
    assert(part.box ~= nil, name .. " needs a text box")
    return {
      kind = "text",
      value = record.value --[[@as string|table<string, unknown>]],
      box = part.box,
      role = record.role --[[@as string]],
    }
  end
end

---@param definition MenuSurface.Definition
---@param bindings MenuSurface.Bindings
---@return MenuSurface.Plan
function MenuSurface.resolve(definition, bindings)
  assert(type(definition) == "table", "menu definition is required")
  local definitionRecord = definition --[[@as table<string, unknown>]]
  checkKeys(definitionRecord, { order = true, passes = true, controls = true }, "menu definition")
  assert(
    definitionRecord.order == "byControl" or definitionRecord.order == "byPass",
    "menu definition order must be byControl or byPass"
  )
  local order = definitionRecord.order --[[@as string]]

  checkDense(definitionRecord.passes, "menu definition passes", false)
  local passes = definitionRecord.passes --[[@as string[]|table<integer, unknown>]]
  ---@type table<string, boolean>
  local passNames = {}
  for index, pass in ipairs(passes) do
    assert(type(pass) == "string" and pass ~= "", "menu definition pass " .. index .. " must be a nonempty string")
    assert(passNames[pass] ~= true, "menu definition pass " .. tostring(pass) .. " is duplicated")
    passNames[pass] = true
  end

  checkDense(definitionRecord.controls, "menu definition controls", false)
  local controlList = definitionRecord.controls --[[@as MenuSurface.ControlDefinition[]|table<integer, unknown>]]

  ---@type table<string, boolean>
  local controlIds = {}
  local controlOrder = {}
  for index = 1, #controlList do
    local control = controlList[index]
    assert(type(control) == "table", "menu definition control " .. index .. " must be a record")
    local record = control --[[@as MenuSurface.ControlDefinition]]
    assert(
      type(record.id) == "string" and record.id ~= "",
      "menu definition control " .. index .. " needs a nonempty id"
    )
    assert(controlIds[record.id] ~= true, "menu definition control " .. record.id .. " is duplicated")
    controlIds[record.id] = true
    controlOrder[index] = record
  end

  ---@type MenuSurface.ResolvedDefinitionControl[]
  local resolvedControls = {}
  for index, record in ipairs(controlOrder) do
    local controlName = "menu definition control " .. record.id
    checkKeys(
      record --[[@as table<string, unknown>]],
      { id = true, hitRect = true, neighbors = true, parts = true },
      controlName
    )
    local hitRect = nil
    if record.hitRect ~= nil then
      hitRect = copyRect(record.hitRect, controlName .. " hitRect")
    end

    assert(type(record.neighbors) == "table", controlName .. " needs directional neighbors")
    local neighborRecord = record.neighbors --[[@as table<string, unknown>]]
    checkKeys(neighborRecord, { up = true, down = true, left = true, right = true }, controlName .. " neighbors")
    ---@type MenuSurface.Neighbors
    local neighbors = {
      up = copyIdArray(neighborRecord.up, controlIds, controlName .. " neighbors.up"),
      down = copyIdArray(neighborRecord.down, controlIds, controlName .. " neighbors.down"),
      left = copyIdArray(neighborRecord.left, controlIds, controlName .. " neighbors.left"),
      right = copyIdArray(neighborRecord.right, controlIds, controlName .. " neighbors.right"),
    }

    checkDense(record.parts, controlName .. " parts", true)
    local partList = record.parts --[[@as MenuSurface.Part[]|table<integer, unknown>]]
    ---@type MenuSurface.ResolvedPart[]
    local resolvedParts = {}
    ---@type table<string, boolean>
    local partIds = {}
    for partIndex = 1, #partList do
      local part = partList[partIndex]
      assert(type(part) == "table", controlName .. " part " .. partIndex .. " must be a record")
      local partRecord = part --[[@as table<string, unknown>]]
      local partName = controlName .. " part " .. partIndex
      assert(type(partRecord.id) == "string" and partRecord.id ~= "", partName .. " needs a nonempty id")
      local partId = partRecord.id --[[@as string]]
      assert(partIds[partId] ~= true, controlName .. " part " .. partId .. " is duplicated")
      partIds[partId] = true
      partName = controlName .. " part " .. partId
      assert(
        type(partRecord.pass) == "string" and passNames[partRecord.pass] == true,
        partName .. " names an unknown pass"
      )
      assert(
        type(partRecord.kind) == "string" and PART_KINDS[partRecord.kind] == true,
        partName .. " has an unsupported kind"
      )
      local pass = partRecord.pass --[[@as string]]
      local kind = partRecord.kind --[[@as string]]
      ---@type MenuSurface.ResolvedPart
      local resolvedPart = { id = partId, pass = pass, kind = kind }
      if kind == "fill" then
        checkKeys(partRecord, { id = true, pass = true, kind = true, rect = true }, partName)
        resolvedPart.rect = copyRect(partRecord.rect, partName .. " rect")
      elseif kind == "image" then
        checkKeys(partRecord, { id = true, pass = true, kind = true, anchor = true }, partName)
        resolvedPart.anchor = copyAnchor(partRecord.anchor, partName .. " anchor")
      else
        checkKeys(partRecord, { id = true, pass = true, kind = true, box = true }, partName)
        resolvedPart.box = copyTextBox(partRecord.box, partName .. " box")
      end
      resolvedParts[partIndex] = resolvedPart
    end

    resolvedControls[index] = { id = record.id, hitRect = hitRect, neighbors = neighbors, parts = resolvedParts }
  end

  assert(type(bindings) == "table", "menu bindings are required")
  local bindingsRecord = bindings --[[@as table<string, unknown>]]
  checkKeys(bindingsRecord, { controls = true }, "menu bindings")
  assert(type(bindingsRecord.controls) == "table", "menu bindings controls are required")
  local boundControls = bindingsRecord.controls --[[@as table<string, unknown>]]
  for boundId in pairs(boundControls) do
    assert(
      type(boundId) == "string" and controlIds[boundId] == true,
      "menu binding names unknown control " .. tostring(boundId)
    )
  end

  ---@type MenuSurface.Plan
  local plan = { controls = {}, graph = {}, hitOrder = {}, drawOps = {} }
  ---@type table<integer, (MenuSurface.DrawOp|nil)[]>
  local opsByControl = {}

  for controlIndex, control in ipairs(resolvedControls) do
    local binding = boundControls[control.id]
    assert(binding ~= nil, "menu control " .. control.id .. " needs a binding")
    assert(type(binding) == "table", "menu control " .. control.id .. " binding must be a record")
    local bindingRecord = binding --[[@as table<string, unknown>]]
    checkKeys(
      bindingRecord,
      { identity = true, visible = true, touchable = true, focusable = true, parts = true },
      "menu control " .. control.id .. " binding"
    )
    assert(
      type(bindingRecord.identity) == "string" and bindingRecord.identity ~= "",
      "menu control " .. control.id .. " binding needs a nonempty identity"
    )
    assert(
      type(bindingRecord.visible) == "boolean",
      "menu control " .. control.id .. " binding visible flag must be a boolean"
    )
    assert(
      type(bindingRecord.touchable) == "boolean",
      "menu control " .. control.id .. " binding touchable flag must be a boolean"
    )
    assert(
      type(bindingRecord.focusable) == "boolean",
      "menu control " .. control.id .. " binding focusable flag must be a boolean"
    )
    assert(type(bindingRecord.parts) == "table", "menu control " .. control.id .. " binding needs a parts record")
    local visible = bindingRecord.visible --[[@as boolean]]
    local touchable = bindingRecord.touchable --[[@as boolean]]
    local focusable = bindingRecord.focusable --[[@as boolean]]
    if touchable then
      assert(control.hitRect ~= nil, "menu control " .. control.id .. " is touchable without a hitRect")
    end
    if not visible then
      assert(
        not touchable and not focusable,
        "menu control " .. control.id .. " is invisible but still touchable or focusable"
      )
    end

    local boundParts = bindingRecord.parts --[[@as table<string, unknown>]]
    ---@type table<string, boolean>
    local definedPartIds = {}
    for _, part in ipairs(control.parts) do
      definedPartIds[part.id] = true
    end
    for boundPartId in pairs(boundParts) do
      assert(
        type(boundPartId) == "string" and definedPartIds[boundPartId] == true,
        "menu control " .. control.id .. " binding names unknown part " .. tostring(boundPartId)
      )
    end

    ---@type MenuSurface.ResolvedControl
    local resolvedControl = {
      identity = bindingRecord.identity --[[@as string]],
      visible = visible,
      touchable = touchable,
      focusable = focusable,
    }
    if control.hitRect ~= nil then
      resolvedControl.hitRect = {
        x = control.hitRect.x,
        y = control.hitRect.y,
        width = control.hitRect.width,
        height = control.hitRect.height,
      }
    end
    plan.controls[control.id] = resolvedControl

    if visible and touchable then
      plan.hitOrder[#plan.hitOrder + 1] = control.id
    end
    if visible and focusable then
      plan.graph[control.id] = {
        up = copyStringArray(control.neighbors.up),
        down = copyStringArray(control.neighbors.down),
        left = copyStringArray(control.neighbors.left),
        right = copyStringArray(control.neighbors.right),
      }
    end

    ---@type (MenuSurface.DrawOp|nil)[]
    local controlOps = {}
    opsByControl[controlIndex] = controlOps
    if visible then
      for partIndex, part in ipairs(control.parts) do
        controlOps[partIndex] = resolvePartOp(part, boundParts[part.id], control.id)
      end
    end
  end

  if order == "byPass" then
    for _, pass in
      ipairs(passes --[[@as string[]|table<integer, unknown>]])
    do
      for controlIndex, control in ipairs(resolvedControls) do
        for partIndex, part in ipairs(control.parts) do
          if part.pass == pass then
            local op = opsByControl[controlIndex][partIndex]
            if op ~= nil then
              plan.drawOps[#plan.drawOps + 1] = op
            end
          end
        end
      end
    end
  else
    for controlIndex, control in ipairs(resolvedControls) do
      for _, pass in
        ipairs(passes --[[@as string[]|table<integer, unknown>]])
      do
        for partIndex, part in ipairs(control.parts) do
          if part.pass == pass then
            local op = opsByControl[controlIndex][partIndex]
            if op ~= nil then
              plan.drawOps[#plan.drawOps + 1] = op
            end
          end
        end
      end
    end
  end

  return plan
end

---@param plan MenuSurface.Plan
---@param x number
---@param y number
---@return string? the first declared eligible control containing the point
function MenuSurface.hitTest(plan, x, y)
  assert(type(plan) == "table", "menu plan is required")
  assert(type(plan.hitOrder) == "table" and type(plan.controls) == "table", "menu plan is malformed")
  assert(isFinite(x) and isFinite(y), "menu hit point must be finite")
  for _, controlId in ipairs(plan.hitOrder) do
    local control = plan.controls[controlId]
    assert(control ~= nil, "menu plan hit target " .. tostring(controlId) .. " is malformed")
    local hitRect = assert(control.hitRect, "menu plan hit target " .. tostring(controlId) .. " is malformed")
    if LayoutGeometry.containsPoint(hitRect, x, y) then
      return controlId
    end
  end
  return nil
end

---@param plan MenuSurface.Plan
---@param painter MenuSurface.Painter
function MenuSurface.draw(plan, painter)
  assert(type(plan) == "table" and type(plan.drawOps) == "table", "menu plan is required")
  assert(type(painter) == "table", "menu painter is required")
  local painterRecord = painter --[[@as table<string, unknown>]]
  ---@type table<string, boolean>
  local needed = {}
  for _, op in ipairs(plan.drawOps) do
    needed[op.kind] = true
  end
  for kind in pairs(needed) do
    assert(type(painterRecord[kind]) == "function", "menu painter is missing the " .. kind .. " operation")
  end
  for _, op in ipairs(plan.drawOps) do
    if op.kind == "fill" then
      local rect = assert(op.rect, "menu fill operation is malformed")
      local color = assert(op.color, "menu fill operation is malformed")
      local fill = painter.fill
      assert(fill ~= nil, "menu painter is missing the fill operation")
      fill(rect, color)
    elseif op.kind == "image" then
      local visual = assert(op.visual, "menu image operation is malformed")
      local anchor = assert(op.anchor, "menu image operation is malformed")
      local image = painter.image
      assert(image ~= nil, "menu painter is missing the image operation")
      image(visual, anchor)
    elseif op.kind == "text" then
      local value = assert(op.value, "menu text operation is malformed")
      local box = assert(op.box, "menu text operation is malformed")
      local role = assert(op.role, "menu text operation is malformed")
      local text = painter.text
      assert(text ~= nil, "menu painter is missing the text operation")
      text(value, box, role)
    else
      assert(false, "menu operation has unsupported kind " .. tostring(op.kind))
    end
  end
end

return MenuSurface
