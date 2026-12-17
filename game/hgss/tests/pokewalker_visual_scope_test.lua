-- Companion visual publication over the shared image scope: a pending
-- or failed candidate never disturbs the committed visual, a superseded
-- candidate can never publish, switching companions retires the old
-- leases exactly once, and close returns every borrow. Preparation and
-- conversion happen only on the prepare path; reading the committed
-- visual performs no pool or texture work. Path-backed retail frames
-- stand in for prepared scene and sprite art over the shared pool fake.

local Assert = require("tests.support.Assert")
local PokewalkerFixture = require("tests.support.PokewalkerFixture")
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
    committedA.images[RETAIL_A].image == state.inner:findPhysical(RETAIL_A, poolSampler()),
    "the sprite paints through the borrowed lease carrying the pool image"
  )
  Assert.isTrue(
    committedA.images[SCENE_A].image == state.inner:findPhysical(SCENE_A, poolSampler()),
    "the scene paints through the borrowed lease carrying the pool image"
  )
  Assert.isTrue(
    type(committedA.images[RETAIL_A].draw) == "function",
    "the committed sprite lease carries the palette-exact draw surface"
  )
  Assert.isNil(committedA.frameImages[1], "a path-backed frame carries no realized frame image")
  local heldWithA = state.inner:stats().outstandingLeases
  Assert.isTrue(heldWithA >= 1, "publication holds its borrows")

  -- A failed replacement publishes the deliberate unavailable fallback
  -- instead of failing the leaf: the committed visual survives until
  -- that fallback is adopted, and the failed candidate's own borrows
  -- return immediately. (This test does not adopt it; the screen does,
  -- so recall is never gated on optional art.)
  state.failPoll[RETAIL_B] = true
  local failed = prepare(owner, retailDemand("MONB/f0", "b-v1", RETAIL_B, 1))
  Assert.equal(failed.kind, "ready", "a failed sprite poll folds into the unavailable fallback candidate")
  Assert.equal(failed.visual.sourceKind, "unavailable", "the fallback candidate is the unavailable visual")
  Assert.isTrue(
    type(failed.diagnostics) == "table" and #failed.diagnostics >= 1,
    "the fallback candidate carries its cause as diagnostics"
  )
  Assert.isTrue(owner:visual() == committedA, "the uncommitted fallback preserves the committed visual identity")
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
    committedB.images[RETAIL_B].image == state.inner:findPhysical(RETAIL_B, poolSampler()),
    "the replacement paints through its lease's own image"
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

local OVERRIDE_A = "assets/generated/pokewalker/override-a.g4im"

---@return table demand with a path-backed override, a distinct retail sprite, and a CPU icon fallback
local function layeredDemand()
  local pixels = string.rep(string.char(30, 30, 30, 255), 4)
  return {
    courseId = 0,
    appearance = {
      identity = "MONX/f0",
      fingerprint = "layered-v1",
      originalAppearance = true,
      override = { frames = { { image = OVERRIDE_A, width = 64, height = 32, durationTicks = 4 } } },
      retail = { frames = { { image = RETAIL_A, width = 64, height = 32, durationTicks = 4 } } },
      icon = { frames = { { width = 2, height = 2, pixels = pixels, durationTicks = 3 } } },
    },
  }
end

function T.failed_override_never_restarts_or_cancels_a_pending_fallback()
  local pool, state = instrumentedPool()
  local owner = newOwner(pool)
  state.failPoll[OVERRIDE_A] = true
  state.pending[RETAIL_A] = true
  local demand = layeredDemand()
  local pending = prepare(owner, demand)
  Assert.equal(pending.kind, "pending", "the fallback stays pending while its sprite loads")
  Assert.equal(countOf(state.requests, RETAIL_A), 1, "the fallback sprite is enrolled once")
  -- The next tick resumes the same candidate: the failed override is
  -- terminal for this attempt and must not restart, cancelling the
  -- pending fallback's tokens each round.
  local again = prepare(owner, demand)
  Assert.equal(again.kind, "pending", "the fallback keeps preparing across ticks")
  Assert.equal(countOf(state.requests, RETAIL_A), 1, "the pending fallback is never re-enrolled")
  Assert.equal(countOf(state.cancels, RETAIL_A), 0, "the pending fallback is never cancelled by a restart")
  state.pending[RETAIL_A] = nil
  local ready = prepare(owner, demand)
  Assert.equal(ready.kind, "ready", "the fallback prepares once its sprite arrives: " .. tostring(ready.error))
  Assert.isTrue(owner:commit(ready) ~= false, "the fallback publishes")
  local visual = owner:visual()
  Assert.equal(visual.sourceKind, "retail", "the compatible retail fallback serves after the bad override")
  Assert.equal(visual.degradedRetry, true, "the fallback is marked for the bounded re-preparation cadence")
  Assert.notNil(visual.images[SCENE_A], "the fallback still paints the course scene")
  owner:close()
  Assert.equal(state.inner:stats().outstandingLeases, 0, "close returns every borrow")
end

function T.failed_retail_resource_falls_back_to_converted_and_recovers_on_retry()
  local pool, state = instrumentedPool()
  local owner = newOwnerWithGraphics(pool, stubGraphics())
  local pixels = string.rep(string.char(30, 30, 30, 255), 4)
  local demand = retailDemand("MONA/f0", "a-v1", RETAIL_A)
  demand.appearance.icon = { frames = { { width = 2, height = 2, pixels = pixels, durationTicks = 3 } } }
  -- The compatible retail sprite fails its resource scope with and
  -- without the optional scene; the scene itself prepares, so the
  -- converted icon adopts scene-included while retail is unavailable.
  state.failPoll[RETAIL_A] = true
  local ready = prepare(owner, demand)
  Assert.equal(ready.kind, "ready", "the converted icon prepares: " .. tostring(ready.error))
  Assert.isTrue(owner:commit(ready) ~= false, "the converted fallback publishes")
  local visual = owner:visual()
  Assert.equal(visual.sourceKind, "converted", "the converted icon serves while the retail resource cannot prepare")
  Assert.notNil(visual.images[SCENE_A], "the scene prepares, so only the retail sprite degraded")
  Assert.equal(
    visual.degradedRetry,
    true,
    "a retail resource failure marks the conversion for the bounded re-preparation cadence"
  )
  state.failPoll[RETAIL_A] = nil
  local recovered = prepare(owner, demand)
  Assert.equal(recovered.kind, "ready", "the retail sprite prepares once its resource is restored: " .. tostring(recovered.error))
  Assert.isTrue(owner:commit(recovered) ~= false, "the recovered retail sprite publishes")
  visual = owner:visual()
  Assert.equal(visual.sourceKind, "retail", "the same demand adopts the retail sprite once its resource prepares")
  Assert.notNil(visual.images[RETAIL_A], "the recovered retail sprite paints its lease image")
  owner:close()
  Assert.equal(state.inner:stats().outstandingLeases, 0, "close returns every borrow")
end

function T.converted_icon_never_retries_an_incompatible_or_invalid_retail()
  local pool, state = instrumentedPool()
  local owner = newOwnerWithGraphics(pool, stubGraphics())
  local pixels = string.rep(string.char(30, 30, 30, 255), 4)
  local icon = { frames = { { width = 2, height = 2, pixels = pixels, durationTicks = 3 } } }
  -- An ordinary appearance the retail sprite is not compatible with
  -- never enters the candidate chain: conversion is the intended
  -- path, not a degradation to retry.
  local incompatible = retailDemand("MONA/f0", "a-v1", RETAIL_A)
  incompatible.appearance.originalAppearance = false
  incompatible.appearance.icon = icon
  local ready = prepare(owner, incompatible)
  Assert.equal(ready.kind, "ready", "the incompatible appearance converts: " .. tostring(ready.error))
  Assert.isTrue(owner:commit(ready) ~= false, "the converted icon publishes")
  Assert.isNil(owner:visual().degradedRetry, "an incompatible retail appearance is not a retryable degradation")
  -- A permanently invalid retail declaration is likewise terminal:
  -- conversion serves without scheduling re-preparation.
  local invalid = retailDemand("MONA/f0", "a-v2", RETAIL_A)
  invalid.appearance.retail = { frames = { { width = 64, height = 32, durationTicks = 4 } } }
  invalid.appearance.icon = icon
  ready = prepare(owner, invalid)
  Assert.equal(ready.kind, "ready", "an invalid retail declaration converts: " .. tostring(ready.error))
  Assert.isTrue(owner:commit(ready) ~= false, "the converted icon publishes")
  Assert.equal(owner:visual().sourceKind, "converted", "the converted icon serves past the invalid declaration")
  Assert.isNil(owner:visual().degradedRetry, "a permanently invalid retail declaration is not retried")
  owner:close()
  Assert.equal(state.inner:stats().outstandingLeases, 0, "close returns every borrow")
end

function T.missing_optional_scene_never_defeats_a_usable_sprite()
  local pool, state = instrumentedPool()
  local owner = newOwner(pool)
  state.failPoll[SCENE_A] = true
  local ready = prepare(owner, retailDemand("MONA/f0", "a-v1", RETAIL_A))
  Assert.equal(ready.kind, "ready", "the sprite adopts without the scene: " .. tostring(ready.error))
  Assert.isTrue(owner:commit(ready) ~= false, "the scene-free sprite publishes")
  local visual = owner:visual()
  Assert.equal(visual.sourceKind, "retail", "the usable sprite serves despite the missing scene")
  Assert.notNil(visual.images[RETAIL_A], "the sprite lease paints")
  Assert.isNil(visual.images[SCENE_A], "the failed scene carries no lease")
  Assert.equal(visual.degradedRetry, true, "the scene-free adoption retries on the fallback cadence")
  owner:close()
  Assert.equal(state.inner:stats().outstandingLeases, 0, "close returns every borrow")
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
  local measureDisplay = PokewalkerFixture.measuring(256, 192)
  local liveScreen = Screen.new({ session = session, measureDisplay = measureDisplay })
  liveScreen:preparePresentation({ monIconProvider = borrowed })
  liveScreen:dispose()
  Assert.equal(borrowed.releases, 0, "a borrowed field icon provider survives companion close")

  -- A provider composed for one screen is released exactly once by it.
  local owned = countingProvider()
  local ownedScreen = Screen.new({ session = session, iconProvider = owned, measureDisplay = measureDisplay })
  ownedScreen:dispose()
  ownedScreen:dispose()
  Assert.equal(owned.releases, 1, "a screen-owned icon provider is released exactly once")
end

return { tests = T }
