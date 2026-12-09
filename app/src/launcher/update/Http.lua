-- App-private async GET-to-file owner. Routes each request to the mobile
-- native bridge when the packaged host exposes it, and to the desktop
-- curl child otherwise. Exactly one live request per owner; terminal
-- states are consumed once and never republished after cancellation.

local Http = {}
Http.__index = Http

---@class HttpNativeBridgeSystem: love.system
---@field startUpdateDownload function project download start
---@field pollUpdateDownload function latest transfer status poll
---@field cancelUpdateDownload function transfer retirement

---@class HttpNativeBridge
---@field startUpdateDownload function project download start
---@field pollUpdateDownload function latest transfer status poll
---@field cancelUpdateDownload function transfer retirement

---@class HttpTransferStatus
---@field state string working|done|error|cancelled
---@field bytes integer? staged byte count when known
---@field sha256 string? lowercase digest of the closed file
---@field message string? human-readable failure detail

---@return HttpNativeBridge? native bridge when the host exposes the download entrypoints
local function nativeBridge()
  if love == nil or love.system == nil then
    return nil
  end
  local system = love.system
  ---@cast system HttpNativeBridgeSystem
  if
    type(system.startUpdateDownload) == "function"
    and type(system.pollUpdateDownload) == "function"
    and type(system.cancelUpdateDownload) == "function"
  then
    return {
      startUpdateDownload = system.startUpdateDownload,
      pollUpdateDownload = system.pollUpdateDownload,
      cancelUpdateDownload = system.cancelUpdateDownload,
    }
  end
  return nil
end

---@param url unknown
---@return boolean
local function isReleaseUrl(url)
  if type(url) ~= "string" then
    return false
  end
  if url:find("^https://", 1) == nil then
    return false
  end
  return url:find("^https://api%.github%.com/repos/portemon%-nitro/portemon/", 1) ~= nil
    or url:find("^https://github%.com/portemon%-nitro/portemon/", 1) ~= nil
end

---@param relativePath unknown
---@return boolean
local function isStagedPath(relativePath)
  if type(relativePath) ~= "string" then
    return false
  end
  if relativePath:find("%.%.", 1, true) ~= nil or relativePath:sub(1, 1) == "/" then
    return false
  end
  return relativePath:match("^updates/[0-9a-f]+/[^/]+$") ~= nil
end

function Http.new()
  local desktop = nil
  local ok, module = pcall(require, "app.src.launcher.update.DesktopHttp")
  if ok then
    desktop = module.new()
  end
  return setmetatable({
    _sequence = 0,
    _requests = {},
    _desktop = desktop,
  }, Http)
end

---@param url string canonical project URL, never UI or mod text
---@param relativePath string attempt-owned stage path
---@param limitBytes integer bound for the transfer
---@param timeoutSeconds integer total deadline
---@param expectedSha256 string? lowercase digest the closed file must carry
---@return string? requestId
---@return string? failure
function Http:start(url, relativePath, limitBytes, timeoutSeconds, expectedSha256)
  if not isReleaseUrl(url) then
    return nil, "only the project release account is allowed"
  end
  if not isStagedPath(relativePath) then
    return nil, "only attempt-owned stage paths are allowed"
  end
  if type(limitBytes) ~= "number" or limitBytes % 1 ~= 0 or limitBytes <= 0 then
    return nil, "the transfer needs a positive byte bound"
  end
  if type(timeoutSeconds) ~= "number" or timeoutSeconds <= 0 or timeoutSeconds ~= timeoutSeconds then
    return nil, "the transfer needs a positive deadline"
  end
  if expectedSha256 ~= nil and type(expectedSha256) ~= "string" then
    return nil, "the expected digest is malformed"
  end
  for _, live in pairs(self._requests) do
    if not live.consumed then
      return nil, "one request at a time"
    end
  end
  local bridge = nativeBridge()
  if bridge ~= nil then
    self._sequence = self._sequence + 1
    local id = "native-" .. tostring(self._sequence)
    local token, failure =
      bridge.startUpdateDownload(url, relativePath, limitBytes, timeoutSeconds, expectedSha256 ~= nil)
    if token == nil then
      return nil, failure or "the native transfer refused the request"
    end
    self._requests[id] = { kind = "native", token = token, consumed = false }
    return id
  end
  if self._desktop == nil then
    return nil, "no transfer facility on this host"
  end
  local id, failure = self._desktop:start(url, relativePath, limitBytes, timeoutSeconds, expectedSha256)
  if id == nil then
    return nil, failure
  end
  self._sequence = self._sequence + 1
  local alias = "desktop-" .. tostring(self._sequence)
  self._requests[alias] = { kind = "desktop", token = id, consumed = false }
  return alias
end

---@param id string
---@return HttpTransferStatus status with state working|done|error|cancelled and byte counts
function Http:poll(id)
  local request = self._requests[id]
  if request == nil or request.consumed then
    return { state = "cancelled", bytes = 0 }
  end
  local bridge = request.kind == "native" and nativeBridge() or nil
  local status
  if bridge ~= nil then
    local ok, result = pcall(bridge.pollUpdateDownload)
    if not ok then
      status = { state = "error", bytes = 0, message = "the native transfer failed" }
    elseif result == nil then
      status = { state = "working" }
    elseif type(result) ~= "table" then
      status = { state = "error", bytes = 0, message = "the transfer failed" }
    elseif result.token ~= request.token then
      -- The native slot now belongs to a successor request. With one
      -- native owner this is impossible for a live request: fail closed
      -- instead of reporting working forever with no remaining source.
      status = { state = "error", bytes = 0, message = "the transfer failed" }
    elseif result.kind == "done" then
      status = { state = "done", bytes = result.bytes, sha256 = result.sha256 }
      if type(result.message) == "string" and result.message ~= "" then
        status.message = result.message
      end
    elseif result.kind == "working" then
      -- Incremental progress while the native worker streams: the byte
      -- count advances the determinate progress without consuming.
      status = { state = "working", bytes = result.bytes or 0 }
    elseif result.kind == "error" then
      status = { state = "error", bytes = result.bytes or 0, message = result.message }
    elseif result.kind == "cancelled" then
      status = { state = "cancelled", bytes = 0 }
    else
      status = { state = "error", bytes = 0, message = "the transfer failed" }
    end
  else
    status = self._desktop:poll(request.token)
  end
  if type(status) ~= "table" or type(status.state) ~= "string" then
    status = { state = "error", bytes = 0, message = "the transfer failed" }
  end
  if status.state == "done" or status.state == "error" or status.state == "cancelled" then
    -- Terminal consumption retires the Lua owner; the native slot was
    -- already freed by publish/cancel, so no second poll is required.
    request.consumed = true
    self._requests[id] = nil
  end
  return status
end

---@param id string
---@return boolean accepted
function Http:cancel(id)
  local request = self._requests[id]
  if request == nil then
    return false
  end
  local bridge = request.kind == "native" and nativeBridge() or nil
  if bridge ~= nil then
    -- Retire the native slot before forgetting the Lua owner so a
    -- subsequent start never observes a stale pending transfer.
    local ok, accepted = pcall(bridge.cancelUpdateDownload)
    self._requests[id] = nil
    return ok and accepted == true
  end
  if self._desktop ~= nil then
    self._desktop:cancel(request.token)
  end
  self._requests[id] = nil
  return true
end

function Http:dispose()
  for id in pairs(self._requests) do
    self:cancel(id)
  end
  if self._desktop ~= nil then
    self._desktop:dispose()
  end
end

return Http
