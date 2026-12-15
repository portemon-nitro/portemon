-- Shared driver for the hidden-room inscription journeys: translates the
-- native button vocabulary (fresh A edges, B, held A) into production
-- input edges and waits on the production script foreground and host.
-- Suites own their scenarios; this rig owns only the driving. The
-- inscription task and host are the production composition; only the
-- per-open GPU preparation lease is bound headlessly at the same seam
-- the other script-owned applications bind theirs, so no draw is
-- attempted while every lifecycle and input rule stays production.

local Assert = require("tests.support.Assert")

local Drive = {}

---@param game table
---@return string[] faults
function Drive.scriptFaults(game)
  local faults = {}
  for _, record in ipairs(game:recordsNamed("script.error")) do
    local payload = record.payload or {}
    faults[#faults + 1] = tostring(payload.scriptId) .. ": " .. tostring(payload.message)
  end
  return faults
end

---@param game table
function Drive.assertNoFaults(game, label)
  local faults = Drive.scriptFaults(game)
  Assert.equal(#faults, 0, (label or "the script") .. " must not fault: " .. table.concat(faults, " | "))
end

-- The live inscription host on the production runtime, when composition
-- has installed it. Returns nil before that (the script then faults or
-- never blocks, which the waits below name as the missing behavior).
---@param runtime table
---@return table?
function Drive.hostOf(runtime)
  if type(runtime.alphInscriptionHost) == "table" then
    return runtime.alphInscriptionHost
  end
  local scripts = runtime.scripts
  if type(scripts) == "table" and type(scripts.alphInscriptionHost) == "table" then
    return scripts.alphInscriptionHost
  end
  return nil
end

---@param runtime table
---@return boolean
function Drive.hostActive(runtime)
  local host = Drive.hostOf(runtime)
  if host == nil then
    return false
  end
  if type(host.isActive) == "function" then
    return host:isActive() == true
  end
  if type(host.activeHandle) == "function" then
    return host:activeHandle() ~= nil
  end
  if type(host.status) == "function" then
    local status = host:status()
    return type(status) == "table" and (status.active == true or status.handle ~= nil or status.clueId ~= nil)
  end
  return false
end

-- Binds the headless per-open preparation lease when the runtime
-- exposes the binding seam. When it does not, the binding is nil and
-- the production script runs unbound: it faults naming the missing
-- seam rather than this rig inventing a substitute composition.
---@param runtime table
---@return unknown bindingId, fun(): integer releases
function Drive.bindHeadlessInscription(runtime)
  local releases = 0
  if type(runtime.bindAlphInscriptionPreparation) ~= "function" then
    return nil, function()
      return releases
    end
  end
  local binding = runtime:bindAlphInscriptionPreparation(function()
    return {
      prepare = function()
        local port = { headlessTrap = true }
        function port.draw()
          error("the headless inscription never draws through its renderer port", 0)
        end
        return { kind = "ready", assets = port }
      end,
      release = function()
        releases = releases + 1
      end,
    }
  end)
  return binding, function()
    return releases
  end
end

-- Binds a preparation lease that always fails with the given cause, so a
-- journey can prove a failed candidate publishes nothing.
---@param runtime table
---@param cause string
---@return unknown bindingId, fun(): integer releases
function Drive.bindFailingInscription(runtime, cause)
  local releases = 0
  local binding = assert(
    runtime.bindAlphInscriptionPreparation,
    "the field runtime binds the inscription preparation lease"
  )(runtime, function()
    return {
      prepare = function()
        return { kind = "failed", error = cause }
      end,
      release = function()
        releases = releases + 1
      end,
    }
  end)
  return binding, function()
    return releases
  end
end

---@param runtime table
---@param binding unknown
function Drive.unbindInscription(runtime, binding)
  if binding ~= nil and type(runtime.unbindAlphInscriptionPreparation) == "function" then
    runtime:unbindAlphInscriptionPreparation(binding)
  end
end

---@param game table
function Drive.pressActionEdge(game)
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
end

---@param game table
function Drive.pressCancelEdge(game)
  game.runtime:pressCancel()
  game:step()
  game.runtime:releaseCancel()
end

---@param game table
---@return integer cues
function Drive.selectCueCount(game)
  local effects = game:hostEffects()
  local cues = 0
  for _, effect in ipairs(effects) do
    if effect == "audio:SEQ_SE_DP_SELECT" then
      cues = cues + 1
    end
  end
  return cues
end

-- Steps until the inscription host owns the field or the running script
-- faults; a timeout names the inscription that never opened.
---@param game table
---@param scriptId string
---@return table host
function Drive.waitInscriptionOpen(game, scriptId)
  for _ = 1, 480 do
    Drive.assertNoFaults(game, "the inscription script " .. scriptId)
    Assert.isNil(game.runtime.errorText, "the field must stay healthy while the inscription opens")
    if Drive.hostActive(game.runtime) then
      return assert(Drive.hostOf(game.runtime))
    end
    local snapshot = game:snapshot()
    if snapshot.foregroundScript == scriptId and snapshot.dialogue.modal then
      game.runtime:pressAction()
      game:step()
      game.runtime:releaseAction()
    else
      game:step()
    end
  end
  error("the inscription for " .. scriptId .. " never opened over the live field", 0)
end

-- Drives a running retail script state machine until it ends and the
-- field is ready: dialogue confirmations are fresh action edges, plain
-- ticks settle movement, fades, and fanfares.
---@param game table
---@param scriptId string
---@param label string
---@return table snapshot
function Drive.driveScriptToEnd(game, scriptId, label)
  for _ = 1, 1800 do
    Drive.assertNoFaults(game, label)
    Assert.isNil(game.runtime.errorText, label .. ": the field must stay healthy")
    local snapshot = game:snapshot()
    local ended = #game:recordsForScript(scriptId, "script.ended") > 0
    if ended and snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal then
      return snapshot
    end
    if snapshot.dialogue.waiting or snapshot.dialogue.modal then
      Drive.pressActionEdge(game)
    else
      game:step()
    end
  end
  local snapshot = game:snapshot()
  error(
    "timed out driving "
      .. label
      .. " ("
      .. scriptId
      .. ")"
      .. "; map="
      .. tostring(snapshot.mapSymbol)
      .. " dialogue="
      .. tostring(snapshot.dialogue.modal)
      .. " locked="
      .. tostring(snapshot.fieldLocked)
      .. " foreground="
      .. tostring(snapshot.foregroundScript),
    0
  )
end

return Drive
