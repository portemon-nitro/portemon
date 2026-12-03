-- Word editor preparation lease: one active per-open lease polls the
-- semantic demand and the shared image pool without blocking, commits a
-- single renderer draw port, reports the original cause on any failure,
-- and returns every acquired image exactly once. Scripted doubles stand
-- at the real pool, semantic demand, and cache boundaries; the resource
-- owner, lease state machine, and real renderer constructor stay
-- production. No GPU drawing happens here.

local Assert = require("tests.support.Assert")
local FakeGraphics = require("tests.support.FakeGraphics")
local EasyChatCache = require("libs.assets.src.EasyChatCache")
local EasyChatPresentationResources = require("game.hgss.src.easychat.EasyChatPresentationResources")

local T = {
  metadata = {
    tags = { "easychat" },
  },
  tests = {},
}

---@param script table? ready answers per demand call: true, false, or { nil, error }
---@return table demand host with a call count
local function scriptedDemand(script)
  local calls = 0
  return {
    _calls = function()
      return calls
    end,
    requestEasyChat = function(_)
      calls = calls + 1
      local step = true
      if script ~= nil and script[math.min(calls, #script)] ~= nil then
        step = script[math.min(calls, #script)]
      end
      if type(step) == "table" then
        return step[1], step[2]
      end
      return step
    end,
  }
end

---@param manifest table staged manifest the cache serves
---@return table cache filesystem double
local function scriptedCacheFs(manifest)
  return {
    read = function()
      return ""
    end,
    loadLua = function()
      return manifest
    end,
  }
end

-- Scripts the real ImageAssetPool lease protocol: request returns an
-- opaque single-use token, poll reports readiness, acquire consumes the
-- token into a borrow the pool alone releases, and cancel drops
-- outstanding interest. Borrows expose no handle.release method by
-- design; only pool:release returns them (F06).
---@param behavior table? failAcquirePath string? or failPollPath string?
---@return table pool double with release/cancel counters
local function scriptedPool(behavior)
  behavior = behavior or {}
  local cancels, releases = 0, 0
  local nextToken, live = 0, {}
  local acquireCounts = {}
  local pendingSeen = {}
  local pool = { _paths = {} }
  function pool:request(path)
    nextToken = nextToken + 1
    live[nextToken] = { path = path }
    self._paths[path] = nextToken
    return nextToken
  end
  function pool:poll(token)
    local record = live[token]
    assert(record ~= nil, "unknown image request token")
    if behavior.failPollPath == record.path then
      return "failed", "injected image pool failure"
    end
    if behavior.pendingOnce ~= nil and behavior.pendingOnce[record.path] == true and pendingSeen[token] ~= true then
      pendingSeen[token] = true
      return "pending"
    end
    return "ready"
  end
  function pool:acquire(token)
    local record = live[token]
    assert(record ~= nil, "unknown image request token")
    if behavior.failAcquirePath == record.path then
      error("injected image acquire failure", 0)
    end
    acquireCounts[record.path] = (acquireCounts[record.path] or 0) + 1
    live[token] = nil
    local image = {
      setFilter = function() end,
      getWidth = function()
        return 48
      end,
      getHeight = function()
        return 32
      end,
    }
    local handle = { _pool = pool, _released = false, path = record.path, image = image }
    return handle
  end
  function pool:release(lease)
    assert(lease ~= nil and lease._pool == pool, "image lease belongs to another pool")
    if lease._released then
      return false
    end
    if behavior.failReleasePath == lease.path then
      error("injected image release failure at " .. tostring(lease.path), 0)
    end
    lease._released = true
    releases = releases + 1
    return true
  end
  function pool:cancel(token)
    if live[token] == nil then
      return false
    end
    live[token] = nil
    cancels = cancels + 1
    return true
  end
  function pool._counts()
    return { cancels = cancels, releases = releases }
  end
  function pool._acquireCounts()
    local out = {}
    for path, count in pairs(acquireCounts) do
      out[path] = count
    end
    return out
  end
  return pool
end

-- Builds the mandatory compact prompt section of the field UI manifest:
-- one shared button atlas behind all four choice visuals.
---@return table field UI manifest carrying the prompt section
local function promptUiManifest()
  local assetId, path = "test-prompt-atlas", "test/prompt-atlas.g4im"
  local function visual()
    return { asset = assetId, rect = { x = 0, y = 0, width = 48, height = 32 } }
  end
  return {
    assets = { [assetId] = { image = path, width = 48, height = 32 } },
    yesNoPrompt = {
      shapes = {
        compact = {
          yes = { normal = visual(), selected = visual() },
          no = { normal = visual(), selected = visual() },
        },
      },
    },
  }
end

---@return table manifest with two referenced images shared across the six variants
local function twoImageManifest()
  local first, second = "test/easy-chat-first.g4im", "test/easy-chat-second.g4im"
  local layers = {}
  for _, role in ipairs({
    "controlsBackdrop",
    "categoryPlane",
    "controlsSentence",
    "informationPage",
    "informationSentence",
  }) do
    layers[role] = { image = first, width = 256, height = 192 }
  end
  layers.categoryPlane.image = second
  local patches = {}
  for _, role in ipairs({
    "mainButtons",
    "listButton",
    "groupSelected",
    "groupNormal",
    "abcSelected",
    "abcNormal",
  }) do
    patches[role] = { image = first, width = 8, height = 8, x = 0, y = 0 }
  end
  local function rgb()
    return { r = 1, g = 2, b = 3 }
  end
  local function triple()
    return { foreground = rgb(), shadow = rgb(), background = { r = 4, g = 5, b = 6, a = 1 } }
  end
  local colors = {
    controlsBackdrop = rgb(),
    informationBackdrop = rgb(),
    sentenceFill = rgb(),
    slotFill = rgb(),
    literal = triple(),
    word = triple(),
    instruction = triple(),
    buttons = triple(),
    categoryEnabled = triple(),
    categoryDisabled = triple(),
    listWord = triple(),
    tab = triple(),
  }
  local sequences = {}
  for _, role in ipairs({
    "wordSlotCursorActive",
    "wordSlotCursorInactive",
    "mainButtonCursorActive",
    "mainButtonCursorInactive",
    "categoryCursorActive",
    "initialCursorActive",
    "listWordCursorActive",
    "sentenceCursorActive",
    "sentenceCursorInactive",
    "backCursor",
    "sliderThumb",
    "templateArrowLeft",
    "templateArrowRight",
    "sliderBar",
    "listArrowUp",
    "listArrowDown",
  }) do
    sequences[role] = {
      playMode = "forward_loop",
      loopStartFrameIdx = 0,
      frames = {
        { image = second, width = 8, height = 8, offsetX = 0, offsetY = 0, duration = 4 },
      },
    }
  end
  local variants = {}
  for _ = 1, 6 do
    variants[#variants + 1] = { layers = layers, patches = patches, colors = colors }
  end
  return { schema = EasyChatCache.SCHEMA, versionId = "heartgold", variants = variants, sequences = sequences }
end

---@param pool table scripted pool
---@param demand table scripted demand
---@param manifest table staged manifest
---@param graphics table? graphics namespace owning the renderer scratch surface
---@return table owner
local function openOwner(pool, demand, manifest, graphics)
  return EasyChatPresentationResources.new({
    cacheFs = scriptedCacheFs(manifest),
    graphics = graphics or love.graphics,
    imagePool = pool,
    derivedAssets = demand,
    uiManifest = promptUiManifest(),
    text0 = {},
    text1 = {},
    text4 = {},
    window = {},
  })
end

-- A pending demand commits one ready bundle carrying the single renderer
-- draw port; a second concurrent acquire is a composition error, and the
-- per-open lease releases exactly once even when repeated.
function T.tests.ready_commits_a_single_renderer_port_and_releases_exactly_once()
  local pool = scriptedPool()
  local demand = scriptedDemand({ false, true })
  local owner = openOwner(pool, demand, twoImageManifest())
  local lease = owner:acquire()
  Assert.equal(lease:prepare().kind, "pending", "the first demand poll stays pending")
  local outcome = lease:prepare()
  Assert.equal(outcome.kind, "ready", "the settled demand commits its bundle")
  local renderer = outcome.assets ~= nil and outcome.assets.renderer or nil
  Assert.notNil(renderer, "the ready bundle carries its renderer port")
  assert(renderer ~= nil, "renderer asserted above")
  Assert.isTrue(type(renderer.drawPair) == "function", "the renderer port draws the native pair")
  Assert.throws(function()
    owner:acquire()
  end, "a second concurrent acquire fails")
  lease:release()
  local counts = pool._counts()
  Assert.equal(
    counts.releases,
    3,
    "release returns every acquired image exactly once: two editor images plus the prompt borrow"
  )
  lease:release()
  local repeated = pool._counts()
  Assert.equal(repeated.releases, 3, "repeated release never releases twice")
  Assert.equal(
    repeated.cancels,
    1,
    "the temporary prompt interest cancels once the prompt owns its borrow"
  )
  owner:release()
end

-- A failure after a partial acquisition reports its original cause and
-- returns everything already owned: the acquired first image releases,
-- the failed token cancels, and nothing commits.
function T.tests.failure_after_partial_acquire_reports_cause_and_returns_everything()
  local manifest = twoImageManifest()
  local pool = scriptedPool({ failAcquirePath = "test/easy-chat-second.g4im" })
  local demand = scriptedDemand({ true })
  local owner = openOwner(pool, demand, manifest)
  local lease = owner:acquire()
  local outcome = lease:prepare()
  Assert.equal(outcome.kind, "failed", "the failed acquisition never commits")
  Assert.isTrue(
    tostring(outcome.error):find("injected image acquire failure", 1, true) ~= nil,
    "the original acquisition cause propagates: " .. tostring(outcome.error)
  )
  local counts = pool._counts()
  Assert.isTrue(counts.releases <= 1, "at most the one earlier image releases")
  Assert.isTrue(counts.cancels >= 1, "the failed token cancels")
  Assert.isTrue(counts.releases + counts.cancels >= 2, "every requested token settles exactly once")
  lease:release()
  local repeated = pool._counts()
  Assert.equal(repeated.releases, counts.releases, "release after failure never releases twice")
  Assert.equal(repeated.cancels, counts.cancels, "release after failure never cancels twice")
  owner:release()
end

-- A failed image poll reports its cause without committing: pending
-- tokens cancel and no renderer port publishes.
function T.tests.failed_poll_reports_cause_and_commits_nothing()
  local pool = scriptedPool({ failPollPath = "test/easy-chat-first.g4im" })
  local demand = scriptedDemand({ true })
  local owner = openOwner(pool, demand, twoImageManifest())
  local lease = owner:acquire()
  local outcome = lease:prepare()
  Assert.equal(outcome.kind, "failed", "the failed poll never commits")
  Assert.isTrue(
    tostring(outcome.error):find("injected image pool failure", 1, true) ~= nil,
    "the original pool cause propagates: " .. tostring(outcome.error)
  )
  lease:release()
  owner:release()
end

-- Release during preparation cancels the outstanding demand exactly
-- once: a late bundle never commits after the owner let go.
function T.tests.release_during_preparation_cancels_once_and_never_commits()
  local pool = scriptedPool()
  local demand = scriptedDemand({ false })
  local owner = openOwner(pool, demand, twoImageManifest())
  local lease = owner:acquire()
  Assert.equal(lease:prepare().kind, "pending", "the demand stays pending before release")
  lease:release()
  Assert.equal(pool._counts().cancels, 0, "a demand-pending lease holds no pool tokens to cancel")
  Assert.equal(lease:prepare().kind, "failed", "a released lease never commits late")
  lease:release()
  Assert.equal(pool._counts().releases, 0, "repeated release after pending never releases twice")
  owner:release()
end

-- A field UI manifest without the prompt section fails before enrolling
-- any image interest instead of committing a renderer that cannot draw
-- choice rows: nothing acquires, nothing commits, nothing releases.
function T.tests.missing_prompt_section_fails_instead_of_committing_without_it()
  local pool = scriptedPool()
  local demand = scriptedDemand({ true })
  local owner = EasyChatPresentationResources.new({
    cacheFs = scriptedCacheFs(twoImageManifest()),
    graphics = love.graphics,
    imagePool = pool,
    derivedAssets = demand,
    uiManifest = {},
    text0 = {},
    text1 = {},
    text4 = {},
    window = {},
  })
  local lease = owner:acquire()
  local outcome = lease:prepare()
  Assert.equal(outcome.kind, "failed", "the missing prompt never commits")
  Assert.isTrue(
    tostring(outcome.error):find("prompt section is missing", 1, true) ~= nil,
    "the failure names the missing prompt section: " .. tostring(outcome.error)
  )
  local counts = pool._counts()
  Assert.equal(counts.releases, 0, "the fail-fast prompt check acquires no editor image")
  Assert.equal(counts.cancels, 0, "the fail-fast prompt check enrolls no token to cancel")
  lease:release()
  owner:release()
end

-- A renderer construction failure reports its cause and returns every
-- acquired image exactly once: the scratch surface failure rolls the
-- whole preparation back, nothing commits, and the failed token
-- cancels with the acquired image released.
function T.tests.renderer_construction_failure_reports_cause_and_returns_everything()
  local pool = scriptedPool()
  local demand = scriptedDemand({ true })
  local graphics = FakeGraphics.new({ failOnCanvasCall = 1 })
  local owner = openOwner(pool, demand, twoImageManifest(), graphics)
  local lease = owner:acquire()
  local outcome = lease:prepare()
  Assert.equal(outcome.kind, "failed", "the failed construction never commits")
  Assert.isTrue(
    tostring(outcome.error):find("easy chat renderer failed", 1, true) ~= nil,
    "the renderer cause propagates: " .. tostring(outcome.error)
  )
  Assert.isTrue(
    tostring(outcome.error):find("injected newCanvas failure", 1, true) ~= nil,
    "the original allocation cause propagates: " .. tostring(outcome.error)
  )
  Assert.equal(#graphics.canvases, 0, "the failed construction owns no surface")
  local counts = pool._counts()
  Assert.equal(counts.releases, 3, "every acquired image releases exactly once: images plus prompt borrow")
  lease:release()
  owner:release()
end

-- A prompt that turns ready late never dual-acquires: editor paths
-- acquire into the renderer image set while prompt-only paths stay
-- pending interests on both the first-poll-ready and delayed-ready
-- paths. The prompt constructor owns its single borrow, and the
-- renderer image set excludes prompt-only paths.
function T.tests.delayed_prompt_readiness_acquires_each_token_exactly_once()
  local pool = scriptedPool({ pendingOnce = { ["test/prompt-atlas.g4im"] = true } })
  local demand = scriptedDemand({ true })
  local owner = openOwner(pool, demand, twoImageManifest())
  local lease = owner:acquire()
  Assert.equal(lease:prepare().kind, "pending", "the pending prompt interest stays pending")
  local outcome = lease:prepare()
  Assert.equal(outcome.kind, "ready", "the settled prompt interest commits")
  local images = assert(outcome.assets ~= nil and outcome.assets.images, "the bundle carries its image set")
  Assert.isNil(images["test/prompt-atlas.g4im"], "prompt-only interests never enter the renderer image set")
  Assert.notNil(images["test/easy-chat-first.g4im"], "the renderer keeps its first editor image")
  Assert.notNil(images["test/easy-chat-second.g4im"], "the renderer keeps its second editor image")
  for path, count in pairs(pool._acquireCounts()) do
    Assert.equal(count, 1, "each image acquires exactly once: " .. path)
  end
  local failure = lease:release()
  Assert.isNil(failure, "a clean ordinary close surfaces no failure")
  owner:release()
end

-- An ordinary close surfaces its cleanup failure only after returning
-- everything possible: the failing prompt borrow reports while every other
-- acquired image still releases. The temporary readiness interest already
-- settled at commit, so the close cancels nothing further.
function T.tests.ordinary_close_surfaces_release_failure_after_returning_everything()
  local pool = scriptedPool({ failReleasePath = "test/prompt-atlas.g4im" })
  local demand = scriptedDemand({ true })
  local owner = openOwner(pool, demand, twoImageManifest())
  local lease = owner:acquire()
  Assert.equal(lease:prepare().kind, "ready", "the demand commits before the failing close")
  local failure = lease:release()
  Assert.notNil(failure, "the ordinary close surfaces its cleanup failure")
  Assert.isTrue(
    tostring(failure):find("injected image release failure", 1, true) ~= nil,
    "the surfaced failure names its cause: " .. tostring(failure)
  )
  local counts = pool._counts()
  Assert.equal(counts.releases, 2, "both editor images still release past the prompt failure")
  Assert.equal(counts.cancels, 1, "the temporary interest settled at commit, never again at close")
  owner:release()
end

-- Closing while editor images stay pending cancels every outstanding token
-- and never commits late: the released lease reports failure instead of a
-- ready bundle, and a later poll cannot resurrect it.
function T.tests.close_while_images_pending_cancels_and_never_commits_late()
  local pool = scriptedPool({ pendingOnce = { ["test/easy-chat-first.g4im"] = true } })
  local demand = scriptedDemand({ true })
  local owner = openOwner(pool, demand, twoImageManifest())
  local lease = owner:acquire()
  Assert.equal(lease:prepare().kind, "pending", "the editor image stays pending")
  local failure = lease:release()
  Assert.isNil(failure, "cancelling pending interests surfaces no failure")
  Assert.equal(lease:prepare().kind, "failed", "the released lease never commits late")
  for path, count in pairs(pool._acquireCounts()) do
    Assert.isTrue(false, "no image acquires after a pending close: " .. path)
  end
  local counts = pool._counts()
  Assert.isTrue(counts.cancels >= 1, "the pending close cancels its outstanding tokens")
  Assert.equal(counts.releases, 0, "the pending close releases no borrow it never held")
  owner:release()
end

-- A thrown prompt-interest cancellation is a preparation failure: the commit
-- retains the failed ticket for the remaining cleanup instead of publishing
-- an inconsistent bundle.
function T.tests.prompt_cancel_fault_reports_preparation_failure()
  local pool = scriptedPool()
  local demand = scriptedDemand({ true })
  local owner = openOwner(pool, demand, twoImageManifest())
  local lease = owner:acquire()
  local realCancel = pool.cancel
  pool.cancel = function(self, token)
    error("injected prompt cancel failure", 0)
  end
  local outcome = lease:prepare()
  pool.cancel = realCancel
  Assert.equal(outcome.kind, "failed", "the failed cancellation never commits")
  Assert.isTrue(
    tostring(outcome.error):find("easy chat prompt cancel failed", 1, true) ~= nil,
    "the failure names its cause: " .. tostring(outcome.error)
  )
  lease:release()
  owner:release()
end

-- A renderer construction failure appends its cleanup failure to the
-- primary cause instead of replacing it: the allocation cause stays
-- first and the release fault follows.
function T.tests.construction_failure_appends_cleanup_failure_to_primary_cause()
  local pool = scriptedPool({ failReleasePath = "test/prompt-atlas.g4im" })
  local demand = scriptedDemand({ true })
  local graphics = FakeGraphics.new({ failOnCanvasCall = 1 })
  local owner = openOwner(pool, demand, twoImageManifest(), graphics)
  local lease = owner:acquire()
  local outcome = lease:prepare()
  Assert.equal(outcome.kind, "failed", "the failed construction never commits")
  Assert.isTrue(
    tostring(outcome.error):find("easy chat renderer failed", 1, true) ~= nil,
    "the primary allocation cause stays first: " .. tostring(outcome.error)
  )
  Assert.isTrue(
    tostring(outcome.error):find("release: ", 1, true) ~= nil,
    "the cleanup failure appends instead of replacing: " .. tostring(outcome.error)
  )
  Assert.equal(#graphics.canvases, 0, "the failed construction owns no surface")
  lease:release()
  owner:release()
end

-- Prompt interests settle exactly once: a prompt-only readiness interest
-- cancels at commit and never again at close, while a path shared with
-- the editor closure reuses the already-acquired borrow instead of
-- re-polling a consumed token.
function T.tests.prompt_and_shared_paths_settle_exactly_once()
  local pool = scriptedPool()
  local demand = scriptedDemand({ true })
  local owner = openOwner(pool, demand, twoImageManifest())
  local lease = owner:acquire()
  Assert.equal(lease:prepare().kind, "ready", "the demand commits")
  Assert.equal(pool._counts().cancels, 1, "the temporary prompt interest cancels at commit")
  local before = pool._counts().cancels
  Assert.isNil(lease:release(), "a clean close surfaces no failure")
  Assert.equal(pool._counts().cancels, before, "the ordinary close cancels nothing it never used")
  owner:release()
  local sharedPool = scriptedPool()
  local sharedDemand = scriptedDemand({ true })
  local manifest = twoImageManifest()
  local sharedUi = promptUiManifest()
  sharedUi.assets["test-prompt-atlas"].image = "test/easy-chat-first.g4im"
  local sharedOwner = EasyChatPresentationResources.new({
    cacheFs = scriptedCacheFs(manifest),
    graphics = love.graphics,
    imagePool = sharedPool,
    derivedAssets = sharedDemand,
    uiManifest = sharedUi,
    text0 = {},
    text1 = {},
    text4 = {},
    window = {},
  })
  local sharedLease = sharedOwner:acquire()
  local outcome = sharedLease:prepare()
  Assert.equal(outcome.kind, "ready", "the shared path commits without re-polling its consumed token")
  local images = assert(outcome.assets ~= nil and outcome.assets.images, "the bundle carries its image set")
  Assert.notNil(images["test/easy-chat-first.g4im"], "the shared editor image stays committed")
  Assert.equal(sharedPool._counts().cancels, 0, "a shared path needs no temporary interest to cancel")
  Assert.isNil(sharedLease:release(), "a shared close surfaces no failure")
  sharedOwner:release()
end

-- Reopening through the same owner settles balanced: a second
-- acquire/prepare/release cycle enrolls no leftover state and every
-- token settles exactly once per cycle.
function T.tests.reopen_releases_balanced_across_two_cycles()
  local pool = scriptedPool()
  local demand = scriptedDemand({ true })
  local owner = openOwner(pool, demand, twoImageManifest())
  for cycle = 1, 2 do
    local lease = owner:acquire()
    Assert.equal(lease:prepare().kind, "ready", "cycle " .. cycle .. " commits")
    Assert.isNil(lease:release(), "cycle " .. cycle .. " surfaces no failure")
  end
  -- Per cycle: two editor borrows plus the prompt renderer borrow release,
  -- and the temporary prompt-only interest cancels at commit.
  local counts = pool._counts()
  Assert.equal(counts.releases + counts.cancels, 8, "both cycles settle every token exactly once")
  owner:release()
end

return T
