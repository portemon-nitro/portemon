-- Major status admission preserves the native source distinction.

local Assert = require("tests.support.Assert")
local StatusAdmission = require("libs.battle.src.gen4.behaviors.moves.StatusAdmission")

local T = { tests = {} }

local function facts(overrides)
  local result = {
    combatant = 1,
    ability = nil,
    types = { "normal" },
    status = "paralysis",
    source = "move",
    weather = "none",
    safeguard = false,
    moldBreaker = false,
    uproar = false,
  }
  for key, value in pairs(overrides) do
    result[key] = value
  end
  return result
end

function T.tests.safeguard_only_blocks_move_caused_status()
  Assert.isTrue(StatusAdmission.isBlocked(facts({ safeguard = true })), "Safeguard rejects move status")
  Assert.isFalse(
    StatusAdmission.isBlocked(facts({ source = "ability", safeguard = true })),
    "Safeguard does not reject ability status"
  )
end

function T.tests.status_wards_receive_effective_weather_and_poison_family()
  Assert.isTrue(
    StatusAdmission.isBlocked(facts({ status = "burn", ability = "LEAF_GUARD", weather = "sun" })),
    "Leaf Guard rejects status in sun"
  )
  Assert.isFalse(
    StatusAdmission.isBlocked(facts({ status = "burn", ability = "LEAF_GUARD", weather = "none" })),
    "suppressed sun does not activate Leaf Guard"
  )
  Assert.isTrue(
    StatusAdmission.isBlocked(facts({ status = "toxic", ability = "IMMUNITY" })),
    "bad poison checks the ordinary poison ward"
  )
end

function T.tests.ability_source_does_not_inherit_mold_breaker_or_type_immunity()
  Assert.isTrue(
    StatusAdmission.isBlocked(
      facts({ status = "paralysis", ability = "LIMBER", source = "ability", moldBreaker = true })
    ),
    "Mold Breaker does not suppress the recipient's ward for an ability source"
  )
  Assert.isTrue(
    StatusAdmission.isBlocked(facts({ status = "poison", types = { "steel" }, source = "ability" })),
    "ability status still respects type immunity"
  )
end

function T.tests.sun_blocks_freeze_and_uproar_blocks_sleep_except_for_soundproof()
  Assert.isTrue(
    StatusAdmission.isBlocked(facts({ status = "freeze", weather = "sun" })),
    "active sunlight blocks freeze independently of type and ability"
  )
  Assert.isFalse(
    StatusAdmission.isBlocked(facts({ status = "freeze", weather = "none" })),
    "suppressed sunlight does not block freeze"
  )
  Assert.isTrue(StatusAdmission.isBlocked(facts({ status = "sleep", uproar = true })), "Uproar prevents sleep")
  Assert.isFalse(
    StatusAdmission.isBlocked(facts({ status = "sleep", uproar = true, ability = "SOUNDPROOF" })),
    "Soundproof bypasses Uproar's sleep prevention"
  )
end

return T
