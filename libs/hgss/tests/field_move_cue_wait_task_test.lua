-- Field-move cue wait task: polls the cue service's blocking-cue completion
-- and keeps no state, so a save made mid-wait resumes against the live cue.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local FieldMoveCueWaitTask = require("libs.hgss.src.script.tasks.FieldMoveCueWaitTask")

local T = {}

local function ctxWith(finished)
  return {
    services = {
      fieldMoveCue = {
        isBlockingCueFinished = function(_, id)
          Assert.equal(id, 7)
          return finished
        end,
      },
    },
  }
end

function T.wait_completes_only_for_its_cue_identity()
  local state = FieldMoveCueWaitTask.create({ id = 7 }, {})
  Assert.equal(state.id, 7)
  Assert.isFalse(FieldMoveCueWaitTask.poll(state, ctxWith(false)).complete, "an unfinished cue keeps waiting")
  local done = FieldMoveCueWaitTask.poll(state, ctxWith(true))
  Assert.isTrue(done.complete, "the first finished poll completes")
  Assert.isNil(done.result)
end

function T.wait_state_requires_its_cue_identity()
  Assert.isNil(FieldMoveCueWaitTask.validate({ id = 7 }))
  Assert.isTrue(Errors.is(FieldMoveCueWaitTask.validate({})))
  local err = FieldMoveCueWaitTask.validate(
    ---@diagnostic disable-next-line: param-type-mismatch -- the failure branch requires a non-table state
    "not-a-table"
  )
  Assert.isTrue(Errors.is(err))
end

function T.cancel_retires_its_exact_live_cue()
  local cancelled
  local ctx = {
    services = {
      fieldMoveCue = {
        cancelBlockingCue = function(_, id)
          cancelled = id
          return true
        end,
      },
    },
  }
  local state = FieldMoveCueWaitTask.create({ id = 7 }, {})
  FieldMoveCueWaitTask.cancel(state, "script cancelled", ctx)
  Assert.equal(cancelled, 7, "cancel releases the cue owned by this wait task")
end

return { tests = T }
