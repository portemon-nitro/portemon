-- Companion visual publication over the shared image scope: a pending
-- or failed candidate never disturbs the committed visual, a superseded
-- candidate can never publish, switching companions retires the old
-- leases exactly once, and close returns every borrow. Preparation and
-- conversion happen only on the prepare path; reading the committed
-- visual performs no pool or texture work. Path-backed retail frames
-- stand in for prepared scene and sprite art over the shared pool fake.

local Assert = require("tests.support.Assert")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local OWNER_MODULE = "game.hgss.src.pokewalker.PokewalkerVisuals"

local T = {}

---@param behavior string missing companion visual behavior under test
---@return table the loaded companion visual owner
local function requirePresent(behavior)
  local ok, loaded = pcall(require, OWNER_MODULE)
  Assert.isTrue(
    ok,
    "scoped companion visual publication must exist so stale art can never replace the visible companion: "
      .. behavior
      .. " ("
      .. tostring(loaded)
      .. ")"
  )
  assert(loaded ~= nil, "the companion visual owner module loads")
  return loaded --[[@as table]]
end

local SCENE_A = "assets/generated/pokewalker/course-0-scene.g4im"
local SCENE_B = "assets/generated/pokewalker/course-1-scene.g4im"
local RETAIL_A = "assets/generated/pokewalker/retail-a.g4im"
local RETAIL_B = "assets/generated/pokewalker/retail-b.g4im"
local RETAIL_C = "assets/generated/pokewalker/retail-c.g4im"
local RETAIL_D = "assets/generated/pokewalker/retail-d.g4im"

---@return table synthetic validated course catalog in the semantic cache shape
local function catalog()
  return {
    courses = {
      [0] = { id = 0, name = "Course Zero", description = "First course.", requiredWatts = 0, scene = SCENE_A },
      [1] = { id = 1, name = "Course One", description = "Second course.", requiredWatts = 0, scene = SCENE_B },
    },
  }
end

-- Wraps the shared pool fake at its real borrow boundary: readiness and
-- failure are scripted per path, and every request, acquire, cancel, and
-- release is counted per logical path so ownership settles are exact.
---@return table pool instrumented pool
---@return table state census and scripted faults
local function instrumentedPool()
  local inner = SharedImagePoolFake.new()
  local state = {
    inner = inner,
    pending = {},
    failPoll = {},
    requests = {},
    acquires = {},
    cancels = {},
    released = {},
    pathByToken = {},
    pathByLease = {},
  }
  local pool = {}
  function pool:request(path, sampler, priority)
    local token = inner:request(path, sampler, priority)
    state.pathByToken[token] = path
    state.requests[path] = (state.requests[path] or 0) + 1
    return token
  end
  function pool:poll(token)
    local path = assert(state.pathByToken[token], "companion preparation polls only enrolled tokens")
    if state.failPoll[path] then
      return "failed", "injected poll failure at " .. path
    end
    if state.pending[path] then
      return "pending"
    end
    return inner:poll(token)
  end
  function pool:acquire(token)
    local path = assert(state.pathByToken[token], "companion preparation acquires only enrolled tokens")
    local lease = inner:acquire(token)
    state.pathByLease[lease] = path
    state.acquires[path] = (state.acquires[path] or 0) + 1
    return lease
  end
  function pool:cancel(token)
    local path = state.pathByToken[token]
    if path ~= nil then
      state.cancels[path] = (state.cancels[path] or 0) + 1
    end
    return inner:cancel(token)
  end
  function pool:release(lease)
    local path = assert(state.pathByLease[lease], "companion preparation returns only acquired leases")
    local released = inner:release(lease)
    if released then
      state.released[path] = (state.released[path] or 0) + 1
    end
    return released
  end
  return pool, state
end

---@param counts table<string, integer>
---@param path string
---@return integer count
local function countOf(counts, path)
  return counts[path] or 0
end

---@param pool table instrumented pool
---@return table owner companion visual owner with no graphics surface needed
local function newOwner(pool)
  local Owner = requirePresent("prepare, commit, and close over the shared scope")
  return Owner.new({ imagePool = pool, catalog = catalog() })
end

-- The scope enrolls every path under one fixed sampler, so the fake's
-- physical image for a path is reachable under the same shape.
---@return table sampler the scope sampler shape
local function poolSampler()
  return { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
end

-- Permissive graphics stand-in realizing CPU frames as countable images.
---@return table graphics fake with an image census
local function stubGraphics()
  local images = {}
  local graphics = { images = images }
  function graphics.newImage()
    local image = { released = false, releaseCount = 0 }
    function image:getWidth()
      return 2
    end
    function image:getHeight()
      return 2
    end
    function image:getDimensions()
      return 2, 2
    end
    function image:setFilter() end
    function image:setWrap() end
    function image:release()
      self.released = true
      self.releaseCount = self.releaseCount + 1
    end
    images[#images + 1] = image
    return image
  end
  return graphics
end

---@param pool table instrumented pool
---@param graphics table graphics fake
---@return table owner companion visual owner with a graphics surface
local function newOwnerWithGraphics(pool, graphics)
  local Owner = requirePresent("prepare, commit, and close over the shared scope")
  return Owner.new({ imagePool = pool, graphics = graphics, catalog = catalog() })
end

---@param courseId integer?
---@return table demand converted companion demand over one flat CPU icon
local function convertedDemand(courseId)
  local pixels = string.rep(string.char(30, 30, 30, 255), 4)
  return {
    courseId = courseId or 0,
    appearance = {
      identity = "MONX/f0",
      fingerprint = "x-v1",
      originalAppearance = false,
      icon = {
        frames = {
          { width = 2, height = 2, pixels = pixels, durationTicks = 3 },
          { width = 2, height = 2, pixels = pixels, durationTicks = 3 },
        },
      },
    },
  }
end

---@param identity string effective appearance identity
---@param fingerprint string resolved content fingerprint
---@param retailPath string path-backed retail sprite image
---@return table demand one companion visual demand for the course
local function retailDemand(identity, fingerprint, retailPath, courseId)
  return {
    courseId = courseId or 0,
    appearance = {
      identity = identity,
      fingerprint = fingerprint,
      originalAppearance = true,
      retail = {
        frames = {
          -- The pool fake realizes 64x32 images, so path-backed frames
          -- declare that geometry.
          { image = retailPath, width = 64, height = 32, durationTicks = 4 },
        },
      },
    },
  }
end

---@param owner table companion visual owner
---@param demand table
---@return table outcome
local function prepare(owner, demand)
  return owner:prepare(demand, { remaining = 64 })
end

function T.pending_and_failed_candidates_never_replace_the_committed_visual()
  local pool, state = instrumentedPool()
  local owner = newOwner(pool)

  -- Gentle first publication: pending holds nothing committed, and a
  -- pending outcome can never publish.
  state.pending[RETAIL_A] = true
  local pending = prepare(owner, retailDemand("MONA/f0", "a-v1", RETAIL_A))
  Assert.equal(pending.kind, "pending", "a delayed sprite keeps preparation pending")
  Assert.isNil(owner:visual(), "nothing is committed while the first candidate is pending")
  Assert.isFalse(owner:commit(pending), "a pending candidate can never publish")

  state.pending[RETAIL_A] = nil
  local readyA = prepare(owner, retailDemand("MONA/f0", "a-v1", RETAIL_A))
  Assert.equal(readyA.kind, "ready", "the candidate prepares once its sprite arrives: " .. tostring(readyA.error))
  local publishA = owner:commit(readyA)
  Assert.isTrue(publishA ~= false and publishA ~= nil, "a ready candidate publishes")
  local committedA = owner:visual()
  Assert.notNil(committedA, "the committed visual is readable after publication")
  Assert.equal(committedA.clip.frames[1].visual.image, RETAIL_A, "the committed clip names the published sprite")
  Assert.equal(countOf(state.requests, RETAIL_A), 1, "the sprite borrowed exactly once")
  Assert.isTrue(countOf(state.requests, SCENE_A) >= 1, "the course scene borrowed through the same scope")
  Assert.notNil(committedA.images[RETAIL_A], "the committed visual paints the sprite lease image")
  Assert.notNil(committedA.images[SCENE_A], "the committed visual paints the course scene lease image")
  Assert.isTrue(
    committedA.images[RETAIL_A] == state.inner:findPhysical(RETAIL_A, poolSampler()),
    "the sprite image is the borrowed lease's own image"
  )
  Assert.isTrue(
    committedA.images[SCENE_A] == state.inner:findPhysical(SCENE_A, poolSampler()),
    "the scene image is the borrowed lease's own image"
  )
  Assert.isNil(committedA.frameImages[1], "a path-backed frame carries no realized frame image")
  local heldWithA = state.inner:stats().outstandingLeases
  Assert.isTrue(heldWithA >= 1, "publication holds its borrows")

  -- A failed replacement: the committed visual survives identical, the
  -- failed candidate's own borrows return, and publishing it is refused.
  state.failPoll[RETAIL_B] = true
  local failed = prepare(owner, retailDemand("MONB/f0", "b-v1", RETAIL_B, 1))
  Assert.equal(failed.kind, "failed", "a failed sprite poll fails the candidate")
  Assert.isTrue(
    type(failed.error) == "string" and failed.error ~= "",
    "the failed candidate carries its cause"
  )
  Assert.isTrue(owner:visual() == committedA, "failure preserves the committed visual identity")
  Assert.isFalse(owner:commit(failed), "a failed candidate can never publish")
  Assert.isTrue(owner:visual() == committedA, "refused publication leaves the committed visual untouched")
  Assert.equal(
    state.inner:stats().outstandingLeases,
    heldWithA,
    "the failed candidate returns its own borrows and keeps the committed set"
  )
  Assert.equal(countOf(state.released, RETAIL_A), 0, "failure never returns a committed borrow")

  -- The retry succeeds; committing it retires the old sprite exactly
  -- once while the new set stays held.
  state.failPoll[RETAIL_B] = nil
  local readyB = prepare(owner, retailDemand("MONB/f0", "b-v1", RETAIL_B, 1))
  Assert.equal(readyB.kind, "ready", "the retried candidate prepares: " .. tostring(readyB.error))
  Assert.isTrue(owner:visual() == committedA, "a ready candidate is invisible until commit")
  Assert.isTrue(owner:commit(readyB) ~= false, "the retried candidate publishes")
  local committedB = owner:visual()
  Assert.isTrue(committedB ~= committedA, "publication installs the replacement visual")
  Assert.equal(committedB.clip.frames[1].visual.image, RETAIL_B, "the replacement clip names the new sprite")
  Assert.notNil(committedB.images[RETAIL_B], "the replacement visual paints its sprite lease image")
  Assert.notNil(committedB.images[SCENE_B], "the replacement visual paints its course scene lease image")
  Assert.isNil(committedB.images[RETAIL_A], "the superseded sprite leaves the paint surface")
  Assert.isTrue(
    committedB.images[RETAIL_B] == state.inner:findPhysical(RETAIL_B, poolSampler()),
    "the replacement image is its lease's own image"
  )
  Assert.equal(countOf(state.released, RETAIL_A), 1, "the superseded sprite lease returns exactly once")

  owner:close()
  Assert.equal(state.inner:stats().outstandingLeases, 0, "close returns every held borrow")
  Assert.equal(countOf(state.released, RETAIL_B), 1, "the published sprite returns exactly once at close")
end

function T.superseded_candidate_can_never_publish_over_a_newer_one()
  local pool, state = instrumentedPool()
  local owner = newOwner(pool)

  local readyA = prepare(owner, retailDemand("MONA/f0", "a-v1", RETAIL_A))
  Assert.equal(readyA.kind, "ready", "the first candidate prepares")
  Assert.isTrue(owner:commit(readyA) ~= false, "the first candidate publishes")
  local committedA = owner:visual()

  state.pending[RETAIL_C] = true
  local pendingC = prepare(owner, retailDemand("MONC/f0", "c-v1", RETAIL_C))
  Assert.equal(pendingC.kind, "pending", "the third companion stays pending")
  Assert.isTrue(owner:visual() == committedA, "pending supersession-minded work changes nothing visible")

  -- Preparing a different demand supersedes the pending candidate; its
  -- late readiness must never publish over the newer generation.
  local readyD = prepare(owner, retailDemand("MOND/f0", "d-v1", RETAIL_D))
  Assert.equal(readyD.kind, "ready", "the superseding candidate prepares")
  Assert.isTrue(owner:commit(readyD) ~= false, "the superseding candidate publishes")
  local committedD = owner:visual()
  Assert.equal(committedD.clip.frames[1].visual.image, RETAIL_D, "the newer visual is the visible one")

  state.pending[RETAIL_C] = nil
  Assert.isFalse(owner:commit(pendingC), "a superseded pending candidate can never publish afterwards")
  Assert.isTrue(owner:visual() == committedD, "the stale commit leaves the newer visual untouched")

  owner:close()
  Assert.equal(state.inner:stats().outstandingLeases, 0, "supersession and close leak no borrow")
end

function T.reading_the_committed_visual_performs_no_preparation_work()
  local pool, state = instrumentedPool()
  local owner = newOwner(pool)
  local ready = prepare(owner, retailDemand("MONA/f0", "a-v1", RETAIL_A))
  Assert.equal(ready.kind, "ready", "the candidate prepares before the read census")
  Assert.isTrue(owner:commit(ready) ~= false, "the candidate publishes before the read census")
  local committed = owner:visual()

  local requests = 0
  for _, count in pairs(state.requests) do
    requests = requests + count
  end
  local acquires = 0
  for _, count in pairs(state.acquires) do
    acquires = acquires + count
  end
  for _ = 1, 8 do
    local visual = owner:visual()
    Assert.isTrue(visual == committed, "reads return the committed visual itself")
    Assert.equal(visual.clip.frames[1].visual.image, RETAIL_A, "the committed clip stays readable")
  end
  local requestsAfter = 0
  for _, count in pairs(state.requests) do
    requestsAfter = requestsAfter + count
  end
  local acquiresAfter = 0
  for _, count in pairs(state.acquires) do
    acquiresAfter = acquiresAfter + count
  end
  Assert.equal(requestsAfter, requests, "reading the visual enrolls no image work")
  Assert.equal(acquiresAfter, acquires, "reading the visual acquires no lease")

  owner:close()
  Assert.equal(state.inner:stats().outstandingLeases, 0, "the read-only cycle still settles balanced")
end

function T.converted_frames_carry_realized_images_released_once_on_supersede_and_close()
  local pool, state = instrumentedPool()
  local graphics = stubGraphics()
  local owner = newOwnerWithGraphics(pool, graphics)

  local ready = prepare(owner, convertedDemand())
  Assert.equal(ready.kind, "ready", "the converted candidate prepares: " .. tostring(ready.error))
  Assert.isTrue(owner:commit(ready) ~= false, "the converted candidate publishes")
  local committed = owner:visual()
  Assert.notNil(committed.frameImages[1], "the first converted frame carries its realized image")
  Assert.notNil(committed.frameImages[2], "the second converted frame keeps its own realized image")
  Assert.isFalse(committed.frameImages[1] == committed.frameImages[2], "frames realize distinct images")
  Assert.equal(committed.frameImages[1].releaseCount, 0, "the realized image stays live while committed")
  Assert.notNil(committed.images[SCENE_A], "the converted visual still paints the course scene")
  local imagePaths = 0
  for _ in pairs(committed.images) do
    imagePaths = imagePaths + 1
  end
  Assert.equal(imagePaths, 1, "only the scope-prepared scene path carries a lease image")
  local firstImage, secondImage = committed.frameImages[1], committed.frameImages[2]

  -- Superseding with a path-backed visual releases the ephemeral images
  -- exactly once and swaps the whole paint surface atomically.
  local retailReady = prepare(owner, retailDemand("MONA/f0", "a-v1", RETAIL_A, 1))
  Assert.equal(retailReady.kind, "ready", "the superseding candidate prepares: " .. tostring(retailReady.error))
  Assert.isTrue(owner:visual() == committed, "the converted visual stays visible until commit")
  Assert.isTrue(owner:commit(retailReady) ~= false, "the superseding candidate publishes")
  Assert.equal(firstImage.releaseCount, 1, "the superseded first frame image releases exactly once")
  Assert.equal(secondImage.releaseCount, 1, "the superseded second frame image releases exactly once")
  local replacement = owner:visual()
  Assert.isNil(replacement.frameImages[1], "the path-backed replacement realizes no frame image")
  Assert.notNil(replacement.images[RETAIL_A], "the replacement paints its sprite lease image")
  Assert.notNil(replacement.images[SCENE_B], "the replacement paints its scene lease image")

  owner:close()
  Assert.equal(firstImage.releaseCount, 1, "close never re-releases a superseded frame image")
  Assert.equal(secondImage.releaseCount, 1, "close never re-releases the second superseded frame image")
  owner:close()
  Assert.equal(firstImage.releaseCount, 1, "a repeated close never re-releases")
  Assert.equal(state.inner:stats().outstandingLeases, 0, "close returns every lease borrow")
end

function T.close_releases_every_borrow_once_and_nothing_prepares_afterwards()
  local pool, state = instrumentedPool()
  local owner = newOwner(pool)
  local ready = prepare(owner, retailDemand("MONA/f0", "a-v1", RETAIL_A))
  Assert.equal(ready.kind, "ready", "the candidate prepares before close")
  Assert.isTrue(owner:commit(ready) ~= false, "the candidate publishes before close")

  owner:close()
  Assert.equal(state.inner:stats().outstandingLeases, 0, "close returns every borrow")
  Assert.equal(countOf(state.released, RETAIL_A), 1, "the sprite lease returns exactly once at close")
  owner:close()
  Assert.equal(countOf(state.released, RETAIL_A), 1, "a repeated close never re-releases")

  local ok, outcome = pcall(function()
    return prepare(owner, retailDemand("MONA/f0", "a-v1", RETAIL_A))
  end)
  Assert.isTrue(
    not ok or outcome.kind == "failed",
    "preparation after close can never report ready"
  )
  Assert.equal(state.inner:stats().outstandingLeases, 0, "refused preparation after close borrows nothing")
end

function T.screen_dispose_releases_only_a_provider_it_owns()
  local Screen = require("game.hgss.src.pokewalker.PokewalkerScreen")
  local session = {
    view = function()
      return {
        mode = "live",
        eligible = false,
        active = nil,
        lifetimeSteps = 0,
        lifetimeWatts = 0,
        revision = 0,
        sourceStatus = "unavailable",
        courses = {},
        unlockedCourses = {},
        boxRevision = 0,
        partyRevision = 0,
        boxes = {},
      }
    end,
  }
  local function countingProvider()
    local provider = { releases = 0 }
    function provider:prepareKeys()
      return true
    end
    function provider:release()
      self.releases = self.releases + 1
    end
    return provider
  end

  -- Live preparation borrows the field's shared icon provider through
  -- the preparation resources; closing the child must never release it.
  local borrowed = countingProvider()
  local liveScreen = Screen.new({ session = session })
  liveScreen:preparePresentation({ monIconProvider = borrowed })
  liveScreen:dispose()
  Assert.equal(borrowed.releases, 0, "a borrowed field icon provider survives companion close")

  -- A provider composed for one screen is released exactly once by it.
  local owned = countingProvider()
  local ownedScreen = Screen.new({ session = session, iconProvider = owned })
  ownedScreen:dispose()
  ownedScreen:dispose()
  Assert.equal(owned.releases, 1, "a screen-owned icon provider is released exactly once")
end

return { tests = T }
