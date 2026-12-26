-- App-owned update admission: the readiness gate hands the verified package
-- to the installer exactly once, only while the normal selector shows the
-- operation, no import or provisioning work runs, and the source barrier is
-- ready. File drops stay out while the update owns the selector.

local Assert = require("tests.support.Assert")

local App = require("app.src.App")
local GameSelectState = require("app.src.launcher.GameSelectState")
local RomImporter = require("romdump.src.source.RomImporter")

local T = {}

local function fakeUpdater(snapshot, calls)
  return {
    _snapshot = snapshot,
    _calls = calls,
    snapshot = function(self)
      return self._snapshot
    end,
    authorize = function(self, attemptId)
      self._calls[#self._calls + 1] = attemptId
      -- Like the production controller, a handed-off attempt leaves the
      -- quiescing phase, so a second ready poll authorizes nothing again.
      self._snapshot = { phase = "installing", attemptId = attemptId }
      return true
    end,
    blocksSelection = function(self)
      return self._snapshot.blocksSelection == true
    end,
  }
end

local function withGate(fn)
  local savedState = App.state
  local savedUpdater = App._updater
  local savedQuiesce = App._updateQuiesce
  local savedAttempt = App._importAttempt
  local savedImporter = App.importer
  local savedProvisioner = App.provisioner
  local savedService = App.service
  local savedEpoch = App.epoch
  local savedPending = App.pendingQuiesce
  local savedDrain = RomImporter.shutdownProcessLease
  App.state = setmetatable({}, GameSelectState)
  App._updateQuiesce = nil
  App._importAttempt = nil
  App.importer = nil
  App.provisioner = nil
  App.pendingQuiesce = nil
  App.epoch = 0
  local ok, err = pcall(fn)
  App.state = savedState
  App._updater = savedUpdater
  App._updateQuiesce = savedQuiesce
  App._importAttempt = savedAttempt
  App.importer = savedImporter
  App.provisioner = savedProvisioner
  App.service = savedService
  App.epoch = savedEpoch
  App.pendingQuiesce = savedPending
  RomImporter.shutdownProcessLease = savedDrain
  if not ok then
    error(err, 0)
  end
end

function T.readiness_gate_hands_the_verified_package_to_the_installer_exactly_once()
  withGate(function()
    local authorizations = {}
    App._updater = fakeUpdater({ phase = "quiescing", attemptId = "aa01" }, authorizations)
    App.service = {
      quiesce = function(_)
        return "barrier-1"
      end,
      barrierStatus = function(_, _, _)
        return "ready"
      end,
    }
    RomImporter.shutdownProcessLease = function()
      return true
    end
    App._pollUpdateReadiness()
    App._pollUpdateReadiness()
    Assert.deepEqual(authorizations, { "aa01" }, "the ready gate authorizes the matching attempt exactly once")
  end)
end

function T.import_or_pending_barrier_blocks_the_handoff_until_the_gate_is_ready()
  withGate(function()
    local authorizations = {}
    App._updater = fakeUpdater({ phase = "quiescing", attemptId = "bb02" }, authorizations)
    local barrier = "pending"
    App.service = {
      quiesce = function(_)
        return "barrier-2"
      end,
      barrierStatus = function(_, _, _)
        return barrier
      end,
    }
    RomImporter.shutdownProcessLease = function()
      return true
    end
    App._importAttempt = { mode = "reading" }
    App._pollUpdateReadiness()
    Assert.deepEqual(authorizations, {}, "no handoff while an import attempt is active")
    App._importAttempt = nil
    App._pollUpdateReadiness()
    Assert.deepEqual(authorizations, {}, "no handoff while the source barrier is still draining")
    barrier = "ready"
    App._pollUpdateReadiness()
    Assert.deepEqual(authorizations, { "bb02" }, "the handoff fires once the barrier reports ready")
  end)
end

function T.stale_barrier_never_gates_a_new_attempt_when_no_barrier_is_needed()
  withGate(function()
    local authorizations = {}
    App._updater = fakeUpdater({ phase = "quiescing", attemptId = "cc03" }, authorizations)
    App._updateQuiesce = { barrier = "stale-barrier", attemptId = "older" }
    App.service = {
      quiesce = function(_)
        return nil
      end,
      barrierStatus = function(_, _, _)
        return "pending"
      end,
    }
    RomImporter.shutdownProcessLease = function()
      return true
    end
    App._pollUpdateReadiness()
    Assert.deepEqual(authorizations, { "cc03" }, "a fresh attempt with no barrier authorizes without the stale one")
    Assert.isNil(App._updateQuiesce, "the stale quiescence record is retired with its attempt")
  end)
end

function T.file_drops_stay_out_while_the_update_owns_the_selector()
  withGate(function()
    App._updater = fakeUpdater({ phase = "installing", blocksSelection = true }, {})
    App.filedropped({})
    Assert.isNil(App._importAttempt, "a drop during the explicit operation starts no import session")
  end)
end

function T.recomplauncher_turns_the_updater_off()
  local BuildInfo = require("app.src.BuildInfo")
  local savedVersion, savedGetenv, savedOpts = BuildInfo.version, os.getenv, App.opts
  BuildInfo.version, App.opts = "1.0.0", {}
  local env = {}
  os.getenv = function(name)
    return env[name]
  end
  local ok, err = pcall(function()
    Assert.isTrue(App._updaterAllowed(), "an installed release checks for updates")
    env.RECOMPLAUNCHER = "1"
    Assert.isFalse(App._updaterAllowed(), "RecompLauncher updates the game itself")
  end)
  BuildInfo.version, os.getenv, App.opts = savedVersion, savedGetenv, savedOpts
  if not ok then
    error(err, 0)
  end
end

return { tests = T }
