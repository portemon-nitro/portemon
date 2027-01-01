-- Generic menu lease: one per-open owner stages visual and text
-- candidates through the real bundle scope and prepared-text owner,
-- demand gates without blocking, equivalent re-preparation reuses
-- the committed assets record, hook failures never touch the
-- committed generation, and release settles the owned renderer and
-- every borrowed image exactly once. Pool and graphics are the
-- shared fakes of the bundle suite at their real boundaries.

local Assert = require("tests.support.Assert")
local FakeGraphics = require("tests.support.FakeGraphics")
local MenuLease = require("libs.hgss.src.ui.MenuLease")
local MenuVisualBundle = require("libs.hgss.src.ui.MenuVisualBundle")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local T = {}

local SHARED = "assets/generated/menu/shared.g4im"
local LEASE_WIDTH = 64
local LEASE_HEIGHT = 32

local CHARMAP = { A = 2, B = 3 }

-- Minimal borrowed font renderer for the real PreparedMenuText owner.
---@return table font
local function fakeFont()
  local glyphs = { [0] = { advance = 6 }, [2] = { advance = 6 }, [3] = { advance = 6 } }
  local def = { lineHeight = 16, letterSpacing = 0, glyphs = glyphs, charmap = CHARMAP }
  local font = { fontDef = def, prepareCalls = 0 }
  function font:prepareLineQuads(_tokens)
    self.prepareCalls = self.prepareCalls + 1
  end
  return font
end

---@param text string
---@return table tokens
local function plain(text)
  local tokens = {}
  for index = 1, #text do
    local char = text:sub(index, index)
    tokens[#tokens + 1] = { kind = "glyph", code = CHARMAP[char], text = char }
  end
  tokens[#tokens + 1] = { kind = "eos" }
  return tokens
end

---@return table pool
---@return table<string, unknown> state
local function instrumentedPool()
  local inner = SharedImagePoolFake.new()
  local state = { inner = inner, requests = {} }
  local pool = {}
  function pool:request(path, sampler, priority)
    state.requests[path] = (state.requests[path] or 0) + 1
    return inner:request(path, sampler, priority)
  end
  function pool:poll(token)
    return inner:poll(token)
  end
  function pool:acquire(token)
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
    return lease
  end
  function pool:cancel(token)
    return inner:cancel(token)
  end
  function pool:preparation()
    return inner:preparation()
  end
  function pool:release(lease)
    return inner:release(lease)
  end
  return pool, state
end

---@return table graphics
---@return table<string, unknown> state
local function trackingGraphics()
  local graphics = FakeGraphics.new()
  local state = { quads = {} }
  local originalNewQuad = graphics.newQuad
  graphics.newQuad = function(x, y, w, h, imgW, imgH)
    local quad = originalNewQuad(x, y, w, h, imgW, imgH)
    quad.releaseCount = 0
    quad.release = function()
      quad.releaseCount = quad.releaseCount + 1
    end
    state.quads[#state.quads + 1] = quad
    return quad
  end
  return graphics, state
end

---@return table harness
local function newHarness()
  local pool, poolState = instrumentedPool()
  local graphics, graphicsState = trackingGraphics()
  local font = fakeFont()
  local counts = {
    manifest = 0,
    rendererBuilds = 0,
    rendererReleases = 0,
    buildAssets = 0,
  }
  local state = { demandReady = true, demandFailure = nil, failTextSpecs = false, wrongEnvelope = false }
  local hooks = {
    demand = function(_projection)
      if state.demandFailure ~= nil then
        return false, state.demandFailure
      end
      return state.demandReady
    end,
    loadManifest = function()
      counts.manifest = counts.manifest + 1
      return { imagePath = SHARED }
    end,
    buildRenderer = function(ctx)
      counts.rendererBuilds = counts.rendererBuilds + 1
      Assert.equal(ctx.manifest.imagePath, SHARED, "the renderer builder receives the loaded manifest")
      local renderer = {}
      function renderer.release()
        counts.rendererReleases = counts.rendererReleases + 1
      end
      return renderer
    end,
    selection = function(manifest, projection)
      return {
        background = MenuVisualBundle.image({
          image = manifest.imagePath,
          width = LEASE_WIDTH,
          height = LEASE_HEIGHT,
          offsetX = projection.offsetX or 0,
          offsetY = 0,
        }),
      }
    end,
    textSpecs = function(_manifest, projection)
      if state.failTextSpecs then
        error("injected text specs failure", 0)
      end
      return {
        {
          bucket = "roles",
          key = projection.textKey,
          font = font,
          width = 216,
          tokens = plain(projection.text),
        },
      }
    end,
    buildAssets = function(ctx)
      counts.buildAssets = counts.buildAssets + 1
      if state.wrongEnvelope then
        return { renderer = ctx.renderer, visuals = {}, texts = {} }
      end
      return { renderer = ctx.renderer }
    end,
  }
  local owner = MenuLease.new({ pool = pool, graphics = graphics })
  local lease = owner:acquire(hooks)
  return {
    pool = pool,
    poolState = poolState,
    graphics = graphics,
    graphicsState = graphicsState,
    font = font,
    counts = counts,
    state = state,
    hooks = hooks,
    owner = owner,
    lease = lease,
  }
end

---@param harness table
---@param projection table
---@return table ready outcome
local function prepareReady(harness, projection)
  local outcome = harness.lease:prepare(projection, { remaining = 64 })
  Assert.equal(outcome.kind, "ready", "preparation succeeds: " .. tostring(outcome.error))
  Assert.equal(type(outcome.adopt), "function", "a ready outcome carries its adoption closure")
  return outcome
end

---@param outcome table
---@return table committed assets
local function adoptReady(outcome)
  local retire = outcome.adopt()
  Assert.equal(type(retire), "function", "adoption returns its retirement closure")
  Assert.isNil(retire(), "adoption retirement is clean")
  return outcome.assets
end

---@param harness table
---@param assets table
---@param expectedX integer
local function drawLeaf(harness, assets, expectedX)
  local graphics = harness.graphics
  local before = #graphics.draws
  assets.visuals.background:draw(graphics, 10, 10)
  Assert.equal(#graphics.draws, before + 1, "one prepared leaf draw paints exactly once")
  Assert.equal(graphics.draws[#graphics.draws].x, expectedX, "the prepared leaf paints at its admitted offset")
end

---@param projection table?
---@return table projection
local function projectionWith(projection)
  projection = projection or {}
  if projection.textKey == nil then
    projection.textKey = "idle"
  end
  if projection.text == nil then
    projection.text = "A"
  end
  if projection.offsetX == nil then
    projection.offsetX = 0
  end
  return projection
end

function T.demand_pending_then_ready_manifest_once_and_adopt_publishes()
  local harness = newHarness()
  local lease = harness.lease
  local counts = harness.counts

  harness.state.demandReady = false
  local pending = lease:prepare(projectionWith(), { remaining = 64 })
  Assert.equal(pending.kind, "pending", "an unready semantic demand stays pending without blocking")
  Assert.isNil(lease:committed(), "a pending preparation publishes nothing")
  Assert.equal(counts.manifest, 0, "the demand gate runs before any manifest load")

  harness.state.demandReady = true
  local assets = adoptReady(prepareReady(harness, projectionWith()))
  Assert.equal(counts.manifest, 1, "the manifest loads on the first ready preparation")
  Assert.equal(counts.rendererBuilds, 1, "the renderer builds once after the manifest")
  Assert.equal(counts.buildAssets, 1, "the first preparation composes its assets once")
  Assert.isTrue(lease:committed() == assets, "adoption publishes the committed assets")
  Assert.notNil(assets.visuals, "the lease sets the prepared visuals on the built assets")
  Assert.notNil(assets.texts, "the lease sets the prepared texts on the built assets")
  Assert.notNil(assets.texts:get("roles", "idle"), "the committed text view carries the prepared line")
  drawLeaf(harness, assets, 10)

  -- An equivalent second preparation reuses the manifest, the
  -- renderer, and the committed assets record itself.
  local equivalent = prepareReady(harness, projectionWith())
  Assert.isTrue(equivalent.assets == assets, "an equivalent preparation returns the identical assets table")
  Assert.equal(counts.manifest, 1, "the manifest loads once across prepares")
  Assert.equal(counts.rendererBuilds, 1, "the renderer builds once across prepares")
  Assert.equal(counts.buildAssets, 1, "equivalent reuse builds no new assets")
  Assert.isTrue(adoptReady(equivalent) == assets, "equivalent adoption republishes the same assets")

  -- A demand failure is a failed outcome, never a throw, and the
  -- committed generation keeps painting.
  harness.state.demandFailure = "semantic demand unavailable"
  local failed = lease:prepare(projectionWith({ offsetX = 5 }), { remaining = 64 })
  Assert.equal(failed.kind, "failed", "a demand failure reports a failed outcome")
  Assert.isTrue(
    type(failed.error) == "string" and failed.error:find("semantic demand unavailable", 1, true) ~= nil,
    "the demand failure names its cause: " .. tostring(failed.error)
  )
  Assert.isTrue(lease:committed() == assets, "a demand failure leaves the committed assets in place")
  drawLeaf(harness, assets, 10)
  harness.state.demandFailure = nil

  Assert.isNil(lease:release())
  Assert.equal(counts.rendererReleases, 1, "lease release releases the renderer once")
  Assert.equal(harness.poolState.inner:stats().outstandingLeases, 0, "lease release returns every borrow")
end

function T.texts_failure_and_discard_keep_the_committed_generation()
  local harness = newHarness()
  local lease = harness.lease
  local assets = adoptReady(prepareReady(harness, projectionWith()))

  harness.state.failTextSpecs = true
  local failed = lease:prepare(projectionWith({ offsetX = 5 }), { remaining = 64 })
  Assert.equal(failed.kind, "failed", "throwing text specs report a failed outcome, never a throw")
  Assert.isTrue(
    type(failed.error) == "string" and failed.error:find("injected text specs failure", 1, true) ~= nil,
    "the text specs failure names its cause: " .. tostring(failed.error)
  )
  Assert.isTrue(lease:committed() == assets, "a text specs failure leaves the committed assets untouched")
  drawLeaf(harness, assets, 10)
  harness.state.failTextSpecs = false

  local staged = prepareReady(harness, projectionWith({ offsetX = 5 }))
  Assert.isNil(lease:discard(), "discarding a staged candidate is clean")
  Assert.isNil(lease:discard(), "discard is idempotent")
  Assert.isTrue(lease:committed() == assets, "discard keeps the committed assets")
  Assert.throws(function()
    return staged.adopt()
  end, "a discarded candidate can no longer be adopted")
  drawLeaf(harness, assets, 10)

  Assert.isNil(lease:release())
  Assert.equal(harness.poolState.inner:stats().outstandingLeases, 0, "release after discard returns every borrow")
end

function T.builder_products_are_replaced_by_the_canonical_envelope()
  local harness = newHarness()
  local lease = harness.lease
  local assets = adoptReady(prepareReady(harness, projectionWith()))

  -- A builder returning foreign visuals/texts products cannot
  -- redirect the committed record: the lease stamps its exact
  -- owner products over whatever the builder placed there.
  harness.state.wrongEnvelope = true
  local restaged = prepareReady(harness, projectionWith({ offsetX = 5 }))
  harness.state.wrongEnvelope = false
  local committed = adoptReady(restaged)
  Assert.isTrue(committed ~= assets, "a changed selection composes a new committed record")
  Assert.notNil(committed.texts:get("roles", "idle"), "the committed texts are the text owner's real product")
  drawLeaf(harness, committed, 15)

  Assert.isNil(lease:release())
  Assert.equal(harness.poolState.inner:stats().outstandingLeases, 0, "the envelope test leaks no borrow")
end

function T.superseded_and_repeated_adoptions_assert_and_second_acquire_asserts()
  local harness = newHarness()
  local lease = harness.lease

  Assert.throws(function()
    return harness.owner:acquire()
  end, "a second acquire while a lease is active asserts")

  local first = prepareReady(harness, projectionWith())
  local second = prepareReady(harness, projectionWith({ offsetX = 5 }))
  Assert.throws(function()
    return first.adopt()
  end, "a superseded candidate can no longer be adopted")

  local assets = adoptReady(second)
  Assert.isTrue(lease:committed() == assets, "the superseding preparation publishes on adoption")
  Assert.throws(function()
    return second.adopt()
  end, "a candidate adopts exactly once")
  drawLeaf(harness, assets, 15)

  Assert.isNil(lease:release())
  Assert.equal(harness.poolState.inner:stats().outstandingLeases, 0, "supersession leaks no borrow")
end

function T.release_is_idempotent_and_owner_release_invalidates_the_lease()
  local harness = newHarness()
  local lease = harness.lease
  local counts = harness.counts
  adoptReady(prepareReady(harness, projectionWith()))

  Assert.isNil(lease:release(), "lease release is clean")
  Assert.equal(counts.rendererReleases, 1, "the renderer releases exactly once")
  Assert.isNil(lease:release(), "lease release is idempotent")
  Assert.equal(counts.rendererReleases, 1, "repeated release never re-releases the renderer")
  Assert.isNil(lease:committed(), "a released lease publishes nothing")

  local released = lease:prepare(projectionWith(), { remaining = 64 })
  Assert.equal(released.kind, "failed", "preparation on a released lease fails without throwing")
  Assert.isTrue(
    type(released.error) == "string" and released.error:find("released", 1, true) ~= nil,
    "the released failure names its cause: " .. tostring(released.error)
  )
  Assert.isNil(harness.owner:release(), "owner release after lease release is clean")
  Assert.isNil(harness.owner:release(), "owner release is idempotent")
  Assert.equal(harness.poolState.inner:stats().outstandingLeases, 0, "release returns every borrow")

  local second = newHarness()
  adoptReady(prepareReady(second, projectionWith()))
  Assert.isNil(second.owner:release(), "owner release invalidating the active lease is clean")
  Assert.equal(second.counts.rendererReleases, 1, "owner release releases the owned renderer once")
  Assert.isNil(second.lease:release(), "the invalidated lease release is a no-op")
  Assert.equal(second.counts.rendererReleases, 1, "the invalidated lease never re-releases the renderer")
  local invalidated = second.lease:prepare(projectionWith(), { remaining = 64 })
  Assert.equal(invalidated.kind, "failed", "preparation on an invalidated lease fails without throwing")
  Assert.equal(second.poolState.inner:stats().outstandingLeases, 0, "owner release returns every borrow")
end

function T.optional_hooks_receive_a_nil_manifest_and_no_text_owner_work()
  local harness = newHarness()
  local seenManifest = "unset"
  local hooks = {
    selection = function(manifest, _projection)
      seenManifest = manifest
      return {
        background = MenuVisualBundle.image({
          image = SHARED,
          width = LEASE_WIDTH,
          height = LEASE_HEIGHT,
          offsetX = 0,
          offsetY = 0,
        }),
      }
    end,
    buildAssets = function(_ctx)
      return {}
    end,
  }
  local owner = MenuLease.new({ pool = harness.pool, graphics = harness.graphics })
  local lease = owner:acquire(hooks)
  local outcome = lease:prepare(projectionWith(), { remaining = 64 })
  Assert.equal(outcome.kind, "ready", "a lease without optional hooks still prepares: " .. tostring(outcome.error))
  Assert.isNil(seenManifest, "the selection receives a nil manifest when none is loaded")
  local assets = adoptReady(outcome)
  Assert.notNil(assets.visuals, "the lease sets the prepared visuals without a builder field")
  Assert.notNil(assets.texts, "the lease sets the committed empty text view without a textSpecs hook")
  drawLeaf(harness, assets, 10)

  Assert.isNil(lease:release())
  Assert.equal(harness.poolState.inner:stats().outstandingLeases, 0, "the hook-free lease returns every borrow")
end

return { tests = T }
