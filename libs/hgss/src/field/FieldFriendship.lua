-- The overworld walking-friendship step rule: a 0..127 counter that fires
-- every 128th committed step (tmp/pokeheartgold
-- src/field/field_control.c FieldSystem_UpdateFriendship). Pure domain
-- module: no love dependency.

---@class FieldFriendship
---@field private _steps integer walking steps since the last friendship tick, 0..127
local FieldFriendship = {}
FieldFriendship.__index = FieldFriendship

FieldFriendship.PERIOD = 128

---@return FieldFriendship
function FieldFriendship.new()
  return setmetatable({ _steps = 0 }, FieldFriendship)
end

---@param record unknown persisted { steps } record or nil for a fresh counter
---@return FieldFriendship
function FieldFriendship.restore(record)
  if record == nil then
    return FieldFriendship.new()
  end
  assert(type(record) == "table", "friendship counter restore requires a record")
  local steps = record.steps
  assert(
    type(steps) == "number" and steps % 1 == 0 and steps >= 0 and steps < FieldFriendship.PERIOD,
    "friendship counter restore requires steps in 0..127"
  )
  return setmetatable({ _steps = steps }, FieldFriendship)
end

---@return integer steps since the last friendship tick, 0..127
function FieldFriendship:steps()
  return self._steps
end

-- Notes one committed walking step: the counter advances mod 128 like the
-- native friendship step counter, firing exactly when it wraps.
---@return boolean true on the 128th step, when the friendship tick runs
function FieldFriendship:noteStep()
  self._steps = (self._steps + 1) % FieldFriendship.PERIOD
  return self._steps == 0
end

---@return { steps: integer } detached persistable counter
function FieldFriendship:capture()
  return { steps = self._steps }
end

return FieldFriendship
