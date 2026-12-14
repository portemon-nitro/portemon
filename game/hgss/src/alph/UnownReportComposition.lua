-- The sole ordinary Unown Report factory shared by both entry
-- routes: the nested Bag child and the registered direct-field
-- task. Each open snapshots the authoritative caught history, the
-- report level, and the player name from their live owners exactly
-- once, acquires the late-bound per-open lease, and builds the
-- per-open screen. Construction is exception safe: a failed open
-- releases what it acquired and raises the real cause before host
-- input is captured. The Bag route additionally publishes the
-- shared input modality through the screen's taken-result disposal;
-- the registered route's host publishes it after close and restore.

local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local UnownReportPages = require("game.hgss.src.alph.UnownReportPages")
local UnownReportScreenState = require("game.hgss.src.alph.UnownReportScreenState")

---@class UnownReportComposition
local UnownReportComposition = {}

---@param runtime table<string, unknown> the owning field runtime
---@param request table<string, unknown> validated open request { origin, inputMode? }
---@return table<string, unknown> the complete usable report screen
function UnownReportComposition.open(runtime, request)
  assert(type(runtime) == "table", "the report factory needs its owning runtime")
  assert(type(request) == "table", "the report factory requires its open request")
  local origin = assert(request.origin, "the report factory requires its entry origin")
  assert(origin == "bag" or origin == "registered", "the report factory opens from the bag or the registered slot")

  local dexKnowledge = assert(runtime.dexKnowledge, "the report factory borrows the dex knowledge owner")
  assert(
    type(dexKnowledge) == "table" and type(dexKnowledge.caughtVariants) == "function",
    "the report factory borrows the dex knowledge owner"
  )
  local caughtForms = dexKnowledge:caughtVariants("UNOWN")
  local eventState = assert(runtime.eventState, "the report factory borrows the event store")
  assert(type(eventState.getVar) == "function", "the report factory reads the report level from the event store")
  local levelVar =
    assert(FieldScriptSymbols.variablesByName.VAR_UNOWN_REPORT_LEVEL, "the report level variable resolves")
  local level = eventState:getVar(levelVar)
  local profile = assert(runtime.playerData, "the report factory borrows the player data").profile
  assert(type(profile) == "table" and type(profile.name) == "string", "the report factory borrows the player profile")

  local pages = UnownReportPages.new({
    caughtForms = caughtForms,
    level = level,
    playerName = profile.name,
  })

  local function playSequence(sequence)
    local audio = runtime.audio or (runtime.scriptHosts and runtime.scriptHosts.audio)
    if audio ~= nil then
      audio:play(sequence)
    end
  end
  -- The retail book opens on a silent BGM scene: hold the field-music
  -- policy for the book lifetime where the audio owner offers it.
  local audio = runtime.audio or (runtime.scriptHosts and runtime.scriptHosts.audio)
  local musicPolicy = nil
  if audio ~= nil and type(audio.suspendFieldPolicy) == "function" and type(audio.resumeFieldPolicy) == "function" then
    local token = {}
    local function suspendMusicPolicy()
      audio:suspendFieldPolicy(token)
    end
    local function resumeMusicPolicy()
      audio:resumeFieldPolicy(token, true)
    end
    musicPolicy = { suspend = suspendMusicPolicy, resume = resumeMusicPolicy }
  end
  local binding = runtime._unownReportPreparation
  if type(binding) ~= "table" or type(binding.acquire) ~= "function" then
    error("report opens require the bound preparation seam", 0)
  end
  local okLease, lease = pcall(binding.acquire, pages)
  if not okLease then
    error(lease, 0)
  end
  assert(type(lease) == "table", "the preparation binding acquires a per-open lease")
  local function measureDisplay()
    return assert(runtime.presentationDisplay, "the report screen measures its display")
  end
  local function publishBagInputMode(mode)
    runtime.menuInputMode = mode
  end
  local publishMode = nil
  if origin == "bag" then
    publishMode = publishBagInputMode
  end
  local okScreen, screen = pcall(UnownReportScreenState.new, {
    pages = pages,
    lease = lease,
    effect = playSequence,
    musicPolicy = musicPolicy,
    inputMode = request.inputMode or runtime.menuInputMode,
    measureDisplay = measureDisplay,
    publishMode = publishMode,
  })
  if not okScreen then
    local okRelease, releaseFailure = pcall(lease.release, lease)
    if not okRelease then
      error(tostring(screen) .. "; lease release failed: " .. tostring(releaseFailure), 0)
    end
    if releaseFailure ~= nil then
      error(tostring(screen) .. "; lease release failed: " .. tostring(releaseFailure), 0)
    end
    error(screen, 0)
  end
  return screen
end

return UnownReportComposition
