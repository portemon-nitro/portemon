-- Pure Main Menu interaction state for global actions, save lanes, and modals.

local FocusGraph = require("libs.ui.src.FocusGraph")

---@class MainMenuGlobalFocus
---@field region "global"
---@field actionId string
---@class MainMenuSaveFocus
---@field region "saves"
---@field saveId string
---@field lane "body"|"overflow"
---@alias MainMenuFocus MainMenuGlobalFocus|MainMenuSaveFocus

---@class MainMenuController
---@field globalActions table[]
---@field saves table[]
---@field focus MainMenuFocus
---@field popup table<string, string>?
---@field confirmation table<string, string>?
---@field rememberedSaveId string?
---@field rememberedLane "body"|"overflow"?
local MainMenuController = {}
MainMenuController.__index = MainMenuController

local function copy(value)
  if value == nil then
    return nil
  end
  local result = {}
  for key, entry in pairs(value) do
    result[key] = entry
  end
  return result
end

local function indexOf(items, id)
  for index, item in ipairs(items) do
    if item.id == id or item.saveId == id then
      return index
    end
  end
  return nil
end

local function itemAt(items, id)
  local index = indexOf(items, id)
  return index and items[index] or nil
end

local function canDelete(item)
  return item ~= nil and item.canDelete == true and item.saveId ~= nil
end

local function canEdit(item)
  return item ~= nil and item.canEdit == true and item.saveId ~= nil
end

local function focusForSave(saveId, lane)
  assert(lane == "body" or lane == "overflow", "unknown Main Menu save lane")
  return { region = "saves", saveId = saveId, lane = lane }
end

local function firstSave(saves)
  local save = saves[1]
  return save and focusForSave(save.saveId or save.id, "body") or { region = "global", actionId = "new-game" }
end

---@param globalActions table[]
---@param saves table[]
---@return MainMenuController
function MainMenuController.new(globalActions, saves)
  assert(type(globalActions) == "table" and #globalActions > 0, "the Main Menu needs a global action")
  assert(type(saves) == "table", "Main Menu saves must be an array")
  local self = setmetatable({ globalActions = globalActions, saves = saves }, MainMenuController)
  self.focus = firstSave(saves)
  self.rememberedSaveId = self.focus.region == "saves" and self.focus.saveId or nil
  self.rememberedLane = self.focus.region == "saves" and self.focus.lane or nil
  self.popup = nil
  self.confirmation = nil
  return self
end

function MainMenuController:snapshot()
  return { focus = copy(self.focus), popup = copy(self.popup), confirmation = copy(self.confirmation) }
end

function MainMenuController:focusedId()
  return self.focus.region == "global" and self.focus.actionId or self.focus.saveId
end

function MainMenuController:focusedItem()
  if self.focus.region == "global" then
    return assert(itemAt(self.globalActions, self.focus.actionId))
  end
  return assert(itemAt(self.saves, self.focus.saveId))
end

function MainMenuController:focusSave(saveId, lane)
  assert(itemAt(self.saves, saveId), "cannot focus an unknown Main Menu save")
  self.focus = focusForSave(saveId, lane)
  self.rememberedSaveId = saveId
  self.rememberedLane = lane
  self.popup = nil
  self.confirmation = nil
end

function MainMenuController:focusGlobal(actionId)
  assert(itemAt(self.globalActions, actionId), "cannot focus an unknown Main Menu action")
  self.focus = { region = "global", actionId = actionId }
  self.popup = nil
  self.confirmation = nil
end

---@param globalActions table[]
---@param saves table[]
function MainMenuController:setCatalog(globalActions, saves)
  assert(type(globalActions) == "table" and #globalActions > 0, "the Main Menu needs a global action")
  assert(type(saves) == "table", "Main Menu saves must be an array")
  local oldFocus = self.focus
  local hadSaves = #self.saves > 0
  local oldSaveIndex = oldFocus.region == "saves" and indexOf(self.saves, oldFocus.saveId) or nil
  self.globalActions, self.saves = globalActions, saves
  self.popup, self.confirmation = nil, nil

  if oldFocus.region == "global" and not hadSaves and #saves > 0 then
    self.focus = firstSave(saves)
  elseif oldFocus.region == "global" and itemAt(globalActions, oldFocus.actionId) then
    self.focus = { region = "global", actionId = oldFocus.actionId }
  elseif oldFocus.region == "saves" and itemAt(saves, oldFocus.saveId) then
    local kept = assert(itemAt(saves, oldFocus.saveId))
    local lane = oldFocus.lane
    if lane == "overflow" and not canDelete(kept) then
      lane = "body"
    end
    self.focus = focusForSave(oldFocus.saveId, lane)
  elseif #saves > 0 then
    local replacementIndex = math.min(oldSaveIndex or 1, #saves)
    local replacement = assert(saves[replacementIndex])
    local lane = oldFocus.region == "saves" and oldFocus.lane or "body"
    if lane == "overflow" and not canDelete(replacement) then
      lane = "body"
    end
    self.focus = focusForSave(replacement.saveId or replacement.id, lane)
  else
    self.focus = { region = "global", actionId = assert(globalActions[1]).id }
  end
  local remembered = self.rememberedSaveId and itemAt(saves, self.rememberedSaveId) or nil
  if remembered then
    self.rememberedSaveId = remembered.saveId or remembered.id
    if self.rememberedLane == "overflow" and not canDelete(remembered) then
      self.rememberedLane = "body"
    end
  elseif self.focus.region == "saves" then
    self.rememberedSaveId = self.focus.saveId
    self.rememberedLane = self.focus.lane
  elseif #saves > 0 then
    local first = assert(saves[1])
    self.rememberedSaveId = first.saveId or first.id
    self.rememberedLane = "body"
  else
    self.rememberedSaveId = nil
    self.rememberedLane = nil
  end
end

local function globalNode(index)
  return "global:" .. index
end

local function bodyNode(index)
  return "save:" .. index .. ":body"
end

local function overflowNode(index)
  return "save:" .. index .. ":overflow"
end

-- Builds an ephemeral ordered-candidate graph over the current catalog. Node
-- ids are save-index based so arbitrary save ids never need string parsing;
-- callers translate the resolved node back to the public focus structs.
---@class MainMenuFocusTargetGlobal
---@field kind "global"
---@field actionId string
---@class MainMenuFocusTargetSave
---@field kind "save"
---@field index integer
---@field lane "body"|"overflow"
---@alias MainMenuFocusTarget MainMenuFocusTargetGlobal|MainMenuFocusTargetSave

---@param globalActions table[]
---@param saves table[]
---@param rememberedSaveId string?
---@param rememberedLane ("body"|"overflow")?
---@return table<string, table<string, string[]>> graph, table<string, MainMenuFocusTarget> targets
local function buildFocusGraph(globalActions, saves, rememberedSaveId, rememberedLane)
  local graph = {}
  local targets = {}
  for index, action in ipairs(globalActions) do
    local node = globalNode(index)
    graph[node] = { up = {}, down = {}, left = {}, right = {} }
    targets[node] = { kind = "global", actionId = action.id }
  end
  local newGameIndex = assert(indexOf(globalActions, "new-game"), "the Main Menu needs its New Game action")
  local firstGlobal = globalNode(newGameIndex)
  local returnIndex = indexOf(globalActions, "game-selection")
  local returnNode = returnIndex ~= nil and globalNode(returnIndex) or nil
  local walkerIndex = indexOf(globalActions, "pokewalker")
  if walkerIndex ~= nil then
    -- The companion entry sits between game selection and New Game in
    -- both the layout and the focus chain, so left/right walks the
    -- footer in visual order while New Game keeps its save routes.
    local walkerNode = globalNode(walkerIndex)
    graph[firstGlobal].left = { walkerNode }
    graph[walkerNode] = {
      up = {},
      down = {},
      left = returnNode ~= nil and { returnNode } or {},
      right = { firstGlobal },
    }
    if returnNode ~= nil then
      graph[returnNode].right = { walkerNode }
    end
  elseif returnNode ~= nil then
    graph[firstGlobal].left = { returnNode }
    graph[returnNode].right = { firstGlobal }
  end
  local count = #saves
  if count == 0 then
    return graph, targets
  end
  graph[firstGlobal].up = { bodyNode(count) }
  graph[firstGlobal].down = { bodyNode(1) }
  if walkerIndex ~= nil then
    local walkerNode = globalNode(walkerIndex)
    graph[walkerNode].up = { bodyNode(count) }
    graph[walkerNode].down = { bodyNode(1) }
  end
  local rememberedIndex = rememberedSaveId and indexOf(saves, rememberedSaveId) or nil
  if rememberedIndex ~= nil then
    local remembered = assert(saves[rememberedIndex])
    if rememberedLane == "overflow" and canDelete(remembered) then
      graph[firstGlobal].right = { overflowNode(rememberedIndex), bodyNode(1) }
    else
      graph[firstGlobal].right = { bodyNode(rememberedIndex), bodyNode(1) }
    end
  else
    graph[firstGlobal].right = { bodyNode(1) }
  end
  for index, item in ipairs(saves) do
    local body = bodyNode(index)
    local overflow = overflowNode(index)
    local hasOverflow = canDelete(item)
    graph[body] = {
      up = { index == 1 and firstGlobal or bodyNode(index - 1) },
      down = { index == count and firstGlobal or bodyNode(index + 1) },
      left = { firstGlobal },
      right = hasOverflow and { overflow } or {},
    }
    targets[body] = { kind = "save", index = index, lane = "body" }
    if hasOverflow then
      local upCandidates
      if index == 1 then
        upCandidates = { firstGlobal }
      elseif canDelete(saves[index - 1]) then
        upCandidates = { overflowNode(index - 1), bodyNode(index - 1) }
      else
        upCandidates = { bodyNode(index - 1) }
      end
      local downCandidates
      if index == count then
        downCandidates = { firstGlobal }
      elseif canDelete(saves[index + 1]) then
        downCandidates = { overflowNode(index + 1), bodyNode(index + 1) }
      else
        downCandidates = { bodyNode(index + 1) }
      end
      graph[overflow] = { up = upCandidates, down = downCandidates, left = { body }, right = {} }
      targets[overflow] = { kind = "save", index = index, lane = "overflow" }
    end
  end
  return graph, targets
end

function MainMenuController:move(direction)
  assert(direction == "up" or direction == "down" or direction == "left" or direction == "right")
  if self.confirmation then
    if direction == "left" or direction == "right" then
      self.confirmation.focusedAction = self.confirmation.focusedAction == "cancel" and "delete" or "cancel"
    end
    return
  end
  if self.popup then
    if direction == "up" or direction == "down" then
      local item = itemAt(self.saves, self.popup.saveId)
      if canEdit(item) and canDelete(item) then
        self.popup.focusedAction = self.popup.focusedAction == "edit" and "delete" or "edit"
      end
    end
    return
  end
  local graph, targets = buildFocusGraph(self.globalActions, self.saves, self.rememberedSaveId, self.rememberedLane)
  local current
  if self.focus.region == "global" then
    current = globalNode(assert(indexOf(self.globalActions, self.focus.actionId)))
  else
    local index = assert(indexOf(self.saves, self.focus.saveId), "Main Menu focus references an unknown save")
    if self.focus.lane == "overflow" and graph[overflowNode(index)] ~= nil then
      current = overflowNode(index)
    else
      current = bodyNode(index)
    end
  end
  local resolved = FocusGraph.move(graph, current, direction)
  local target = assert(targets[resolved], "the focus resolver returned an unknown node")
  if target.kind == "global" then
    self:focusGlobal(target.actionId)
  else
    local item = assert(self.saves[target.index], "the focus resolver returned an unknown save")
    self:focusSave(item.saveId or item.id, target.lane)
  end
end

function MainMenuController:focusConfirmation(action)
  assert(action == "cancel" or action == "delete", "unknown Main Menu confirmation action")
  if not self.confirmation then
    return false
  end
  self.confirmation.focusedAction = action
  return true
end

function MainMenuController:openOverflow(saveId)
  local item = itemAt(self.saves, saveId)
  if not canEdit(item) and not canDelete(item) then
    return false
  end
  self:focusSave(saveId, "overflow")
  self.popup = { saveId = saveId, focusedAction = canEdit(item) and "edit" or "delete" }
  return true
end

function MainMenuController:focusPopupAction(action)
  assert(action == "edit" or action == "delete", "unknown Main Menu popup action")
  if not self.popup then
    return false
  end
  local item = itemAt(self.saves, self.popup.saveId)
  if action == "edit" and not canEdit(item) then
    return false
  end
  if action == "delete" and not canDelete(item) then
    return false
  end
  self.popup.focusedAction = action
  return true
end

function MainMenuController:closePopup()
  if self.popup then
    local saveId = self.popup.saveId
    self.popup = nil
    self.confirmation = nil
    if itemAt(self.saves, saveId) then
      self.focus = focusForSave(saveId, "overflow")
    end
  end
end

function MainMenuController:requestDelete()
  if self.focus.region == "saves" then
    return self:openOverflow(self.focus.saveId)
  end
  return false
end

function MainMenuController:activate()
  if self.confirmation then
    if self.confirmation.focusedAction == "delete" then
      local saveId = self.confirmation.saveId
      self.confirmation, self.popup = nil, nil
      return { kind = "delete", saveId = saveId }
    end
    self.confirmation = nil
    return nil
  end
  if self.popup then
    local saveId = self.popup.saveId
    local action = self.popup.focusedAction
    if action == "edit" and canEdit(itemAt(self.saves, saveId)) then
      self.popup = nil
      return { kind = "edit", saveId = saveId }
    end
    assert(action == "delete" and canDelete(itemAt(self.saves, saveId)), "popup action is unavailable")
    self.confirmation = { saveId = saveId, focusedAction = "cancel" }
    return nil
  end
  if self.focus.region == "global" then
    local action = assert(self:focusedItem(), "global focus names a known action")
    assert(
      action.kind == "new_game" or action.kind == "game_selection" or action.kind == "pokewalker",
      "unknown Main Menu global action"
    )
    return { kind = action.kind }
  end
  if self.focus.lane == "overflow" then
    if canDelete(self:focusedItem()) then
      local item = self:focusedItem()
      self.popup = { saveId = self.focus.saveId, focusedAction = canEdit(item) and "edit" or "delete" }
      return nil
    end
    self.focus = focusForSave(self.focus.saveId, "body")
    return { kind = "continue", saveId = self.focus.saveId }
  end
  return { kind = "continue", saveId = self.focus.saveId }
end

function MainMenuController:back()
  if self.confirmation then
    self.confirmation = nil
    return true
  end
  if self.popup then
    self:closePopup()
    return true
  end
  return false
end

return MainMenuController
