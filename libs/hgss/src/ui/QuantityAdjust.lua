-- The one HGSS quantity-adjustment arithmetic shared by the Mart and
-- Bag amount pickers: unit steps wrap at the source boundaries, larger
-- steps clamp, and touch steps wrap only at the exact boundary. The
-- caller maps its source input to a signed delta plus `wrapAtBoundary`
-- (keyboard unit steps and every touch step pass true; keyboard tens
-- and hundreds pass false) and owns the value-change cue, pressed art,
-- and any total refresh. Touch visibility of a given control stays
-- with each feature's layout; this policy only decides the value.

---@class QuantityAdjust
local QuantityAdjust = {}

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0
end

-- Computes the next quantity for one signed step.
---@param value integer the current quantity, honestly inside [minimum, maximum]
---@param minimum integer
---@param maximum integer
---@param delta integer the signed step (nonzero)
---@param wrapAtBoundary boolean true to wrap at the exact boundary, false to clamp
---@return integer nextValue
function QuantityAdjust.next(value, minimum, maximum, delta, wrapAtBoundary)
  assert(isInteger(value), "quantity adjustment needs an integer value")
  assert(isInteger(minimum), "quantity adjustment needs an integer minimum")
  assert(isInteger(maximum), "quantity adjustment needs an integer maximum")
  assert(isInteger(delta) and delta ~= 0, "quantity adjustment needs a nonzero integer delta")
  assert(type(wrapAtBoundary) == "boolean", "quantity adjustment names its boundary policy")
  assert(minimum <= maximum, "quantity adjustment minimum cannot exceed its maximum")
  assert(value >= minimum and value <= maximum, "quantity adjustment value stays inside its bounds")
  if delta > 0 then
    if wrapAtBoundary and value == maximum then
      return minimum
    end
    return math.min(maximum, value + delta)
  end
  if wrapAtBoundary and value == minimum then
    return maximum
  end
  return math.max(minimum, value + delta)
end

-- The source direction-to-delta mapping shared by the Mart and Bag
-- keyboard quantity pickers (up/right resolve through the caller's
-- priority order before this point; this is one direction only).
---@param direction string
---@return integer delta
function QuantityAdjust.directionDelta(direction)
  assert(
    direction == "up" or direction == "down" or direction == "left" or direction == "right",
    "quantity adjustment names a direction"
  )
  if direction == "up" then
    return 1
  elseif direction == "down" then
    return -1
  elseif direction == "left" then
    return -10
  end
  return 10
end

return QuantityAdjust
