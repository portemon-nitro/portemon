-- Scoped pooled image interests for menus: one borrower prepares a whole
-- candidate path set through the shared image pool, the caller validates
-- its plan, and only adoption plus the returned retirement may release
-- old-only borrows. Candidate failure, supersession, and rejection never
-- disturb the committed set; every token and lease settles exactly once.
-- The wrapped shared-pool fake stays the true request/poll/acquire/
-- cancel/release boundary; faults are injected there, never by reaching
-- into scope or pool internals.

local Assert = require("tests.support.Assert")
local FakeGraphics = require("tests.support.FakeGraphics")
local MenuPainter = require("libs.hgss.src.ui.MenuPainter")
local MenuSurface = require("libs.ui.src.MenuSurface")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local T = {}

local SHARED = "assets/generated/menu/shared.g4im"
local A_PATH = "assets/generated/menu/a.g4im"
local B_PATH = "assets/generated/menu/b.g4im"
local C_PATH = "assets/generated/menu/c.g4im"

local function scopeModule()
  local ok, module = pcall(require, "libs.hgss.src.presentation.MenuImageScope")
  Assert.isTrue(
    ok,
    "the scoped pooled image borrower must exist so menus stop hand-rolling token lifetimes: " .. tostring(module)
  )
  return module
end

local function menuVisualModule()
  local ok, module = pcall(require, "libs.assets.src.MenuVisual")
  Assert.isTrue(ok, "prepared drawing needs the canonical source-free visual record: " .. tostring(module))
  return module
end

local function preparedVisualModule()
  local ok, module = pcall(require, "libs.hgss.src.ui.PreparedMenuVisual")
  Assert.isTrue(
    ok,
    "prepared menu drawing must exist so a borrowed lease paints through the exact sampler: " .. tostring(module)
  )
  return module
end

---@param counts table<string, integer>
---@param path string
---@return integer count
local function countOf(counts, path)
  return counts[path] or 0
end

---@param map table<string, unknown>
---@return string[] sorted keys
local function sortedKeys(map)
  local keys = {}
  for key in pairs(map) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  return keys
end

---@param allowance integer
---@return table<string, integer>
local function budget(allowance)
  return { remaining = allowance }
end

-- Wraps the shared pool fake at its real boundary: requests delegate to the
-- fake, readiness and faults are scripted per path, and every call is
-- counted per logical path so ownership settles are observable exactly.
---@return table pool
---@return table<string, unknown> state
local function instrumentedPool()
  local inner = SharedImagePoolFake.new()
  local state = {
    inner = inner,
    pending = {},
    failPoll = {},
    failAcquire = {},
    throwAfterConsume = {},
    failRelease = {},
    requests = {},
    requestOrder = {},
    acquires = {},
    cancels = {},
    releaseAttempts = {},
    released = {},
    pathByToken = {},
    pathByLease = {},
  }
  local pool = {}
  function pool:request(path, sampler, priority)
    local token = inner:request(path, sampler, priority)
    state.pathByToken[token] = path
    state.requests[path] = (state.requests[path] or 0) + 1
    state.requestOrder[#state.requestOrder + 1] = path
    return token
  end
  function pool:poll(token)
    local path = assert(state.pathByToken[token], "scope polls only tokens it enrolled")
    if state.failPoll[path] then
      return "failed", "injected poll failure at " .. path
    end
    if state.pending[path] then
      return "pending"
    end
    return inner:poll(token)
  end
  function pool:acquire(token)
    local path = assert(state.pathByToken[token], "scope acquires only tokens it enrolled")
    if state.failAcquire[path] then
      error("injected acquire failure at " .. path, 0)
    end
    local lease = inner:acquire(token)
    -- The fake realizes 64x32 images; mirror the real lease's declared
    -- dimensions and kind so dimension checks see the production shape.
    if lease.width == nil then
      lease.width = 64
    end
    if lease.height == nil then
      lease.height = 32
    end
    if lease.kind == nil then
      lease.kind = "rgba8"
    end
    state.pathByLease[lease] = path
    if state.throwAfterConsume[path] then
      -- The pool consumed the ticket and returns no lease; the fault is
      -- the thrown acquire itself, so settle the inner borrow here.
      inner:release(lease)
      error("injected acquire failure after consume at " .. path, 0)
    end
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
  function pool:preparation()
    return inner:preparation()
  end
  function pool:release(lease)
    local path = assert(state.pathByLease[lease], "scope returns only leases it acquired")
    state.releaseAttempts[path] = (state.releaseAttempts[path] or 0) + 1
    if state.failRelease[path] then
      error("injected release failure at " .. path, 0)
    end
    local released = inner:release(lease)
    if released then
      state.released[path] = (state.released[path] or 0) + 1
    end
    return released
  end
  return pool, state
end

---@param scope table<string, unknown>
---@param paths string[]
---@return table<string, unknown> ready result
local function readyCandidate(scope, paths)
  local result = scope:prepare(paths, budget(64))
  Assert.equal(result.kind, "ready", "the whole requested set prepares")
  Assert.notNil(result.candidate, "a ready result carries its candidate")
  return result
end

function T.candidate_shares_committed_leases_and_retirement_releases_only_old_paths()
  local MenuImageScope = scopeModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)

  local first = readyCandidate(scope, { SHARED, A_PATH, SHARED })
  Assert.deepEqual(
    sortedKeys(first.candidate.images),
    { A_PATH, SHARED },
    "duplicate demand collapses to one interest per distinct path"
  )
  Assert.equal(countOf(state.requests, SHARED), 1, "a duplicated path requests once")
  Assert.deepEqual(
    state.requestOrder,
    { A_PATH, SHARED },
    "absent paths enroll in sorted order so the shared budget is deterministic"
  )
  local aLease = first.candidate.images[A_PATH]
  local sharedLease = first.candidate.images[SHARED]
  Assert.isTrue(aLease ~= sharedLease, "distinct paths hold distinct borrows")
  local retireFirst = scope:adopt(first.candidate)
  Assert.equal(state.inner:stats().outstandingLeases, 2, "adoption alone releases nothing")
  Assert.isNil(retireFirst(), "retiring with no superseded generation is clean")
  Assert.equal(state.inner:stats().outstandingLeases, 2, "an empty retirement returns no borrow")

  local second = readyCandidate(scope, { B_PATH, SHARED })
  Assert.isTrue(
    second.candidate.images[SHARED] == sharedLease,
    "a path shared across generations keeps the same committed borrow"
  )
  local bLease = second.candidate.images[B_PATH]
  Assert.equal(
    state.inner:stats().outstandingLeases,
    3,
    "the ready candidate coexists with the committed set until adoption"
  )
  Assert.isFalse(aLease._released, "the old-only borrow stays live while the candidate is judged")
  Assert.isFalse(sharedLease._released, "the shared borrow stays live across the replacement")

  local retireOld = scope:adopt(second.candidate)
  Assert.equal(state.inner:stats().outstandingLeases, 3, "adoption marks membership without releasing old-only borrows")
  Assert.isFalse(aLease._released, "the old-only borrow survives until the caller retires it")
  Assert.isNil(retireOld(), "retirement surfaces no failure on a clean drain")
  Assert.isTrue(aLease._released, "retirement returns the old-only borrow exactly once")
  Assert.isFalse(sharedLease._released, "retirement never returns a still-committed borrow")
  Assert.isFalse(bLease._released, "retirement never returns the new borrow")
  Assert.equal(countOf(state.released, A_PATH), 1, "the old-only path released once")
  Assert.equal(countOf(state.released, SHARED), 0, "the shared path never released during replacement")
  Assert.isNil(retireOld(), "retirement is idempotent after its drain")
  Assert.equal(countOf(state.releaseAttempts, A_PATH), 1, "a repeated retirement never re-releases")

  -- The same set in another order resumes the committed borrows with no
  -- new pool work, and adopting it retires nothing.
  local requestsBefore = countOf(state.requests, SHARED) + countOf(state.requests, B_PATH)
  local resumed = readyCandidate(scope, { SHARED, B_PATH })
  Assert.isTrue(resumed.candidate.images[SHARED] == sharedLease, "an equal set resumes the shared borrow")
  Assert.isTrue(resumed.candidate.images[B_PATH] == bLease, "an equal set resumes the committed borrow")
  Assert.equal(
    countOf(state.requests, SHARED) + countOf(state.requests, B_PATH),
    requestsBefore,
    "an equal set enrolls no new request"
  )
  local retireResumed = scope:adopt(resumed.candidate)
  Assert.isNil(retireResumed(), "adopting the committed set retires cleanly")
  Assert.equal(countOf(state.released, SHARED), 0, "adopting the same set releases no shared borrow")

  Assert.isNil(scope:release(), "closing a settled scope is clean")
  Assert.equal(state.inner:stats().outstandingLeases, 0, "close returns every owned borrow")
  Assert.isNil(scope:release(), "close is idempotent")
  Assert.equal(countOf(state.released, SHARED), 1, "the shared borrow returns once at close")
end

function T.superseding_a_pending_candidate_cancels_only_its_own_interests()
  local MenuImageScope = scopeModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)

  local committed = readyCandidate(scope, { A_PATH, SHARED })
  local retireCommitted = scope:adopt(committed.candidate)
  Assert.isNil(retireCommitted())

  state.pending[C_PATH] = true
  local pending = scope:prepare({ C_PATH, SHARED }, budget(64))
  Assert.equal(pending.kind, "pending", "a still-pending image keeps the candidate pending")
  Assert.isNil(pending.candidate, "a pending result publishes no candidate map")
  local aLease = committed.candidate.images[A_PATH]
  local sharedLease = committed.candidate.images[SHARED]
  Assert.isFalse(aLease._released, "committed borrows stay pinned while a candidate is pending")
  Assert.isFalse(sharedLease._released, "shared committed borrows stay pinned while pending")

  -- Supersede the pending set before its image ever becomes ready: the
  -- late readiness must never publish, and only the superseded candidate's
  -- own token cancels.
  local replacement = readyCandidate(scope, { B_PATH, SHARED })
  Assert.equal(countOf(state.cancels, C_PATH), 1, "the superseded pending token cancels exactly once")
  Assert.equal(countOf(state.acquires, C_PATH), 0, "the superseded path never acquires")
  Assert.deepEqual(
    sortedKeys(replacement.candidate.images),
    { B_PATH, SHARED },
    "the replacement candidate carries only its own set"
  )
  Assert.isTrue(
    replacement.candidate.images[SHARED] == sharedLease,
    "supersession reuses the committed shared borrow instead of re-borrowing it"
  )
  Assert.isFalse(aLease._released, "supersession never touches committed-only borrows")

  state.pending[C_PATH] = nil
  local retireOld = scope:adopt(replacement.candidate)
  Assert.isNil(retireOld(), "retiring after supersession is clean")
  Assert.isTrue(aLease._released, "adoption retirement returns the superseded committed path")
  Assert.equal(countOf(state.acquires, C_PATH), 0, "late superseded readiness never acquires after the fact")

  Assert.isNil(scope:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "no interest leaks across supersession")
end

function T.a_rejected_plan_keeps_the_committed_bundle_pinned_until_adopt_and_retire()
  local MenuImageScope = scopeModule()
  local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
  local MenuInteraction = require("libs.ui.src.MenuInteraction")
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)

  local executed = 0
  local commands = {
    choose = {
      gestures = { sameTargetRelease = true, activateOnDown = true },
      validate = function(action)
        assert(type(action.index) == "number", "choose needs an index")
      end,
      execute = function()
        executed = executed + 1
      end,
    },
  }
  local function surfaceWith(actionKind)
    return MenuSurface.build(
      { "rows" },
      MenuSurface.group({
        children = {
          MenuSurface.image({
            layer = "rows",
            at = { x = 0, y = 0 },
            visual = "assets/generated/menu/frame.g4im",
          }),
          MenuSurface.control({
            id = "row",
            layer = "rows",
            rect = { x = 0, y = 0, width = 40, height = 20 },
            gesture = "activateOnDown",
            focusable = true,
            action = { kind = actionKind, index = 1 },
          }),
        },
      })
    )
  end
  local function resolver(_, view)
    return {
      panes = {
        {
          id = "content",
          placement = {
            frame = { x = 0, y = 0, width = 256, height = 192 },
            origin = { x = 0, y = 0 },
            scale = 1,
            logicalWidth = 256,
            logicalHeight = 192,
            clipRect = { x = 0, y = 0, width = 256, height = 192 },
          },
          interactive = true,
        },
      },
      frames = {},
      content = { surface = view.surface },
      inputKey = "scope-stub",
      render = function() end,
      mapInput = function(event)
        return event
      end,
    }
  end
  local interfaces = { dualDisplay = resolver, nativeLike = resolver, wide = resolver, tall = resolver }
  local host = ApplicationPresentation.new(interfaces)
  local measurement = {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      role = "world",
      touch = true,
    }),
    pixelRatio = 1,
    signature = "scope-stub:256x192",
  }
  local interaction = MenuInteraction.new({ commands = commands })

  local surfaceA = surfaceWith("choose")
  local _, adoptHostA = host:prepare(measurement, { surface = surfaceA })
  local adoptMenuA = interaction:preparePublish(surfaceA)
  local readyA = readyCandidate(scope, { A_PATH, SHARED })
  local aLease = readyA.candidate.images[A_PATH]
  local sharedLease = readyA.candidate.images[SHARED]
  local retireA = scope:adopt(readyA.candidate)
  adoptMenuA()
  adoptHostA()
  Assert.isNil(retireA())
  Assert.isTrue(host:plan().content.surface == surfaceA, "the host publishes the first surface")
  Assert.isTrue(interaction:plan() == surfaceA, "the interaction publishes the first surface")
  interaction:activateId("row")
  Assert.equal(executed, 1, "the published plan activates through its bound command")

  -- A ready candidate whose plan the bound interaction rejects: the caller
  -- discards the candidate and the published pair plus its borrows stay
  -- exactly as they were.
  local readyB = readyCandidate(scope, { B_PATH, SHARED })
  local bLease = readyB.candidate.images[B_PATH]
  local rejectedSurface = surfaceWith("choooose")
  Assert.isFalse(
    pcall(function()
      interaction:preparePublish(rejectedSurface)
    end),
    "an unbound command kind rejects the candidate plan before adoption"
  )
  Assert.isTrue(interaction:plan() == surfaceA, "a rejected plan never replaces the published menu plan")
  Assert.isTrue(host:plan().content.surface == surfaceA, "a rejected plan never replaces the published host plan")
  Assert.isFalse(aLease._released, "rejection keeps the committed old-only borrow live")
  Assert.isFalse(sharedLease._released, "rejection keeps the shared borrow live")
  Assert.notNil(
    MenuSurface.hitTest(surfaceA, 5, 5),
    "the retained plan still hit-tests while its replacement is judged"
  )
  Assert.isNil(scope:discard(), "discarding a rejected candidate is clean")
  Assert.isTrue(bLease._released, "discard returns the rejected candidate's own borrow")
  Assert.isFalse(aLease._released, "discard never returns a committed borrow")
  Assert.equal(countOf(state.released, B_PATH), 1, "the rejected borrow settles exactly once")
  Assert.throws(function()
    scope:adopt(readyB.candidate)
  end, "a discarded candidate can never be adopted afterwards")

  -- The accepted replacement: every fallible check runs first, scope
  -- adoption marks membership, the prepared closures publish, and only
  -- then does retirement return the old-only borrow.
  local readyC = readyCandidate(scope, { B_PATH, SHARED })
  local surfaceC = surfaceWith("choose")
  local _, adoptHostC = host:prepare(measurement, { surface = surfaceC })
  local adoptMenuC = interaction:preparePublish(surfaceC)
  local retireC = scope:adopt(readyC.candidate)
  Assert.isFalse(aLease._released, "scope adoption alone still pins the old-only borrow")
  adoptMenuC()
  adoptHostC()
  Assert.isTrue(interaction:plan() == surfaceC, "the adopted menu plan publishes")
  Assert.isTrue(host:plan().content.surface == surfaceC, "the adopted host plan publishes")
  Assert.isFalse(aLease._released, "publication alone has not retired the old borrow yet")
  Assert.isNil(retireC(), "post-publication retirement is clean")
  Assert.isTrue(aLease._released, "retirement after publication returns the old-only borrow")
  Assert.isFalse(sharedLease._released, "the shared borrow survives the whole replacement")
  Assert.isFalse(readyC.candidate.images[B_PATH]._released, "the new borrow survives retirement")

  Assert.isNil(scope:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "the paired publication leaks no borrow")
end

function T.failed_preparation_unwinds_candidate_only_interests_and_allows_a_fresh_retry()
  local MenuImageScope = scopeModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)

  local committed = readyCandidate(scope, { A_PATH, SHARED })
  Assert.isNil(scope:adopt(committed.candidate)())
  local aLease = committed.candidate.images[A_PATH]
  local sharedLease = committed.candidate.images[SHARED]

  state.failPoll[B_PATH] = true
  local failed = scope:prepare({ B_PATH, SHARED }, budget(64))
  Assert.equal(failed.kind, "failed", "a failed poll never reports ready")
  Assert.isNil(failed.candidate, "a failed result carries no candidate map")
  Assert.isTrue(
    tostring(failed.error):find("injected poll failure", 1, true) ~= nil,
    "the failure keeps its pool cause: " .. tostring(failed.error)
  )
  Assert.equal(countOf(state.cancels, B_PATH), 1, "the failed candidate token cancels in cleanup")
  Assert.equal(countOf(state.acquires, B_PATH), 0, "a poll-failed path never acquires")
  Assert.isFalse(aLease._released, "the committed old-only borrow survives a failed replacement")
  Assert.isFalse(sharedLease._released, "the committed shared borrow survives a failed replacement")
  Assert.equal(countOf(state.released, SHARED), 0, "failure never returns a committed borrow")

  state.failPoll[B_PATH] = nil
  local retried = readyCandidate(scope, { B_PATH, SHARED })
  Assert.isTrue(retried.candidate.images[SHARED] == sharedLease, "a retry reuses the pinned committed borrow")
  Assert.notNil(retried.candidate.images[B_PATH], "a retry prepares the previously failed path fresh")
  Assert.isNil(scope:adopt(retried.candidate)())
  Assert.isTrue(aLease._released, "the retried adoption retires the old-only borrow")

  Assert.isNil(scope:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "failure and retry leak nothing")
end

function T.gate_and_budget_bound_enrollment_without_spending_on_polls()
  local MenuImageScope = scopeModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)
  local gateCalls = {}
  local gateMode = {}
  local function gate(path)
    gateCalls[path] = (gateCalls[path] or 0) + 1
    local mode = gateMode[path]
    if mode == "throw" then
      error("injected gate failure at " .. path, 0)
    end
    if mode == "caused" then
      return false, "semantic demand missing at " .. path
    end
    if mode == "pending" then
      return false
    end
    return true
  end

  gateMode[A_PATH] = "pending"
  local pending = scope:prepare({ A_PATH }, budget(64), gate)
  Assert.equal(pending.kind, "pending", "a gate that is not ready keeps preparation pending")
  Assert.equal(countOf(state.requests, A_PATH), 0, "a pending gate never enrolls the pool")
  Assert.equal(countOf(gateCalls, A_PATH), 1, "the gate runs once for the absent path")

  gateMode[A_PATH] = "caused"
  local caused = scope:prepare({ A_PATH }, budget(64), gate)
  Assert.equal(caused.kind, "failed", "a gate failure with a cause fails preparation")
  Assert.isTrue(
    tostring(caused.error):find("semantic demand missing", 1, true) ~= nil,
    "the gate cause propagates: " .. tostring(caused.error)
  )
  Assert.equal(countOf(state.requests, A_PATH), 0, "a failing gate never enrolls the pool")

  gateMode[A_PATH] = "throw"
  local thrown = scope:prepare({ A_PATH }, budget(64), gate)
  Assert.equal(thrown.kind, "failed", "a throwing gate fails preparation instead of escaping")
  Assert.isTrue(
    tostring(thrown.error):find("injected gate failure", 1, true) ~= nil,
    "the thrown gate cause propagates: " .. tostring(thrown.error)
  )
  Assert.equal(countOf(state.requests, A_PATH), 0, "a throwing gate never enrolls the pool")

  gateMode[A_PATH] = nil
  local ready = readyCandidate(scope, { A_PATH })
  Assert.notNil(ready.candidate.images[A_PATH], "the path prepares once the gate admits it")
  local gateCallsAfterReady = countOf(gateCalls, A_PATH)
  Assert.isNil(scope:adopt(ready.candidate)())
  local again = scope:prepare({ A_PATH }, budget(0), gate)
  Assert.equal(again.kind, "ready", "an already-held set reports ready with no budget at all")
  Assert.equal(countOf(gateCalls, A_PATH), gateCallsAfterReady, "the gate never reruns for a held path")
  Assert.isNil(scope:adopt(again.candidate)())
  Assert.isNil(scope:release())

  -- Budget: one credit per new request and one per acquisition, poll and
  -- gate free, never below zero; work already enrolled resumes next round.
  local pool2, state2 = instrumentedPool()
  local scope2 = MenuImageScope.new(pool2)
  local starved = budget(0)
  Assert.equal(scope2:prepare({ B_PATH }, starved).kind, "pending", "zero budget enrolls nothing new")
  Assert.equal(starved.remaining, 0, "the allowance never drops below zero")
  Assert.equal(countOf(state2.requests, B_PATH), 0, "zero budget makes no request")

  local oneCredit = budget(1)
  Assert.equal(scope2:prepare({ B_PATH }, oneCredit).kind, "pending", "one credit requests but cannot also acquire")
  Assert.equal(oneCredit.remaining, 0, "the request spends the single credit")
  Assert.equal(countOf(state2.requests, B_PATH), 1, "the request enrolled exactly once")
  Assert.equal(countOf(state2.acquires, B_PATH), 0, "no acquisition happens without a credit")

  local resume = budget(1)
  local resumed = scope2:prepare({ B_PATH }, resume)
  Assert.equal(resumed.kind, "ready", "the enrolled request acquires once budget returns")
  Assert.equal(resume.remaining, 0, "the acquisition spends its credit")
  Assert.equal(countOf(state2.requests, B_PATH), 1, "resuming a pending request never re-requests")
  Assert.isNil(scope2:release())
  Assert.equal(state2.inner:stats().outstandingLeases, 0, "budget-bound preparation leaks nothing")
end

function T.acquire_failures_unwind_once_and_cleanup_faults_append_to_the_primary_cause()
  local MenuImageScope = scopeModule()

  -- A thrown acquire on an unconsumed token: earlier candidate borrows
  -- return, the failed token cancels, nothing is ready.
  local pool, state = instrumentedPool()
  local doomed = "assets/generated/menu/z-doomed.g4im"
  state.failAcquire[doomed] = true
  local scope = MenuImageScope.new(pool)
  local failed = scope:prepare({ A_PATH, doomed }, budget(64))
  Assert.equal(failed.kind, "failed", "a thrown acquire never reports ready")
  Assert.isTrue(
    tostring(failed.error):find("injected acquire failure", 1, true) ~= nil,
    "the acquire cause propagates: " .. tostring(failed.error)
  )
  Assert.equal(countOf(state.released, A_PATH), 1, "the earlier candidate borrow returns in cleanup")
  Assert.equal(countOf(state.cancels, doomed), 1, "the unconsumed failed token cancels once")
  Assert.equal(state.inner:stats().outstandingLeases, 0, "acquire cleanup leaks no borrow")
  Assert.isNil(scope:release())

  -- A thrown acquire whose token the pool already consumed: cleanup may
  -- cancel that unknown token exactly once and must not invent a lease
  -- release for a borrow it never received.
  local pool2, state2 = instrumentedPool()
  local consumed = "assets/generated/menu/consumed.g4im"
  state2.throwAfterConsume[consumed] = true
  local scope2 = MenuImageScope.new(pool2)
  local failed2 = scope2:prepare({ consumed }, budget(64))
  Assert.equal(failed2.kind, "failed", "a consumed-token acquire failure never reports ready")
  Assert.isTrue(
    tostring(failed2.error):find("after consume", 1, true) ~= nil,
    "the consumed acquire cause propagates: " .. tostring(failed2.error)
  )
  Assert.equal(countOf(state2.cancels, consumed), 1, "cleanup cancels the unknown consumed token exactly once")
  Assert.equal(countOf(state2.releaseAttempts, consumed), 0, "no lease release is invented for a borrow never received")
  Assert.equal(state2.inner:stats().outstandingLeases, 0, "the consumed-token failure leaks no borrow")
  Assert.isNil(scope2:release())

  -- Cleanup fault during failure cleanup: the primary cause stays, the
  -- cleanup failure appends, and every other interest still settles. The
  -- failing acquire is last in sorted order, so both earlier candidate
  -- borrows are already held when it throws.
  local pool3, state3 = instrumentedPool()
  local first = "assets/generated/menu/a-first.g4im"
  local second = "assets/generated/menu/b-second.g4im"
  local badPoll = "assets/generated/menu/z-bad.g4im"
  state3.failAcquire[badPoll] = true
  state3.failRelease[first] = true
  local scope3 = MenuImageScope.new(pool3)
  local failed3 = scope3:prepare({ first, second, badPoll }, budget(64))
  Assert.equal(failed3.kind, "failed", "the acquire failure dominates the outcome")
  local message = tostring(failed3.error)
  Assert.isTrue(message:find("injected acquire failure", 1, true) ~= nil, "the primary cause is retained: " .. message)
  Assert.isTrue(
    message:find("injected release failure", 1, true) ~= nil,
    "the cleanup failure appends instead of replacing: " .. message
  )
  Assert.isTrue(
    message:find("injected acquire failure", 1, true) < message:find("injected release failure", 1, true),
    "the primary cause precedes the cleanup failure: " .. message
  )
  Assert.equal(countOf(state3.released, second), 1, "cleanup continues past the failing release")
  Assert.equal(countOf(state3.releaseAttempts, first), 1, "the failing release is attempted exactly once")
  Assert.equal(countOf(state3.cancels, badPoll), 1, "the failed token cancels during cleanup")
  Assert.isNil(scope3:release(), "closing after failed cleanup stays idempotent")
  Assert.equal(countOf(state3.releaseAttempts, first), 1, "close never retries a settled release")
end

function T.retirement_cleanup_fault_reports_and_still_drains_every_other_old_borrow()
  local MenuImageScope = scopeModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)
  local extra = "assets/generated/menu/a-extra.g4im"

  local committed = readyCandidate(scope, { A_PATH, extra, SHARED })
  Assert.isNil(scope:adopt(committed.candidate)())
  local replacement = readyCandidate(scope, { B_PATH, SHARED })
  local retireOld = scope:adopt(replacement.candidate)

  state.failRelease[A_PATH] = true
  local failure = retireOld()
  Assert.isTrue(type(failure) == "string", "a retirement fault surfaces as a diagnostic")
  Assert.isTrue(
    tostring(failure):find("injected release failure", 1, true) ~= nil,
    "the retirement diagnostic names its cause: " .. tostring(failure)
  )
  Assert.equal(countOf(state.released, extra), 1, "other old-only borrows drain past the fault")
  Assert.isFalse(
    committed.candidate.images[SHARED]._released,
    "the committed shared borrow is untouched by a faulty retirement"
  )
  Assert.isFalse(replacement.candidate.images[B_PATH]._released, "the new borrow survives a faulty retirement")
  Assert.isNil(retireOld(), "the retirement closure stays idempotent after reporting")
  Assert.equal(countOf(state.releaseAttempts, A_PATH), 1, "a reported retirement fault is never retried")

  state.failRelease[A_PATH] = nil
  Assert.isNil(scope:release(), "close after a faulty retirement stays clean for the rest")
  Assert.equal(countOf(state.releaseAttempts, A_PATH), 1, "close never re-releases a retired interest")
  Assert.equal(state.inner:stats().outstandingLeases, 1, "only the fault-injected borrow remains outstanding")
end

function T.stale_candidates_and_use_after_close_fail_without_mutating_membership()
  local MenuImageScope = scopeModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)
  local otherPool = instrumentedPool()
  local otherScope = MenuImageScope.new(otherPool)

  local committed = readyCandidate(scope, { A_PATH, SHARED })
  local foreign = readyCandidate(otherScope, { B_PATH })
  Assert.throws(function()
    scope:adopt(foreign.candidate)
  end, "a candidate from another scope can never be adopted")
  Assert.equal(
    countOf(state.released, A_PATH) + countOf(state.released, SHARED),
    0,
    "a refused adoption mutates nothing"
  )

  local retireCommitted = scope:adopt(committed.candidate)
  Assert.throws(function()
    scope:adopt(committed.candidate)
  end, "adopting the same candidate twice fails")
  Assert.throws(function()
    scope:prepare({ A_PATH }, budget(64))
  end, "preparing before the outstanding retirement drains fails without mutation")
  Assert.equal(countOf(state.requests, A_PATH), 1, "a refused preparation enrolls no new request")
  Assert.isNil(retireCommitted(), "the outstanding retirement still drains after refused work")
  Assert.isNil(scope:discard(), "discarding after the drain is clean")
  local nextReady = readyCandidate(scope, { B_PATH, SHARED })
  Assert.isNil(scope:discard(), "discarding the follow-up candidate is clean")
  Assert.isTrue(nextReady.candidate.images[B_PATH]._released, "the discarded follow-up borrow returns")

  local prepared = readyCandidate(scope, { C_PATH })
  Assert.isNil(scope:discard(), "discarding a ready candidate is clean")
  Assert.isTrue(prepared.candidate.images[C_PATH]._released, "discard returns the candidate-only borrow")
  Assert.isNil(scope:discard(), "discard is idempotent")
  Assert.equal(countOf(state.released, C_PATH), 1, "a repeated discard never re-releases")
  Assert.throws(function()
    scope:adopt(prepared.candidate)
  end, "a discarded candidate is stale")

  Assert.isNil(scope:release())
  Assert.throws(function()
    scope:prepare({ A_PATH }, budget(64))
  end, "preparing after close fails")
  Assert.throws(function()
    scope:prepare({ A_PATH }, budget(64), function()
      return true
    end)
  end, "gated preparation after close also fails")
  Assert.isNil(scope:release(), "close stays idempotent")
  Assert.isNil(otherScope:release(), "the foreign scope closes independently")
  Assert.equal(state.inner:stats().outstandingLeases, 0, "refused operations leak nothing")
end

function T.release_while_pending_cancels_tokens_and_separate_scopes_borrow_independently()
  local MenuImageScope = scopeModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)
  state.pending[A_PATH] = true
  Assert.equal(scope:prepare({ A_PATH, SHARED }, budget(64)).kind, "pending", "preparation stays pending")
  Assert.isNil(scope:release(), "closing while pending is clean")
  Assert.equal(countOf(state.cancels, A_PATH), 1, "the outstanding pending token cancels on close")
  Assert.equal(state.inner:stats().outstandingLeases, 0, "close while pending returns every held borrow")
  Assert.isNil(scope:release(), "repeated close while pending is a no-op")
  Assert.equal(countOf(state.cancels, A_PATH), 1, "repeated close never cancels twice")

  -- Two scopes are independent borrowers of one physical image: each
  -- holds its own lease, and closing one never disturbs the other.
  local sharedPool, sharedState = instrumentedPool()
  local first = MenuImageScope.new(sharedPool)
  local second = MenuImageScope.new(sharedPool)
  local firstReady = readyCandidate(first, { SHARED })
  local secondReady = readyCandidate(second, { SHARED })
  local firstLease = firstReady.candidate.images[SHARED]
  local secondLease = secondReady.candidate.images[SHARED]
  Assert.isTrue(firstLease ~= secondLease, "separate scopes hold separate borrows")
  Assert.isTrue(firstLease.image == secondLease.image, "the pool resolves both borrows to one physical image")
  Assert.equal(sharedState.inner:stats().physicalImages, 1, "one physical image serves both scopes")
  Assert.equal(sharedState.inner:stats().outstandingLeases, 2, "each scope borrow is outstanding")
  Assert.isNil(first:release())
  Assert.isTrue(firstLease._released, "the closed scope borrow returns")
  Assert.isFalse(secondLease._released, "closing one scope never returns the other's borrow")
  Assert.equal(sharedState.inner:stats().outstandingLeases, 1, "the surviving borrow stays outstanding")
  Assert.isNil(second:release())
  Assert.equal(sharedState.inner:stats().outstandingLeases, 0, "both scopes settle balanced")
end

function T.prepared_visual_draws_through_the_menu_surface_with_signed_offsets_and_no_new_work()
  local MenuImageScope = scopeModule()
  local MenuVisual = menuVisualModule()
  local PreparedMenuVisual = preparedVisualModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)
  local graphics = FakeGraphics.new()

  -- The pool fake realizes 64x32 images, so full-image visuals match it.
  local ready = readyCandidate(scope, { SHARED })
  Assert.isNil(scope:adopt(ready.candidate)())
  local lease = ready.candidate.images[SHARED]

  local visual = MenuVisual.visual({
    image = SHARED,
    width = 64,
    height = 32,
    offsetX = -3,
    offsetY = 5,
  })
  local images = ready.candidate.images
  local preparedVisual = PreparedMenuVisual.prepare(images, visual)
  PreparedMenuVisual.drawPrepared(graphics, preparedVisual, { x = 100, y = 50 })
  Assert.equal(#graphics.draws, 1, "the prepared draw paints once")
  Assert.equal(graphics.draws[1].x, 97, "the signed x offset applies once at the anchor")
  Assert.equal(graphics.draws[1].y, 55, "the signed y offset applies once at the anchor")
  Assert.isTrue(graphics.draws[1].image == lease.image, "the prepared draw paints the borrowed lease image")
  Assert.isTrue(graphics.draws[1].quad == nil, "a full-image visual draws without a quad")

  -- An atlas region draws through its prebuilt quad at the same anchor.
  local regionVisual = MenuVisual.visual({
    image = SHARED,
    width = 16,
    height = 8,
    offsetX = 2,
    offsetY = -1,
    region = { x = 4, y = 2, width = 16, height = 8 },
  })
  local quad = graphics.newQuad(4, 2, 16, 8, 64, 32)
  local preparedRegion = PreparedMenuVisual.prepare(images, regionVisual, quad)
  PreparedMenuVisual.drawPrepared(graphics, preparedRegion, { x = 100, y = 50 })
  Assert.equal(#graphics.draws, 2, "the region draw paints once")
  Assert.isTrue(graphics.draws[2].quad == quad, "the region draw uses the caller-owned quad")
  Assert.deepEqual(
    { graphics.draws[2].x, graphics.draws[2].y },
    { 102, 49 },
    "a region visual keeps its signed origin at the anchor"
  )

  -- The same visual through a real MenuSurface plan and the production
  -- painter: the skin adapter resolves the lease from the committed map.
  local plan = MenuSurface.build(
    { "main" },
    MenuSurface.group({
      children = {
        MenuSurface.image({ layer = "main", at = { x = 100, y = 50 }, visual = visual }),
      },
    })
  )
  local preparedByPath = { [SHARED] = preparedVisual }
  local painter = MenuPainter.new(graphics, {
    image = function(surfaceVisual, anchor)
      PreparedMenuVisual.drawPrepared(graphics, preparedByPath[surfaceVisual.image], anchor)
    end,
  })
  MenuSurface.draw(plan, painter)
  Assert.equal(#graphics.draws, 3, "the menu surface paints the prepared visual")
  Assert.deepEqual(
    { graphics.draws[3].x, graphics.draws[3].y },
    { 97, 55 },
    "the surface path applies the signed offset exactly once"
  )

  -- Drawing never acquires, requests, or allocates images or quads,
  -- and never rebuilds the sampler after its one-time creation: the
  -- draws above already warmed the shared sampler's lazy shader, so
  -- counts stay frozen across the repeated paints below.
  local requests = countOf(state.requests, SHARED)
  local acquires = countOf(state.acquires, SHARED)
  local imageCount = #graphics.images
  local shaderCount = #graphics.shaders
  PreparedMenuVisual.drawPrepared(graphics, preparedVisual, { x = 0, y = 0 })
  PreparedMenuVisual.drawPrepared(graphics, preparedRegion, { x = 0, y = 0 })
  MenuSurface.draw(plan, painter)
  Assert.equal(countOf(state.requests, SHARED), requests, "draw makes no pool request")
  Assert.equal(countOf(state.acquires, SHARED), acquires, "draw makes no pool acquisition")
  Assert.equal(#graphics.images, imageCount, "draw creates no image")
  Assert.equal(#graphics.shaders, shaderCount, "draw rebuilds no sampler shader")
  Assert.isFalse(lease._released, "draw never releases the borrowed lease")

  -- Missing companions and impossible bounds fail preparation
  -- instead of falling back at paint.
  Assert.throws(function()
    PreparedMenuVisual.prepare(images, regionVisual)
  end, "a region visual without its quad fails preparation")
  local outOfBounds = MenuVisual.visual({
    image = SHARED,
    width = 16,
    height = 8,
    offsetX = 0,
    offsetY = 0,
    region = { x = 56, y = 2, width = 16, height = 8 },
  })
  Assert.throws(function()
    PreparedMenuVisual.prepare(images, outOfBounds, graphics.newQuad(56, 2, 16, 8, 64, 32))
  end, "a region past the lease bounds fails preparation")
  local wrongSize = MenuVisual.visual({
    image = SHARED,
    width = 8,
    height = 8,
    offsetX = 0,
    offsetY = 0,
  })
  Assert.throws(function()
    PreparedMenuVisual.prepare(images, wrongSize)
  end, "a full-image visual that disagrees with the lease size fails preparation")

  Assert.isNil(scope:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "prepared drawing leaks no borrow")
end

-- Prepared visuals bind the canonical record to its actual
-- companions at preparation: a wrong in-bounds viewport, a quad on a
-- full-image visual, and a path missing from the prepared map all
-- fail, while the path-keyed record paints its own lease through a
-- real MenuSurface plan.
function T.prepared_visual_rejects_mismatched_companions()
  local MenuImageScope = scopeModule()
  local MenuVisual = menuVisualModule()
  local PreparedMenuVisual = preparedVisualModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)
  local graphics = FakeGraphics.new()
  local ready = readyCandidate(scope, { SHARED, B_PATH })
  Assert.isNil(scope:adopt(ready.candidate)())
  local images = ready.candidate.images
  Assert.isTrue(images[SHARED] ~= images[B_PATH], "the two same-sized paths borrow distinct leases")

  local regionVisual = MenuVisual.visual({
    image = SHARED,
    width = 16,
    height = 8,
    offsetX = 1,
    offsetY = 2,
    region = { x = 4, y = 2, width = 16, height = 8 },
  })
  Assert.throws(function()
    PreparedMenuVisual.prepare(images, regionVisual, graphics.newQuad(8, 2, 16, 8, 64, 32))
  end, "an in-bounds but wrong viewport quad is rejected")
  Assert.throws(function()
    PreparedMenuVisual.prepare(images, regionVisual, graphics.newQuad(4, 2, 16, 8, 128, 64))
  end, "a quad built for different texture dimensions is rejected")

  local fullVisual = MenuVisual.visual({ image = B_PATH, width = 64, height = 32, offsetX = 0, offsetY = 0 })
  Assert.throws(function()
    PreparedMenuVisual.prepare(images, fullVisual, graphics.newQuad(0, 0, 64, 32, 64, 32))
  end, "a full-image visual with a quad is rejected")
  Assert.throws(function()
    PreparedMenuVisual.prepare({ [SHARED] = images[SHARED] }, fullVisual)
  end, "a visual whose path is absent from the prepared map is rejected")

  local preparedB = PreparedMenuVisual.prepare(images, fullVisual)
  Assert.isTrue(preparedB.lease == images[B_PATH], "the path-keyed record binds its own path lease")
  local preparedRegion = PreparedMenuVisual.prepare(images, regionVisual, graphics.newQuad(4, 2, 16, 8, 64, 32))
  local plan = MenuSurface.build(
    { "main" },
    MenuSurface.group({
      children = {
        MenuSurface.image({ layer = "main", at = { x = 10, y = 10 }, visual = regionVisual }),
      },
    })
  )
  local preparedByPath = { [SHARED] = preparedRegion }
  local painter = MenuPainter.new(graphics, {
    image = function(surfaceVisual, anchor)
      PreparedMenuVisual.drawPrepared(graphics, preparedByPath[surfaceVisual.image], anchor)
    end,
  })
  MenuSurface.draw(plan, painter)
  Assert.equal(#graphics.draws, 1, "the prepared record paints through the menu surface")
  Assert.isTrue(graphics.draws[1].image == images[SHARED].image, "the surface paints the bound lease image")
  Assert.isTrue(graphics.draws[1].quad == preparedRegion.quad, "the surface paints the bound region quad")
  Assert.deepEqual(
    { graphics.draws[1].x, graphics.draws[1].y },
    { 11, 12 },
    "the prepared record applies its signed offsets at the anchor"
  )
  Assert.isNil(scope:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "companion checks leak no borrow")
end

-- An exhausted shared allowance stops fresh enrollment before the
-- gate runs, so a pending semantic page is never requested by a round
-- that cannot pay for its image; polling already-enrolled work stays
-- free and the gate resumes once budget returns.
function T.zero_budget_never_calls_the_gate_for_absent_paths()
  local MenuImageScope = scopeModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)
  local gateCalls = 0
  local function gate()
    gateCalls = gateCalls + 1
    return false
  end
  local starved = scope:prepare({ A_PATH }, budget(0), gate)
  Assert.equal(starved.kind, "pending", "a zero-budget round stays pending")
  Assert.equal(gateCalls, 0, "the gate never runs for a new enrollment the round cannot pay for")
  Assert.equal(countOf(state.requests, A_PATH), 0, "a zero-budget round enrolls nothing")
  local funded = scope:prepare({ A_PATH }, budget(64), gate)
  Assert.equal(funded.kind, "pending", "the pending gate still holds preparation with budget")
  Assert.equal(gateCalls, 1, "the gate runs once budget can pay for the enrollment")
  Assert.isNil(scope:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "the starved rounds leak no borrow")
end

-- The gate runs inside the preparation transaction: discard, release,
-- and nested preparation are rejected before mutation. A gate that
-- lets the rejection escape fails preparation without orphaning pool
-- interests; a gate that catches it and admits proceeds normally, and
-- ordinary release afterwards still drains everything.
function T.reentrant_gate_calls_fail_without_orphaning_pool_interests()
  local MenuImageScope = scopeModule()
  local pool, state = instrumentedPool()
  local scope = MenuImageScope.new(pool)
  local failed = scope:prepare({ A_PATH }, budget(64), function()
    return scope:discard()
  end)
  Assert.equal(failed.kind, "failed", "a reentrant discard fails the preparation")
  Assert.isTrue(
    tostring(failed.error):find("during preparation is forbidden", 1, true) ~= nil,
    "the rejection names the busy boundary: " .. tostring(failed.error)
  )
  Assert.equal(countOf(state.requests, A_PATH), 0, "the rejected gate enrolls no pool interest")
  Assert.isNil(scope:release(), "ordinary release still works after the failed preparation")
  Assert.equal(state.inner:stats().outstandingLeases, 0, "the failed reentrant preparation orphans nothing")

  local pool2, state2 = instrumentedPool()
  local scope2 = MenuImageScope.new(pool2)
  local innerResults = {}
  local ready = scope2:prepare({ A_PATH }, budget(64), function()
    innerResults[#innerResults + 1] = pcall(function()
      return scope2:release()
    end)
    innerResults[#innerResults + 1] = pcall(function()
      return scope2:prepare({ B_PATH }, budget(64))
    end)
    return true
  end)
  Assert.equal(ready.kind, "ready", "a gate that catches rejections and admits still prepares")
  Assert.equal(innerResults[1], false, "release during preparation is rejected")
  Assert.equal(innerResults[2], false, "nested preparation during preparation is rejected")
  Assert.equal(countOf(state2.requests, B_PATH), 0, "the nested preparation enrolls nothing")
  Assert.isNil(scope2:adopt(ready.candidate)())
  Assert.isNil(scope2:release())
  Assert.equal(state2.inner:stats().outstandingLeases, 0, "the guarded preparation settles balanced")
end

return { tests = T }
