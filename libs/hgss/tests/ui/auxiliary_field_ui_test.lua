-- Logical auxiliary field UI tests pin the distinct HGSS hide/show timing
-- rules without requiring a rendered auxiliary display.

local Assert = require("tests.support.Assert")
local AuxiliaryFieldUi = require("libs.hgss.src.ui.AuxiliaryFieldUi")
local Errors = require("libs.errors.src.Errors")
local AuxiliaryUiTask = require("libs.hgss.src.script.tasks.AuxiliaryUiTask")

local T = {}

function T.hide_already_hidden_completes_immediately()
  local ui = AuxiliaryFieldUi.new()
  Assert.isTrue(ui:requestVisible(false))
  ui:advance()

  Assert.isFalse(ui:requestVisible(false))
  Assert.deepEqual(ui:status(), { requested = "hidden", state = "hidden" })
end

function T.hide_waits_for_the_next_fixed_transition()
  local ui = AuxiliaryFieldUi.new()

  Assert.isTrue(ui:requestVisible(false))
  Assert.deepEqual(ui:status(), { requested = "hidden", state = "hiding" })
  ui:advance()
  Assert.deepEqual(ui:status(), { requested = "hidden", state = "hidden" })
end

function T.show_is_asynchronous_even_when_already_shown()
  local ui = AuxiliaryFieldUi.new()

  Assert.isTrue(ui:requestVisible(true))
  Assert.deepEqual(ui:status(), { requested = "shown", state = "showing" })
  ui:advance()
  Assert.deepEqual(ui:status(), { requested = "shown", state = "shown" })
end

function T.restored_wait_reissues_its_visibility_request()
  local ui = AuxiliaryFieldUi.new()

  local result = AuxiliaryUiTask.poll({ visible = false }, { services = { auxiliaryUi = ui } })

  Assert.isFalse(result.complete)
  Assert.deepEqual(ui:status(), { requested = "hidden", state = "hiding" })
end

function T.capture_and_restore_preserve_an_in_flight_transition()
  local ui = AuxiliaryFieldUi.new()
  ui:requestVisible(false)

  local restored = AuxiliaryFieldUi.restore(ui:capture())

  Assert.deepEqual(restored:status(), { requested = "hidden", state = "hiding" })
end

function T.validate_accepts_valid_directions_and_rejects_contradictions()
  local valid = {
    { requested = "shown", state = "shown" },
    { requested = "shown", state = "showing" },
    { requested = "hidden", state = "hidden" },
    { requested = "hidden", state = "hiding" },
  }
  for _, record in ipairs(valid) do
    Assert.notNil(AuxiliaryFieldUi.validate(record))
  end
  local invalid, err = AuxiliaryFieldUi.validate({ requested = "hidden", state = "showing" })
  Assert.isNil(invalid)
  Assert.isTrue(Errors.is(err))
end

function T.trusted_restore_reproduces_visibility_without_revalidation()
  local ui = AuxiliaryFieldUi.new()
  ui:requestVisible(false)
  local snapshot = ui:capture()

  local calls = 0
  local original = AuxiliaryFieldUi.validate
  AuxiliaryFieldUi.validate = function(...)
    calls = calls + 1
    return original(...)
  end
  local ok, restored = pcall(AuxiliaryFieldUi.restore, snapshot)
  AuxiliaryFieldUi.validate = original
  Assert.isTrue(ok, "trusted auxiliary restore succeeds")
  Assert.equal(calls, 0, "trusted auxiliary restore must not revalidate owner state")
  Assert.deepEqual(restored:status(), { requested = "hidden", state = "hiding" })
  Assert.deepEqual(restored:capture(), snapshot, "restored visibility captures back to the snapshot")
  restored:advance()
  Assert.deepEqual(restored:status(), { requested = "hidden", state = "hidden" })
end

function T.saved_visibility_defaults_to_shown_and_applies_only_on_restore()
  local ui = AuxiliaryFieldUi.new()
  ui:requestVisible(false)
  ui:advance()
  Assert.deepEqual(ui:status(), { requested = "hidden", state = "hidden" })

  ui:setSavedVisible(true)
  Assert.deepEqual(
    ui:status(),
    { requested = "hidden", state = "hidden" },
    "naming the saved return target changes no current visibility"
  )
  ui:applySavedVisibility()
  Assert.deepEqual(ui:status(), { requested = "shown", state = "showing" })
  ui:advance()
  Assert.deepEqual(ui:status(), { requested = "shown", state = "shown" })
end

function T.hide_and_show_name_the_saved_return_target_until_overridden()
  local ui = AuxiliaryFieldUi.new()
  ui:requestVisible(false)
  ui:advance()
  ui:applySavedVisibility()
  Assert.deepEqual(
    ui:status(),
    { requested = "hidden", state = "hidden" },
    "hiding names the choice-menu return target, so restoring it changes nothing"
  )

  ui:requestVisible(true)
  ui:advance()
  ui:setSavedVisible(false)
  ui:applySavedVisibility()
  Assert.deepEqual(ui:status(), { requested = "hidden", state = "hiding" })
end

function T.hiding_an_already_hidden_ui_leaves_the_saved_return_target_alone()
  local ui = AuxiliaryFieldUi.new()
  ui:requestVisible(false)
  ui:advance()
  ui:setSavedVisible(true)

  Assert.isFalse(ui:requestVisible(false), "hiding an already-hidden UI completes immediately")
  ui:applySavedVisibility()
  Assert.deepEqual(
    ui:status(),
    { requested = "shown", state = "showing" },
    "the redundant hide names no new return target, so the saved touchscreen return still applies"
  )
end

function T.applying_an_already_current_saved_target_starts_no_transition()
  local ui = AuxiliaryFieldUi.new()
  ui:applySavedVisibility()
  Assert.deepEqual(ui:status(), { requested = "shown", state = "shown" })
end

function T.capture_and_restore_reset_the_saved_target_to_the_boot_default()
  local ui = AuxiliaryFieldUi.new()
  ui:requestVisible(false)
  ui:setSavedVisible(false)

  local restored = AuxiliaryFieldUi.restore(ui:capture())
  restored:applySavedVisibility()
  Assert.deepEqual(
    restored:status(),
    { requested = "shown", state = "showing" },
    "the saved target is runtime-only and a restored owner starts from the touchscreen-menu default"
  )
end

function T.auxiliary_ui_task_validation_returns_a_structured_error_for_invalid_saved_state()
  local err = AuxiliaryUiTask.validate({ visible = "hidden" })
  ---@cast err Errors.Error
  Assert.equal(err.code, "SCRIPT_TASK_UNSERIALIZABLE")
end

return { tests = T }
