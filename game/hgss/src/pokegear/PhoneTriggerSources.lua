-- Source trigger raisers for the retail phone slots. Slots 6-11
-- (Baoba) are raised by their detecting owners: the daily dispatcher
-- raises slot 6 when a Safari area gains encounters, FieldRuntime's
-- minute detection raises slots 7-11 from the live stage var, play
-- time, and pending flags, and visit finish routes deferred aging
-- to slot 6. Slot 12 (Mom's gift) is raised inside the battle
-- settlement itself. No detector stubs remain here.

---@class PhoneTriggerSources
local PhoneTriggerSources = {}

return PhoneTriggerSources
