-- Deterministic stand-in for the session-scoped shared GPU image owner used
-- by field scene acceptance tests. Logical texture requests resolve to one
-- physical image per texture path plus immutable sampler state, borrowers
-- hold explicit leases, and the last returned lease leaves the physical
-- image idle until prune reclaims it exactly once. Returned leases expose
-- the borrowed image on `.image`, matching the borrowing contract scene
-- owners code against, and carry the production pool-lease draw surface
-- (`draw`/`drawQuad` through the shared exact sampler) so renderer tests
-- exercise the same draw path as production. Nothing here touches love or
-- a worker; uploads are counted so tests can prove a texture resolved once
-- across scenes.

local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")

---@class SharedImagePoolFake.Physical
---@field image table<string, unknown>
---@field leases integer
---@field path string
---@field sampler table<string, string>

---@class SharedImagePoolFake
---@field uploads integer physical images constructed so far
local SharedImagePoolFake = {}
SharedImagePoolFake.__index = SharedImagePoolFake

-- One physical identity: the texture path plus the full immutable sampler
-- state, so identical pixels sampled differently never alias.
---@param path string
---@param sampler table<string, string>
---@return string
-- One generated texture reference as a stable identity: a PNG path or the
-- named texture/palette pair a native texture-bank selector carries.
---@param source string|table
---@return string
local function sourceIdentity(source)
  if type(source) == "string" then
    return source
  end
  return string.format("%s#%s#%s", source.file, tostring(source.textureName), tostring(source.paletteName))
end

local function keyFor(path, sampler)
  return table.concat({
    sourceIdentity(path),
    "|",
    sampler.wrapX,
    "|",
    sampler.wrapY,
    "|",
    sampler.minFilter or "nearest",
    "|",
    sampler.magFilter or "nearest",
  }, "")
end

local function fakeImage()
  local image = { released = false, releaseCount = 0 }
  function image:setFilter() end
  function image:setWrap() end
  -- Real lease images always carry their decoded dimensions; pooled
  -- renderers build quads from them, so the stand-in does too.
  function image:getWidth()
    return 64
  end
  function image:getHeight()
    return 32
  end
  function image:getDimensions()
    return 64, 32
  end
  function image:release()
    self.released = true
    self.releaseCount = self.releaseCount + 1
  end
  return image
end

---@return SharedImagePoolFake
---@param opts { preparation: { queue: table, decoded: table } }?
---@return SharedImagePoolFake
function SharedImagePoolFake.new(opts)
  opts = opts or {}
  return setmetatable({
    uploads = 0,
    _requests = {},
    _nextToken = 0,
    _physicals = {},
    _failAfter = nil,
    -- The borrowed CPU preparation a real session image owner exposes to the
    -- scene GPU pool. Texture-only fixtures never read through it; a suite
    -- that realizes prepared geometry injects its own pair, and otherwise the
    -- pair exists so construction runs the same required capability.
    _preparation = opts.preparation or { queue = {}, decoded = {} },
  }, SharedImagePoolFake)
end

-- The stable borrowed CPU-owner record the scene GPU pool resolves when it
-- has no explicit pair.
---@return { queue: table, decoded: table }
function SharedImagePoolFake:preparation()
  return self._preparation
end

-- Fail staged requests once the pool has published `count` physical images:
-- poll reports "failed" with `message` instead of staging further
-- textures, so a borrowing scene can prove its construction rollback
-- returns already-borrowed leases and publishes nothing new. Clear with
-- clearFailure; requests staged before the threshold stay acquirable.
---@param count integer
---@param message string?
function SharedImagePoolFake:failAfterUploads(count, message)
  assert(type(count) == "number" and count >= 0 and count % 1 == 0, "failure threshold is required")
  self._failAfter = { count = count, message = message or "injected shared image failure" }
end

function SharedImagePoolFake:clearFailure()
  self._failAfter = nil
end

-- Declare one staged ticket a current need. The fake stages synchronously, so
-- promotion has no scheduling effect; it exists so the shared owner's required
-- promote capability is modeled exactly as production composes it.
---@param token integer
function SharedImagePoolFake:promote(token)
  assert(self._requests[token] ~= nil, "unknown shared image token")
end

-- Record logical interest in one texture under one immutable sampler state.
-- Returns an opaque token; the fake stages synchronously, so poll is ready.
---@param logicalPath string|table
---@param sampler table<string, string>
---@param _priority string?
---@return integer
function SharedImagePoolFake:request(logicalPath, sampler, _priority)
  assert(type(logicalPath) == "string" or type(logicalPath) == "table", "shared image reference is required")
  assert(
    type(sampler) == "table" and type(sampler.wrapX) == "string" and type(sampler.wrapY) == "string",
    "shared image request needs an immutable sampler state"
  )
  self._nextToken = self._nextToken + 1
  local token = self._nextToken
  self._requests[token] = { state = "staged", physicalKey = keyFor(logicalPath, sampler) }
  return token
end

---@param token integer
---@return string status "ready", "failed" once the failure threshold tripped
---@return string? failure the injected failure message when status is "failed"
function SharedImagePoolFake:poll(token)
  local request = assert(self._requests[token], "unknown image request token")
  if request.state == "cancelled" then
    error("image request was cancelled", 0)
  end
  if request.state == "staged" and self._failAfter ~= nil and self.uploads >= self._failAfter.count then
    return "failed", self._failAfter.message
  end
  return "ready"
end

---@class SharedImagePoolFake.SeedHandle
---@field image table<string, unknown> pre-realized source image adopted as the physical pair
---@field palette table<string, unknown>? pre-realized exact palette, required for indexed seeds
---@field kind "r8"|"rgba8"? payload representation of the seeded image
---@field width integer? decoded source width in pixels
---@field height integer? decoded source height in pixels

-- Pre-register one physical pair for a texture path plus sampler state,
-- modelling already-classified content a worker would have staged: later
-- compatible requests adopt the seeded image instead of constructing a
-- new one, and adoption never counts as an upload. Suites that must draw
-- exact synthetic pixels the worker cannot see (main-thread-only test
-- caches) realize the image on the main thread and seed it here, keeping
-- real borrow, return, and prune semantics. A second seed for a live
-- identity fails loudly instead of aliasing.
---@param path string logical texture path
---@param sampler table<string, string> immutable sampler state, matching the borrower's exactly
---@param handle SharedImagePoolFake.SeedHandle pre-realized pair behind the identity
function SharedImagePoolFake:seedPhysical(path, sampler, handle)
  assert(type(path) == "string", "seeded physical path is required")
  assert(
    type(sampler) == "table" and type(sampler.wrapX) == "string" and type(sampler.wrapY) == "string",
    "seeded physical needs an immutable sampler state"
  )
  assert(type(handle) == "table" and handle.image ~= nil, "seeded physical needs its image")
  local key = keyFor(path, sampler)
  assert(self._physicals[key] == nil, "seeded physical image is already published: " .. path)
  self._physicals[key] = {
    image = handle.image,
    palette = handle.palette,
    kind = handle.kind,
    width = handle.width,
    height = handle.height,
    leases = 0,
  }
end

-- Borrow one staged request as an immutable lease record and consume the
-- ticket, matching the shared owner's single-use interest: the first
-- request for an identity constructs its physical image; later compatible
-- requests adopt the live image, so identical textures under matching
-- sampler state resolve to one image. Fails loudly before staging, after
-- cancellation, or on a second acquisition of the same token.
---@param token integer
---@return table<string, unknown>
function SharedImagePoolFake:acquire(token)
  local request = assert(self._requests[token], "unknown image request token")
  if request.state == "cancelled" then
    error("image request was cancelled", 0)
  end
  assert(request.state == "staged", "image request is not ready: " .. tostring(request.state))
  local key = assert(request.physicalKey, "staged image request has no physical identity")
  local physical = self._physicals[key]
  if physical == nil then
    physical = { image = fakeImage(), width = 64, height = 32, leases = 0 }
    self._physicals[key] = physical
    self.uploads = self.uploads + 1
  end
  physical.leases = physical.leases + 1
  self._requests[token] = nil
  return setmetatable({
    image = physical.image,
    palette = physical.palette,
    kind = physical.kind,
    width = physical.width,
    height = physical.height,
    physicalKey = key,
    _pool = self,
    _released = false,
  }, ImageAssetPool.Lease)
end

-- Drop logical interest in one request that never reached a lease.
-- Staged-but-unacquired records are forgotten; consumed or unknown
-- tokens report false and change nothing. Total: never fails.
---@param token integer
---@return boolean true when interest was dropped
function SharedImagePoolFake:cancel(token)
  local request = self._requests[token]
  if request == nil then
    return false
  end
  self._requests[token] = nil
  return true
end

-- Return one lease borrow. The first return releases the borrow and reports
-- true; repeating it reports false without side effects. A lease from
-- another pool fails loudly. The physical image stays resident (idle) once
-- its last lease returns; prune reclaims idle images.
---@param lease table<string, unknown>
---@return boolean
function SharedImagePoolFake:release(lease)
  assert(lease ~= nil and lease._pool == self, "image lease belongs to another pool")
  if lease._released then
    return false
  end
  lease._released = true
  local physical = assert(self._physicals[lease.physicalKey], "physical image left the pool under its lease")
  physical.leases = physical.leases - 1
  assert(physical.leases >= 0, "image lease returned more times than it was acquired")
  return true
end

-- Reclaim every physical image with no outstanding lease, oldest request
-- order is irrelevant to this fake; borrowed images stay resident.
-- Reports the evicted count.
---@return integer
function SharedImagePoolFake:prune()
  local evicted = 0
  for key, physical in pairs(self._physicals) do
    if physical.leases == 0 then
      physical.image:release()
      self._physicals[key] = nil
      evicted = evicted + 1
    end
  end
  return evicted
end

-- Cancel every unstaged request and release retained physical images
-- exactly once. Late acquisitions afterwards fail loudly.
function SharedImagePoolFake:dispose()
  for _, request in pairs(self._requests) do
    if request.state == "staged" then
      request.state = "cancelled"
    end
  end
  for key, physical in pairs(self._physicals) do
    physical.image:release()
    self._physicals[key] = nil
  end
end

-- Census for ownership assertions: live physical images and outstanding
-- lease borrows.
---@return { physicalImages: integer, outstandingLeases: integer }
function SharedImagePoolFake:stats()
  local physicalImages, outstandingLeases = 0, 0
  for _, physical in pairs(self._physicals) do
    physicalImages = physicalImages + 1
    outstandingLeases = outstandingLeases + physical.leases
  end
  return { physicalImages = physicalImages, outstandingLeases = outstandingLeases }
end

-- The live physical image for one texture path plus sampler, or nil when
-- that identity was never published or was already pruned.
---@param path string
---@param sampler table<string, string>
---@return table<string, unknown>?
function SharedImagePoolFake:findPhysical(path, sampler)
  local physical = self._physicals[keyFor(path, sampler)]
  return physical and physical.image or nil
end

return SharedImagePoolFake
