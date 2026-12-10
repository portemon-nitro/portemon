-- Walking-friendship cadence: the 0..127 step counter behind the retail
-- whole-party friendship tick every 128th committed step
-- (tmp/pokeheartgold src/field/field_control.c
-- FieldSystem_UpdateFriendship). A fresh counter starts at zero; restore
-- replays a persisted phase; the tick fires exactly when the counter
-- wraps.

local Assert = require("tests.support.Assert")

local FieldFriendship = require("libs.hgss.src.field.FieldFriendship")

local T = {}

function T.fresh_counter_starts_at_zero_and_fires_every_128th_step()
  local counter = FieldFriendship.new()
  Assert.equal(counter:steps(), 0, "a fresh counter starts at zero")
  for step = 1, 127 do
    Assert.isFalse(counter:noteStep(), "step " .. step .. " does not fire")
  end
  Assert.equal(counter:steps(), 127, "the phase accumulates without firing")
  Assert.isTrue(counter:noteStep(), "the 128th step fires the friendship tick")
  Assert.equal(counter:steps(), 0, "the tick resets the phase")
  Assert.isFalse(counter:noteStep(), "the count resumes after the tick")
end

function T.restore_replays_the_persisted_phase()
  local resumed = FieldFriendship.restore({ steps = 127 })
  Assert.isTrue(resumed:noteStep(), "a persisted phase fires on its next step")
  local fresh = FieldFriendship.restore(nil)
  Assert.equal(fresh:steps(), 0, "a missing record starts at zero")
  Assert.isFalse(pcall(FieldFriendship.restore, { steps = 128 }), "a phase at the period is refused")
  Assert.isFalse(pcall(FieldFriendship.restore, { steps = -1 }), "a negative phase is refused")
end

function T.capture_round_trips_through_restore()
  local counter = FieldFriendship.new()
  counter:noteStep()
  counter:noteStep()
  local resumed = FieldFriendship.restore(counter:capture())
  Assert.equal(resumed:steps(), 2, "the captured phase restores")
end

return { tests = T }
