-- Composable prepared menu visuals: one declared selection tree derives
-- bounded image and quad demand and a matching prepared tree, adoption
-- publishes a generation atomically, and only committed leaves paint.
-- The wrapped shared-pool fake and the tracking graphics double are the
-- true request/poll/acquire/cancel/release and quad boundaries; faults
-- are injected there, never by reaching into bundle internals.

local Assert = require("tests.support.Assert")
local FakeGraphics = require("tests.support.FakeGraphics")
local MenuPainter = require("libs.hgss.src.ui.MenuPainter")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MenuVisual = require("libs.assets.src.MenuVisual")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local T = {}

local SHARED = "assets/generated/menu/shared.g4im"
local A_PATH = "assets/generated/menu/a.g4im"
local B_PATH = "assets/generated/menu/b.g4im"
local C_PATH = "assets/generated/menu/c.g4im"
local Z_PATH = "assets/generated/menu/z-doomed.g4im"
local LEASE_WIDTH = 64
local LEASE_HEIGHT = 32

---@param counts table<string, integer>
---@param path string
---@return integer count
local function countOf(counts, path)
  return counts[path] or 0
end

---@param allowance integer
---@return table<string, integer>
local function budget(allowance)
  return { remaining = allowance }
end

---@return table bundle module
local function bundleModule()
  local ok, module = pcall(require, "libs.hgss.src.ui.MenuVisualBundle")
  Assert.isTrue(
    ok and type(module) == "table"
      and type(module.image) == "function"
      and type(module.clip) == "function"
      and type(module.new) == "function"
      and type(module.drawPrepared) == "function",
    "a composable prepared visual bundle must exist so one selection derives demand, quads, and paint"
  )
  return module --[[@as table]]
end

---@param path string
---@param offsetX integer
---@param offsetY integer
---@return table record
local function fullRecord(path, offsetX, offsetY)
  return {
    image = path,
    width = LEASE_WIDTH,
    height = LEASE_HEIGHT,
    offsetX = offsetX or 0,
    offsetY = offsetY or 0,
  }
end

---@param path string
---@param x integer
---@param y integer
---@param width integer
---@param height integer
---@param offsetX integer
---@param offsetY integer
---@return table record
local function regionRecord(path, x, y, width, height, offsetX, offsetY)
  return {
    image = path,
    width = width,
    height = height,
    offsetX = offsetX or 0,
    offsetY = offsetY or 0,
    region = { x = x, y = y, width = width, height = height },
  }
end

-- Wraps the shared pool fake at its real boundary: requests delegate to
-- the fake, readiness and faults are scripted per path, a request hook
-- may attempt reentrant scope calls, and every call is counted per path.
---@param events table[]
---@return table pool
---@return table<string, unknown> state
local function instrumentedPool(events)
  local inner = SharedImagePoolFake.new()
  local state = {
    inner = inner,
    pending = {},
    failPoll = {},
    failAcquire = {},
    failRelease = {},
    nilRequest = {},
    requests = {},
    acquires = {},
    cancels = {},
    releaseAttempts = {},
    released = {},
    pathByToken = {},
    pathByLease = {},
    onRequest = nil,
  }
  local pool = {}
  function pool:request(path, sampler, priority)
    if state.nilRequest[path] then
      state.requests[path] = (state.requests[path] or 0) + 1
      return nil
    end
    local token = inner:request(path, sampler, priority)
    state.pathByToken[token] = path
    state.requests[path] = (state.requests[path] or 0) + 1
    local hook = state.onRequest
    if hook ~= nil then
      hook(path)
    end
    return token
  end
  function pool:poll(token)
    local path = assert(state.pathByToken[token], "the bundle polls only tokens it enrolled")
    if state.failPoll[path] then
      return "failed", "injected poll failure at " .. path
    end
    if state.pending[path] then
      return "pending"
    end
    return inner:poll(token)
  end
  function pool:acquire(token)
    local path = assert(state.pathByToken[token], "the bundle acquires only tokens it enrolled")
    if state.failAcquire[path] then
      error("injected acquire failure at " .. path, 0)
    end
    local lease = inner:acquire(token)
    if lease.width == nil then
      lease.width = LEASE_WIDTH
    end
    if lease.height == nil then
      lease.height = LEASE_HEIGHT
    end
    if lease.kind == nil then
      lease.kind = "rgba8"
    end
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
  function pool:preparation()
    return inner:preparation()
  end
  function pool:release(lease)
    local path = assert(state.pathByLease[lease], "the bundle returns only leases it acquired")
    state.releaseAttempts[path] = (state.releaseAttempts[path] or 0) + 1
    events[#events + 1] = { kind = "lease-release-attempt", path = path }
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

-- Graphics double whose quads record their own release, so derivative
-- ownership is observable exactly; a scripted attempt number or a
-- release fault injects failure at the true host boundary.
---@param events table[]
---@return table graphics
---@return table<string, unknown> state
local function trackingGraphics(events)
  local graphics = FakeGraphics.new()
  local state = {
    quads = {},
    quadAttempts = 0,
    failQuadAt = nil,
    malformedQuadAt = nil,
    malformedQuadValue = nil,
    failQuadRelease = false,
  }
  local originalNewQuad = graphics.newQuad
  graphics.newQuad = function(x, y, w, h, imgW, imgH)
    state.quadAttempts = state.quadAttempts + 1
    if state.failQuadAt ~= nil and state.quadAttempts == state.failQuadAt then
      error("injected newQuad failure", 0)
    end
    if state.malformedQuadAt ~= nil and state.quadAttempts == state.malformedQuadAt then
      return state.malformedQuadValue
    end
    local quad = originalNewQuad(x, y, w, h, imgW, imgH)
    quad.releaseCount = 0
    quad.release = function()
      quad.releaseCount = quad.releaseCount + 1
      events[#events + 1] = { kind = "quad-release", quad = quad }
      if state.failQuadRelease then
        error("injected quad release failure", 0)
      end
    end
    state.quads[#state.quads + 1] = quad
    events[#events + 1] = { kind = "quad-create", quad = quad }
    return quad
  end
  return graphics, state
end

---@param events table[]
---@param kind string
---@param quad table?
---@param path string?
---@return integer index or 0 when absent
local function eventIndex(events, kind, quad, path)
  for index, event in ipairs(events) do
    if event.kind == kind and (quad == nil or event.quad == quad) and (path == nil or event.path == path) then
      return index
    end
  end
  return 0
end

---@return table bundle
---@return table pool
---@return table<string, unknown> poolState
---@return table graphics
---@return table<string, unknown> graphicsState
---@return table[] events
---@return table scope
local function newHarness()
  local bundle = bundleModule()
  local events = {}
  local pool, poolState = instrumentedPool(events)
  local graphics, graphicsState = trackingGraphics(events)
  local scope = bundle.new(pool, graphics)
  return bundle, pool, poolState, graphics, graphicsState, events, scope
end

---@param scope table
---@param selection table
---@param allowance integer
---@return table ready result
local function readyResult(scope, selection, allowance)
  local result = scope:prepare(selection, budget(allowance))
  Assert.equal(result.kind, "ready", "the selected tree prepares: " .. tostring(result.error))
  Assert.notNil(result.candidate, "a ready result carries its candidate")
  Assert.notNil(result.assets, "a ready result carries its prepared tree")
  return result
end

---@param scope table
---@param selection table
---@param allowance integer
---@return table assets the committed prepared tree
local function commitSelection(scope, selection, allowance)
  local result = readyResult(scope, selection, allowance or 64)
  local retire = scope:adopt(result.candidate)
  Assert.equal(type(retire), "function", "adoption returns its retirement closure")
  Assert.isNil(retire(), "adoption retirement is clean")
  return result.assets
end

---@param leaf table
---@param graphics table
---@param x integer
---@param y integer
---@return table draw record
local function drawLeaf(leaf, graphics, x, y)
  local before = #graphics.draws
  leaf:draw(graphics, x, y)
  Assert.equal(#graphics.draws, before + 1, "one leaf draw paints exactly once")
  return graphics.draws[#graphics.draws]
end

---@param graphicsState table<string, unknown>
---@param firstIndex integer
local function assertQuadsReleasedOnce(graphicsState, firstIndex)
  local quads = graphicsState.quads --[[@as table[] ]]
  for index = firstIndex, #quads do
    Assert.equal(quads[index].releaseCount, 1, "owned quad " .. index .. " releases exactly once")
  end
end

function T.declaration_and_selection_admit_only_detached_authenticated_trees()
  local bundle, _pool, state, graphics, graphicsState, _events, scope = newHarness()

  -- Declaration is pure: neither pool nor graphics sees any work.
  local full = fullRecord(SHARED, -3, 5)
  local background = bundle.image(full)
  local tileRecord = regionRecord(SHARED, 4, 2, 16, 8, 2, -1)
  local tile = bundle.image(tileRecord)
  local clipFrames = {
    { visual = regionRecord(B_PATH, 0, 0, 16, 8, 1, 2), durationTicks = 2 },
    { visual = regionRecord(B_PATH, 16, 0, 16, 8, 10, -3), durationTicks = 3 },
  }
  local animation = bundle.clip({
    frames = clipFrames,
    direction = "forward",
    playback = "loop",
    loopFrom = 1,
  })
  Assert.equal(countOf(state.requests, SHARED), 0, "declaring an image makes no pool request")
  Assert.equal(countOf(state.requests, B_PATH), 0, "declaring a clip makes no pool request")
  Assert.equal(graphicsState.quadAttempts, 0, "declaration creates no quad")
  Assert.equal(#graphics.images, 0, "declaration creates no image")
  Assert.isNil(background.image, "a declaration exposes no raw image path")
  Assert.isNil(background.lease, "a declaration exposes no lease")
  Assert.isNil(background.quad, "a declaration exposes no quad")
  Assert.isNil(background.record, "a declaration exposes no raw record")

  -- Mutating every caller-owned input afterwards changes nothing admitted.
  full.image = C_PATH
  full.width = 8
  full.offsetX = 99
  tileRecord.region.x = 40
  tileRecord.offsetY = 77
  clipFrames[1].visual.offsetX = 99
  clipFrames[1].durationTicks = 50

  local sharedGroup = { tile = tile }
  local selection = {
    background = background,
    tiles = { tile, false },
    animation = animation,
    empty = {},
    nested = { deep = background },
    left = sharedGroup,
    right = sharedGroup,
  }
  local result = readyResult(scope, selection, 64)
  local assets = result.assets
  Assert.notNil(assets.background, "the background role carries a prepared leaf")
  Assert.isFalse(assets.tiles[2], "explicit absence stays false in the prepared tree")
  Assert.notNil(assets.tiles[1], "the dense array role carries a prepared leaf")
  Assert.notNil(assets.animation, "the clip role carries a prepared clip")
  Assert.notNil(assets.nested.deep, "a nested group role carries a prepared leaf")
  Assert.notNil(assets.left.tile, "a shared subgroup prepares at its first role")
  Assert.notNil(assets.right.tile, "a shared subgroup prepares at its second role")
  Assert.equal(type(assets.empty), "table", "an empty group stays a group")
  Assert.isNil(next(assets.empty), "an empty group prepares empty")
  Assert.equal(countOf(state.requests, SHARED), 1, "repeated paths on one texture request once")
  Assert.equal(countOf(state.requests, B_PATH), 1, "all clip frames on one texture request once")
  Assert.equal(countOf(state.requests, C_PATH), 0, "a mutated caller path is never demanded")

  -- Caller mutation of the selection and of the returned tree cannot
  -- rewrite the candidate: the captured leaf still draws its admitted facts.
  local backgroundLeaf = assets.background
  selection.background = false
  selection.injected = tile
  assets.background = false
  pcall(function()
    backgroundLeaf.offsetX = 123
    backgroundLeaf.image = C_PATH
  end)
  local retire = scope:adopt(result.candidate)
  Assert.isNil(retire(), "adopting a candidate whose public trees were mutated still works")
  local draw = drawLeaf(backgroundLeaf, graphics, 10, 10)
  Assert.equal(draw.x, 7, "the admitted signed x offset applies once")
  Assert.equal(draw.y, 15, "the admitted signed y offset applies once")
  Assert.isNil(draw.quad, "a full-image leaf draws without a quad")
  local sampler = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }
  Assert.isTrue(
    draw.image == state.inner:findPhysical(SHARED, sampler),
    "the admitted path, not the mutated caller path, paints"
  )
  local tileDraw = drawLeaf(assets.tiles[1], graphics, 100, 50)
  Assert.deepEqual({ tileDraw.x, tileDraw.y }, { 102, 49 }, "the admitted region offset is unaffected by mutation")
  Assert.equal(tileDraw.quad.x, 4, "the admitted region x is unaffected by mutation")
  local sampled = drawLeaf(assets.animation:sample(0), graphics, 0, 0)
  Assert.deepEqual({ sampled.x, sampled.y }, { 1, 2 }, "the admitted clip frame offset is unaffected by mutation")
  local leftDraw = drawLeaf(assets.left.tile, graphics, 0, 0)
  local rightDraw = drawLeaf(assets.right.tile, graphics, 0, 0)
  Assert.deepEqual(
    { leftDraw.x, leftDraw.y },
    { rightDraw.x, rightDraw.y },
    "both roles of a shared subgroup draw the admitted leaf facts"
  )

  -- Invalid declarations fail before any demand exists.
  Assert.throws(function()
    return bundle.image({ image = SHARED, width = 64 })
  end, "an incomplete image record is rejected")
  Assert.throws(function()
    return bundle.image({
      image = SHARED,
      width = 64,
      height = 32,
      offsetX = 0,
      offsetY = 0,
      bogus = true,
    })
  end, "an image record with an unknown field is rejected")
  Assert.throws(function()
    return bundle.image({
      image = SHARED,
      width = 16,
      height = 8,
      offsetX = 0,
      offsetY = 0,
      region = { x = 0, y = 0, width = 8, height = 8 },
    })
  end, "a region that disagrees with the visual size is rejected")
  Assert.throws(function()
    return bundle.clip({ frames = {}, direction = "forward", playback = "loop", loopFrom = 1 })
  end, "a clip without frames is rejected")
  Assert.throws(function()
    return bundle.clip({
      frames = { { visual = fullRecord(SHARED, 0, 0), durationTicks = 1 } },
      direction = "sideways",
      playback = "loop",
      loopFrom = 1,
    })
  end, "a clip with an unknown direction is rejected")
  Assert.throws(function()
    return bundle.clip({
      frames = { { visual = fullRecord(SHARED, 0, 0), durationTicks = 1 } },
      direction = "forward",
      playback = "loop",
      loopFrom = 2,
    })
  end, "a clip loop start past its frames is rejected")
  Assert.throws(function()
    return bundle.clip({
      frames = { { visual = fullRecord(SHARED, 0, 0), durationTicks = 0 } },
      direction = "forward",
      playback = "loop",
      loopFrom = 1,
    })
  end, "a clip frame with a zero duration is rejected")

  -- Invalid selections are rejected before any mutation of the
  -- committed generation or its pool interests.
  local requestsBefore = countOf(state.requests, SHARED) + countOf(state.requests, B_PATH)
  local acquiresBefore = countOf(state.acquires, SHARED) + countOf(state.acquires, B_PATH)
  local quadAttemptsBefore = graphicsState.quadAttempts
  local forgedCalled = false
  local cyclic = {}
  cyclic.self = cyclic
  local invalidSelections = {
    function()
      return { background = fullRecord(SHARED, 0, 0) }
    end,
    function()
      return { background = true }
    end,
    function()
      return { background = "art" }
    end,
    function()
      return { background = 7 }
    end,
    function()
      return { [1] = background, [3] = tile }
    end,
    function()
      return { [1] = background, named = tile }
    end,
    function()
      return { [""] = background }
    end,
    function()
      return cyclic
    end,
    function()
      return {
        background = {
          draw = function()
            forgedCalled = true
          end,
        },
      }
    end,
    function()
      return { background = assets.tiles[1] }
    end,
    function()
      return { nested = 42 }
    end,
  }
  for index, makeSelection in ipairs(invalidSelections) do
    Assert.throws(function()
      return scope:prepare(makeSelection(), budget(64))
    end, "invalid selection " .. index .. " is rejected")
  end
  Assert.throws(function()
    return scope:prepare(background, budget(64))
  end, "a bare declaration as the root group is rejected")
  Assert.throws(function()
    return scope:prepare(false, budget(64))
  end, "a bare false as the root group is rejected")
  local breadcrumb = Assert.throws(function()
    return scope:prepare({ outer = { inner = true } }, budget(64))
  end, "a bad nested leaf is rejected")
  Assert.isTrue(
    tostring(breadcrumb):find("outer", 1, true) ~= nil and tostring(breadcrumb):find("inner", 1, true) ~= nil,
    "the rejection names its field breadcrumb: " .. tostring(breadcrumb)
  )
  Assert.isFalse(forgedCalled, "a forged leaf draw method is never invoked")

  Assert.throws(function()
    return scope:prepare(selection, nil)
  end, "preparation without an allowance is rejected")
  Assert.throws(function()
    return scope:prepare(selection, {})
  end, "an allowance without remaining credit is rejected")
  Assert.throws(function()
    return scope:prepare(selection, budget(-1))
  end, "a negative allowance is rejected")
  Assert.throws(function()
    return scope:prepare(selection, { remaining = 0.5 })
  end, "a fractional allowance is rejected")
  Assert.throws(function()
    return bundle.new(nil, graphics)
  end, "a scope without its image pool is rejected")
  Assert.throws(function()
    return bundle.new(_pool, nil)
  end, "a scope without its graphics is rejected")
  Assert.throws(function()
    return bundle.new(_pool, {})
  end, "a scope without its quad constructor is rejected")

  Assert.equal(
    countOf(state.requests, SHARED) + countOf(state.requests, B_PATH),
    requestsBefore,
    "rejected declarations and selections enroll no request"
  )
  Assert.equal(
    countOf(state.acquires, SHARED) + countOf(state.acquires, B_PATH),
    acquiresBefore,
    "rejected declarations and selections acquire nothing"
  )
  Assert.equal(graphicsState.quadAttempts, quadAttemptsBefore, "rejected input creates no quad")
  local stillDraws = drawLeaf(assets.nested.deep, graphics, 10, 10)
  Assert.deepEqual({ stillDraws.x, stillDraws.y }, { 7, 15 }, "the committed generation survives every rejection")

  Assert.isNil(scope:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "strict admission leaks no borrow")
end

-- Draws once and reports whether the leaf stayed live; used only where a
-- live draw is the observable proof and its position was already checked.
---@param leaf table
---@param graphics table
---@return boolean
local function warmDrawSurvives(leaf, graphics)
  local before = #graphics.draws
  local ok = pcall(function()
    leaf:draw(graphics, 0, 0)
  end)
  return ok and #graphics.draws == before + 1
end

function T.selection_derived_demand_is_bounded_and_warm_reuse_spends_nothing()
  local bundle, _pool, state, graphics, graphicsState, _events, scope = newHarness()

  local function makeSelection(backgroundOffsetX, regionX)
    return {
      background = bundle.image(fullRecord(SHARED, backgroundOffsetX, 0)),
      tiles = {
        bundle.image(regionRecord(SHARED, regionX, 2, 16, 8, 1, 1)),
        bundle.image(regionRecord(SHARED, regionX, 2, 16, 8, 5, 5)),
      },
      animation = bundle.clip({
        frames = {
          { visual = regionRecord(B_PATH, 0, 0, 8, 8, 0, 0), durationTicks = 2 },
          { visual = regionRecord(B_PATH, 8, 0, 8, 8, 3, 0), durationTicks = 2 },
        },
        direction = "forward",
        playback = "loop",
        loopFrom = 1,
      }),
    }
  end

  -- A delayed clip texture holds the whole tree pending: its request is
  -- enrolled once, it never acquires, and no quad is built early.
  state.pending[B_PATH] = true
  local delayedAllowance = budget(64)
  local delayed = scope:prepare(makeSelection(0, 4), delayedAllowance)
  Assert.equal(delayed.kind, "pending", "a pending clip texture keeps the selection pending")
  Assert.isNil(delayed.candidate, "a pending result publishes no candidate")
  Assert.equal(countOf(state.requests, B_PATH), 1, "the delayed texture requests once")
  Assert.equal(countOf(state.acquires, B_PATH), 0, "the delayed texture never acquires while pending")
  Assert.equal(graphicsState.quadAttempts, 0, "no quad is built before every image is held")
  Assert.isTrue(delayedAllowance.remaining >= 0, "the allowance never drops below zero")

  -- Funding resumes the same stage credit by credit: two acquisitions
  -- plus three distinct quads remain, so three credits cannot finish;
  -- each later credit completes exactly one more quad.
  state.pending[B_PATH] = nil
  local starved = budget(3)
  local starvedResult = scope:prepare(makeSelection(0, 4), starved)
  Assert.equal(starvedResult.kind, "pending", "three credits cannot pay for both acquisitions and all quads")
  Assert.equal(starved.remaining, 0, "starved preparation spends every credit")
  Assert.equal(countOf(state.acquires, B_PATH), 1, "the resumed stage acquires the delayed texture once")
  Assert.equal(countOf(state.acquires, SHARED), 1, "the resumed stage acquires the shared texture once")
  Assert.equal(graphicsState.quadAttempts, 1, "quad work begins only after both acquisitions are held")
  local middleCredit = budget(1)
  local middleResult = scope:prepare(makeSelection(0, 4), middleCredit)
  Assert.equal(middleResult.kind, "pending", "one more quad credit still cannot finish the tree")
  Assert.equal(middleCredit.remaining, 0, "the middle quad spends its credit")
  Assert.equal(graphicsState.quadAttempts, 2, "quad work is retained across equivalent polls")
  local finalCredit = budget(1)
  local ready = scope:prepare(makeSelection(0, 4), finalCredit)
  Assert.equal(ready.kind, "ready", "the last quad credit completes the selection")
  Assert.equal(finalCredit.remaining, 0, "the final quad spends the last credit")
  Assert.equal(countOf(state.requests, SHARED), 1, "the shared texture requests once across all rounds")
  Assert.equal(countOf(state.requests, B_PATH), 1, "the clip texture requests once across all rounds")
  Assert.equal(countOf(state.acquires, SHARED), 1, "the shared texture acquires once across all rounds")
  Assert.equal(countOf(state.acquires, B_PATH), 1, "the clip texture acquires once across all rounds")
  Assert.equal(graphicsState.quadAttempts, 3, "identical regions share one quad and clip frames take one each")

  local retire = scope:adopt(ready.candidate)
  Assert.isNil(retire(), "first adoption retirement is clean")
  local firstTile = drawLeaf(ready.assets.tiles[1], graphics, 0, 0)
  local secondTile = drawLeaf(ready.assets.tiles[2], graphics, 0, 0)
  Assert.isTrue(firstTile.quad == secondTile.quad, "identical regions on one lease share their quad")
  Assert.deepEqual({ firstTile.x, firstTile.y }, { 1, 1 }, "the first offset keeps its own origin on the shared quad")
  Assert.deepEqual(
    { secondTile.x, secondTile.y },
    { 5, 5 },
    "the second offset keeps its own origin on the shared quad"
  )
  local sharedTileQuad = firstTile.quad

  -- Reconstructing equivalent declarations spends nothing at zero budget
  -- and returns the identical committed tree under a fresh candidate.
  local snapshot = {
    requests = countOf(state.requests, SHARED) + countOf(state.requests, B_PATH),
    acquires = countOf(state.acquires, SHARED) + countOf(state.acquires, B_PATH),
    quads = graphicsState.quadAttempts,
  }
  local warm = readyResult(scope, makeSelection(0, 4), 0)
  Assert.isTrue(warm.assets == ready.assets, "an equivalent committed selection returns the identical prepared tree")
  Assert.equal(
    countOf(state.requests, SHARED) + countOf(state.requests, B_PATH),
    snapshot.requests,
    "warm preparation enrolls no request"
  )
  Assert.equal(
    countOf(state.acquires, SHARED) + countOf(state.acquires, B_PATH),
    snapshot.acquires,
    "warm preparation acquires nothing"
  )
  Assert.equal(graphicsState.quadAttempts, snapshot.quads, "warm preparation creates no quad")
  Assert.isNil(scope:adopt(warm.candidate)(), "no-op adoption retirement is clean")
  Assert.isTrue(warmDrawSurvives(ready.assets.background, graphics), "committed leaves stay live across no-op adoption")

  -- A changed offset on the same paths is a new generation that still
  -- spends nothing: the old leaf dies, the new leaf paints the new origin.
  local oldBackground = ready.assets.background
  local shifted = readyResult(scope, makeSelection(7, 4), 0)
  Assert.equal(graphicsState.quadAttempts, snapshot.quads, "an offset-only change creates no quad")
  Assert.isNil(scope:adopt(shifted.candidate)(), "offset-change retirement is clean")
  Assert.throws(function()
    oldBackground:draw(graphics, 0, 0)
  end, "a replaced generation leaf can no longer draw")
  local shiftedDraw = drawLeaf(shifted.assets.background, graphics, 0, 0)
  Assert.equal(shiftedDraw.x, 7, "the changed offset paints in the new generation")

  -- A changed region on the same paths is charged exactly one quad
  -- credit, and retiring the old region releases only its quad.
  local oldTileQuad = sharedTileQuad
  local changedRegion = scope:prepare(makeSelection(7, 20), budget(0))
  Assert.equal(changedRegion.kind, "pending", "a new region cannot appear with zero budget")
  Assert.equal(graphicsState.quadAttempts, snapshot.quads, "zero budget creates no replacement quad")
  local regionReady = readyResult(scope, makeSelection(7, 20), 1)
  Assert.equal(graphicsState.quadAttempts, snapshot.quads + 1, "the changed region creates exactly one quad")
  Assert.equal(
    countOf(state.acquires, SHARED) + countOf(state.acquires, B_PATH),
    snapshot.acquires,
    "the changed region reuses the held leases"
  )
  Assert.isNil(scope:adopt(regionReady.candidate)(), "region-change retirement is clean")
  Assert.equal(oldTileQuad.releaseCount, 1, "the retired region quad releases exactly once")
  Assert.equal(countOf(state.released, SHARED), 0, "the still-held shared lease is not released with its old quad")

  -- An empty selection retires every old-only lease and quad.
  local empty = readyResult(scope, {}, 0)
  Assert.isNil(next(empty.assets), "the empty selection prepares an empty tree")
  Assert.isNil(scope:adopt(empty.candidate)(), "empty adoption retirement is clean")
  Assert.equal(state.inner:stats().outstandingLeases, 0, "the empty generation holds no borrow")
  assertQuadsReleasedOnce(graphicsState, 1)
  Assert.equal(countOf(state.released, SHARED), 1, "the shared lease returns once at the empty generation")
  Assert.equal(countOf(state.released, B_PATH), 1, "the clip lease returns once at the empty generation")
  Assert.isNil(scope:release())
end

function T.canonical_clip_frames_offsets_and_bad_companions_are_exact()
  local bundle, _pool, state, graphics, graphicsState, _events, scope = newHarness()

  local function clipSelection(direction, playback)
    return {
      animation = bundle.clip({
        frames = {
          { visual = regionRecord(B_PATH, 0, 0, 16, 8, 1, 2), durationTicks = 2 },
          { visual = regionRecord(B_PATH, 16, 0, 16, 8, 10, -3), durationTicks = 3 },
          { visual = regionRecord(B_PATH, 32, 0, 16, 8, -5, 7), durationTicks = 4 },
        },
        direction = direction,
        playback = playback,
        loopFrom = 2,
      }),
    }
  end

  ---@param animation table
  ---@param tick integer
  ---@param expectedIndex integer offsets by frame
  local function assertSample(animation, tick, expectedIndex)
    local offsets = { { 1, 2 }, { 10, -3 }, { -5, 7 } }
    local frameDraw = drawLeaf(animation:frame(expectedIndex), graphics, 100, 50)
    local sampleDraw = drawLeaf(animation:sample(tick), graphics, 100, 50)
    Assert.deepEqual(
      { sampleDraw.x, sampleDraw.y },
      { frameDraw.x, frameDraw.y },
      "tick " .. tick .. " samples frame " .. expectedIndex
    )
    Assert.deepEqual(
      { sampleDraw.x, sampleDraw.y },
      { 100 + offsets[expectedIndex][1], 50 + offsets[expectedIndex][2] },
      "frame " .. expectedIndex .. " paints its signed offset once"
    )
    Assert.isTrue(sampleDraw.quad == frameDraw.quad, "sampled and indexed frames share their prepared quad")
    Assert.equal(sampleDraw.quad.x, (expectedIndex - 1) * 16, "frame " .. expectedIndex .. " uses its atlas region")
  end

  local cases = {
    {
      direction = "forward",
      playback = "loop",
      samples = { { 0, 1 }, { 1, 1 }, { 2, 2 }, { 4, 2 }, { 5, 3 }, { 8, 3 }, { 9, 2 }, { 11, 2 }, { 12, 3 }, { 16, 2 } },
    },
    {
      direction = "reverse",
      playback = "loop",
      samples = { { 0, 3 }, { 3, 3 }, { 4, 2 }, { 6, 2 }, { 7, 1 }, { 8, 1 }, { 9, 3 }, { 12, 3 }, { 13, 2 }, { 16, 3 } },
    },
    {
      direction = "forward",
      playback = "once",
      samples = { { 0, 1 }, { 5, 3 }, { 9, 3 }, { 100, 3 } },
    },
    {
      direction = "reverse",
      playback = "once",
      samples = { { 0, 3 }, { 7, 1 }, { 9, 1 }, { 100, 1 } },
    },
  }
  local previousAnimation = nil
  for _, case in ipairs(cases) do
    local assets = commitSelection(scope, clipSelection(case.direction, case.playback), 64)
    if previousAnimation ~= nil then
      Assert.throws(function()
        return previousAnimation:frame(1)
      end, "a replaced clip generation can no longer be sampled")
    end
    for _, sample in ipairs(case.samples) do
      assertSample(assets.animation, sample[1], sample[2])
    end
    previousAnimation = assets.animation
  end

  local animation = previousAnimation
  Assert.throws(function()
    return animation:frame(0)
  end, "frame zero is rejected")
  Assert.throws(function()
    return animation:frame(4)
  end, "a frame past the clip is rejected")
  Assert.throws(function()
    return animation:frame(1.5)
  end, "a fractional frame index is rejected")
  Assert.throws(function()
    return animation:frame(nil)
  end, "a missing frame index is rejected")
  Assert.throws(function()
    return animation:sample(-1)
  end, "a negative tick is rejected")
  Assert.throws(function()
    return animation:sample(0.5)
  end, "a fractional tick is rejected")
  Assert.throws(function()
    return animation:sample(nil)
  end, "a missing tick is rejected")

  local leaf = animation:frame(1)
  local otherGraphics = FakeGraphics.new()
  Assert.throws(function()
    leaf:draw(otherGraphics, 0, 0)
  end, "a leaf drawn through a foreign graphics host is rejected")
  Assert.equal(#otherGraphics.draws, 0, "the foreign host paints nothing")
  Assert.throws(function()
    leaf:draw(nil, 0, 0)
  end, "a leaf drawn without graphics is rejected")
  Assert.throws(function()
    leaf:draw(graphics, 0.5, 0)
  end, "a fractional anchor is rejected")
  Assert.throws(function()
    leaf:draw(graphics, 0, 0 / 0)
  end, "a non-finite anchor is rejected")
  Assert.throws(function()
    leaf:draw(graphics, math.huge, 0)
  end, "an infinite anchor is rejected")

  -- Bad actual companions fail the candidate without touching the
  -- committed generation, and any quad built for the attempt drains.
  local committedDraw = drawLeaf(leaf, graphics, 100, 50)
  local quadsBefore = graphicsState.quadAttempts
  local outOfBounds = scope:prepare(
    { bad = bundle.image(regionRecord(B_PATH, 56, 0, 16, 8, 0, 0)) },
    budget(64)
  )
  Assert.equal(outOfBounds.kind, "failed", "an out-of-bounds region never reports ready")
  Assert.isTrue(
    type(outOfBounds.error) == "string"
      and outOfBounds.error ~= ""
      and (outOfBounds.error:find(B_PATH, 1, true) ~= nil or outOfBounds.error:find("bad", 1, true) ~= nil),
    "the region failure names its path or role: " .. tostring(outOfBounds.error)
  )
  assertQuadsReleasedOnce(graphicsState, quadsBefore + 1)
  local mismatch = scope:prepare(
    {
      bad = bundle.image({
        image = B_PATH,
        width = 8,
        height = 8,
        offsetX = 0,
        offsetY = 0,
      }),
    },
    budget(64)
  )
  Assert.equal(mismatch.kind, "failed", "a full visual that disagrees with its lease never reports ready")
  Assert.isTrue(type(mismatch.error) == "string" and mismatch.error ~= "", "the size failure carries its cause")
  local afterDraw = drawLeaf(leaf, graphics, 100, 50)
  Assert.deepEqual(
    { afterDraw.x, afterDraw.y },
    { committedDraw.x, committedDraw.y },
    "the committed clip still paints after companion failures"
  )
  Assert.equal(countOf(state.requests, B_PATH), 1, "companion failures enroll no new request")

  Assert.isNil(scope:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "canonical checks leak no borrow")
end

function T.atomic_replacement_supersession_and_lifetime_are_exactly_once()
  local bundle, _pool, state, graphics, graphicsState, events, scope = newHarness()

  local function treeSelection(extraX, backgroundOffsetX)
    return {
      background = bundle.image(fullRecord(SHARED, backgroundOffsetX or 0, 0)),
      tile = bundle.image(regionRecord(SHARED, 4, 2, 16, 8, 1, 1)),
      animation = bundle.clip({
        frames = {
          { visual = regionRecord(B_PATH, 0, 0, 16, 8, 2, 0), durationTicks = 2 },
          { visual = regionRecord(B_PATH, 16, 0, 16, 8, 4, 0), durationTicks = 2 },
        },
        direction = "forward",
        playback = "loop",
        loopFrom = 1,
      }),
      extra = bundle.image(regionRecord(C_PATH, extraX, 0, 16, 8, 0, 0)),
    }
  end
  local function baseSelection()
    return {
      background = bundle.image(fullRecord(SHARED, 0, 0)),
      tile = bundle.image(regionRecord(SHARED, 4, 2, 16, 8, 1, 1)),
      animation = bundle.clip({
        frames = {
          { visual = regionRecord(B_PATH, 0, 0, 16, 8, 2, 0), durationTicks = 2 },
          { visual = regionRecord(B_PATH, 16, 0, 16, 8, 4, 0), durationTicks = 2 },
        },
        direction = "forward",
        playback = "loop",
        loopFrom = 1,
      }),
    }
  end

  local committed = commitSelection(scope, baseSelection(), 64)
  local committedBackground = committed.background

  -- A ready candidate may be sampled purely but never drawn; rejecting
  -- it returns only its staged additions and leaves the committed
  -- generation painting.
  local candidateB = readyResult(scope, treeSelection(0), 64)
  Assert.throws(function()
    candidateB.assets.extra:draw(graphics, 0, 0)
  end, "a candidate leaf cannot draw before adoption")
  Assert.notNil(candidateB.assets.animation:sample(0), "a candidate clip may be sampled before adoption")
  Assert.notNil(candidateB.assets.animation:frame(2), "a candidate clip may be indexed before adoption")
  Assert.throws(function()
    candidateB.assets.animation:sample(0):draw(graphics, 0, 0)
  end, "a candidate sampled frame cannot draw before adoption")
  drawLeaf(committedBackground, graphics, 0, 0)
  local candidateQuad = graphicsState.quads[#graphicsState.quads]
  Assert.isNil(scope:discard(), "discarding a staged candidate is clean")
  Assert.throws(function()
    candidateB.assets.animation:sample(0)
  end, "a discarded candidate can no longer be sampled")
  Assert.throws(function()
    candidateB.assets.extra:draw(graphics, 0, 0)
  end, "a discarded candidate leaf can no longer draw")
  Assert.equal(countOf(state.released, C_PATH), 1, "discard returns only the staged lease")
  Assert.equal(candidateQuad.releaseCount, 1, "discard releases only the staged quad")
  Assert.equal(countOf(state.released, SHARED), 0, "discard never returns a committed lease")
  Assert.equal(countOf(state.released, B_PATH), 0, "discard never returns a shared clip lease")
  Assert.throws(function()
    scope:adopt(candidateB.candidate)
  end, "a discarded candidate can never be adopted")
  drawLeaf(committedBackground, graphics, 0, 0)

  -- A different selection with the identical path set supersedes the
  -- staged candidate before any work: the old candidate is stale, the
  -- committed generation still paints, and shared quads survive.
  local stagedB = readyResult(scope, treeSelection(0), 64)
  local stagedQuad = graphicsState.quads[#graphicsState.quads]
  local sharedTileQuad = nil
  for _, quad in ipairs(graphicsState.quads) do
    if quad.x == 4 and quad.releaseCount == 0 then
      sharedTileQuad = quad
    end
  end
  local candidateC = readyResult(scope, treeSelection(16, 9), 64)
  Assert.throws(function()
    stagedB.assets.extra:draw(graphics, 0, 0)
  end, "a superseded candidate leaf can no longer draw")
  Assert.throws(function()
    scope:adopt(stagedB.candidate)
  end, "a superseded candidate can never be adopted")
  Assert.equal(stagedQuad.releaseCount, 1, "supersession releases the staged-only quad")
  Assert.equal(sharedTileQuad.releaseCount, 0, "supersession keeps the shared committed quad")
  drawLeaf(committedBackground, graphics, 0, 0)

  -- A foreign scope candidate is refused before any mutation.
  local foreignEvents = {}
  local foreignPool, _foreignState = instrumentedPool(foreignEvents)
  local foreignGraphics, _foreignGraphicsState = trackingGraphics(foreignEvents)
  local foreignScope = bundle.new(foreignPool, foreignGraphics)
  local foreign = readyResult(foreignScope, baseSelection(), 64)
  Assert.throws(function()
    scope:adopt(foreign.candidate)
  end, "a candidate from another scope can never be adopted")
  drawLeaf(committedBackground, graphics, 0, 0)
  Assert.isNil(foreignScope:release())

  -- Adoption invalidates the old generation immediately, blocks new
  -- preparation until retirement drains, and retirement settles once.
  local retireC = scope:adopt(candidateC.candidate)
  Assert.throws(function()
    committedBackground:draw(graphics, 0, 0)
  end, "the replaced generation stops drawing at adoption")
  Assert.throws(function()
    committed.animation:sample(0)
  end, "the replaced clip generation stops sampling at adoption")
  drawLeaf(candidateC.assets.background, graphics, 0, 0)
  local requestsBeforeRefused = countOf(state.requests, C_PATH)
  Assert.throws(function()
    scope:prepare(baseSelection(), budget(64))
  end, "preparation is rejected while retirement is outstanding")
  Assert.equal(countOf(state.requests, C_PATH), requestsBeforeRefused, "the refused preparation enrolls nothing new")
  Assert.isNil(retireC(), "retirement after publication is clean")
  Assert.isNil(retireC(), "retirement is idempotent")
  Assert.throws(function()
    scope:adopt(candidateC.candidate)
  end, "a candidate cannot be adopted twice")

  -- A no-op committed candidate may be discarded or adopted without
  -- ever invalidating the leaves it shares with the committed tree.
  local committedC = candidateC.assets
  local noop = readyResult(scope, treeSelection(16, 9), 0)
  Assert.isTrue(noop.assets == committedC, "the no-op candidate shares the committed tree")
  Assert.isNil(scope:discard(), "discarding a no-op candidate is clean")
  drawLeaf(committedC.background, graphics, 0, 0)
  local noopSecond = readyResult(scope, treeSelection(16, 9), 0)
  local retireNoop = scope:adopt(noopSecond.candidate)
  drawLeaf(committedC.background, graphics, 0, 0)
  Assert.isNil(retireNoop(), "no-op retirement is clean")
  drawLeaf(committedC.background, graphics, 0, 0)

  -- Release drains an outstanding retirement exactly once; late
  -- retirement stays a harmless no-op and every handle is dead.
  local onlyA = readyResult(scope, { solo = bundle.image(fullRecord(A_PATH, 0, 0)) }, 64)
  local retireOnlyA = scope:adopt(onlyA.candidate)
  Assert.isNil(scope:release(), "release with retirement outstanding is clean")
  Assert.isNil(retireOnlyA(), "late retirement after release is a harmless no-op")
  Assert.isNil(retireOnlyA(), "late retirement stays idempotent")
  Assert.throws(function()
    onlyA.assets.solo:draw(graphics, 0, 0)
  end, "a released leaf can no longer draw")
  Assert.throws(function()
    committedC.background:draw(graphics, 0, 0)
  end, "a released committed leaf can no longer draw")
  assertQuadsReleasedOnce(graphicsState, 1)
  Assert.equal(state.inner:stats().outstandingLeases, 0, "release returns every borrow")
  Assert.equal(countOf(state.released, SHARED), 1, "the shared lease settles exactly once")
  Assert.equal(countOf(state.released, B_PATH), 1, "the clip lease settles exactly once")
  Assert.equal(countOf(state.released, C_PATH), 3, "every staged lease settles exactly once")
  Assert.equal(countOf(state.released, A_PATH), 1, "the final lease settles exactly once")
  Assert.throws(function()
    scope:prepare(baseSelection(), budget(64))
  end, "preparation after release is rejected")
  Assert.isNil(scope:discard(), "discard after release is clean")
  Assert.isNil(scope:release(), "repeated release is clean")
  Assert.isTrue(eventIndex(events, "quad-create", nil, nil) > 0, "the harness recorded quad work")
end

-- A candidate token is never a selection: at the root or nested in
-- a group, current, consumed, or foreign, admission rejects it
-- before any stage mutation, and the staged candidate stays live.
function T.candidate_tokens_are_rejected_at_any_selection_position()
  local bundle, _pool, _state, graphics, _graphicsState, _events, scope = newHarness()
  local committedAssets = commitSelection(scope, { background = bundle.image(fullRecord(SHARED, 0, 0)) }, 64)

  local staged = readyResult(
    scope,
    {
      background = bundle.image(fullRecord(SHARED, 0, 0)),
      extra = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
    },
    64
  )
  local allowance = budget(64)
  Assert.throws(function()
    return scope:prepare(staged.candidate, allowance)
  end, "a candidate cannot be the root selection")
  Assert.equal(allowance.remaining, 64, "a rejected candidate spends no allowance")
  Assert.throws(function()
    return scope:prepare({ nested = { candidate = staged.candidate } }, budget(64))
  end, "a candidate nested in a group is rejected")
  Assert.throws(function()
    return scope:prepare({ staged.candidate }, budget(64))
  end, "a candidate in an array group is rejected")

  -- The staged generation is untouched by every rejection.
  drawLeaf(committedAssets.background, graphics, 0, 0)
  Assert.isNil(scope:adopt(staged.candidate)(), "the staged candidate still adopts after rejections")

  -- A consumed candidate is rejected the same way.
  Assert.throws(function()
    return scope:prepare({ again = staged.candidate }, budget(64))
  end, "a consumed candidate is rejected as a selection")

  -- A foreign scope's candidate is rejected at admission too.
  local otherBundle, _otherPool, _otherState, _otherGraphics, _otherGraphicsState, _otherEvents, otherScope =
    newHarness()
  local foreign = readyResult(
    otherScope,
    { background = otherBundle.image(fullRecord(SHARED, 0, 0)) },
    64
  )
  Assert.throws(function()
    return scope:prepare({ foreign = foreign.candidate }, budget(64))
  end, "a foreign candidate is rejected as a selection")
  Assert.isNil(otherScope:adopt(foreign.candidate)(), "the foreign candidate still adopts on its own scope")
  Assert.isNil(otherScope:release())

  local resumed = commitSelection(scope, { background = bundle.image(fullRecord(SHARED, 0, 0)) }, 64)
  drawLeaf(resumed.background, graphics, 0, 0)
  Assert.isNil(scope:release())
end

function T.faults_cleanup_exactly_once_and_reentrancy_is_rejected()
  -- Pool poll failure: the candidate unwinds, the committed generation
  -- still paints, and a clean retry succeeds.
  do
    local bundle, _pool, state, graphics, _graphicsState, _events, scope = newHarness()
    local committed = commitSelection(scope, { background = bundle.image(fullRecord(SHARED, 0, 0)) }, 64)
    state.failPoll[B_PATH] = true
    local failed = scope:prepare(
      {
        background = bundle.image(fullRecord(SHARED, 0, 0)),
        extra = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
      },
      budget(64)
    )
    Assert.equal(failed.kind, "failed", "a poll failure never reports ready")
    Assert.isNil(failed.candidate, "a failed result carries no candidate")
    Assert.isTrue(
      type(failed.error) == "string"
        and failed.error:find("injected poll failure", 1, true) ~= nil
        and failed.error:find(B_PATH, 1, true) ~= nil,
      "the poll failure keeps its path and cause: " .. tostring(failed.error)
    )
    Assert.equal(countOf(state.cancels, B_PATH), 1, "the failed token cancels exactly once")
    Assert.equal(countOf(state.acquires, B_PATH), 0, "the poll-failed path never acquires")
    drawLeaf(committed.background, graphics, 0, 0)
    state.failPoll[B_PATH] = nil
    local retried = commitSelection(
      scope,
      {
        background = bundle.image(fullRecord(SHARED, 0, 0)),
        extra = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
      },
      64
    )
    drawLeaf(retried.extra, graphics, 0, 0)
    Assert.isNil(scope:release())
    Assert.equal(state.inner:stats().outstandingLeases, 0, "poll failure and retry leak nothing")
  end

  -- Acquire failure with a cleanup release fault: the primary cause
  -- stays first, the cleanup cause appends, and every other staged
  -- borrow still settles.
  do
    local bundle, _pool, state, graphics, graphicsState, _events, scope = newHarness()
    local committed = commitSelection(scope, { background = bundle.image(fullRecord(SHARED, 0, 0)) }, 64)
    state.failAcquire[Z_PATH] = true
    state.failRelease[A_PATH] = true
    local failed = scope:prepare(
      {
        one = bundle.image(regionRecord(A_PATH, 0, 0, 16, 8, 0, 0)),
        two = bundle.image(fullRecord(B_PATH, 0, 0)),
        bad = bundle.image(fullRecord(Z_PATH, 0, 0)),
      },
      budget(64)
    )
    Assert.equal(failed.kind, "failed", "an acquire failure never reports ready")
    local message = tostring(failed.error)
    Assert.isTrue(message:find("injected acquire failure", 1, true) ~= nil, "the acquire cause survives: " .. message)
    Assert.isTrue(message:find("injected release failure", 1, true) ~= nil, "the cleanup cause appends: " .. message)
    Assert.isTrue(
      message:find("injected acquire failure", 1, true) < message:find("injected release failure", 1, true),
      "the primary cause precedes the cleanup cause: " .. message
    )
    Assert.equal(countOf(state.released, B_PATH), 1, "cleanup continues past the failing release")
    Assert.equal(countOf(state.releaseAttempts, A_PATH), 1, "the failing release is attempted exactly once")
    Assert.equal(countOf(state.cancels, Z_PATH), 1, "the failed token cancels during cleanup")
    assertQuadsReleasedOnce(graphicsState, 1)
    drawLeaf(committed.background, graphics, 0, 0)
    state.failRelease[A_PATH] = nil
    Assert.isNil(scope:release(), "closing after failed cleanup is clean")
    Assert.equal(countOf(state.releaseAttempts, A_PATH), 1, "close never retries a settled release")
  end

  -- Quad construction failure: quads built before the fault drain,
  -- staged leases return, and the committed generation still paints.
  do
    local bundle, _pool, state, graphics, graphicsState, _events, scope = newHarness()
    local committed = commitSelection(scope, { background = bundle.image(fullRecord(SHARED, 0, 0)) }, 64)
    local function selection()
      return {
        one = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
        two = bundle.image(regionRecord(B_PATH, 16, 0, 16, 8, 0, 0)),
      }
    end
    graphicsState.failQuadAt = graphicsState.quadAttempts + 2
    local failed = scope:prepare(selection(), budget(64))
    Assert.equal(failed.kind, "failed", "a quad failure never reports ready")
    Assert.isTrue(
      tostring(failed.error):find("injected newQuad failure", 1, true) ~= nil,
      "the quad cause survives: " .. tostring(failed.error)
    )
    Assert.equal(#graphicsState.quads, 1, "only the quad built before the fault exists")
    Assert.equal(graphicsState.quads[1].releaseCount, 1, "the built quad drains during cleanup")
    Assert.equal(countOf(state.released, B_PATH), 1, "the staged lease returns during quad cleanup")
    drawLeaf(committed.background, graphics, 0, 0)
    graphicsState.failQuadAt = nil
    local retried = commitSelection(scope, selection(), 64)
    drawLeaf(retried.one, graphics, 0, 0)
    drawLeaf(retried.two, graphics, 0, 0)
    Assert.isNil(scope:release())
    Assert.equal(state.inner:stats().outstandingLeases, 0, "quad failure and retry leak nothing")
  end

  -- Quad failure plus a staged lease release fault: both causes are
  -- reported in order and cleanup still attempts every other resource.
  do
    local bundle, _pool, state, graphics, graphicsState, _events, scope = newHarness()
    local committed = commitSelection(scope, { background = bundle.image(fullRecord(SHARED, 0, 0)) }, 64)
    state.failRelease[B_PATH] = true
    graphicsState.failQuadAt = graphicsState.quadAttempts + 2
    local failed = scope:prepare(
      {
        one = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
        two = bundle.image(regionRecord(B_PATH, 16, 0, 16, 8, 0, 0)),
        other = bundle.image(fullRecord(C_PATH, 0, 0)),
      },
      budget(64)
    )
    Assert.equal(failed.kind, "failed", "the quad failure dominates the outcome")
    local message = tostring(failed.error)
    Assert.isTrue(message:find("injected newQuad failure", 1, true) ~= nil, "the quad cause is primary: " .. message)
    Assert.isTrue(message:find("injected release failure", 1, true) ~= nil, "the cleanup cause appends: " .. message)
    Assert.isTrue(
      message:find("injected newQuad failure", 1, true) < message:find("injected release failure", 1, true),
      "the quad cause precedes the cleanup cause: " .. message
    )
    Assert.equal(graphicsState.quads[1].releaseCount, 1, "the built quad drains despite the lease fault")
    Assert.equal(countOf(state.releaseAttempts, B_PATH), 1, "the failing lease release is attempted once")
    Assert.equal(countOf(state.released, C_PATH), 1, "cleanup continues past the failing lease release")
    drawLeaf(committed.background, graphics, 0, 0)
    state.failRelease[B_PATH] = nil
    Assert.isNil(scope:release())
  end

  -- Malformed host quads (nil, primitive, unreleasable table) after
  -- one valid staged quad: the stage drops, the valid quad and the
  -- staged leases drain, the committed generation still paints, and
  -- a direct retry succeeds without closing the scope.
  for _, malformed in ipairs({
    { label = "a nil quad", value = nil },
    { label = "a primitive quad", value = true },
    { label = "an unreleasable quad", value = {} },
  }) do
    local bundle, _pool, state, graphics, graphicsState, _events, scope = newHarness()
    local committed = commitSelection(scope, { background = bundle.image(fullRecord(SHARED, 0, 0)) }, 64)
    local function selection()
      return {
        one = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
        two = bundle.image(regionRecord(B_PATH, 16, 0, 16, 8, 0, 0)),
      }
    end
    graphicsState.malformedQuadAt = graphicsState.quadAttempts + 2
    graphicsState.malformedQuadValue = malformed.value
    local failed = scope:prepare(selection(), budget(64))
    Assert.equal(failed.kind, "failed", malformed.label .. " never reports ready")
    Assert.isTrue(
      tostring(failed.error):find("without a release method", 1, true) ~= nil,
      malformed.label .. " is refused naming the release contract: " .. tostring(failed.error)
    )
    Assert.equal(#graphicsState.quads, 1, "only the valid quad before the malformed result exists")
    Assert.equal(graphicsState.quads[1].releaseCount, 1, "the valid staged quad drains during cleanup")
    Assert.equal(countOf(state.released, B_PATH), 1, "the staged borrow returns during cleanup")
    Assert.equal(countOf(state.released, SHARED), 0, "the committed borrow survives cleanup")
    drawLeaf(committed.background, graphics, 0, 0)
    graphicsState.malformedQuadAt = nil
    graphicsState.malformedQuadValue = nil
    local retried = commitSelection(scope, selection(), 64)
    drawLeaf(retried.one, graphics, 0, 0)
    drawLeaf(retried.two, graphics, 0, 0)
    Assert.isNil(scope:release())
    Assert.equal(state.inner:stats().outstandingLeases, 0, malformed.label .. " cleanup leaks nothing")
  end

  -- A lower-scope malformed result (a request returning no token)
  -- fails the stage whole: no quad is built, the committed
  -- generation still paints, and a direct retry succeeds.
  do
    local bundle, _pool, state, graphics, graphicsState, _events, scope = newHarness()
    local committed = commitSelection(scope, { background = bundle.image(fullRecord(SHARED, 0, 0)) }, 64)
    state.nilRequest[B_PATH] = true
    local failed = scope:prepare(
      { extra = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)) },
      budget(64)
    )
    Assert.equal(failed.kind, "failed", "a tokenless request never reports ready")
    Assert.isTrue(
      tostring(failed.error):find("no token", 1, true) ~= nil,
      "the tokenless request names its cause: " .. tostring(failed.error)
    )
    Assert.equal(graphicsState.quadAttempts, 0, "no quad is built for a tokenless request")
    Assert.equal(countOf(state.released, SHARED), 0, "the committed borrow survives the lower failure")
    drawLeaf(committed.background, graphics, 0, 0)
    state.nilRequest[B_PATH] = nil
    local retried = commitSelection(
      scope,
      { extra = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)) },
      64
    )
    drawLeaf(retried.extra, graphics, 0, 0)
    Assert.isNil(scope:release())
    Assert.equal(state.inner:stats().outstandingLeases, 0, "lower-failure cleanup leaks nothing")
  end

  -- Discard cleanup faults: quad release precedes lease return, every
  -- resource is attempted once, and a repeated discard reports nothing.
  do
    local bundle, _pool, state, graphics, graphicsState, _events, scope = newHarness()
    local staged = readyResult(
      scope,
      {
        one = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
        two = bundle.image(fullRecord(C_PATH, 0, 0)),
      },
      64
    )
    local stagedQuad = graphicsState.quads[#graphicsState.quads]
    graphicsState.failQuadRelease = true
    state.failRelease[C_PATH] = true
    local failure = scope:discard()
    Assert.isTrue(type(failure) == "string", "a discard fault surfaces as a diagnostic")
    Assert.isTrue(
      tostring(failure):find("injected quad release failure", 1, true) ~= nil,
      "the discard diagnostic names the quad cause: " .. tostring(failure)
    )
    Assert.equal(stagedQuad.releaseCount, 1, "the failing quad release is attempted exactly once")
    Assert.equal(countOf(state.released, B_PATH), 1, "lease cleanup continues past the quad fault")
    Assert.equal(countOf(state.releaseAttempts, C_PATH), 1, "the failing lease release is attempted exactly once")
    Assert.isNil(scope:discard(), "a repeated discard is clean")
    Assert.equal(stagedQuad.releaseCount, 1, "a repeated discard never re-releases the quad")
    Assert.throws(function()
      staged.assets.one:draw(graphics, 0, 0)
    end, "a discarded-after-fault leaf can no longer draw")
    graphicsState.failQuadRelease = false
    state.failRelease[C_PATH] = nil
    Assert.isNil(scope:release())
  end

  -- Retirement fault: old-only quads release before their leases, the
  -- diagnostic reports without retrying, and preparation resumes.
  do
    local bundle, _pool, state, graphics, graphicsState, events, scope = newHarness()
    local committed = commitSelection(
      scope,
      {
        oldOnly = bundle.image(regionRecord(A_PATH, 0, 0, 16, 8, 0, 0)),
        shared = bundle.image(fullRecord(SHARED, 0, 0)),
      },
      64
    )
    local oldQuad = graphicsState.quads[#graphicsState.quads]
    local replacement = readyResult(
      scope,
      {
        shared = bundle.image(fullRecord(SHARED, 0, 0)),
        fresh = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
      },
      64
    )
    local retire = scope:adopt(replacement.candidate)
    state.failRelease[A_PATH] = true
    local failure = retire()
    Assert.isTrue(type(failure) == "string", "a retirement fault surfaces as a diagnostic")
    Assert.isTrue(
      tostring(failure):find("injected release failure", 1, true) ~= nil,
      "the retirement diagnostic names its cause: " .. tostring(failure)
    )
    Assert.equal(oldQuad.releaseCount, 1, "the old-only quad releases during faulty retirement")
    local quadEvent = eventIndex(events, "quad-release", oldQuad, nil)
    local leaseEvent = eventIndex(events, "lease-release-attempt", nil, A_PATH)
    Assert.isTrue(quadEvent > 0 and leaseEvent > quadEvent, "the quad returns before its lease")
    Assert.equal(countOf(state.released, SHARED), 0, "the shared lease survives faulty retirement")
    Assert.equal(countOf(state.released, B_PATH), 0, "the new lease survives faulty retirement")
    Assert.isNil(retire(), "the retirement closure stays idempotent after reporting")
    Assert.equal(countOf(state.releaseAttempts, A_PATH), 1, "a reported retirement fault is never retried")
    Assert.throws(function()
      committed.oldOnly:draw(graphics, 0, 0)
    end, "the retired generation leaf stays dead after a faulty retirement")
    state.failRelease[A_PATH] = nil
    local resumed = readyResult(
      scope,
      {
        shared = bundle.image(fullRecord(SHARED, 0, 0)),
        fresh = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
      },
      0
    )
    Assert.isNil(scope:adopt(resumed.candidate)(), "preparation resumes after a faulty retirement")
    Assert.isNil(scope:release())
  end

  -- Reentrant collaborator calls during preparation are rejected
  -- before mutation, and the busy guard resets for ordinary work.
  do
    local bundle, _pool, state, graphics, _graphicsState, _events, scope = newHarness()
    local committed = commitSelection(scope, { background = bundle.image(fullRecord(SHARED, 0, 0)) }, 64)
    local innerResults = {}
    local entered = false
    state.onRequest = function()
      if entered then
        return
      end
      entered = true
      innerResults[#innerResults + 1] = pcall(function()
        return scope:prepare({ other = bundle.image(fullRecord(C_PATH, 0, 0)) }, budget(64))
      end)
      innerResults[#innerResults + 1] = pcall(function()
        return scope:discard()
      end)
      innerResults[#innerResults + 1] = pcall(function()
        return scope:release()
      end)
      innerResults[#innerResults + 1] = pcall(function()
        return scope:adopt({})
      end)
    end
    local staged = readyResult(
      scope,
      {
        background = bundle.image(fullRecord(SHARED, 0, 0)),
        extra = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
      },
      64
    )
    state.onRequest = nil
    Assert.equal(#innerResults, 4, "every reentrant attempt was made")
    for index, ok in ipairs(innerResults) do
      Assert.isFalse(ok, "reentrant call " .. index .. " during preparation is rejected")
    end
    Assert.equal(countOf(state.requests, C_PATH), 0, "the nested preparation enrolls nothing")
    Assert.equal(countOf(state.requests, B_PATH), 1, "the outer preparation enrolls its path once")
    drawLeaf(committed.background, graphics, 0, 0)
    Assert.isNil(scope:adopt(staged.candidate)(), "ordinary adoption succeeds after reentrant rejections")
    local again = readyResult(
      scope,
      {
        background = bundle.image(fullRecord(SHARED, 0, 0)),
        extra = bundle.image(regionRecord(B_PATH, 0, 0, 16, 8, 0, 0)),
      },
      0
    )
    Assert.isNil(scope:adopt(again.candidate)(), "ordinary preparation resumes after reentrant rejections")
    Assert.isNil(scope:release())
    Assert.equal(state.inner:stats().outstandingLeases, 0, "reentrant rejection leaks nothing")
  end

  -- Release while pending cancels the token once and closes the scope.
  do
    local bundle, _pool, state, _graphics, _graphicsState, _events, scope = newHarness()
    state.pending[A_PATH] = true
    local pending = scope:prepare({ solo = bundle.image(fullRecord(A_PATH, 0, 0)) }, budget(64))
    Assert.equal(pending.kind, "pending", "preparation stays pending before release")
    Assert.isNil(scope:release(), "release while pending is clean")
    Assert.equal(countOf(state.cancels, A_PATH), 1, "the pending token cancels exactly once on release")
    Assert.equal(state.inner:stats().outstandingLeases, 0, "release while pending returns every borrow")
    Assert.isNil(scope:release(), "repeated release while pending is a no-op")
    Assert.equal(countOf(state.cancels, A_PATH), 1, "repeated release never cancels twice")
    Assert.throws(function()
      return scope:prepare({ solo = bundle.image(fullRecord(A_PATH, 0, 0)) }, budget(64))
    end, "preparation after release is rejected")
  end
end

function T.standard_painter_draws_only_authentic_committed_leaves_by_default()
  local bundle, _pool, state, graphics, graphicsState, _events, scope = newHarness()

  local function selection(backgroundOffsetX)
    return {
      background = bundle.image(fullRecord(SHARED, backgroundOffsetX, 3)),
      tile = bundle.image(regionRecord(SHARED, 4, 2, 16, 8, 1, 1)),
      animation = bundle.clip({
        frames = {
          { visual = regionRecord(B_PATH, 0, 0, 16, 8, 1, 2), durationTicks = 2 },
          { visual = regionRecord(B_PATH, 16, 0, 16, 8, 10, -3), durationTicks = 2 },
        },
        direction = "forward",
        playback = "loop",
        loopFrom = 1,
      }),
    }
  end

  local committed = commitSelection(scope, selection(-2), 64)
  -- Warm the shared sampler's one-time initialization before counting.
  drawLeaf(committed.background, graphics, 0, 0)

  local function imagePlan(visual, x, y)
    return MenuSurface.build(
      { "main" },
      MenuSurface.group({
        children = {
          MenuSurface.fill({
            layer = "main",
            rect = { x = 0, y = 0, width = 8, height = 8 },
            color = { r = 1, g = 0, b = 0, a = 1 },
          }),
          MenuSurface.image({ layer = "main", at = { x = x, y = y }, visual = visual }),
        },
      })
    )
  end

  local painter = MenuPainter.new(graphics, {})
  local plan = MenuSurface.build(
    { "main" },
    MenuSurface.group({
      children = {
        MenuSurface.fill({
          layer = "main",
          rect = { x = 0, y = 0, width = 8, height = 8 },
          color = { r = 1, g = 0, b = 0, a = 1 },
        }),
        MenuSurface.image({ layer = "main", at = { x = 100, y = 50 }, visual = committed.background }),
        MenuSurface.image({
          layer = "main",
          at = { x = 100, y = 50 },
          visual = committed.animation:frame(2),
        }),
      },
    })
  )
  local drawsBefore = #graphics.draws
  local rectanglesBefore = #graphics.rectangles
  local requestsBefore = countOf(state.requests, SHARED) + countOf(state.requests, B_PATH)
  local acquiresBefore = countOf(state.acquires, SHARED) + countOf(state.acquires, B_PATH)
  local quadsBefore = graphicsState.quadAttempts
  local imagesBefore = #graphics.images
  MenuSurface.draw(plan, painter)
  Assert.isTrue(#graphics.rectangles > rectanglesBefore, "the fill node still paints through the default painter")
  Assert.equal(#graphics.draws, drawsBefore + 2, "both prepared leaves paint through the default painter")
  Assert.deepEqual(
    { graphics.draws[drawsBefore + 1].x, graphics.draws[drawsBefore + 1].y },
    { 98, 53 },
    "the default path applies the background offset once"
  )
  Assert.deepEqual(
    { graphics.draws[drawsBefore + 2].x, graphics.draws[drawsBefore + 2].y },
    { 110, 47 },
    "the default path paints the indexed clip frame with its offset once"
  )
  Assert.equal(
    countOf(state.requests, SHARED) + countOf(state.requests, B_PATH),
    requestsBefore,
    "default painting makes no pool request"
  )
  Assert.equal(
    countOf(state.acquires, SHARED) + countOf(state.acquires, B_PATH),
    acquiresBefore,
    "default painting makes no pool acquisition"
  )
  Assert.equal(graphicsState.quadAttempts, quadsBefore, "default painting creates no quad")
  Assert.equal(#graphics.images, imagesBefore, "default painting creates no image")

  -- A candidate leaf is rejected by the default painter until adoption,
  -- and the rejected generation stays rejected afterwards.
  local candidate = readyResult(scope, selection(6), 64)
  Assert.throws(function()
    MenuSurface.draw(imagePlan(candidate.assets.background, 0, 0), painter)
  end, "the default painter rejects an unadopted candidate leaf")
  Assert.notNil(candidate.assets.animation:sample(2), "the candidate clip may still be sampled purely")
  local retireCandidate = scope:adopt(candidate.candidate)
  Assert.isNil(retireCandidate(), "candidate adoption retirement is clean")
  local adoptedDraws = #graphics.draws
  MenuSurface.draw(imagePlan(candidate.assets.background, 0, 0), painter)
  Assert.equal(#graphics.draws, adoptedDraws + 1, "the adopted leaf paints through the default painter")
  Assert.equal(graphics.draws[#graphics.draws].x, 6, "the adopted leaf paints its new offset")
  Assert.throws(function()
    MenuSurface.draw(imagePlan(committed.background, 0, 0), painter)
  end, "the default painter rejects a retired generation leaf")

  -- Raw records and forged leaves never reach a draw call by default.
  local rawVisual = MenuVisual.visual(fullRecord(SHARED, 0, 0))
  local drawsSnapshot = #graphics.draws
  Assert.throws(function()
    MenuSurface.draw(imagePlan(rawVisual, 0, 0), painter)
  end, "the default painter rejects a raw visual record")
  local forgedCalled = false
  local forged = {
    draw = function()
      forgedCalled = true
    end,
  }
  Assert.throws(function()
    MenuSurface.draw(imagePlan(forged, 0, 0), painter)
  end, "the default painter rejects a forged leaf")
  Assert.isFalse(forgedCalled, "a forged draw method is never invoked by the painter")
  Assert.throws(function()
    bundle.drawPrepared(graphics, forged, 0, 0)
  end, "the painter bridge rejects a forged leaf")
  Assert.isFalse(forgedCalled, "a forged draw method is never invoked by the bridge")
  Assert.throws(function()
    bundle.drawPrepared(graphics, rawVisual, 0, 0)
  end, "the painter bridge rejects a raw record")
  local otherGraphics = FakeGraphics.new()
  Assert.throws(function()
    bundle.drawPrepared(otherGraphics, candidate.assets.background, 0, 0)
  end, "the painter bridge rejects a foreign graphics host")
  Assert.equal(#otherGraphics.draws, 0, "the foreign host paints nothing through the bridge")
  Assert.throws(function()
    bundle.drawPrepared(graphics, candidate.assets.background, 0.5, 0)
  end, "the painter bridge rejects a fractional anchor")
  Assert.equal(#graphics.draws, drawsSnapshot, "rejected default paints draw no image")

  -- An explicit image adapter keeps its exact legacy contract: the
  -- payload and anchor arrive unchanged, whatever they carry.
  local seen = {}
  local legacyPainter = MenuPainter.new(graphics, {
    image = function(visual, anchor)
      seen[#seen + 1] = { visual = visual, x = anchor.x, y = anchor.y }
    end,
  })
  MenuSurface.draw(imagePlan("legacy-payload", 33, 44), legacyPainter)
  Assert.equal(#seen, 1, "the explicit adapter receives the legacy payload")
  Assert.equal(seen[1].visual, "legacy-payload", "the explicit adapter payload is unchanged")
  Assert.deepEqual({ seen[1].x, seen[1].y }, { 33, 44 }, "the explicit adapter anchor is unchanged")
  MenuSurface.draw(imagePlan(rawVisual, 5, 6), legacyPainter)
  Assert.isTrue(seen[2].visual == rawVisual, "the explicit adapter still receives a raw record unchanged")

  -- Fill and text dispatch are unaffected by the default image path.
  local textSeen = {}
  local textPainter = MenuPainter.new(graphics, {
    text = function(value, role, placement)
      textSeen[#textSeen + 1] = { value = value, role = role, placement = placement }
    end,
  })
  local textPlan = MenuSurface.build(
    { "main" },
    MenuSurface.group({
      children = {
        MenuSurface.fill({
          layer = "main",
          rect = { x = 1, y = 2, width = 3, height = 4 },
          color = { r = 0, g = 1, b = 0, a = 1 },
        }),
        MenuSurface.text({
          layer = "main",
          value = "Ready",
          role = "ui",
          placement = { mode = "point", at = { x = 7, y = 8 } },
        }),
      },
    })
  )
  local rectanglesBeforeText = #graphics.rectangles
  MenuSurface.draw(textPlan, textPainter)
  Assert.isTrue(#graphics.rectangles > rectanglesBeforeText, "the fill-only path still paints")
  Assert.equal(#textSeen, 1, "the text adapter still receives its payload")
  Assert.equal(textSeen[1].value, "Ready", "the text value is unchanged")
  Assert.equal(textSeen[1].role, "ui", "the text role is unchanged")

  Assert.isNil(scope:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "painter checks leak no borrow")
end

-- Manifest declarations authenticate the published record shapes
-- (Berry Pots ticks/playback, Easy Chat playMode/duration, Party
-- nested offset/durationTicks) into the same opaque tokens as
-- image/clip, detach from caller mutation, and prepared clips expose
-- their timing instead of forcing consumers to hardcode it.
function T.manifest_declarations_prepare_draw_and_expose_clip_timing()
  local bundle, _pool, state, graphics, _graphicsState, _events, scope = newHarness()

  local backgroundRecord = fullRecord(SHARED, -3, 5)
  local soilRecord = {
    frames = {
      { image = B_PATH, width = 16, height = 8, offsetX = 1, offsetY = 2, ticks = 2, region = { x = 0, y = 0, width = 16, height = 8 } },
      { image = B_PATH, width = 16, height = 8, offsetX = 10, offsetY = -3, ticks = 3, region = { x = 16, y = 0, width = 16, height = 8 } },
    },
    playback = "loop",
    loopFrom = 2,
    totalTicks = 5,
  }
  local cursorRecord = {
    frames = {
      { image = C_PATH, width = 16, height = 8, offset = { x = 0, y = 0 }, durationTicks = 6, region = { x = 0, y = 0, width = 16, height = 8 } },
    },
    playback = "static",
    loopFrom = 1,
  }
  local arrowRecord = {
    frames = {
      { image = B_PATH, width = 16, height = 8, offsetX = 0, offsetY = 0, duration = 2, region = { x = 32, y = 0, width = 16, height = 8 } },
    },
    playMode = "reverse_loop",
    loopStartFrameIdx = 0,
  }

  local background = bundle.imageDeclaration(backgroundRecord, "background top")
  local soil = bundle.clipDeclaration(soilRecord, "common clip soil")
  local cursor = bundle.clipDeclaration(cursorRecord, "party cursor")
  local arrow = bundle.clipDeclaration(arrowRecord, "sprite sequence templateArrowRight")
  Assert.isNil(background.image, "a manifest image declaration exposes no raw image path")
  Assert.isNil(soil.frames, "a manifest clip declaration exposes no raw frames")
  Assert.equal(countOf(state.requests, B_PATH), 0, "manifest declaration makes no pool request")

  -- Mutating every published record afterwards changes nothing admitted.
  backgroundRecord.offsetX = 99
  soilRecord.frames[1].offsetX = 99
  soilRecord.frames[1].ticks = 50
  soilRecord.playback = "once"

  local assets = commitSelection(
    scope,
    { background = background, soil = soil, cursor = cursor, arrow = arrow },
    64
  )
  local backgroundDraw = drawLeaf(assets.background, graphics, 10, 10)
  Assert.deepEqual({ backgroundDraw.x, backgroundDraw.y }, { 7, 15 }, "the manifest image offset applies once")
  local soilFirst = drawLeaf(assets.soil:sample(0), graphics, 100, 50)
  Assert.deepEqual({ soilFirst.x, soilFirst.y }, { 101, 52 }, "the Berry Pots frame offset and ticks apply")
  local soilLoop = drawLeaf(assets.soil:sample(5), graphics, 100, 50)
  Assert.deepEqual({ soilLoop.x, soilLoop.y }, { 110, 47 }, "the Berry Pots loop re-enters at loopFrom")
  local cursorDraw = drawLeaf(assets.cursor:sample(9999), graphics, 0, 0)
  Assert.deepEqual({ cursorDraw.x, cursorDraw.y }, { 0, 0 }, "the static Party clip holds its one frame")

  -- Timing metadata reads from the admitted clip, never a hardcoded copy.
  Assert.equal(assets.soil:totalTicks(), 5, "the prepared clip reports its total ticks")
  Assert.equal(assets.soil:loopTicks(), 3, "the prepared clip reports its loop suffix ticks")
  Assert.equal(assets.soil:frameCount(), 2, "the prepared clip reports its frame count")
  Assert.equal(assets.soil:frameDuration(1), 2, "frame durations stay addressable")
  Assert.equal(assets.soil:frameDuration(2), 3, "the admitted ticks survive caller mutation")
  Assert.equal(assets.soil:playback(), "loop", "the Berry Pots playback survives")
  Assert.equal(assets.soil:direction(), "forward", "playback clips play forward")
  Assert.equal(assets.soil:loopFrom(), 2, "the one-based loop start survives")
  Assert.equal(assets.cursor:playback(), "once", "static normalizes to once on the prepared clip")
  Assert.equal(assets.cursor:totalTicks(), 6, "the static clip reports its single duration")
  Assert.equal(assets.arrow:direction(), "reverse", "playMode reverse_loop maps its direction")
  Assert.equal(assets.arrow:playback(), "loop", "playMode reverse_loop maps its playback")
  Assert.equal(assets.arrow:loopFrom(), 1, "the zero-based loop index converts by one")
  Assert.throws(function()
    return assets.soil:frameDuration(0)
  end, "a zero frame duration index is rejected")
  Assert.throws(function()
    return assets.soil:frameDuration(3)
  end, "a frame duration past the clip is rejected")

  -- Rejections carry the caller's context and enroll nothing.
  local requestsBefore = countOf(state.requests, SHARED) + countOf(state.requests, B_PATH) + countOf(state.requests, C_PATH)
  local function rejected(makeDeclaration, why)
    local ok, failure = pcall(makeDeclaration)
    Assert.isFalse(ok, why)
    Assert.isTrue(
      tostring(failure):find("common clip soil", 1, true) ~= nil,
      why .. " names its context: " .. tostring(failure)
    )
  end
  rejected(function()
    return bundle.clipDeclaration({
      frames = {
        { image = B_PATH, width = 16, height = 8, offsetX = 0, offsetY = 0, ticks = 2 },
        { image = B_PATH, width = 16, height = 8, offsetX = 0, offsetY = 0, ticks = 2 },
      },
      playback = "static",
      loopFrom = 1,
    }, "common clip soil")
  end, "a multi-frame static manifest clip is rejected")
  rejected(function()
    return bundle.clipDeclaration({
      frames = { { image = B_PATH, width = 16, height = 8, offsetX = 0, offsetY = 0, ticks = 2 } },
      playback = "loop",
      loopFrom = 1,
      totalTicks = 99,
    }, "common clip soil")
  end, "a disagreeing published totalTicks is rejected")
  rejected(function()
    return bundle.imageDeclaration({
      image = B_PATH,
      width = 16,
      height = 8,
      offsetX = 0,
      offsetY = 0,
      ticks = 2,
    }, "common clip soil")
  end, "an image declaration carrying a duration is rejected")
  Assert.equal(
    countOf(state.requests, SHARED) + countOf(state.requests, B_PATH) + countOf(state.requests, C_PATH),
    requestsBefore,
    "rejected manifest declarations enroll no request"
  )
  drawLeaf(assets.background, graphics, 10, 10)

  Assert.isNil(scope:release())
  Assert.throws(function()
    return assets.soil:totalTicks()
  end, "timing metadata dies with its generation")
  Assert.throws(function()
    return assets.soil:sample(0)
  end, "a released manifest clip can no longer sample")
  Assert.equal(state.inner:stats().outstandingLeases, 0, "manifest declarations leak no borrow")
end

function T.clip_elapsed_scale_and_leaf_draw_options_are_exact()
  local bundle, _pool, state, graphics, _graphicsState, _events, scope = newHarness()

  local function manifestRecord(elapsedScale)
    local frames = {
      regionRecord(B_PATH, 0, 0, 16, 8, 1, 2),
      regionRecord(B_PATH, 16, 0, 16, 8, 10, -3),
      regionRecord(B_PATH, 32, 0, 16, 8, -5, 7),
    }
    local durations = { 2, 3, 5 }
    for index, frame in ipairs(frames) do
      frame.durationTicks = durations[index]
    end
    local record = { frames = frames, playback = "loop", loopFrom = 2 }
    if elapsedScale ~= nil then
      record.elapsedScale = elapsedScale
    end
    return record
  end

  -- Declaration-scale conflicts fail with the caller context before any
  -- demand exists; agreement and either source alone are accepted.
  local function rejectedDeclaration(record, opts, why)
    local ok, failure = pcall(bundle.clipDeclaration, record, "common clip soil", opts)
    Assert.isFalse(ok, why)
    Assert.isTrue(
      tostring(failure):find("common clip soil", 1, true) ~= nil,
      why .. " names its context: " .. tostring(failure)
    )
  end
  rejectedDeclaration(manifestRecord(2), { elapsedScale = 3 }, "a record/option elapsed scale conflict is rejected")
  rejectedDeclaration(manifestRecord(nil), { elapsedScale = 0 }, "a zero option elapsed scale is rejected")
  rejectedDeclaration(manifestRecord(nil), { bogus = 2 }, "an unknown clip declaration option is rejected")
  Assert.notNil(bundle.clipDeclaration(manifestRecord(2), "common clip soil", { elapsedScale = 2 }), "an agreeing record/option scale declares")
  Assert.notNil(bundle.clipDeclaration(manifestRecord(nil), "common clip soil", { elapsedScale = 2 }), "an option-only scale declares")
  Assert.equal(countOf(state.requests, B_PATH), 0, "scale declarations enroll no demand")

  local assets = commitSelection(
    scope,
    { animation = bundle.clipDeclaration(manifestRecord(2), "common clip soil", { elapsedScale = 2 }) },
    64
  )
  local animation = assets.animation
  Assert.equal(animation:elapsedScale(), 2, "the prepared clip reports its canonical elapsed scale")
  Assert.equal(animation:totalTicks(), 10, "total ticks stay canonical beside the scale")
  Assert.equal(animation:loopTicks(), 8, "loop ticks stay canonical beside the scale")
  local offsets = { { 1, 2 }, { 10, -3 }, { -5, 7 } }
  local samples = { { 0, 1 }, { 1, 2 }, { 2, 2 }, { 3, 3 }, { 5, 2 }, { 7, 3 } }
  for _, sample in ipairs(samples) do
    local draw = drawLeaf(animation:sample(sample[1]), graphics, 100, 50)
    Assert.deepEqual(
      { draw.x, draw.y },
      { 100 + offsets[sample[2]][1], 50 + offsets[sample[2]][2] },
      "caller elapsed frame " .. sample[1] .. " samples scaled frame " .. sample[2]
    )
  end

  -- Leaf draw options forward rotation, signed scale, and center to the
  -- host draw on frame leaves, plain leaves, and the bundle entry point.
  local leaf = animation:frame(1)
  local function drawWithOpts(opts)
    local before = #graphics.draws
    leaf:draw(graphics, 100, 50, opts)
    Assert.equal(#graphics.draws, before + 1, "an optioned leaf draw paints exactly once")
    return graphics.draws[#graphics.draws]
  end
  local placed = drawWithOpts({ rotation = 0.25, scaleX = 2, scaleY = 3, centerX = 4, centerY = 5 })
  Assert.deepEqual(
    { placed.rotation, placed.sx, placed.sy, placed.ox, placed.oy },
    { 0.25, 2, 3, 4, 5 },
    "rotation, scale, and center pass through to the draw"
  )
  Assert.deepEqual({ placed.x, placed.y }, { 101, 52 }, "the signed offset still applies beside draw options")
  local flippedX = drawWithOpts({ flipX = true })
  Assert.equal(flippedX.sx, -1, "flipX negates the default scale")
  Assert.equal(flippedX.sy, 1, "flipX leaves the y scale positive")
  local flippedScaled = drawWithOpts({ flipY = true, scaleY = 3, scaleX = 2 })
  Assert.deepEqual({ flippedScaled.sx, flippedScaled.sy }, { 2, -3 }, "flips negate their scaled axis only")
  local beforeBundleDraw = #graphics.draws
  bundle.drawPrepared(graphics, leaf, 100, 50, { flipX = true, scaleX = 2 })
  Assert.equal(#graphics.draws, beforeBundleDraw + 1, "the bundle draw entry paints once with options")
  Assert.equal(graphics.draws[#graphics.draws].sx, -2, "the bundle draw entry forwards flipped scale")

  -- Invalid options paint nothing.
  local invalidOpts = {
    { rotation = 0 / 0 },
    { rotation = math.huge },
    { scaleX = "2" },
    { scaleY = -math.huge },
    { flipX = 1 },
    { flipY = "yes" },
    { centerX = math.huge },
    { centerY = 0 / 0 },
    { bogus = 1 },
    { tint = { r = 1 } },
    { tint = { 1, 0 } },
    { tint = { 1, 0, 0, math.huge } },
    { tint = "red" },
    "options",
  }
  local drawsBeforeInvalid = #graphics.draws
  for index, opts in ipairs(invalidOpts) do
    Assert.throws(function()
      leaf:draw(graphics, 100, 50, opts)
    end, "invalid draw option " .. index .. " is rejected")
  end
  Assert.equal(#graphics.draws, drawsBeforeInvalid, "invalid draw options paint nothing")

  -- A tint spans one draw: the host sees it during the draw and the
  -- captured caller color is restored afterwards, including on error.
  graphics.setColor(0.1, 0.2, 0.3, 0.4)
  local tinted = drawWithOpts({ tint = { 1, 0, 0, 0.5 } })
  Assert.deepEqual(tinted.color, { 1, 0, 0, 0.5 }, "a positional tint reaches the host draw")
  Assert.deepEqual({ graphics.getColor() }, { 0.1, 0.2, 0.3, 0.4 }, "the caller color is restored after a tinted draw")
  local namedTint = drawWithOpts({ tint = { r = 0, g = 1, b = 0, a = 1 } })
  Assert.deepEqual(namedTint.color, { 0, 1, 0, 1 }, "a named tint reaches the host draw")
  Assert.deepEqual({ graphics.getColor() }, { 0.1, 0.2, 0.3, 0.4 }, "the caller color is restored after a named tint")

  local originalDraw = graphics.draw
  graphics.draw = function()
    error("injected optioned draw failure", 0)
  end
  local tintError = Assert.throws(function()
    leaf:draw(graphics, 100, 50, { tint = { 1, 1, 0, 1 } })
  end, "a failing tinted draw propagates its error")
  graphics.draw = originalDraw
  Assert.isTrue(
    tostring(tintError):find("injected optioned draw failure", 1, true) ~= nil,
    "the tinted draw error is the host failure: " .. tostring(tintError)
  )
  Assert.deepEqual({ graphics.getColor() }, { 0.1, 0.2, 0.3, 0.4 }, "the caller color is restored even when a tinted draw fails")

  -- Without a host getColor the tint restore falls back to opaque white.
  local originalGetColor = graphics.getColor
  graphics.getColor = nil
  local fallbackTint = drawWithOpts({ tint = { 0, 0, 1, 1 } })
  graphics.getColor = originalGetColor
  Assert.deepEqual(fallbackTint.color, { 0, 0, 1, 1 }, "a tint still reaches the draw without getColor")
  Assert.deepEqual({ graphics.getColor() }, { 1, 1, 1, 1 }, "without getColor the restore falls back to opaque white")

  -- An option-only scale reaches the next prepared generation, and the
  -- replaced clip's scale metadata dies with its generation.
  local rescaled = commitSelection(
    scope,
    { animation = bundle.clipDeclaration(manifestRecord(nil), "common clip soil", { elapsedScale = 3 }) },
    64
  )
  Assert.equal(rescaled.animation:elapsedScale(), 3, "an option-only scale reaches the prepared clip")
  Assert.throws(function()
    return animation:elapsedScale()
  end, "a replaced clip can no longer report its elapsed scale")
  Assert.throws(function()
    leaf:draw(graphics, 0, 0)
  end, "a replaced generation leaf can no longer draw")

  local empty = commitSelection(scope, {}, 64)
  Assert.isNil(next(empty), "the empty generation prepares empty")
  Assert.throws(function()
    return rescaled.animation:elapsedScale()
  end, "a released clip can no longer report its elapsed scale")
  Assert.isNil(scope:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "elapsed-scale and draw-option leaves leak no borrow")
end

return { tests = T }
