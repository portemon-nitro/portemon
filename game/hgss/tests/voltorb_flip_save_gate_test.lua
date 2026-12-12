-- Save exclusion for the script-owned card game: while the host owns
-- a live child, capture refuses with its own reason before any other
-- stability owner runs, so no checkpoint can describe a transient
-- board; in the interval after the child closes but before the
-- invoking script's restore resumes, authoritative overworld
-- presence refuses instead; once the world is present the ordinary
-- stability gate decides.

local Assert = require("tests.support.Assert")
local FieldSaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")

local T = {
  metadata = {
    tags = { "voltorb-flip" },
  },
  tests = {},
}

---@param active boolean
---@param present boolean?
---@return table runtime
local function runtimeWithHost(active, present)
  return {
    voltorbFlipScriptHost = {
      isActive = function()
        return active
      end,
    },
    overworld = {
      isStableForSave = function()
        return present ~= false
      end,
    },
    battleCoordinator = {
      activeBattle = function()
        return nil
      end,
      hasLaunch = function()
        return false
      end,
    },
  }
end

function T.tests.active_card_game_defers_capture_with_its_own_reason()
  local coordinator = FieldSaveCoordinator.new(runtimeWithHost(true))
  local snapshot, reason = coordinator:capture(false)
  Assert.isNil(snapshot, "no save is captured under the modal card game")
  Assert.equal(reason, "Save deferred: a card game is active", "the refusal names the card game owner")
end

function T.tests.absent_overworld_defers_capture_after_the_child_closes()
  local coordinator = FieldSaveCoordinator.new(runtimeWithHost(false, false))
  local snapshot, reason = coordinator:capture(false)
  Assert.isNil(snapshot, "no save describes an absent overworld")
  Assert.equal(reason, "Save deferred: the overworld is not present", "the refusal names world presence")
end

function T.tests.inactive_card_game_leaves_the_ordinary_gate_in_charge()
  local coordinator = FieldSaveCoordinator.new(runtimeWithHost(false))
  local snapshot, reason = coordinator:capture(false)
  Assert.isNil(snapshot, "an unstable field still captures nothing")
  Assert.equal(
    reason,
    "Save deferred: movement, transition, map entry, or modal state is active",
    "without a live child the card game gate no longer decides"
  )
end

return T
