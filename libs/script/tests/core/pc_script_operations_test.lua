-- Typed PC script operations dispatch only through their named HGSS services.

local Assert = require("tests.support.Assert")
local S = require("gen4.script")
local Runtime = require("libs.script.src.Runtime")
local ScriptErrors = require("libs.script.src.errors")

local T = { tests = {} }

local h_full = false

local function harness()
  h_full = false
  local writes = {}
  local tasks = {}
  local calls = {}
  local semantics = {
    evaluateValue = function(value)
      return value
    end,
    writeRef = function(ref, value)
      writes[ref.id] = value
    end,
  }
  local services = {
    pcApplications = {},
    pcTerminal = {},
  }
  function services.pcTerminal:count(kind)
    calls[#calls + 1] = { "count", kind }
    return ({ mailbox = 4, photos = 2, seals = 0, pokewalker = 1 })[kind]
  end
  function services.pcTerminal:openCapsules()
    calls[#calls + 1] = { "capsules" }
  end
  function services.pcTerminal:effect(action, prop)
    calls[#calls + 1] = { "effect", action, prop }
  end
  function services.pcTerminal:releaseEffect()
    calls[#calls + 1] = { "releaseEffect" }
  end
  function services.pcTerminal:hallOfFameStatus()
    calls[#calls + 1] = { "hofStatus" }
    return 3
  end
  function services.pcTerminal:photoAlbumFull()
    calls[#calls + 1] = { "photoFull" }
    return h_full
  end
  function services.pcTerminal:openHallOfFame()
    calls[#calls + 1] = { "openHof" }
    error({ code = "FEATURE_UNAVAILABLE", message = "HOF viewer unavailable" })
  end
  local run = {
    instance = { scriptId = "field.pc", mode = "foreground" },
    services = services,
    semantics = semantics,
    scheduler = {
      createTask = function(_, taskType, spec)
        tasks[#tasks + 1] = { type = taskType, spec = spec }
        return "task-1"
      end,
    },
    tick = 10,
    input = {},
  }
  return { calls = calls, run = run, tasks = tasks, writes = writes }
end

function T.tests.count_and_status_nodes_write_the_source_results()
  local h = harness()
  Assert.equal(Runtime.executeNode({ op = "pc_count", kind = "mailbox", result = { id = "mail" } }, h.run), "continue")
  Assert.equal(Runtime.executeNode({ op = "pc_count", kind = "photos", result = { id = "photos" } }, h.run), "continue")
  Assert.equal(Runtime.executeNode({ op = "pc_count", kind = "seals", result = { id = "seals" } }, h.run), "continue")
  Assert.equal(Runtime.executeNode({ op = "pc_hof_status", result = { id = "hof" } }, h.run), "continue")
  Assert.deepEqual(S.pcPhotoFull({ result = { id = "full" } }), { op = "pc_photo_full", result = { id = "full" } })
  h_full = false
  Assert.equal(Runtime.executeNode({ op = "pc_photo_full", result = { id = "full" } }, h.run), "continue")
  h_full = true
  Assert.equal(Runtime.executeNode({ op = "pc_photo_full", result = { id = "full2" } }, h.run), "continue")
  Assert.deepEqual(h.writes, { mail = 4, photos = 2, seals = 0, hof = 3, full = 0, full2 = 1 })
  Assert.deepEqual(h.calls, {
    { "count", "mailbox" },
    { "count", "photos" },
    { "count", "seals" },
    { "hofStatus" },
    { "photoFull" },
    { "photoFull" },
  })
end

function T.tests.walker_count_and_open_use_the_existing_typed_pc_operations()
  local h = harness()
  Assert.equal(
    Runtime.executeNode({ op = "pc_count", kind = "pokewalker", result = { id = "walker" } }, h.run),
    "continue"
  )
  Assert.equal(h.writes.walker, 1, "the walker availability count writes its result like every PC count")
  Assert.equal(
    Runtime.executeNode({ op = "pc_open", app = "pokewalker" }, h.run),
    Runtime.OUTCOME_BLOCK
  )
  Assert.deepEqual(h.tasks[#h.tasks], {
    type = "pc_application",
    spec = { kind = "application", app = "pokewalker" },
  }, "the walker opens as a modeless PC application through the existing task")
end

function T.tests.open_and_terminal_wait_use_the_registered_blocking_task()
  local h = harness()
  Assert.equal(Runtime.executeNode({ op = "pc_open", app = "storage", mode = 2 }, h.run), Runtime.OUTCOME_BLOCK)
  Assert.equal(h.run.blockTaskId, "task-1")
  Assert.deepEqual(h.tasks[1], {
    type = "pc_application",
    spec = { kind = "application", app = "storage", mode = 2 },
  })
  Assert.equal(
    Runtime.executeNode({ op = "pc_terminal_effect", action = "wait", prop = "pc_terminal" }, h.run),
    Runtime.OUTCOME_BLOCK
  )
  Assert.deepEqual(h.tasks[2], { type = "pc_application", spec = { kind = "terminal_wait" } })
end

function T.tests.capsules_and_terminal_effects_remain_synchronous_and_typed()
  local h = harness()
  Assert.equal(Runtime.executeNode({ op = "pc_capsules" }, h.run), Runtime.OUTCOME_CONTINUE)
  Assert.equal(
    Runtime.executeNode({ op = "pc_terminal_effect", action = "on", prop = "pc_terminal" }, h.run),
    Runtime.OUTCOME_CONTINUE
  )
  Assert.equal(Runtime.executeNode({ op = "pc_terminal_effect", action = "release" }, h.run), Runtime.OUTCOME_CONTINUE)
  Assert.deepEqual(h.calls, {
    { "capsules" },
    { "effect", "on", "pc_terminal" },
    { "releaseEffect" },
  })
end

function T.tests.missing_pc_service_is_a_typed_composition_error()
  local h = harness()
  h.run.services.pcTerminal = nil
  local ok, err = pcall(Runtime.executeNode, { op = "pc_capsules" }, h.run)
  Assert.isFalse(ok)
  Assert.equal(err.code, ScriptErrors.SCRIPT_SERVICE_MISSING)
end

function T.tests.restore_overworld_is_a_foreground_return_boundary()
  local h = harness()
  Assert.deepEqual(S.restoreOverworld(), { op = "restore_overworld" })
  h.run.services.overworld = {
    phaseValue = "present",
    phase = function(self)
      return self.phaseValue
    end,
  }
  Assert.equal(Runtime.executeNode({ op = "restore_overworld" }, h.run), Runtime.OUTCOME_CONTINUE)
end

function T.tests.restore_overworld_requests_the_lifecycle_restore_while_absent()
  local h = harness()
  local requested = false
  h.run.services.overworld = {
    phase = function()
      return "absent"
    end,
    requestRestore = function()
      requested = true
    end,
  }
  Assert.equal(Runtime.executeNode({ op = "restore_overworld" }, h.run), Runtime.OUTCOME_CONTINUE)
  Assert.isTrue(requested, "an absent overworld must be asked to restore")
end

function T.tests.set_saved_auxiliary_names_the_return_target_without_blocking()
  local h = harness()
  local named = {}
  h.run.services.auxiliaryUi = {
    status = function()
      return { requested = "hidden", state = "hidden" }
    end,
    setSavedVisible = function(_, visible)
      named[#named + 1] = visible
    end,
  }
  Assert.deepEqual(
    S.setSavedAuxiliaryUiVisible({ visible = true }),
    { op = "set_saved_auxiliary_ui_visible", visible = true }
  )
  Assert.equal(
    Runtime.executeNode({ op = "set_saved_auxiliary_ui_visible", visible = true }, h.run),
    Runtime.OUTCOME_CONTINUE
  )
  Assert.deepEqual(named, { true })
end

function T.tests.set_saved_auxiliary_without_the_service_is_a_typed_composition_error()
  local h = harness()
  local ok, err = pcall(Runtime.executeNode, { op = "set_saved_auxiliary_ui_visible", visible = true }, h.run)
  Assert.isFalse(ok)
  Assert.equal(err.code, ScriptErrors.SCRIPT_SERVICE_MISSING)
end

function T.tests.restore_overworld_applies_the_saved_auxiliary_target()
  local h = harness()
  local applied = 0
  h.run.services.overworld = {
    phase = function()
      return "present"
    end,
  }
  h.run.services.auxiliaryUi = {
    applySavedVisibility = function()
      applied = applied + 1
    end,
  }
  Assert.equal(Runtime.executeNode({ op = "restore_overworld" }, h.run), Runtime.OUTCOME_CONTINUE)
  Assert.equal(applied, 1, "restoring the overworld returns the bottom screen to its saved app")
end

function T.tests.restore_overworld_leaves_a_present_overworld_untouched()
  local h = harness()
  local requested = false
  h.run.services.overworld = {
    phase = function()
      return "present"
    end,
    requestRestore = function()
      requested = true
    end,
  }
  Assert.equal(Runtime.executeNode({ op = "restore_overworld" }, h.run), Runtime.OUTCOME_CONTINUE)
  Assert.isFalse(requested, "a present overworld has nothing to restore")
end

return T
