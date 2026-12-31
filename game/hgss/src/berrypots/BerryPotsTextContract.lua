-- The feature-local Berry Pots text contract: the one authoritative
-- grouping of message roles into prepared buckets (plain status
-- roles, Font4 row/close labels, and dynamic substitution combos)
-- and the one combo-key rule builders share. BerryPotsScreenState
-- computes the standing message key from here and
-- BerryPotsPresentationResources builds its prepared line specs from
-- the same lists, so neither side restates the key format or the
-- role groups. Dynamic keys are built only through
-- PreparedMenuText.key.

local PreparedMenuText = require("libs.hgss.src.ui.PreparedMenuText")

---@class BerryPotsTextContract
local BerryPotsTextContract = {}

BerryPotsTextContract.STATUS_BUCKET = "roles"
BerryPotsTextContract.ROW_BUCKET = "rows"
BerryPotsTextContract.COMBO_BUCKET = "combos"

-- Plain status roles print through the wide window (idle through
-- the narrow one) with no substitution slots.
BerryPotsTextContract.PLAIN_STATUS_ROLES = {
  "idle",
  "noBerries",
  "noFertilizer",
  "wateringHelp",
  "watered",
  "softSoil",
}

-- Context row labels (plus the close label under CLOSE_ROLE) print
-- centered in Font4.
BerryPotsTextContract.ROW_ROLES = { "exit", "water", "plant", "fertilize", "take" }
BerryPotsTextContract.CLOSE_ROLE = "close"

-- Substitution combos keyed by the berry alone (name in slot 0), by
-- berry and yield (name in slot 0, quantity in slot 1), and by the
-- mulch alone (name in slot 2, matching the source field slot).
BerryPotsTextContract.BERRY_NAME_ROLES = {
  "planted",
  "sprouted",
  "growing",
  "bloom",
  "berryPlanted",
  "putAway",
  "bagFull",
}
BerryPotsTextContract.BERRY_YIELD_ROLES = { "hasBerries", "picked" }
BerryPotsTextContract.MULCH_ROLES = { "mulchLaid", "mulchScattered" }

---@param roles string[]
---@return table<string, boolean>
local function roleSet(roles)
  local set = {}
  for _, role in ipairs(roles) do
    set[role] = true
  end
  return set
end

local berryNameRoles = roleSet(BerryPotsTextContract.BERRY_NAME_ROLES)
local berryYieldRoles = roleSet(BerryPotsTextContract.BERRY_YIELD_ROLES)
local mulchRoles = roleSet(BerryPotsTextContract.MULCH_ROLES)

-- The prepared-message combo key for a substitution role over one
-- pot-shaped record (berryKey, yield, mulchKey), or nil for plain
-- roles. Both the screen's standing message and the preparation
-- lease's combo specs read their key here.
---@param role string
---@param fields table<string, unknown> pot-shaped record carrying berryKey, yield, and mulchKey
---@return string? key
function BerryPotsTextContract.comboKeyFor(role, fields)
  assert(type(fields) == "table", "berry pots combo keys read a pot record")
  if berryYieldRoles[role] == true then
    return PreparedMenuText.key(role, fields.berryKey, fields.yield)
  elseif mulchRoles[role] == true then
    return PreparedMenuText.key(role, fields.mulchKey)
  elseif berryNameRoles[role] == true then
    return PreparedMenuText.key(role, fields.berryKey)
  end
  return nil
end

return BerryPotsTextContract
