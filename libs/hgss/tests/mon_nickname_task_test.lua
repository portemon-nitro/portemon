-- Mon nickname command state and source result semantics.

local Assert = require("tests.support.Assert")
local T = {}

local function requireTask()
  local ok, task = pcall(require, "libs.hgss.src.script.tasks.MonNicknameTask")
  Assert.isTrue(ok, "the HGSS task owns mon nickname input")
  return assert(task)
end

local function fixture(hostDone, currentText, nickname)
  local mon = { species = "CHIKORITA", form = 0, nickname = nickname, personality = 1 }
  local changes = 0
  local host = { active = false, opened = {}, updates = 0, closed = 0 }
  function host:isActive()
    return self.active
  end
  function host:open(spec)
    self.active = true
    self.opened[#self.opened + 1] = spec
  end
  function host:handleInput(events)
    self.events = events
  end
  function host:updateFixed()
    self.updates = self.updates + 1
  end
  function host:status()
    if not self.active then
      return nil
    end
    return { done = hostDone, text = currentText or "CHIKORITA" }
  end
  function host:close()
    self.active = false
    self.closed = self.closed + 1
  end
  local mons = {
    partyCount = function()
      return 1
    end,
    partyMon = function(_, slot)
      Assert.equal(slot, 0)
      return mon
    end,
    catalog = function()
      return {
        species = function()
          return { nativeId = 152, name = "CHIKORITA", genderRatio = 127 }
        end,
        form = function()
          return { number = 0 }
        end,
        iconSelection = function()
          return "CHIKORITA_0"
        end,
      }
    end,
    setNickname = function(_, slot, name)
      Assert.equal(slot, 0)
      mon.nickname = name
      changes = changes + 1
    end,
  }
  return { services = { mons = mons, monNaming = host }, input = { uiEvents = { { type = "confirm" } } } },
    host,
    mon,
    function()
      return changes
    end
end

function T.changed_name_commits_and_returns_zero()
  local task = requireTask()
  local ctx, host, mon, changes = fixture(true, "LEAF")
  local state = task.create({ slot = 0 }, ctx)
  local result = task.poll(state, ctx)
  Assert.isTrue(result.complete)
  Assert.equal(result.result, 0)
  Assert.equal(mon.nickname, "LEAF")
  Assert.equal(changes(), 1)
  Assert.equal(host.closed, 1)
end

function T.unchanged_name_preserves_nil_nickname_and_returns_one()
  local task = requireTask()
  local ctx, host, mon, changes = fixture(true, "")
  local state = task.create({ slot = 0 }, ctx)
  local result = task.poll(state, ctx)
  Assert.equal(host.opened[1].currentText, "", "a fresh naming session opens with an empty editing buffer")
  Assert.isTrue(result.complete)
  Assert.equal(result.result, 1)
  Assert.isNil(mon.nickname)
  Assert.equal(changes(), 0)
  Assert.equal(host.closed, 1)
end

function T.whitespace_only_submission_does_not_write_a_nickname()
  local task = requireTask()
  local ctx, host, mon, changes = fixture(true, "   ")
  local state = task.create({ slot = 0 }, ctx)
  local result = task.poll(state, ctx)
  Assert.isTrue(result.complete)
  Assert.equal(result.result, 1)
  Assert.isNil(mon.nickname)
  Assert.equal(changes(), 0)
  Assert.equal(host.closed, 1)
end

function T.exact_existing_nickname_is_unchanged()
  local task = requireTask()
  local ctx, host, mon, changes = fixture(true, "SPROUT", "SPROUT")
  local state = task.create({ slot = 0 }, ctx)
  local result = task.poll(state, ctx)
  Assert.equal(state.initialText, "SPROUT")
  Assert.equal(host.opened[1].currentText, "")
  Assert.isNil(host.opened[1].initialText)
  Assert.isTrue(result.complete)
  Assert.equal(result.result, 1)
  Assert.equal(mon.nickname, "SPROUT")
  Assert.equal(changes(), 0)
  Assert.equal(host.closed, 1)
end

function T.restored_task_reopens_with_current_text_and_original_comparison()
  local task = requireTask()
  local ctx, host = fixture(false, "LE")
  local state = task.create({ slot = 0 }, ctx)
  state.currentText = "LE"
  host.active = false
  task.poll(state, ctx)
  Assert.equal(host.opened[#host.opened].currentText, "LE")
  Assert.equal(state.initialText, "CHIKORITA")
  Assert.isNil(host.opened[#host.opened].initialText)
end

function T.opening_poll_preserves_tick_zero_for_fresh_and_restored_tasks()
  local task = requireTask()
  local ctx, host = fixture(false, "LEAF")
  local state = task.create({ slot = 0 }, ctx)

  task.poll(state, ctx)
  Assert.equal(#host.opened, 1, "the first poll opens the naming host")
  Assert.equal(host.updates, 0, "opening leaves the presentation at tick zero")

  task.poll(state, ctx)
  Assert.equal(host.updates, 1, "the next active poll advances the host once")

  host.active = false
  task.poll(state, ctx)
  Assert.equal(#host.opened, 2, "an inactive restored host reopens")
  Assert.equal(host.opened[2].currentText, "LEAF", "reopening restores the current edit buffer")
  Assert.equal(host.updates, 1, "the restored opening poll also preserves tick zero")

  task.poll(state, ctx)
  Assert.equal(host.updates, 2, "the poll after restored opening advances once")
end

function T.cancellation_closes_an_open_host_once()
  local task = requireTask()
  local ctx, host = fixture(false)
  local state = task.create({ slot = 0 }, ctx)
  task.poll(state, ctx)
  task.cancel(state, "cancelled", ctx)
  task.cancel(state, "cancelled again", ctx)
  Assert.equal(host.closed, 1)
end

function T.invalid_party_slot_fails_before_open()
  local task = requireTask()
  local ctx, host = fixture(false)
  local ok = pcall(task.create, { slot = 1 }, ctx)
  Assert.isFalse(ok)
  Assert.equal(#host.opened, 0)
end

function T.subject_carries_personality_derived_gender_and_serializes_it()
  local task = requireTask()
  local ctx = fixture(false)
  local state = task.create({ slot = 0 }, ctx)
  Assert.equal(state.subject.gender, "female")
  Assert.isNil(task.validate(state), "the derived subject remains serializable")
  state.subject.gender = "other"
  Assert.notNil(task.validate(state), "unsupported gender facts are rejected")
end

-- The retained-catch target: naming opens over the detached held record
-- and a changed name publishes through the contest owner under its
-- session and personality, never through the party nickname writer.
-- A blank submission renames nothing, and without a held catch the task
-- refuses before any naming host opens or any party slot is touched.
local function contestFixture(hostDone, currentText)
  local held = { species = "EEVEE", form = 0, nickname = nil, personality = 77 }
  local renames = {}
  local host = { active = false, opened = {}, closed = 0 }
  function host:isActive()
    return self.active
  end
  function host:open(spec)
    self.active = true
    self.opened[#self.opened + 1] = spec
  end
  function host:handleInput(events)
    self.events = events
  end
  function host:updateFixed() end
  function host:status()
    if not self.active then
      return nil
    end
    return { done = hostDone, text = currentText }
  end
  function host:close()
    self.active = false
    self.closed = self.closed + 1
  end
  local partyMon = { species = "CHIKORITA", form = 0, nickname = nil, personality = 1 }
  local partyWrites = 0
  local mons = {
    partyCount = function()
      return 1
    end,
    partyMon = function(_, slot)
      Assert.equal(slot, 0, "the retained-catch target never reads a party slot")
      return partyMon
    end,
    catalog = function()
      return {
        species = function(_, key)
          if key == "EEVEE" then
            return { nativeId = 133, name = "EEVEE", genderRatio = 127 }
          end
          return { nativeId = 152, name = "CHIKORITA", genderRatio = 127 }
        end,
        form = function()
          return { number = 0 }
        end,
        iconSelection = function()
          return "ICON"
        end,
      }
    end,
    setNickname = function()
      partyWrites = partyWrites + 1
    end,
  }
  local contest = { held = held }
  function contest:heldMon()
    return self.held
  end
  function contest:renameHeld(sessionId, personality, nickname)
    renames[#renames + 1] = { sessionId = sessionId, personality = personality, nickname = nickname }
    held.nickname = nickname ~= "" and nickname or nil
    return held
  end
  contest.sessionId = function()
    return "contest-session-9"
  end
  local ctx = {
    services = { mons = mons, monNaming = host, bugContest = contest },
    input = { uiEvents = { { type = "confirm" } } },
  }
  return ctx, host, held, renames, function()
    return partyWrites
  end
end

function T.retained_catch_naming_renames_only_through_the_contest_owner()
  local task = requireTask()
  local ctx, host, held, renames, partyWrites = contestFixture(true, "BUGGY")
  local state = task.create({ slot = 255 }, ctx)
  Assert.equal(state.subject.species, 133, "the naming subject is the held catch species")
  Assert.isNil(task.validate(state), "the retained-catch task state serializes")
  local result = task.poll(state, ctx)
  Assert.isTrue(result.complete)
  Assert.equal(result.result, 0, "a changed retained-catch name answers changed")
  Assert.deepEqual(
    renames,
    { { sessionId = "contest-session-9", personality = 77, nickname = "BUGGY" } },
    "the rename publishes once under the session and personality"
  )
  Assert.equal(held.nickname, "BUGGY", "the held record carries the new name")
  Assert.equal(partyWrites(), 0, "no party nickname is written for a retained catch")
  Assert.equal(host.closed, 1, "the naming host closes normally")
end

function T.retained_catch_blank_name_renames_nothing_and_answers_unchanged()
  local task = requireTask()
  local ctx, _, held, renames, partyWrites = contestFixture(true, "   ")
  local state = task.create({ slot = 255 }, ctx)
  local result = task.poll(state, ctx)
  Assert.isTrue(result.complete)
  Assert.equal(result.result, 1, "a blank retained-catch name answers unchanged")
  Assert.equal(#renames, 0, "a blank name never reaches the contest owner")
  Assert.isNil(held.nickname, "the held record stays unnamed")
  Assert.equal(partyWrites(), 0, "no party nickname is written")
end

function T.retained_catch_target_without_a_held_catch_refuses_before_opening()
  local task = requireTask()
  local ctx, host, _, _, partyWrites = contestFixture(false, "BUGGY")
  ctx.services.bugContest.held = nil
  local ok, err = pcall(task.create, { slot = 255 }, ctx)
  Assert.isFalse(ok, "naming without a held catch is refused: " .. tostring(err))
  Assert.equal(#host.opened, 0, "no naming host opens for an absent held catch")
  Assert.equal(partyWrites(), 0, "no party slot is named in its place")
end

return { tests = T }
