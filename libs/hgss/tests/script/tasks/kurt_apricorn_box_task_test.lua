-- The Kurt opcode blocks on one serializable script-owned selector task.

local Assert = require("tests.support.Assert")
local FieldScriptScreenFade = require("libs.hgss.src.transition.FieldScriptScreenFade")
local KurtApricornBoxTask = require("libs.hgss.src.script.tasks.KurtApricornBoxTask")

local T = {}

local function context(result, resultAfterSteps, opts)
  opts = opts or {}
  local state = { opens = 0, steps = {}, results = {}, closes = 0, cancels = 0, active = nil }
  local host = {}
  function host:open()
    if opts.failOpen then
      error("selector factory unavailable", 0)
    end
    state.opens = state.opens + 1
    state.active = { id = state.opens }
    state.results[state.active] = result
    return state.active
  end
  function host:activeHandle()
    return state.active
  end
  function host:step(handle, events)
    state.steps[#state.steps + 1] = { handle, events }
    state.stepCount = (state.stepCount or 0) + 1
  end
  function host:result(handle)
    if (state.stepCount or 0) < (resultAfterSteps or 1) then
      return nil
    end
    local value = state.results[handle]
    state.results[handle] = nil
    return value
  end
  function host:close(handle)
    Assert.equal(handle, state.active)
    state.closes = state.closes + 1
    state.active = nil
  end
  function host:cancel()
    state.cancels = state.cancels + 1
    state.active = nil
  end
  return {
    services = { kurtBoxHost = host, screen = opts.screen },
    input = { uiEvents = { { type = "confirm" } } },
  }, state
end

local function opaqueBlackFade()
  local fade = FieldScriptScreenFade.new()
  fade:startFade({ direction = "out", color = "black", duration = 1, speed = 1 })
  fade:updateSourceFrame()
  fade:updateSourceFrame()
  Assert.isTrue(fade:isOpaque(), "the source fade-out settles on its retained opaque cover")
  return fade
end

function T.selection_completes_once_after_host_commits_and_closes()
  local ctx, host = context({
    kind = "closed",
    selected = { apricornKey = "RED_APRICORN", quantity = 2 },
  }, 2)
  local state = KurtApricornBoxTask.create({}, ctx)
  Assert.equal(KurtApricornBoxTask.type, "kurt_apricorn_box")
  Assert.deepEqual(state, { completed = false, orderCommitted = false })
  Assert.equal(host.opens, 1)
  Assert.isFalse(KurtApricornBoxTask.poll(state, ctx).complete)
  local result = KurtApricornBoxTask.poll(state, ctx)
  Assert.isTrue(result.complete)
  Assert.isTrue(state.completed)
  Assert.isTrue(state.orderCommitted)
  Assert.equal(host.closes, 1)
  Assert.isTrue(KurtApricornBoxTask.poll(state, ctx).complete)
  Assert.equal(host.opens, 1, "a completed task cannot reopen or submit again")
  Assert.equal(host.closes, 1)
end

function T.restore_reopens_only_an_incomplete_modal_and_cancel_releases_it()
  local ctx, host = context(nil, 100)
  local state = { completed = false, orderCommitted = false }
  Assert.isFalse(KurtApricornBoxTask.poll(state, ctx).complete)
  Assert.equal(host.opens, 1, "restored work without a volatile host handle reopens")
  KurtApricornBoxTask.cancel(state, "script cancelled", ctx)
  Assert.equal(host.cancels, 1)
  Assert.isTrue(state.completed)
end

-- The Kurt scripts request no screen fade around the selector, so the
-- task opens it over the visible field and never touches fade state:
-- a retained cover from another owner stays with that owner.
function T.opening_leaves_the_fade_state_untouched()
  local fade = opaqueBlackFade()
  local lease = fade:currentLease()
  local ctx, host = context({ kind = "closed", selected = { apricornKey = "RED_APRICORN", quantity = 1 } }, 1, {
    screen = fade,
  })
  local state = KurtApricornBoxTask.create({}, ctx)
  Assert.equal(host.opens, 1, "the selector opens through its host")
  Assert.isTrue(fade:isOpaque(), "the task does not clear a fade cover it does not own")
  Assert.equal(fade:currentLease(), lease, "the fade generation is untouched at open")
  local result = KurtApricornBoxTask.poll(state, ctx)
  Assert.isTrue(result.complete, "the selection flow still completes")
  Assert.isTrue(state.orderCommitted)
end

function T.reopening_a_restored_task_leaves_the_fade_state_untouched()
  local fade = opaqueBlackFade()
  local lease = fade:currentLease()
  local ctx, host = context(nil, 100, { screen = fade })
  local state = { completed = false, orderCommitted = false }
  Assert.isFalse(KurtApricornBoxTask.poll(state, ctx).complete)
  Assert.equal(host.opens, 1, "restored work without a volatile host handle reopens")
  Assert.equal(fade:currentLease(), lease, "the reopen does not touch the fade generation either")
end

function T.failed_open_propagates_without_touching_the_screen()
  local fade = opaqueBlackFade()
  local lease = fade:currentLease()
  local ctx = context(nil, 1, { screen = fade, failOpen = true })
  local ok, err = pcall(KurtApricornBoxTask.create, {}, ctx)
  Assert.isFalse(ok)
  Assert.isTrue(
    tostring(err):find("selector factory unavailable", 1, true) ~= nil,
    "the open failure propagates unchanged"
  )
  Assert.equal(fade:currentLease(), lease, "a failed open leaves the fade state with its owner")
end

return { tests = T }
