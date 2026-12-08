-- Single private platform dispatch and browser fallback for updates.
-- At this commit every host resolves to the manual path: the exact
-- selected release page opens in the browser with reinstall guidance.
-- Automatic install backends land behind this same dispatcher later.

local Install = {}

---@class InstallOperation
---@field state string working|manual|authorization|confirm|error|cancelled|complete|exit
---@field message string? human-readable detail for the operation view
---@field progress number? determinate 0..1 progress when known
---@field cancellable boolean? true while the operation can still be retired
---@field canContinue boolean? true while an explicit Continue applies
---@field committed boolean? true past the irreversible handoff point

---@param first unknown self when called as a method, the host otherwise
---@param second unknown the host when called as a method, nil otherwise
---@return string host name
local function hostOf(first, second)
  if second ~= nil then
    return second
  end
  return first
end

---@param first unknown self when called as a method, the candidate otherwise
---@param second unknown the candidate when called as a method
---@return { releaseUrl: string } candidate record
local function candidateOf(first, second)
  if second ~= nil then
    return second
  end
  return first
end

--- Reports the install capability for one host. Manual everywhere until a
--- concrete automatic backend exists; Apple hosts stay manual by policy.
---@param first unknown
---@param second unknown?
---@return string "manual"
function Install.mode(first, second)
  hostOf(first, second)
  return "manual"
end

Install.installMode = Install.mode

---@param candidate { releaseUrl: string } frozen release candidate
---@return string exact selected release page, never a different version
local function pageOf(candidate)
  assert(
    type(candidate) == "table" and type(candidate.releaseUrl) == "string",
    "the manual path needs its release page"
  )
  return candidate.releaseUrl
end

--- Opens the exact selected release page for manual reinstall.
---@param first unknown
---@param second unknown?
---@return boolean true when the browser accepted the exact page
function Install.openRelease(first, second)
  local candidate = candidateOf(first, second)
  local url = pageOf(candidate)
  if love == nil or love.system == nil or type(love.system.openURL) ~= "function" then
    return false
  end
  local ok, opened = pcall(love.system.openURL, url)
  return ok and opened == true
end

--- Starts one update operation. Without an automatic backend this only
--- reports the manual path; it never downloads, verifies, or installs.
---@return InstallOperation
function Install.start(a, b, _, _)
  local candidate = b
  if a ~= Install then
    candidate = a
  end
  local url = pageOf(candidate)
  return {
    state = "manual",
    message = "Reinstall from the release page; your data stays in place: " .. url,
    cancellable = true,
  }
end

--- Polls the latest status for one attempt. Manual operations have no
--- background work, so the manual state simply persists.
---@return InstallOperation
function Install.poll(_)
  return { state = "manual", cancellable = true }
end

--- Retires one attempt before any irreversible commit. Manual work commits
--- nothing, so cancellation always succeeds.
---@return boolean
function Install.cancel(_)
  return true
end

--- Resumes one attempt from its authorization state. Manual work has no
--- authorization gate, so there is nothing to resume.
---@return InstallOperation
function Install.continue(_)
  return { state = "manual", cancellable = true }
end

--- Retires noncommitted dispatcher state. The manual path owns no native
--- session or detached helper, so disposal is a no-op by construction.
function Install.dispose() end

--- Exposes an in-flight native attempt resumed at startup, if any.
--- Without an automatic backend no attempt can survive the process.
---@return nil
function Install.recover()
  return nil
end

--- Writes the clean-exit approval for desktop handoff. Without an
--- automatic backend there is no helper waiting on approval.
function Install.confirmExit() end

return Install
