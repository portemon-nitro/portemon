-- The recording Alph preparation bindings for composition runtimes:
-- each mirrors the production FieldRuntime late-bound seam exactly --
-- one live acquire callback per presented lifetime under a fresh,
-- incrementing identity, removed only by its own identity so a stale
-- unbind can never drop a replacement owner. Composition suites that
-- only need the presented field to construct install all three with
-- one call instead of copying the seam per suite.

local RecordingPreparationBinding = {}

---@param runtime table<string, unknown> recording field runtime
---@param bindName string runtime bind method name
---@param unbindName string runtime unbind method name
---@param fieldName string runtime preparation field name
---@param idFieldName string runtime binding-id counter field name
---@param label string seam label used in binding assertions
local function installOne(runtime, bindName, unbindName, fieldName, idFieldName, label)
  runtime[bindName] = function(_, acquire)
    assert(type(acquire) == "function", label .. " preparation binding requires its acquire function")
    assert(runtime[fieldName] == nil, "one " .. label .. " preparation binding owns the presented lifetime")
    runtime[idFieldName] = (runtime[idFieldName] or 0) + 1
    runtime[fieldName] = { id = runtime[idFieldName], acquire = acquire }
    return runtime[idFieldName]
  end
  runtime[unbindName] = function(_, binding)
    local current = runtime[fieldName]
    if current ~= nil and current.id == binding then
      runtime[fieldName] = nil
    end
  end
end

-- Installs the Alph inscription, picture-puzzle, and Unown Report
-- preparation bindings on one recording runtime.
---@param runtime table<string, unknown> recording field runtime
function RecordingPreparationBinding.installAlph(runtime)
  installOne(
    runtime,
    "bindAlphInscriptionPreparation",
    "unbindAlphInscriptionPreparation",
    "_alphInscriptionPreparation",
    "_alphInscriptionBindingId",
    "inscription"
  )
  installOne(
    runtime,
    "bindAlphPuzzlePreparation",
    "unbindAlphPuzzlePreparation",
    "_alphPuzzlePreparation",
    "_alphPuzzleBindingId",
    "puzzle"
  )
  installOne(
    runtime,
    "bindUnownReportPreparation",
    "unbindUnownReportPreparation",
    "_unownReportPreparation",
    "_unownReportBindingId",
    "report"
  )
  installOne(
    runtime,
    "bindPhotoCapturePreparation",
    "unbindPhotoCapturePreparation",
    "_photoCapturePreparation",
    "_photoCaptureBindingId",
    "capture"
  )
  installOne(
    runtime,
    "bindBerryPotsPreparation",
    "unbindBerryPotsPreparation",
    "_berryPotsPreparation",
    "_berryPotsBindingId",
    "planter"
  )
end

return RecordingPreparationBinding
