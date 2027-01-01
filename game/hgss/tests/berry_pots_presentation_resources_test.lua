-- The planter preparation leaf over the real bundle scope: one declared
-- selection derives exactly the base art and selected plant frames,
-- warm species survive inside the open, text preparation reuses cached
-- lines, and staged failures never disturb the committed generation.
-- The manifest, image pool, graphics, fonts, window, and item icons are
-- synthetic recording boundaries at their production seams; the leaf,
-- bundle scope, sampler, and renderer stay production. No ROM data.

local Assert = require("tests.support.Assert")
local BerryPotsCache = require("libs.assets.src.BerryPotsCache")
local BerryPotsPresentationResources = require("game.hgss.src.berrypots.BerryPotsPresentationResources")
local FakeGraphics = require("tests.support.FakeGraphics")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")
local BerryPotsTextContract = require("game.hgss.src.berrypots.BerryPotsTextContract")
local PreparedMenuText = require("libs.hgss.src.ui.PreparedMenuText")

local T = {
  metadata = {
    capabilities = {},
    tags = { "field", "berry_pots" },
  },
  tests = {},
}

local PREFIX = "assets/generated/berry-pots/"
local ALPHA = "alpha_berry"
local BETA = "beta_berry"
local NAMES = { [ALPHA] = "Alpha", [BETA] = "Beta" }

---@param path string
---@param width integer
---@param height integer
---@param offsetX integer
---@param offsetY integer
---@param ticks integer
---@return table frame
local function frame(path, width, height, offsetX, offsetY, ticks)
  return {
    image = PREFIX .. path,
    width = width,
    height = height,
    offsetX = offsetX,
    offsetY = offsetY,
    ticks = ticks,
  }
end

---@param frames table[]
---@param playback string
---@param loopFrom integer
---@return table clip
local function clip(frames, playback, loopFrom)
  local total = 0
  for _, entry in ipairs(frames) do
    total = total + entry.ticks
  end
  return { frames = frames, playback = playback, loopFrom = loopFrom, totalTicks = total }
end

-- A manifest in the exact generated shape the cache validator accepts,
-- with a distinct image per role, stage, frame, and tile so physical
-- demand is attributable per path.
---@return table manifest
local function syntheticManifest()
  local growth = {}
  local plants = {}
  local keys = { ALPHA, BETA }
  for index = 3, 64 do
    keys[index] = "berry" .. index
  end
  for _, key in ipairs(keys) do
    growth[key] = { intervalMinutes = 180, drainPerHour = 15, yieldMultiplier = 1 }
    plants[key] = {
      growing = clip({
        frame("plant-" .. key .. "-growing-1.g4im", 20, 24, 1, 2, 2),
        frame("plant-" .. key .. "-growing-2.g4im", 20, 24, -2, 3, 3),
      }, "loop", 1),
      bloom = clip({
        frame("plant-" .. key .. "-bloom-1.g4im", 20, 24, 0, 1, 2),
        frame("plant-" .. key .. "-bloom-2.g4im", 20, 24, 3, 0, 2),
      }, "once", 1),
      ripe = clip({
        frame("plant-" .. key .. "-ripe-1.g4im", 20, 24, 0, 4, 1),
      }, "static", 1),
    }
  end
  local messages = {}
  for _, role in ipairs({
    "close",
    "exit",
    "water",
    "plant",
    "fertilize",
    "take",
    "idle",
    "noBerries",
    "noFertilizer",
    "wateringHelp",
    "softSoil",
    "mulchLaid",
    "planted",
    "sprouted",
    "growing",
    "bloom",
    "hasBerries",
    "mulchScattered",
    "berryPlanted",
    "watered",
    "picked",
    "putAway",
    "bagFull",
  }) do
    messages[role] = { { kind = "text", value = role } }
  end
  local function plainVisual(path, width, height)
    return { image = PREFIX .. path, width = width, height = height, offsetX = 0, offsetY = 0 }
  end
  local tiles = {}
  for index = 1, 27 do
    tiles[index] = plainVisual("tile-" .. index .. ".g4im", 8, 8)
  end
  local function ink()
    return {
      foreground = { r = 0, g = 0, b = 0 },
      shadow = { r = 255, g = 255, b = 255 },
      background = { r = 255, g = 255, b = 255 },
    }
  end
  return {
    schema = BerryPotsCache.SCHEMA,
    versionId = "heartgold",
    backgrounds = {
      top = plainVisual("top.g4im", 256, 192),
      bottom = plainVisual("bottom.g4im", 256, 192),
    },
    growth = growth,
    plants = plants,
    common = {
      cancel = clip({ frame("common-cancel.g4im", 32, 32, 0, 0, 2) }, "loop", 1),
      cancelPressed = clip({ frame("common-cancelPressed.g4im", 32, 32, 0, 0, 2) }, "loop", 1),
      cursorShort = clip({
        frame("common-cursorShort-1.g4im", 32, 32, -10, -8, 2),
        frame("common-cursorShort-2.g4im", 32, 32, -9, -8, 2),
      }, "loop", 1),
      cursorTall = clip({
        frame("common-cursorTall-1.g4im", 32, 40, -10, -30, 2),
        frame("common-cursorTall-2.g4im", 32, 40, -9, -30, 2),
      }, "loop", 1),
      soil = clip({
        frame("common-soil-1.g4im", 24, 16, 1, 0, 2),
        frame("common-soil-2.g4im", 24, 16, 2, -1, 2),
        frame("common-soil-3.g4im", 24, 16, 3, -2, 2),
      }, "loop", 1),
      seed = clip({
        frame("common-seed-1.g4im", 16, 16, 0, 0, 2),
        frame("common-seed-2.g4im", 16, 16, 1, 0, 2),
        frame("common-seed-3.g4im", 16, 16, 2, 0, 2),
      }, "loop", 1),
      sprout = clip({
        frame("common-sprout-1.g4im", 20, 20, 0, 2, 2),
        frame("common-sprout-2.g4im", 20, 20, 1, 2, 2),
      }, "loop", 1),
      growthEffect = clip({
        frame("common-growthEffect-1.g4im", 24, 24, -8, -20, 2),
        frame("common-growthEffect-2.g4im", 24, 24, -8, -19, 2),
      }, "loop", 1),
      canRest = clip({ frame("common-canRest.g4im", 24, 24, 4, 5, 1) }, "static", 1),
      canPour = clip({ frame("common-canPour.g4im", 24, 24, 4, 6, 1) }, "static", 1),
    },
    messages = messages,
    listMenu = { tiles = tiles },
    textColors = { status = ink(), close = ink(), listNormal = ink(), listSelected = ink() },
  }
end

---@param manifest table
---@return table<string, { width: integer, height: integer }> dims by image path
local function dimensionsByPath(manifest)
  local dims = {}
  local function visit(record)
    if type(record) ~= "table" then
      return
    end
    if type(record.image) == "string" and type(record.width) == "number" then
      local known = dims[record.image]
      assert(known == nil or (known.width == record.width and known.height == record.height), "one size per path")
      dims[record.image] = { width = record.width, height = record.height }
    end
    for _, child in pairs(record) do
      visit(child)
    end
  end
  visit(manifest)
  return dims
end

---@param manifest table
---@return table pool, table state
local function instrumentedPool(manifest)
  local inner = SharedImagePoolFake.new()
  local dims = dimensionsByPath(manifest)
  local state = {
    inner = inner,
    pending = {},
    failPoll = {},
    requests = {},
    acquires = {},
    releases = {},
    cancels = {},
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
    local path = assert(state.pathByToken[token], "the leaf polls only enrolled tokens")
    if state.failPoll[path] then
      return "failed", "injected poll failure at " .. path
    end
    if state.pending[path] then
      return "pending"
    end
    return inner:poll(token)
  end
  function pool:acquire(token)
    local path = assert(state.pathByToken[token], "the leaf acquires only enrolled tokens")
    local lease = inner:acquire(token)
    local size = assert(dims[path], "the synthetic manifest sizes path " .. path)
    lease.width = size.width
    lease.height = size.height
    lease.kind = "rgba8"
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
    local path = assert(state.pathByLease[lease], "the leaf returns only acquired leases")
    local released = inner:release(lease)
    if released then
      state.releases[path] = (state.releases[path] or 0) + 1
    end
    return released
  end
  return pool, state
end

---@param events table[]
---@return table graphics, table state
local function trackingGraphics()
  local graphics = FakeGraphics.new()
  local state = { quadAttempts = 0, quads = {} }
  local originalNewQuad = graphics.newQuad
  graphics.newQuad = function(x, y, w, h, imgW, imgH)
    state.quadAttempts = state.quadAttempts + 1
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

---@return table font double counting layout-adjacent work
local function fakeFont()
  local font = {
    fontDef = {
      lineHeight = 16,
      letterSpacing = 0,
      glyphs = { [0] = { advance = 6 } },
      charmap = {},
    },
    lineWidthCalls = 0,
    prepareCalls = 0,
    releaseCalls = 0,
    failPrepare = false,
  }
  function font:lineWidth(_tokens)
    self.lineWidthCalls = self.lineWidthCalls + 1
    return 12
  end
  function font:prepareLineQuads(_tokens)
    self.prepareCalls = self.prepareCalls + 1
    if self.failPrepare then
      error("injected text quad failure", 0)
    end
  end
  function font:drawLineWithPalette(_tokens, _x, _y, _palette) end
  function font:release()
    self.releaseCalls = self.releaseCalls + 1
  end
  return font
end

-- One harness: the production leaf over recording boundaries.
---@param manifest table?
---@param opts table? { validate: boolean? } false only for malformed-manifest cases
---@return table harness
local function newHarness(manifest, opts)
  opts = opts or {}
  manifest = manifest or syntheticManifest()
  if opts.validate ~= false then
    local valid, reason = BerryPotsCache.validateManifest(manifest)
    Assert.isTrue(valid, "the synthetic manifest validates: " .. tostring(reason))
  end
  local pool, poolState = instrumentedPool(manifest)
  local graphics, graphicsState = trackingGraphics()
  local text1, text4 = fakeFont(), fakeFont()
  local window = { releaseCalls = 0, preparedFrames = {} }
  function window:drawWindow(_rect, _frameIndex, _color) end
  function window:prepareFrames(indices)
    for _, index in ipairs(indices) do
      self.preparedFrames[index] = true
    end
    return #indices
  end
  function window:release()
    self.releaseCalls = self.releaseCalls + 1
  end
  local itemIcons = { releaseCalls = 0, prepared = {} }
  function itemIcons:dimensions(_key)
    return { width = 16, height = 16 }
  end
  function itemIcons:image()
    return {}
  end
  function itemIcons:quadFor(_key)
    return nil
  end
  function itemIcons:prepareIcons(keys)
    for _, key in ipairs(keys) do
      self.prepared[key] = true
    end
    return #keys
  end
  function itemIcons:preparedQuad(key)
    Assert.isTrue(self.prepared[key] == true, "draw reads only prepared icon quads")
    return nil
  end
  function itemIcons:release()
    self.releaseCalls = self.releaseCalls + 1
  end
  local derived = { calls = 0, ready = true, fail = nil }
  function derived.requestBerryPots(_urgency)
    derived.calls = derived.calls + 1
    if derived.fail ~= nil then
      return nil, derived.fail
    end
    if derived.ready then
      return true
    end
    return nil
  end
  local cacheFs = { loads = 0 }
  function cacheFs:loadLua(_path)
    self.loads = self.loads + 1
    return manifest
  end
  function cacheFs:exists()
    return true
  end
  function cacheFs:read()
    return nil
  end
  local owner = BerryPotsPresentationResources.new({
    cacheFs = cacheFs,
    graphics = graphics,
    imagePool = pool,
    derivedAssets = derived,
    text1 = text1,
    text4 = text4,
    window = window,
    frameIndex = 0,
    itemIcons = itemIcons,
  })
  return {
    manifest = manifest,
    owner = owner,
    pool = pool,
    poolState = poolState,
    graphics = graphics,
    graphicsState = graphicsState,
    text1 = text1,
    text4 = text4,
    window = window,
    itemIcons = itemIcons,
    derived = derived,
    cacheFs = cacheFs,
  }
end

---@param allowance integer
---@return table<string, integer> allowance
local function budget(allowance)
  return { remaining = allowance }
end

---@param key string|false
---@param yieldQty integer?
---@param mulchKey string|false?
---@return table entry
local function entry(key, yieldQty, mulchKey)
  local result = { berryKey = key, yield = yieldQty or 0, mulchKey = mulchKey or false }
  if key then
    result.berryName = NAMES[key] or key
  end
  if mulchKey then
    result.mulchName = "Growth Mulch"
  end
  return result
end

---@param entries table[]?
---@return table projection
local function projection(entries)
  local pots = {}
  for index = 1, 4 do
    pots[index] = (entries and entries[index]) or entry(false)
  end
  return { pots = pots }
end

---@param harness table
---@return table lease
local function acquireLease(harness)
  return harness.owner:acquire(projection())
end

---@param result table
---@param label string
---@return table assets the ready bundle assets
local function strictReadyAssets(result, label)
  Assert.equal(result.kind, "ready", label .. " prepares ready: " .. tostring(result.error))
  Assert.equal(type(result.adopt), "function", label .. " carries its mandatory adoption closure")
  return assert(result.assets, label .. " carries its assets")
end

---@param assets table
---@param label string
local function assertStrictAssets(assets, label)
  Assert.equal(type(assets), "table", label .. " assets are a record")
  Assert.isNil(assets.images, label .. " publishes no raw image map")
  Assert.isNil(assets.prepared, label .. " publishes no prepared record map")
  Assert.isNil(assets.manifest, label .. " publishes no manifest")
  Assert.isNil(assets.port, label .. " publishes no raw port")
  Assert.isNil(assets.text1, label .. " publishes no borrowed font alias")
  Assert.isNil(assets.text4, label .. " publishes no borrowed font alias")
  Assert.equal(type(assets.growth), "table", label .. " carries the manifest growth facts")
  local visuals = assets.visuals
  Assert.equal(type(visuals), "table", label .. " carries the prepared visual tree")
  Assert.notNil(visuals.backgrounds and visuals.backgrounds.top, label .. " selects the top pane")
  Assert.notNil(visuals.backgrounds and visuals.backgrounds.bottom, label .. " selects the bottom pane")
  for _, role in ipairs({
    "cancel",
    "cancelPressed",
    "soil",
    "seed",
    "sprout",
    "growthEffect",
    "canRest",
    "canPour",
    "cursorTall",
    "cursorShort",
  }) do
    Assert.notNil(visuals.common and visuals.common[role], label .. " selects the " .. role .. " clip")
  end
  Assert.equal(
    type(visuals.listMenu and visuals.listMenu.tiles),
    "table",
    label .. " selects the list tiles"
  )
  Assert.equal(#visuals.listMenu.tiles, 27, label .. " selects every list tile in source order")
  Assert.equal(type(visuals.plants), "table", label .. " carries the selected plant groups")
  local texts = assets.texts
  Assert.equal(type(texts), "table", label .. " carries the prepared text view")
  Assert.equal(type(texts.get), "function", label .. " carries a prepared text view")
  Assert.notNil(texts:get("roles", "idle"), label .. " prepares the idle role")
  Assert.notNil(texts:get("rows", "exit"), label .. " prepares the row labels")
  Assert.notNil(texts:get("rows", "close"), label .. " prepares the close label")
  Assert.equal(type(assets.renderer), "table", label .. " carries its stable renderer")
  Assert.equal(type(assets.renderer.drawPair), "function", label .. " renderer draws the pair")
  Assert.equal(type(assets.renderer.release), "function", label .. " renderer releases once")
end

-- Adopts a ready result through its closure and drains retirement,
-- asserting the returned retirement is itself a callable closure.
---@param result table
---@return table assets
local function adoptReady(result)
  local retire = result.adopt()
  Assert.equal(type(retire), "function", "adoption returns its retirement closure")
  Assert.isNil(retire(), "retirement after adoption is clean")
  Assert.isNil(retire(), "retirement is idempotent")
  return result.assets
end

-- Polls a selection ready under repeated per-update allowances, the
-- way the screen controller drives the leaf across fixed ticks.
---@param lease table
---@param proj table
---@param label string
---@return table result ready result
local function prepareUntilReady(lease, proj, label)
  for _ = 1, 32 do
    local result = lease:prepare(proj, budget(64))
    if result.kind == "ready" then
      return result
    end
    Assert.equal(result.kind, "pending", label .. " stays pending or reports ready, never " .. tostring(result.kind))
  end
  error(label .. " never reports ready under funded polls", 0)
end

---@param result table
---@param label string
---@return table assets
local function commitReady(result, label)
  local assets = strictReadyAssets(result, label)
  assertStrictAssets(assets, label)
  return adoptReady(result)
end

---@param leaf table
---@param graphics table
---@param x integer
---@param y integer
---@return table draw
local function drawLeaf(leaf, graphics, x, y)
  local before = #graphics.draws
  leaf:draw(graphics, x, y)
  Assert.equal(#graphics.draws, before + 1, "one prepared leaf draw paints exactly once")
  return graphics.draws[#graphics.draws]
end

---@param counts table<string, integer>
---@return integer total
local function totalOf(counts)
  local total = 0
  for _, count in pairs(counts) do
    total = total + count
  end
  return total
end

---@param state table pool state
---@param path string
---@return integer count
local function pathCount(state, path)
  return state.requests[PREFIX .. path] or 0
end

-- Loud failure whether the leaf reports it through its outcome or
-- raises it: returns the diagnostic text either way.
---@param fn fun(): table
---@return string message
local function loudFailure(fn)
  local ok, result = pcall(fn)
  if not ok then
    return tostring(result)
  end
  Assert.equal(result.kind, "failed", "a malformed demand reports failed instead of ready")
  Assert.isTrue(
    type(result.error) == "string" and result.error ~= "",
    "the failure carries a nonempty diagnostic"
  )
  return result.error
end

function T.tests.prepared_selection_drives_the_leaf_and_warm_species_survive()
  local harness = newHarness()
  local lease = acquireLease(harness)
  local state = harness.poolState

  local assets = commitReady(prepareUntilReady(lease, projection(), "the empty projection"), "the empty projection")
  Assert.isNil(next(assets.visuals.plants), "no species is selected for empty pots")
  Assert.equal(pathCount(state, "plant-alpha_berry-growing-1.g4im"), 0, "an unselected species is never demanded")
  Assert.equal(pathCount(state, "plant-beta_berry-growing-1.g4im"), 0, "an unselected species is never demanded")
  Assert.equal(pathCount(state, "top.g4im"), 1, "the top pane demands once")
  Assert.equal(pathCount(state, "common-soil-2.g4im"), 1, "every soil frame demands once")
  Assert.equal(pathCount(state, "tile-27.g4im"), 1, "the last list tile demands once")
  local soilDraw = drawLeaf(assets.visuals.common.soil:frame(2), harness.graphics, 100, 50)
  Assert.deepEqual({ soilDraw.x, soilDraw.y }, { 102, 49 }, "the soil frame offset applies exactly once")
  local renderer = assets.renderer

  -- Candidate leaves cannot paint before adoption; committed ones can.
  local staged = prepareUntilReady(lease, projection({ entry(ALPHA) }), "the alpha staging")
  strictReadyAssets(staged, "the alpha staging")
  Assert.throws(function()
    staged.assets.visuals.backgrounds.top:draw(harness.graphics, 0, 0)
  end, "a staged leaf cannot draw before adoption")
  Assert.isNil(lease:discard(), "discarding a staged candidate is clean")
  Assert.throws(function()
    staged.assets.visuals.plants[ALPHA].growing:frame(1)
  end, "a discarded candidate can no longer be sampled")
  Assert.throws(function()
    staged.adopt()
  end, "a discarded candidate can never be adopted")
  drawLeaf(assets.visuals.backgrounds.top, harness.graphics, 0, 0)

  local alphaResult = prepareUntilReady(lease, projection({ entry(ALPHA) }), "the alpha projection")
  local alphaAssets = commitReady(alphaResult, "the alpha projection")
  Assert.isTrue(alphaAssets.renderer == renderer, "one renderer serves the whole open")
  Assert.notNil(alphaAssets.visuals.plants[ALPHA], "the alpha plant group is selected")
  Assert.notNil(alphaAssets.visuals.plants[ALPHA].bloom, "the alpha bloom stage is selected")
  Assert.notNil(alphaAssets.visuals.plants[ALPHA].ripe, "the alpha ripe stage is selected")
  Assert.isTrue(harness.itemIcons.prepared[ALPHA] == true, "the planted species' flight icon warms at preparation")
  Assert.isTrue(harness.window.preparedFrames[0] == true, "the status frame warms at preparation")
  Assert.equal(pathCount(state, "plant-alpha_berry-growing-1.g4im"), 2, "the alpha growing frame demands once per staging (discard, then reprepare)")
  Assert.equal(pathCount(state, "plant-alpha_berry-growing-2.g4im"), 2, "every alpha frame demands once per staging")
  Assert.equal(pathCount(state, "plant-beta_berry-growing-1.g4im"), 0, "beta stays undemanded")
  local plantDraw = drawLeaf(alphaAssets.visuals.plants[ALPHA].growing:frame(1), harness.graphics, 10, 10)
  Assert.deepEqual({ plantDraw.x, plantDraw.y }, { 11, 12 }, "the plant frame offset applies exactly once")

  -- Removing the occupied species keeps its warm group inside the open
  -- without demanding it again.
  local warmResult = lease:prepare(projection(), budget(64))
  local warmAssets = commitReady(warmResult, "the emptied projection")
  Assert.notNil(warmAssets.visuals.plants[ALPHA], "the previously visited species stays warm within the open")
  Assert.equal(pathCount(state, "plant-alpha_berry-growing-1.g4im"), 2, "warm reuse enrolls no new request")

  -- An equivalent projection is a physical no-op: no requests,
  -- acquisitions, layouts, or renderer replacement.
  local snapshot = {
    requests = totalOf(state.requests),
    acquires = totalOf(state.acquires),
    lineWidth = harness.text4.lineWidthCalls,
    prepares = harness.text1.prepareCalls,
    quads = harness.graphicsState.quadAttempts,
  }
  local again = commitReady(lease:prepare(projection(), budget(0)), "the equivalent projection")
  Assert.isTrue(again == warmAssets, "an equivalent preparation reuses the committed assets record")
  Assert.isTrue(again.texts == warmAssets.texts, "an equivalent preparation reuses the committed text view")
  Assert.isTrue(
    again.texts:get("roles", "idle") == warmAssets.texts:get("roles", "idle")
      and again.texts:get("rows", "exit") == warmAssets.texts:get("rows", "exit"),
    "an equivalent preparation reuses the committed text lines"
  )
  Assert.isTrue(again.visuals == warmAssets.visuals, "an equivalent selection reuses the committed tree")
  Assert.isTrue(again.renderer == renderer, "an equivalent selection keeps the renderer")
  Assert.equal(totalOf(state.requests), snapshot.requests, "an equivalent selection enrolls nothing")
  Assert.equal(totalOf(state.acquires), snapshot.acquires, "an equivalent selection acquires nothing")
  Assert.equal(harness.text4.lineWidthCalls, snapshot.lineWidth, "cached labels are not re-measured")
  Assert.equal(harness.text1.prepareCalls, snapshot.prepares, "cached lines are not re-prepared")
  Assert.equal(harness.graphicsState.quadAttempts, snapshot.quads, "an equivalent selection creates no quad")

  -- A text-only change (a new yield combo) re-prepares only that text:
  -- the visual tree and every physical counter stay put.
  local yielded = commitReady(
    lease:prepare(projection({ entry(ALPHA, 3) }), budget(0)),
    "the yield-only change"
  )
  Assert.isTrue(yielded.visuals == warmAssets.visuals, "a text-only change reuses the visual tree")
  Assert.isTrue(yielded ~= warmAssets, "a text-only change publishes a fresh assets record")
  Assert.isTrue(yielded.texts ~= warmAssets.texts, "a text-only change publishes a new text view")
  Assert.isTrue(
    yielded.texts:get("roles", "idle") == warmAssets.texts:get("roles", "idle")
      and yielded.texts:get("rows", "exit") == warmAssets.texts:get("rows", "exit"),
    "a text-only change reuses the untouched text lines"
  )
  Assert.equal(totalOf(state.requests), snapshot.requests, "a text-only change enrolls no image")
  Assert.notNil(
    yielded.texts:get(
      BerryPotsTextContract.COMBO_BUCKET,
      PreparedMenuText.key("hasBerries", ALPHA, 3)
    ),
    "the new yield combo is prepared"
  )
  Assert.equal(
    BerryPotsTextContract.comboKeyFor("hasBerries", { berryKey = ALPHA, yield = 3, mulchKey = false }),
    PreparedMenuText.key("hasBerries", ALPHA, 3),
    "the shared contract builds the same dynamic combo key"
  )
  Assert.isTrue(harness.text1.prepareCalls > snapshot.prepares, "the new combo lines are prepared once")
  Assert.equal(harness.text4.lineWidthCalls, snapshot.lineWidth, "row labels stay cached through a combo change")

  -- Release drains the lease exactly once; borrowed owners stay live.
  Assert.isNil(lease:release(), "lease release is clean")
  Assert.isNil(lease:release(), "repeated lease release is clean")
  Assert.equal(state.inner:stats().outstandingLeases, 0, "release returns every borrow")
  Assert.throws(function()
    yielded.visuals.backgrounds.top:draw(harness.graphics, 0, 0)
  end, "a released leaf can no longer draw")
  Assert.equal(harness.window.releaseCalls, 0, "the borrowed window is never released by the leaf")
  Assert.equal(harness.itemIcons.releaseCalls, 0, "the borrowed icons are never released by the leaf")
  Assert.equal(harness.text1.releaseCalls, 0, "the borrowed font is never released by the leaf")
  Assert.equal(harness.text4.releaseCalls, 0, "the borrowed font is never released by the leaf")
  Assert.isNil(harness.owner:release(), "owner release after lease release is clean")
  Assert.isNil(harness.owner:release(), "repeated owner release is clean")
end

function T.tests.delayed_pool_and_shared_allowance_gate_without_leaking()
  local harness = newHarness()
  local lease = acquireLease(harness)
  local state = harness.poolState
  local betaGrowing = PREFIX .. "plant-beta_berry-growing-1.g4im"

  Assert.throws(function()
    return lease:prepare(projection())
  end, "preparation without the caller's shared allowance is rejected")

  local alphaAssets = commitReady(
    prepareUntilReady(lease, projection({ entry(ALPHA) }), "the alpha commit"),
    "the alpha commit"
  )

  -- Semantic readiness gates before any manifest read or image work.
  harness.derived.ready = false
  local pendingSemantic = lease:prepare(projection({ entry(BETA) }), budget(64))
  Assert.equal(pendingSemantic.kind, "pending", "pending semantics hold the changed projection pending")
  Assert.isNil(pendingSemantic.assets, "a pending result publishes no assets")
  harness.derived.fail = "injected semantic failure"
  local failedSemantic = lease:prepare(projection({ entry(BETA) }), budget(64))
  Assert.equal(failedSemantic.kind, "failed", "a semantic failure reports failed")
  Assert.isTrue(
    tostring(failedSemantic.error):find("injected semantic failure", 1, true) ~= nil,
    "the semantic cause survives: " .. tostring(failedSemantic.error)
  )
  drawLeaf(alphaAssets.visuals.backgrounds.top, harness.graphics, 0, 0)
  harness.derived.fail = nil
  harness.derived.ready = true

  -- A delayed texture holds the whole changed selection pending; the
  -- same stage then completes credit by credit under caller budgets.
  state.pending[betaGrowing] = true
  local delayed = lease:prepare(projection({ entry(BETA) }), budget(64))
  Assert.equal(delayed.kind, "pending", "a delayed texture keeps the selection pending")
  Assert.equal(state.requests[betaGrowing] or 0, 1, "the delayed texture requests once")
  Assert.equal(state.acquires[betaGrowing] or 0, 0, "the delayed texture never acquires while pending")
  state.pending[betaGrowing] = nil
  local ready = nil
  for _ = 1, 400 do
    local credit = budget(1)
    local poll = lease:prepare(projection({ entry(BETA) }), credit)
    Assert.isTrue(credit.remaining >= 0, "the shared allowance never drops below zero")
    if poll.kind == "ready" then
      ready = poll
      break
    end
    Assert.equal(poll.kind, "pending", "starved preparation stays pending, never failed")
  end
  Assert.notNil(ready, "funded preparation eventually reports ready")
  local betaAssets = commitReady(ready, "the funded beta selection")
  Assert.equal(state.requests[betaGrowing], 1, "the resumed stage requests the texture once")
  Assert.equal(state.acquires[betaGrowing], 1, "the resumed stage acquires the texture once")
  drawLeaf(betaAssets.visuals.plants[BETA].growing:frame(1), harness.graphics, 0, 0)
  Assert.isNil(lease:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "delayed preparation leaks no borrow")
end

function T.tests.staged_failures_preserve_committed_visuals_and_retry_succeeds()
  local harness = newHarness()
  local lease = acquireLease(harness)
  local state = harness.poolState
  local betaGrowing = PREFIX .. "plant-beta_berry-growing-1.g4im"

  local alphaAssets = commitReady(
    prepareUntilReady(lease, projection({ entry(ALPHA) }), "the alpha commit"),
    "the alpha commit"
  )
  local committedTop = alphaAssets.visuals.backgrounds.top

  state.failPoll[betaGrowing] = true
  local pollFailed = lease:prepare(projection({ entry(BETA) }), budget(128))
  Assert.equal(pollFailed.kind, "failed", "a pool failure reports failed, never ready")
  Assert.isTrue(
    tostring(pollFailed.error):find(betaGrowing, 1, true) ~= nil
      or tostring(pollFailed.error):find("injected poll failure", 1, true) ~= nil,
    "the pool failure names its path and cause: " .. tostring(pollFailed.error)
  )
  Assert.isNil(pollFailed.assets, "a failed result publishes no assets")
  drawLeaf(committedTop, harness.graphics, 0, 0)
  state.failPoll[betaGrowing] = nil

  -- A text failure on the new combos discards only the staged visuals:
  -- their leases return and the committed generation keeps painting.
  harness.text1.failPrepare = true
  local textFailed = lease:prepare(projection({ entry(BETA) }), budget(128))
  Assert.equal(textFailed.kind, "failed", "a text failure reports failed, never ready")
  Assert.isTrue(
    tostring(textFailed.error):find("injected text quad failure", 1, true) ~= nil,
    "the text cause survives: " .. tostring(textFailed.error)
  )
  Assert.equal(state.releases[betaGrowing] or 0, 1, "the staged beta lease returns after the text failure")
  drawLeaf(committedTop, harness.graphics, 0, 0)
  Assert.notNil(
    alphaAssets.texts:get("roles", "idle"),
    "a failed text preparation leaves the committed text view intact"
  )
  Assert.isNil(
    alphaAssets.texts:get("combos", PreparedMenuText.key("planted", BETA)),
    "a failed text preparation publishes none of its staged combos"
  )
  harness.text1.failPrepare = false

  local betaAssets = commitReady(lease:prepare(projection({ entry(BETA) }), budget(128)), "the beta retry")
  drawLeaf(betaAssets.visuals.plants[BETA].ripe:frame(1), harness.graphics, 0, 0)
  Assert.isTrue(betaAssets.renderer == alphaAssets.renderer, "failures never replace the stable renderer")

  -- An unknown berry in the projection fails loudly naming the key and
  -- leaves the committed beta generation drawable.
  local ghostMessage = loudFailure(function()
    return lease:prepare(projection({ entry("ghost_berry") }), budget(128))
  end)
  Assert.isTrue(
    ghostMessage:find("ghost_berry", 1, true) ~= nil,
    "the unknown berry is named: " .. ghostMessage
  )
  drawLeaf(betaAssets.visuals.backgrounds.top, harness.graphics, 0, 0)
  Assert.isNil(lease:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "failure and retry leak no borrow")
end

function T.tests.renderer_strictness_static_clips_and_offsets()
  local harness = newHarness()
  local lease = acquireLease(harness)
  local result = prepareUntilReady(lease, projection({ entry(ALPHA) }), "the renderer scenario")
  Assert.equal(result.kind, "ready", "the renderer scenario prepares: " .. tostring(result.error))
  local retire = result.adopt()
  Assert.equal(type(retire), "function", "adoption returns its retirement closure")
  Assert.isNil(retire())
  local assets = result.assets
  local visuals = assets.visuals
  Assert.notNil(visuals, "the leaf commits a prepared visual tree for the renderer")

  -- A static clip normalizes to once: sampling past its single frame
  -- still paints that frame's signed offset exactly once.
  local restSample = visuals.common.canRest:sample(999)
  local restDraw = drawLeaf(restSample, harness.graphics, 10, 10)
  Assert.deepEqual({ restDraw.x, restDraw.y }, { 14, 15 }, "the static frame offset applies once")
  Assert.throws(function()
    return visuals.common.soil:frame(4)
  end, "a frame past the soil clip is rejected")

  local placement = { frame = { x = 0, y = 0, width = 256, height = 192 }, origin = { x = 0, y = 0 }, scale = 1 }
  local plan = {
    panes = {
      { id = "sub", placement = placement, interactive = false },
      { id = "main", placement = placement, interactive = true },
    },
  }
  local function pot(overrides)
    local record = {
      stage = 0,
      soil = 0,
      berryKey = false,
      clipElapsed = 0,
      yield = 0,
    }
    for key, value in pairs(overrides or {}) do
      record[key] = value
    end
    return record
  end
  local function viewWith(firstPot)
    local pots = { firstPot, pot(), pot(), pot() }
    return {
      phase = "idle",
      preparing = false,
      selectedIndex = 0,
      messageRole = "idle",
      messageKey = nil,
      messageWide = false,
      pots = pots,
      cursorTall = false,
      cursorVisible = false,
      cursorElapsed = 0,
      contextRows = nil,
      focusedRow = 0,
      feedbackTicks = 0,
      can = nil,
      growthEffects = {},
      flights = {},
      elapsed = 0,
      growthEffectElapsed = 0,
      closeElapsed = 0,
      brightness = 0,
      closePressed = false,
      inputMode = "buttons",
      open = true,
    }
  end
  local function drawWith(view)
    assets.renderer:drawPair(harness.graphics, { view = view, assets = assets }, plan)
  end

  drawWith(viewWith(pot()))
  Assert.isTrue(#harness.graphics.draws > 0, "stage zero pots draw soil and panes with no plant")

  local missingPlant = Assert.throws(function()
    drawWith(viewWith(pot({ stage = 3, berryKey = BETA })))
  end, "a growing pot whose plant was never selected fails loudly")
  Assert.isTrue(
    tostring(missingPlant):find(BETA, 1, true) ~= nil or tostring(missingPlant):find("plant", 1, true) ~= nil,
    "the missing plant is named: " .. tostring(missingPlant)
  )

  local badSoil = Assert.throws(function()
    drawWith(viewWith(pot({ soil = 9 })))
  end, "an out-of-range soil frame fails loudly instead of falling back")
  Assert.isTrue(
    tostring(badSoil):find("soil", 1, true) ~= nil or tostring(badSoil):find("frame", 1, true) ~= nil,
    "the bad soil frame is named: " .. tostring(badSoil)
  )

  local missingText = Assert.throws(function()
    local view = viewWith(pot())
    view.messageRole = "planted"
    view.messageKey = PreparedMenuText.key("planted", BETA)
    view.messageWide = true
    drawWith(view)
  end, "a missing keyed message fails loudly instead of using a plain role")
  Assert.isTrue(
    tostring(missingText):find("planted", 1, true) ~= nil or tostring(missingText):find(BETA, 1, true) ~= nil,
    "the missing message is named: " .. tostring(missingText)
  )

  drawWith(viewWith(pot({ stage = 3, berryKey = ALPHA })))
  Assert.isNil(lease:release())
end

function T.tests.malformed_manifest_and_semantic_failure_fail_loudly()
  -- Semantic failure gates before the manifest is ever read.
  do
    local harness = newHarness()
    harness.derived.fail = "injected semantic failure"
    local lease = acquireLease(harness)
    local outcome = lease:prepare(projection(), budget(64))
    Assert.equal(outcome.kind, "failed", "a semantic failure reports failed before loading")
    Assert.isTrue(
      tostring(outcome.error):find("injected semantic failure", 1, true) ~= nil,
      "the semantic cause survives: " .. tostring(outcome.error)
    )
    Assert.equal(harness.cacheFs.loads, 0, "the manifest is not read before semantic readiness")
    Assert.equal(totalOf(harness.poolState.requests), 0, "a semantic failure enrolls no image")
    Assert.isNil(lease:release())
  end

  -- A missing common clip role is rejected before any image demand.
  do
    local manifest = syntheticManifest()
    manifest.common.soil = nil
    local harness = newHarness(manifest, { validate = false })
    local lease = acquireLease(harness)
    local message = loudFailure(function()
      return lease:prepare(projection(), budget(64))
    end)
    Assert.isTrue(
      message:find("soil", 1, true) ~= nil
        or message:find("common", 1, true) ~= nil
        or message:find("manifest", 1, true) ~= nil,
      "the missing soil clip is named: " .. message
    )
    Assert.equal(totalOf(harness.poolState.requests), 0, "a malformed manifest enrolls no image")
    lease:release()
  end

  -- An unknown plant playback is rejected naming the stage.
  do
    local manifest = syntheticManifest()
    manifest.plants[ALPHA].growing.playback = "bogus"
    local harness = newHarness(manifest, { validate = false })
    local lease = acquireLease(harness)
    local message = loudFailure(function()
      return lease:prepare(projection({ entry(ALPHA) }), budget(64))
    end)
    Assert.isTrue(
      message:find(ALPHA, 1, true) ~= nil
        or message:find("growing", 1, true) ~= nil
        or message:find("playback", 1, true) ~= nil,
      "the malformed plant clip is named: " .. message
    )
    lease:release()
  end
end

-- Omitted, holed, and malformed projections are admission errors
-- that mutate nothing, and a superseding preparation that stops at
-- the semantic gate kills the previous adoption closure.
function T.tests.strict_projection_admission_and_semantic_supersession()
  local harness = newHarness()
  local lease = acquireLease(harness)
  local alphaAssets = commitReady(
    prepareUntilReady(lease, projection({ entry(ALPHA) }), "the alpha commit"),
    "the alpha commit"
  )

  Assert.throws(function()
    return lease:prepare(nil, budget(64))
  end, "an omitted projection is rejected")
  Assert.throws(function()
    return lease:prepare(false, budget(64))
  end, "a false projection is rejected")
  local holed = projection()
  holed.pots[2] = nil
  Assert.throws(function()
    return lease:prepare(holed, budget(64))
  end, "a holed projection is rejected instead of omitting a pot")
  local truncated = projection()
  truncated.pots[4] = nil
  truncated.pots[3] = nil
  Assert.throws(function()
    return lease:prepare(truncated, budget(64))
  end, "a truncated projection is rejected")
  local unnamed = projection({ { berryKey = ALPHA, yield = 0, mulchKey = false } })
  Assert.throws(function()
    return lease:prepare(unnamed, budget(64))
  end, "a planted entry without its display name is rejected")
  drawLeaf(alphaAssets.visuals.backgrounds.top, harness.graphics, 0, 0)

  -- A staged candidate survives rejected admission untouched...
  local staged = prepareUntilReady(lease, projection({ entry(BETA) }), "the beta staging")
  Assert.throws(function()
    return lease:prepare(nil, budget(64))
  end, "an omitted projection is rejected after staging too")
  local betaAssets = commitReady(staged, "the beta staging")
  Assert.notNil(betaAssets.visuals.plants[BETA], "the staged candidate still adopts after rejections")

  -- ...but a valid superseding preparation that stops at the
  -- semantic gate revokes the previous closure.
  local alphaAgain = prepareUntilReady(lease, projection({ entry(ALPHA, 1) }), "the alpha restaging")
  harness.derived.ready = false
  local pending = lease:prepare(projection({ entry(ALPHA, 2) }), budget(64))
  Assert.equal(pending.kind, "pending", "pending semantics hold the superseding projection pending")
  Assert.throws(function()
    alphaAgain.adopt()
  end, "a superseded candidate cannot be adopted after a semantic pending")
  harness.derived.ready = true
  local restaged = commitReady(
    lease:prepare(projection({ entry(ALPHA, 2) }), budget(128)),
    "the alpha retry"
  )
  Assert.notNil(restaged.visuals.plants[ALPHA], "the retry after semantic supersession prepares")
  Assert.isNil(lease:release())
  Assert.equal(harness.poolState.inner:stats().outstandingLeases, 0, "strict admission leaks no borrow")
end

-- A warm history of many species stays a cheap steady state: once
-- every visited species is committed, equivalent polls reuse the
-- assets record and text buckets and spend no physical work.
function T.tests.warm_many_species_steady_state_reuses_records()
  local harness = newHarness()
  local lease = acquireLease(harness)
  local state = harness.poolState

  local species = { ALPHA, BETA }
  for index = 3, 14 do
    species[index] = "berry" .. index
  end
  local lastAssets = nil
  for _, key in ipairs(species) do
    lastAssets = commitReady(
      prepareUntilReady(lease, projection({ entry(key) }), "the warm visit to " .. key),
      "the warm visit to " .. key
    )
    Assert.notNil(lastAssets.visuals.plants[key], "the visited species is selected: " .. key)
  end

  local snapshot = {
    requests = totalOf(state.requests),
    acquires = totalOf(state.acquires),
    prepares = harness.text1.prepareCalls,
    lineWidths = harness.text4.lineWidthCalls,
    quads = harness.graphicsState.quadAttempts,
  }
  local lastKey = species[#species]
  for poll = 1, 5 do
    local again = commitReady(
      lease:prepare(projection({ entry(lastKey) }), budget(0)),
      "the warm steady poll " .. poll
    )
    Assert.isTrue(again == lastAssets, "a warm steady poll reuses the committed assets record")
    Assert.isTrue(again.texts == lastAssets.texts, "a warm steady poll reuses the committed text view")
    Assert.isTrue(
      again.texts:get("roles", "idle") == lastAssets.texts:get("roles", "idle")
        and again.texts:get("rows", "exit") == lastAssets.texts:get("rows", "exit"),
      "a warm steady poll reuses the committed text lines"
    )
    Assert.equal(totalOf(state.requests), snapshot.requests, "a warm steady poll enrolls nothing")
    Assert.equal(totalOf(state.acquires), snapshot.acquires, "a warm steady poll acquires nothing")
    Assert.equal(harness.text1.prepareCalls, snapshot.prepares, "a warm steady poll prepares no text line")
    Assert.equal(harness.text4.lineWidthCalls, snapshot.lineWidths, "a warm steady poll measures nothing")
    Assert.equal(harness.graphicsState.quadAttempts, snapshot.quads, "a warm steady poll creates no quad")
  end
  Assert.isNil(lease:release())
  Assert.equal(state.inner:stats().outstandingLeases, 0, "the warm steady state leaks no borrow")
end

return T
