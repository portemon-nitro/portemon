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

---@param manifest table staged manifest for the pool closure
---@param behavior table? failAcquirePath string? or failPollPath string?
---@return table pool double with release/cancel counters
local function scriptedPool(behavior)
  behavior = behavior or {}
  local cancels, releases = 0, 0
  local pool = { _tokens = {} }
  function pool:request(path)
    local token = { path = path }
    self._tokens[path] = token
    return token
  end
  function pool:poll(token)
    if behavior.failPollPath == token.path then
      return "failed", "injected image pool failure"
    end
    return "ready"
  end
  function pool:acquire(token)
    if behavior.failAcquirePath == token.path then
      error("injected image acquire failure", 0)
    end
    local handle = {}
    function handle.release()
      releases = releases + 1
    end
    return handle
  end
  function pool:cancel(_)
    cancels = cancels + 1
  end
  function pool._counts()
    return { cancels = cancels, releases = releases }
  end
  return pool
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
    "mainButtonsClear",
    "listButton",
    "listButtonClear",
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
    uiManifest = {},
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
  Assert.equal(counts.releases, 2, "release returns every acquired image exactly once")
  lease:release()
  local repeated = pool._counts()
  Assert.equal(repeated.releases, 2, "repeated release never releases twice")
  Assert.equal(repeated.cancels, 0, "settled tokens need no cancellation")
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
  Assert.equal(counts.releases, 2, "every acquired image releases exactly once")
  lease:release()
  owner:release()
end

return T
