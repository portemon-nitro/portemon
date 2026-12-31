-- One borrower's transactional membership over the shared session image
-- pool. The scope prepares one candidate set of distinct logical image
-- paths at the fixed clamped-nearest sampler, shares borrows with the
-- committed generation for overlapping paths, and returns a candidate
-- only once the whole set is held. Adoption marks the candidate
-- committed without releasing anything; the caller publishes its view
-- and then invokes the returned retirement closure to return old-only
-- borrows exactly once. The pool stays the sole physical owner: this
-- scope owns interests and pool tokens, never images, renderers, plans,
-- or semantic readiness decisions beyond the caller gate.

---@class MenuImageScopeCandidate
---@field images table<string, table<string, unknown>> fresh path-to-lease map for the candidate; treat as read-only

---@class MenuImageScopePool
---@field request fun(self: MenuImageScopePool, path: string, sampler: table<string, string>, priority: string): unknown
---@field poll fun(self: MenuImageScopePool, token: unknown): string, string?
---@field acquire fun(self: MenuImageScopePool, token: unknown): table<string, unknown>
---@field cancel fun(self: MenuImageScopePool, token: unknown): boolean
---@field release fun(self: MenuImageScopePool, lease: table<string, unknown>): boolean

---@class MenuImageScopePrepareResult
---@field kind string "pending", "ready", or "failed"
---@field candidate MenuImageScopeCandidate?
---@field error string?

---@class MenuImageScopeInternalCandidate
---@field paths string[] sorted distinct candidate paths
---@field pathSet table<string, boolean>
---@field tokens table<string, unknown> outstanding pool tokens by path
---@field held table<string, table<string, unknown>> acquired leases by path, committed shares included
---@field ready boolean
---@field publicCandidate MenuImageScopeCandidate?

---@class MenuImageScope
---@field _pool MenuImageScopePool borrowed shared image owner
---@field _closed boolean
---@field _committedLeases table<string, table<string, unknown>>
---@field _committedPaths string[] sorted committed paths
---@field _candidate MenuImageScopeInternalCandidate?
---@field _retiringLeases table<string, table<string, unknown>>?
---@field _retiringPaths string[] sorted old-only paths awaiting retirement
---@field _retirementOutstanding boolean
---@field _preparing boolean true while a preparation (and its gate) runs
local MenuImageScope = {}
MenuImageScope.__index = MenuImageScope

-- The one fixed sampler every scope request enrolls under: scope
-- membership keys by logical path only because sampling never varies.
local SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

---@param path unknown
---@param what string
local function checkPath(path, what)
  assert(type(path) == "string" and path ~= "", what .. " paths are nonempty logical image paths")
  local text = path --[[@as string]]
  assert(text:sub(1, 1) ~= "/", what .. " paths are relative logical image paths")
  assert(text:find("\\", 1, true) == nil, what .. " paths use forward separators only")
  assert(text:find("%c") == nil, what .. " paths carry no control characters")
  for segment in (text .. "/"):gmatch("([^/]*)/") do
    assert(segment ~= "" and segment ~= "." and segment ~= "..", what .. " paths are canonical relative paths")
  end
end

---@param paths string[]
---@return string[] sorted distinct paths
---@return table<string, boolean> path set
local function normalizePaths(paths)
  assert(type(paths) == "table", "image preparation paths are required")
  local count = 0
  for key in pairs(paths) do
    count = count + 1
    assert(type(key) == "number" and isInteger(key) and key >= 1 and key <= #paths, "image preparation paths are dense")
  end
  assert(count == #paths, "image preparation paths are dense")
  local seen = {}
  local out = {}
  for index = 1, #paths do
    local path = paths[index]
    checkPath(path, "image preparation")
    if seen[path] ~= true then
      seen[path] = true
      out[#out + 1] = path
    end
  end
  table.sort(out)
  return out, seen
end

---@param left table<string, boolean>
---@param right table<string, boolean>
---@param leftCount integer
---@param rightCount integer
---@return boolean
local function sameSet(left, right, leftCount, rightCount)
  if leftCount ~= rightCount then
    return false
  end
  for path in pairs(left) do
    if right[path] ~= true then
      return false
    end
  end
  return true
end

---@param pool unknown
---@return MenuImageScopePool
local function checkPool(pool)
  assert(type(pool) == "table", "an image scope borrows the shared image pool")
  local owner = pool --[[@as MenuImageScopePool]]
  assert(
    type(owner.request) == "function"
      and type(owner.poll) == "function"
      and type(owner.acquire) == "function"
      and type(owner.cancel) == "function"
      and type(owner.release) == "function",
    "an image scope borrows the shared image pool"
  )
  return owner
end

---@param pool MenuImageScopePool
---@param token unknown
---@return string? first cleanup failure
local function cancelToken(pool, token)
  local ok, err = pcall(pool.cancel, pool, token)
  if not ok then
    return tostring(err)
  end
  return nil
end

---@param pool MenuImageScopePool
---@param lease table<string, unknown>
---@return string? first cleanup failure
local function releaseLease(pool, lease)
  local ok, err = pcall(pool.release, pool, lease)
  if not ok then
    return tostring(err)
  end
  return nil
end

---@param self MenuImageScope
---@param candidate MenuImageScopeInternalCandidate detached candidate state
---@return string? first cleanup failure
local function unwindCandidate(self, candidate)
  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  for _, path in ipairs(candidate.paths) do
    local token = candidate.tokens[path]
    if token ~= nil then
      candidate.tokens[path] = nil
      track(cancelToken(self._pool, token))
    end
  end
  for _, path in ipairs(candidate.paths) do
    local lease = candidate.held[path]
    if lease ~= nil and self._committedLeases[path] ~= lease then
      candidate.held[path] = nil
      track(releaseLease(self._pool, lease))
    end
  end
  return firstFailure
end

---@param self MenuImageScope
---@param candidate MenuImageScopeInternalCandidate
---@param primary string operational cause
---@return MenuImageScopePrepareResult failed outcome
local function failCandidate(self, candidate, primary)
  if self._candidate == candidate then
    self._candidate = nil
  end
  local cleanup = unwindCandidate(self, candidate)
  if cleanup ~= nil then
    return { kind = "failed", error = primary .. "; " .. cleanup }
  end
  return { kind = "failed", error = primary }
end

---@param pool MenuImageScopePool
---@return MenuImageScope
function MenuImageScope.new(pool)
  return setmetatable({
    _pool = checkPool(pool),
    _closed = false,
    _committedLeases = {},
    _committedPaths = {},
    _candidate = nil,
    _retiringLeases = nil,
    _retiringPaths = {},
    _retirementOutstanding = false,
    _preparing = false,
  }, MenuImageScope)
end

---@param self MenuImageScope
---@param paths string[] distinct logical image paths; duplicates collapse
---@param allowance { remaining: integer } shared budget, one credit per new request and per acquisition
---@param gate (fun(path: string): boolean, string?)? readiness gate for absent paths only
---@return MenuImageScopePrepareResult preparation outcome
local function prepareScope(self, paths, allowance, gate)
  assert(not self._closed, "preparing images on a released scope is forbidden")
  assert(not self._retirementOutstanding, "preparing images before the outstanding retirement drains is forbidden")
  assert(gate == nil or type(gate) == "function", "image preparation gate is a function")
  assert(
    type(allowance) == "table" and isInteger(allowance.remaining) and allowance.remaining >= 0,
    "image preparation allowance carries a nonnegative integer budget"
  )
  local sorted, pathSet = normalizePaths(paths)

  local candidate = self._candidate
  if candidate ~= nil and not sameSet(candidate.pathSet, pathSet, #candidate.paths, #sorted) then
    self._candidate = nil
    local cleanup = unwindCandidate(self, candidate)
    if cleanup ~= nil then
      return { kind = "failed", error = cleanup }
    end
    candidate = nil
  end
  if candidate == nil then
    candidate = { paths = sorted, pathSet = pathSet, tokens = {}, held = {}, ready = false, publicCandidate = nil }
    for _, path in ipairs(sorted) do
      local committed = self._committedLeases[path]
      if committed ~= nil then
        candidate.held[path] = committed
      end
    end
    self._candidate = candidate
  end
  if candidate.ready then
    return { kind = "ready", candidate = assert(candidate.publicCandidate, "a ready candidate carries its image map") }
  end

  local pool = self._pool
  local blocked = false
  for _, path in ipairs(candidate.paths) do
    if candidate.held[path] == nil and candidate.tokens[path] == nil then
      -- Fresh enrollment is charged before the gate runs: an exhausted
      -- round starts no new semantic work, while already-enrolled
      -- tokens still poll below for free.
      if allowance.remaining <= 0 then
        blocked = true
        break
      end
      local gatePending = false
      if gate ~= nil then
        local ok, admitted, cause = pcall(gate, path)
        if not ok then
          return failCandidate(self, candidate, tostring(admitted))
        end
        if admitted ~= true then
          if type(cause) == "string" and cause ~= "" then
            return failCandidate(self, candidate, cause)
          end
          gatePending = true
          blocked = true
        end
      end
      if not gatePending then
        if allowance.remaining <= 0 then
          blocked = true
          break
        end
        allowance.remaining = allowance.remaining - 1
        local ok, token = pcall(pool.request, pool, path, SAMPLER, "demand")
        if not ok then
          return failCandidate(self, candidate, tostring(token))
        end
        if token == nil then
          return failCandidate(self, candidate, "image preparation request returns no token for " .. path)
        end
        candidate.tokens[path] = token
      end
    end
  end

  local readyPaths = {}
  for _, path in ipairs(candidate.paths) do
    local token = candidate.tokens[path]
    if token ~= nil then
      local ok, status, cause = pcall(pool.poll, pool, token)
      if not ok then
        return failCandidate(self, candidate, tostring(status))
      end
      if status == "failed" then
        local message = type(cause) == "string" and cause ~= "" and cause or "image preparation failed at " .. path
        return failCandidate(self, candidate, message)
      end
      if status == "ready" then
        readyPaths[#readyPaths + 1] = path
      elseif status == "pending" then
        blocked = true
      else
        return failCandidate(self, candidate, "image preparation reports an unknown status at " .. path)
      end
    end
  end
  if blocked then
    return { kind = "pending" }
  end

  for _, path in ipairs(readyPaths) do
    if allowance.remaining <= 0 then
      return { kind = "pending" }
    end
    allowance.remaining = allowance.remaining - 1
    local token = candidate.tokens[path]
    local ok, lease = pcall(pool.acquire, pool, token)
    if not ok then
      return failCandidate(self, candidate, tostring(lease))
    end
    candidate.tokens[path] = nil
    if lease == nil then
      return failCandidate(self, candidate, "image preparation acquires no lease for " .. path)
    end
    candidate.held[path] = lease --[[@as table<string, unknown> ]]
  end

  for _, path in ipairs(candidate.paths) do
    if candidate.held[path] == nil then
      return { kind = "pending" }
    end
  end
  local images = {}
  for _, path in ipairs(candidate.paths) do
    images[path] = candidate.held[path]
  end
  local publicCandidate = { images = images }
  candidate.publicCandidate = publicCandidate
  candidate.ready = true
  return { kind = "ready", candidate = publicCandidate }
end

-- Preparation is non-reentrant: the caller gate runs inside the
-- transaction, so it may not discard, release, adopt, or nest another
-- preparation. Those calls fail before any mutation and the busy flag
-- always resets, even when the gate or pool raises.
---@param paths string[] distinct logical image paths; duplicates collapse
---@param allowance { remaining: integer } shared budget, one credit per new request and per acquisition
---@param gate (fun(path: string): boolean, string?)? readiness gate for absent paths only
---@return MenuImageScopePrepareResult preparation outcome
function MenuImageScope:prepare(paths, allowance, gate)
  assert(not self._preparing, "image preparation is not reentrant")
  self._preparing = true
  local ok, result = pcall(prepareScope, self, paths, allowance, gate)
  self._preparing = false
  if not ok then
    error(result, 0)
  end
  return result
end

---@param candidate MenuImageScopeCandidate the current ready candidate from this scope
---@return fun(): string? single-use idempotent retirement closure for old-only borrows
function MenuImageScope:adopt(candidate)
  assert(not self._preparing, "adopting an image candidate during preparation is forbidden")
  assert(not self._closed, "adopting an image candidate on a released scope is forbidden")
  assert(not self._retirementOutstanding, "adopting before the outstanding retirement drains is forbidden")
  local current = self._candidate
  assert(
    type(candidate) == "table" and current ~= nil and current.ready and current.publicCandidate == candidate,
    "only the current ready candidate can be adopted"
  )

  local retiring = {}
  local retiringPaths = {}
  for _, path in ipairs(self._committedPaths) do
    local lease = self._committedLeases[path]
    if lease ~= nil and current.held[path] ~= lease then
      retiring[path] = lease
      retiringPaths[#retiringPaths + 1] = path
    end
  end
  self._committedLeases = current.held
  self._committedPaths = current.paths
  self._candidate = nil
  self._retiringLeases = retiring
  self._retiringPaths = retiringPaths
  self._retirementOutstanding = true

  local drained = false
  ---@return string? first retirement cleanup failure
  local function retireOldOnly()
    if drained then
      return nil
    end
    drained = true
    if self._closed or self._retiringLeases ~= retiring then
      return nil
    end
    self._retiringLeases = nil
    self._retiringPaths = {}
    self._retirementOutstanding = false
    local firstFailure = nil
    for _, path in ipairs(retiringPaths) do
      local failure = releaseLease(self._pool, retiring[path])
      if failure ~= nil and firstFailure == nil then
        firstFailure = failure
      end
    end
    return firstFailure
  end
  return retireOldOnly
end

---@return string? first candidate cleanup failure
function MenuImageScope:discard()
  assert(not self._preparing, "discarding image interests during preparation is forbidden")
  if self._closed then
    return nil
  end
  local candidate = self._candidate
  if candidate == nil then
    return nil
  end
  self._candidate = nil
  return unwindCandidate(self, candidate)
end

---@return string? first cleanup failure
function MenuImageScope:release()
  assert(not self._preparing, "releasing an image scope during preparation is forbidden")
  if self._closed then
    return nil
  end
  self._closed = true
  local candidate = self._candidate
  local committedLeases = self._committedLeases
  local committedPaths = self._committedPaths
  local retiringLeases = self._retiringLeases
  local retiringPaths = self._retiringPaths
  self._candidate = nil
  self._committedLeases = {}
  self._committedPaths = {}
  self._retiringLeases = nil
  self._retiringPaths = {}
  self._retirementOutstanding = false

  local firstFailure = nil
  local function track(failure)
    if failure ~= nil and firstFailure == nil then
      firstFailure = failure
    end
  end
  if candidate ~= nil then
    for _, path in ipairs(candidate.paths) do
      local token = candidate.tokens[path]
      if token ~= nil then
        track(cancelToken(self._pool, token))
      end
    end
  end
  local seen = {}
  local function releaseOnce(lease)
    if lease ~= nil and seen[lease] ~= true then
      seen[lease] = true
      track(releaseLease(self._pool, lease))
    end
  end
  if retiringLeases ~= nil then
    for _, path in ipairs(retiringPaths) do
      releaseOnce(retiringLeases[path])
    end
  end
  for _, path in ipairs(committedPaths) do
    releaseOnce(committedLeases[path])
  end
  if candidate ~= nil then
    for _, path in ipairs(candidate.paths) do
      local lease = candidate.held[path]
      if committedLeases[path] ~= lease then
        releaseOnce(lease)
      end
    end
  end
  return firstFailure
end

return MenuImageScope
