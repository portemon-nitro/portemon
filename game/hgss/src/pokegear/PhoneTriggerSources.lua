-- Source trigger raisers behind the retail trigger slots whose
-- detectors are still missing (the Bike Shop's slot 2 is raised by
-- FieldRuntime): each names the field-side detector that must raise the
-- flag and fails loudly until that detector exists. The flag mechanics
-- (state.setTrigger) already exist; these are the missing call sites.
-- When a detector is implemented, its function gains its parameters,
-- performs the detection, and raises its flag instead of failing; the
-- function then moves to its detecting owner. Already raised by their
-- detectors: Elm's hatched-egg call (slot 0, the Day Care hatch), Elm's
-- Pokerus call (slot 1, its field script), and the Day-Care egg call
-- (slot 5, the Day Care step check).

local Errors = require("libs.errors.src.Errors")
local ScriptErrors = require("libs.script.src.errors")

---@class PhoneTriggerSources
local PhoneTriggerSources = {}

---@param slot integer retail trigger slot
---@param domain string missing detector owner
---@param condition string source condition that raises the flag
local function missingDetector(slot, domain, condition)
  local failure = Errors.new(
    ScriptErrors.FEATURE_UNAVAILABLE,
    "phone trigger source needs its missing detector: " .. condition .. " (slot " .. slot .. ")",
    { slot = slot, condition = condition }
  )
  error({ code = failure.code, message = failure.message, context = failure.context, domain = domain })
end

-- A full Bill PC raises slot 3 (Bill 93, FieldSystem_TryTriggerBillPCFullCall)
-- after wild/scripted battles, the PC, received Pokemon, and the Bug Contest.
function PhoneTriggerSources.billPcFull()
  missingDetector(3, "pc", "a full Bill PC")
end

-- Oak dex progress raises slot 4 (Oak dynamic,
-- FieldSystem_TryTriggerOakDexProgressCall) after the same battles.
function PhoneTriggerSources.oakDexProgress()
  missingDetector(4, "dex", "an Oak dex progress milestone")
end

-- A Safari area gaining encounters on a day change raises slot 6 (Baoba
-- dynamic, SaveData_SafariZone_CheckAreasWithUpdatedEncounters).
function PhoneTriggerSources.baobaNewPokemon()
  missingDetector(6, "safari", "a Safari area gaining encounters")
end

-- The remaining Baoba slots come from GearPhoneRingManager_CheckSafariCalls
-- on every elapsed-minute report: the next test raises slot 7 (Baoba 142).
function PhoneTriggerSources.baobaNextTest()
  missingDetector(7, "safari", "the next Baoba safari test")
end

-- The object arrangement raises slot 8 (Baoba 143).
function PhoneTriggerSources.baobaArrangement()
  missingDetector(8, "safari", "the Baoba object arrangement")
end

-- More safari objects raise slot 9 (Baoba 144).
function PhoneTriggerSources.baobaMoreObjects()
  missingDetector(9, "safari", "more Baoba safari objects")
end

-- Even more safari objects raise slot 10 (Baoba 145).
function PhoneTriggerSources.baobaEvenMoreObjects()
  missingDetector(10, "safari", "even more Baoba safari objects")
end

-- Safari memory loss raises slot 11 (Baoba 146).
function PhoneTriggerSources.baobaMemoryLoss()
  missingDetector(11, "safari", "Baoba safari memory loss")
end

-- The Mom gift purchase raises slot 12 (Mom 27) in the battle settlement
-- itself (PhoneRewards stages the durable flag and the field accept hurries
-- the transient line), so there is no separate field detector to add. This
-- stub only preserves the slot inventory shape for the still-missing raisers
-- below; it must never run on the Mom path.
function PhoneTriggerSources.momGift()
  missingDetector(12, "mom", "the Mom gift purchase")
end

return PhoneTriggerSources
