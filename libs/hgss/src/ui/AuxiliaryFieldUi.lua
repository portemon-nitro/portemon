-- Logical auxiliary field UI visibility. It keeps script-visible transitions
-- deterministic even on platforms that have no auxiliary HUD to render.
--
-- The saved return target mirrors the retail saved bottom-screen app
-- (FieldSystem.savedBottomScreenAppId): hiding names the choice-menu
-- return, showing names the touchscreen menu, and an explicit saved
-- target (ScrCmd_SetSavedBottomScreenApp) overrides it without touching
-- current visibility. Restoring the overworld recreates the bottom
-- screen from the saved target. The target is runtime-only state: a
-- restored owner starts from the touchscreen-menu boot default.

---@class AuxiliaryFieldUi
---@field private _requested "shown"|"hidden"
---@field private _state "shown"|"showing"|"hidden"|"hiding"
---@field private _saved "shown"|"hidden"
local AuxiliaryFieldUi = {}
AuxiliaryFieldUi.__index = AuxiliaryFieldUi
local Errors = require("libs.errors.src.Errors")
local FieldErrors = require("libs.hgss.src.field.FieldErrors")

local function validateRecord(record)
  if type(record) ~= "table" then
    Errors.raise(FieldErrors.AUXILIARY_UI_INVALID, "auxiliary UI state must be a table", {})
  end
  for key in pairs(record) do
    if key ~= "requested" and key ~= "state" then
      Errors.raise(FieldErrors.AUXILIARY_UI_INVALID, "auxiliary UI state contains an unknown field", { field = key })
    end
  end
  if record.requested ~= "shown" and record.requested ~= "hidden" then
    Errors.raise(FieldErrors.AUXILIARY_UI_INVALID, "auxiliary UI request is invalid", {})
  end
  if
    record.state ~= "shown"
    and record.state ~= "showing"
    and record.state ~= "hidden"
    and record.state ~= "hiding"
  then
    Errors.raise(FieldErrors.AUXILIARY_UI_INVALID, "auxiliary UI state is invalid", {})
  end
  if (record.requested == "shown") ~= (record.state == "shown" or record.state == "showing") then
    Errors.raise(FieldErrors.AUXILIARY_UI_INVALID, "auxiliary UI request and state disagree", {})
  end
  return { requested = record.requested, state = record.state }
end

---@param record unknown
---@return table<string, unknown>|nil, Errors.Error?
function AuxiliaryFieldUi.validate(record)
  local ok, result = pcall(validateRecord, record)
  if ok then
    return result
  end
  if Errors.is(result) then
    return nil, result --[[@as Errors.Error]]
  end
  error(result)
end

---@return AuxiliaryFieldUi
function AuxiliaryFieldUi.new()
  return setmetatable({
    _requested = "shown",
    _state = "shown",
    _saved = "shown",
  }, AuxiliaryFieldUi)
end

---@return { requested: "shown"|"hidden", state: "shown"|"showing"|"hidden"|"hiding" }
function AuxiliaryFieldUi:capture()
  return self:status()
end

---@param record table<string, unknown> the current owner snapshot routed by persistence
---@return AuxiliaryFieldUi
function AuxiliaryFieldUi.restore(record)
  return setmetatable({ _requested = record.requested, _state = record.state, _saved = "shown" }, AuxiliaryFieldUi)
end

---@return { requested: "shown"|"hidden", state: "shown"|"showing"|"hidden"|"hiding" }
function AuxiliaryFieldUi:status()
  return { requested = self._requested, state = self._state }
end

-- Requests visibility. Hiding an already-hidden UI completes immediately
-- and names no new saved target (ScrCmd_TouchscreenMenuHide returns at once
-- when the choice menu is already the current app); showing deliberately
-- creates a transition even from the shown state, which preserves HGSS
-- opcode 747's asynchronous script boundary. Every other request also
-- names the saved return target, like the retail hide/show commands.
---@param visible boolean
---@return boolean pending
function AuxiliaryFieldUi:requestVisible(visible)
  assert(type(visible) == "boolean", "auxiliary UI visibility must be boolean")
  if not visible and self._state == "hidden" then
    self._requested = "hidden"
    return false
  end
  self._saved = visible and "shown" or "hidden"
  self._requested = visible and "shown" or "hidden"
  self._state = visible and "showing" or "hiding"
  return true
end

-- Names the bottom-screen app the next overworld restore returns to,
-- without changing current visibility (ScrCmd_SetSavedBottomScreenApp).
---@param visible boolean
function AuxiliaryFieldUi:setSavedVisible(visible)
  assert(type(visible) == "boolean", "auxiliary UI saved visibility must be boolean")
  self._saved = visible and "shown" or "hidden"
end

-- Returns the bottom screen to its saved app, as recreating the field
-- bottom-screen manager does on overworld restore. A saved target that
-- already matches the request starts no transition.
function AuxiliaryFieldUi:applySavedVisibility()
  if self._saved ~= self._requested then
    self:requestVisible(self._saved == "shown")
  end
end

-- Advances one fixed visibility transition. A presentation adapter may mirror
-- this state later; no renderer is required for the logical transition.
function AuxiliaryFieldUi:advance()
  if self._state == "showing" then
    self._state = "shown"
  elseif self._state == "hiding" then
    self._state = "hidden"
  end
end

return AuxiliaryFieldUi
