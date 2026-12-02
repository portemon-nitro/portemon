-- Native and adaptive word editor presentation: every mode draws both
-- native panes with visible source content, the cursor blink follows its
-- fixed-step period, every display topology renders without error,
-- drawing allocates nothing, an idle pointer-cancel stays inert, and
-- every per-open lease releases exactly once. The catalog, data, and
-- presentation compile from the real dump and stage through the real
-- writer into an isolated generation, the factory, controller, and screen
-- stay production, fonts and window frames come from the prepared field
-- scopes, and only GPU images are realized from staged bytes. No ROM
-- text is asserted and no draw call is attempted until the harness owns
-- graphics.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local FakeCache = require("tests.support.FakeCache")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local GameVersion = require("romdump.src.source.GameVersion")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local PreparedArtifact = require("romdump.src.build.PreparedArtifact")
local RomImporter = require("romdump.src.source.RomImporter")
local RomSourcePath = require("tests.rom.support.RomSourcePath")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")

local T = {}

local NULL_WORD = 0xFFFF
local READY_BUDGET = 240
local SETTLE_TICKS = 12
local BLINK_HALF_PERIOD = 16
local BLINK_FULL_PERIOD = 32
local DUAL_VISIBLE_MINIMUM = 512
local DUAL_HALF_MINIMUM = 64
local SINGLE_VISIBLE_MINIMUM = 512
local TINY_VISIBLE_MINIMUM = 64

-- Loads a word editor module that does not exist yet at this baseline.
-- The failure names the missing behaviour instead of surfacing as a
-- suite load error, so the pre-implementation red stays attributable.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@param context table?
---@return string[] versionIds
local function readyVersionIds(context)
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  if #versions == 0 then
    context:skip("the editor presentation needs a ready user-owned dump")
  end
  return versions
end

---@param name string
---@return table topology, integer width, integer height
local function makeTopology(name)
  if name == "dual" then
    return ScreenTopology.dualDisplay(
      { id = "world", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "aux", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
    ),
      512,
      384
  end
  local width, height = name == "wide" and 1000 or 600, name == "wide" and 600 or 1000
  if name == "native" then
    width, height = 512, 384
  elseif name == "tiny" then
    width, height = 200, 140
  end
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = width, height = height },
    touch = true,
    role = "world",
  }),
    width,
    height
end

---@param topology table
---@param width integer
---@param height integer
---@param signature string
---@return table measurement
local function measurement(topology, width, height, signature)
  return { width = width, height = height, topology = topology, pixelRatio = 1, signature = signature }
end

-- Compiles the editor data and presentation bundles from the real dump.
-- Returns the bundles plus a release function for the open reader.
---@param versionId string
---@return table data, table presentation, fun()
local function compileBundles(versionId)
  local Compiler = requireFeature(
    "romdump.src.digest.ui.EasyChatCompiler",
    versionId .. " has no shared word editor producer yet: the editor presentation cannot compile"
  )
  local MonCatalogCompiler = require("romdump.src.digest.mons.MonCatalogCompiler")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local MonCatalog = require("libs.mons.src.MonCatalog")
  local romFs, source = RomSourcePath.openReader(versionId)
  Assert.notNil(romFs, versionId .. " opens its source reader")
  local monRoot = assert(
    MonCatalogCompiler.compileCatalog(romFs, { versionId = versionId }),
    versionId .. " compiles its mon catalog for the species join"
  )
  local monCatalog = MonCatalog.new(monRoot, ItemFixture.makeCatalog())
  local data, dataErr = Compiler.compileData(romFs, versionId, monCatalog)
  Assert.notNil(data, versionId .. " compiles its editor data: " .. tostring(dataErr))
  local presentation, presentationErr = Compiler.compilePresentation(romFs, versionId, assert(data))
  Assert.notNil(presentation, versionId .. " compiles its editor presentation: " .. tostring(presentationErr))
  return assert(data),
    assert(presentation),
    function()
      romFs:close()
      if source ~= nil then
        source:release()
      end
    end
end

-- Stages one bundle scope through its real writer and publication
-- ownership into an isolated cache generation.
---@param cache table
---@param kind string
---@param jobKey string
---@param stageFn fun(artifact: table, bundle: table)
---@param bundle table
local function stageBundle(cache, kind, jobKey, stageFn, bundle)
  local artifact = PreparedArtifact.new({
    cacheFs = cache,
    generationId = "test-generation",
    epoch = 1,
    kind = kind,
    key = "global",
    jobKey = jobKey,
    stageName = "editor-presentation-smoke",
  })
  stageFn(artifact, bundle)
  artifact:finishSuccess({ marker = "editor-presentation-smoke" })
  Assert.isTrue(
    ResidentArtifactFixture.materialize(artifact),
    "the " .. kind .. " scope publishes its isolated generation"
  )
end

-- Collects every image path a manifest references, so the smoke can prove
-- the reference closure resolves to staged bytes.
---@param node table
---@param out table<string, table>
local function collectImagePaths(node, out)
  if type(node) ~= "table" then
    return
  end
  if type(node.image) == "string" then
    out[node.image] = node
    return
  end
  for key, value in pairs(node) do
    if key ~= "image" and type(value) == "table" then
      collectImagePaths(value, out)
    end
  end
end

-- Realizes every manifest image from staged bytes. A referenced path with
-- no staged payload fails here: the closure is exact, never a fallback.
---@param scope table
---@param cache table
---@param manifest table
---@return table<string, table> images
local function realizeImages(scope, cache, manifest)
  local paths = {}
  collectImagePaths(manifest, paths)
  Assert.isTrue(next(paths) ~= nil, "the presentation manifest references its images")
  local images = {}
  for path in pairs(paths) do
    local bytes = cache:read(path)
    Assert.notNil(bytes, "the staged scope carries image " .. path)
    local data = scope:own(ImageDerivative.imageDataFromBytes(assert(bytes), path))
    images[path] = scope:own(love.graphics.newImage(data))
  end
  return images
end

-- Opens one production editor screen over the staged generation with a
-- recording per-open lease. Every composed owner stays real except the
-- GPU image bundle, which the lease carries ready-made so no pool or
-- worker enters the smoke.
---@param scope table
---@param versionId string
---@param topologyName string
---@param request table
---@return table rig
local function openScreen(scope, versionId, topologyName, request)
  local Catalog = requireFeature(
    "libs.hgss.src.ui.EasyChatCatalog",
    versionId .. " has no shared word editor catalog yet: the editor presentation cannot resolve words"
  )
  local State = requireFeature(
    "libs.hgss.src.save.EasyChatState",
    versionId .. " has no shared word editor state yet: the editor presentation cannot snapshot availability"
  )
  local Composition = requireFeature(
    "game.hgss.src.easychat.EasyChatComposition",
    versionId .. " has no shared word editor factory yet: the editor presentation cannot open"
  )
  local data, presentation, releaseBundles = compileBundles(versionId)
  local cache = CacheFs.forVersion(versionId, FakeCache.new())
  local Writer = requireFeature(
    "romdump.src.digest.ui.EasyChatCacheWriter",
    versionId .. " has no shared word editor publisher yet: the editor presentation cannot stage"
  )
  stageBundle(cache, "easy-chat-data", "easy-chat-data:global", Writer.stageData, data)
  stageBundle(cache, "easy-chat", "easy-chat:global", Writer.stagePresentation, presentation)
  local Cache = requireFeature(
    "libs.assets.src.EasyChatCache",
    versionId .. " has no shared word editor cache yet: the staged generation cannot load"
  )
  local catalogData = Cache.loadCatalog(cache)
  local manifest = Cache.loadManifest(cache)
  local catalog = Catalog.new(assert(catalogData))
  local images = realizeImages(scope, cache, assert(manifest))
  local fontCache = GeneratedCacheFixture.reader(versionId)
  local uiManifest = assert(fontCache:loadLua(FieldUiAssetCache.manifestPath()))

  local topology, width, height = makeTopology(topologyName)
  -- The rig commits the same complete renderer port production uses:
  -- the manifest and realized images resolve through the real text,
  -- window, and prompt owners into one native pair renderer. No pool
  -- enters the smoke; staged bytes back every realized image.
  local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
  local FieldWindowRenderer = require("libs.hgss.src.ui.FieldWindowRenderer")
  local text0 = FieldTextRenderer.new({ cacheFs = fontCache, fontId = 0 })
  local text1 = FieldTextRenderer.new({ cacheFs = fontCache, fontId = 1 })
  local text4 = FieldTextRenderer.new({ cacheFs = fontCache, fontId = 4 })
  local window = FieldWindowRenderer.new({ cacheFs = fontCache, manifest = uiManifest })
  scope:own(text0)
  scope:own(text1)
  scope:own(text4)
  scope:own(window)
  -- Production preparation: the real EasyChatPresentationResources over a
  -- staged-byte pool double implementing the shared pool lease protocol.
  -- The first demand poll stays pending so the journey covers cold
  -- demand, pending interests, and the warm ready commit; every later
  -- poll is ready. Acquires hand out the staged realized images, and
  -- release/cancel counters prove the exact once-only ownership.
  local Owner = requireFeature(
    "game.hgss.src.easychat.EasyChatPresentationResources",
    versionId .. " has no shared word editor preparation owner yet"
  )
  local poolReleases, poolCancels, poolRequests = 0, 0, 0
  local poolTokens, nextToken = {}, 0
  local poolLive = {}
  local pool = {}
  function pool:request(path)
    nextToken = nextToken + 1
    poolTokens[nextToken] = path
    poolRequests = poolRequests + 1
    return nextToken
  end
  function pool:poll(token)
    assert(poolTokens[token] ~= nil, "the pool resolves its own request token")
    return "ready"
  end
  function pool:acquire(token)
    local path = assert(poolTokens[token], "the pool acquires its own request token")
    -- The real pool consumes its ticket on acquire: a second acquire or a
    -- later poll of the same token fails instead of aliasing a new borrow.
    poolTokens[token] = nil
    -- The shared pool serves both the editor closure and the prompt
    -- button visuals: editor paths resolve from the staged editor
    -- images, prompt-only paths realize from the prepared field UI
    -- scope exactly once and then share the realized handle.
    local image = images[path]
    if image == nil then
      local bytes = fontCache:read(path)
      assert(bytes, "the prepared field UI scope carries image " .. path)
      image = scope:own(love.graphics.newImage(ImageDerivative.imageDataFromBytes(assert(bytes), path)))
      images[path] = image
    end
    local handle = { image = image, path = path, _pool = pool, _released = false }
    poolLive[handle] = true
    return handle
  end
  function pool:release(handle)
    assert(handle ~= nil and handle._pool == pool, "image leases return to the staging pool")
    assert(poolLive[handle], "image leases release exactly once")
    assert(not handle._released, "image leases release exactly once")
    handle._released = true
    poolLive[handle] = nil
    poolReleases = poolReleases + 1
    return true
  end
  function pool:cancel(token)
    assert(poolTokens[token] ~= nil, "the pool cancels its own outstanding token")
    poolTokens[token] = nil
    poolCancels = poolCancels + 1
    return true
  end
  local demandCalls = 0
  local derivedAssets = {
    requestEasyChat = function(_)
      demandCalls = demandCalls + 1
      return demandCalls > 1
    end,
  }
  local owner = Owner.new({
    cacheFs = cache,
    imagePool = pool,
    derivedAssets = derivedAssets,
    uiManifest = uiManifest,
    text0 = text0,
    text1 = text1,
    text4 = text4,
    window = window,
  })
  local releases = 0
  local realLease = owner:acquire()
  local lease = {}
  function lease:prepare()
    return realLease:prepare()
  end
  function lease:release()
    releases = releases + 1
    return realLease:release()
  end
  local runtime = {
    easyChatCatalog = catalog,
    easyChatState = State.restore(nil, "english", catalog),
    dexKnowledge = {
      isSeen = function()
        return false
      end,
    },
    eventState = {
      isFlagSet = function()
        return false
      end,
    },
    playerData = { options = {} },
    cacheFs = fontCache,
    presentationDisplay = measurement(topology, width, height, topologyName),
    input = FieldInput.new(),
    audio = {
      play = function() end,
    },
    uiManifest = uiManifest,
    presentationOverrides = {},
    bindEasyChatPreparation = function(_, acquire)
      assert(acquire ~= nil, "the preparation binding carries its acquisition")
      return 1
    end,
    unbindEasyChatPreparation = function() end,
    _easyChatPreparation = {
      id = 1,
      acquire = function()
        return lease
      end,
    },
  }
  local screen = Composition.open(runtime, request)
  return {
    screen = screen,
    images = images,
    width = width,
    height = height,
    owner = owner,
    runtime = runtime,
    cache = cache,
    manifest = manifest,
    releases = function()
      return releases
    end,
    demandCalls = function()
      return demandCalls
    end,
    poolCounts = function()
      local outstanding = 0
      for _ in pairs(poolTokens) do
        outstanding = outstanding + 1
      end
      local live = 0
      for _ in pairs(poolLive) do
        live = live + 1
      end
      return { releases = poolReleases, cancels = poolCancels, requests = poolRequests, outstanding = outstanding, live = live }
    end,
    closeBundles = releaseBundles,
  }
end

-- Draws one ready screen frame through its own plan onto a real canvas.
---@param scope table
---@param rig table
---@param canvas table
---@return table imageData
local function renderFrame(scope, rig, canvas)
  local status = rig.screen:status()
  local plan = assert(status.presentation, "the editor status publishes its plan")
  Assert.equal(status.uiInput, "easy-chat", "the ready editor owns the display input key")
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 1)
  love.graphics.setColor(1, 1, 1, 1)
  plan.render({ graphics = love.graphics, images = rig.images }, status, plan)
  love.graphics.setCanvas()
  return scope:own(canvas:newImageData())
end

---@param scope table
---@param rig table
---@return table imageData
local function draw(scope, rig)
  return renderFrame(scope, rig, scope:own(love.graphics.newCanvas(rig.width, rig.height)))
end

-- Counts pixels that differ from the black backdrop beyond noise.
---@param imageData table
---@return integer visible
local function visiblePixels(imageData)
  local pixels = imageData:getString()
  local count = 0
  for index = 1, #pixels, 4 do
    local red, green, blue = pixels:byte(index, index + 2)
    if math.abs(red) > 8 or math.abs(green) > 8 or math.abs(blue) > 8 then
      count = count + 1
    end
  end
  return count
end



-- Counts visible pixels in the upper and lower canvas halves for the
-- stacked dual display, where each half carries one native surface.
---@param imageData table
---@param width integer
---@param height integer
---@return integer upper, integer lower
local function halfPixels(imageData, width, height)
  local pixels = imageData:getString()
  local upper, lower = 0, 0
  local stride = width * 4
  for y = 0, height - 1 do
    for x = 0, width - 1 do
      local base = y * stride + x * 4 + 1
      local red, green, blue = pixels:byte(base, base + 2)
      if math.abs(red) > 8 or math.abs(green) > 8 or math.abs(blue) > 8 then
        if y < height / 2 then
          upper = upper + 1
        else
          lower = lower + 1
        end
      end
    end
  end
  return upper, lower
end

-- Advances one fixed tick and draws the resulting frame.
---@param scope table
---@param rig table
---@return table imageData
local function stepDraw(scope, rig)
  rig.screen:updateFixed({})
  return draw(scope, rig)
end

-- Counts love allocation calls during one draw: drawing must realize
-- nothing and prepare nothing.
---@param fn fun()
---@return table<string, integer>
local function countAllocationsDuring(fn)
  local names = { "newImage", "newImageData", "newCanvas", "newQuad", "newMesh", "newShader" }
  local originals = {}
  local counts = {}
  for _, name in ipairs(names) do
    originals[name] = love.graphics[name]
    counts[name] = 0
  end
  for _, name in ipairs(names) do
    love.graphics[name] = function(...)
      counts[name] = counts[name] + 1
      return originals[name](...)
    end
  end
  local ok, err = pcall(fn)
  for _, name in ipairs(names) do
    love.graphics[name] = originals[name]
  end
  if not ok then
    error(err, 0)
  end
  return counts
end

---@param rig table
local function waitReady(rig)
  for _ = 1, READY_BUDGET do
    local status = rig.screen:status()
    if status.preparing == false and status.uiInput == "easy-chat" then
      return
    end
    rig.screen:updateFixed({})
  end
  error("the editor never becomes ready for input", 0)
end

---@param rig table
local function settleEntry(rig)
  for _ = 1, SETTLE_TICKS do
    rig.screen:updateFixed({})
  end
end

function T.composition_draws_both_panes_across_modes(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    for _, mode in ipairs({ 0, 1, 2 }) do
      local request = mode == 2
          and {
            mode = 2,
            message = { bank = 0, number = 0, words = { NULL_WORD, NULL_WORD } },
            promptId = 0,
            alwaysConfirm = false,
            inputMode = "buttons",
          }
        or { mode = mode, words = { NULL_WORD, NULL_WORD }, promptId = 0, alwaysConfirm = false, inputMode = "buttons" }
      local rig = openScreen(scope, versionId, "dual", request)
      waitReady(rig)
      settleEntry(rig)
      local frame = draw(scope, rig)
      Assert.isTrue(
        visiblePixels(frame) >= DUAL_VISIBLE_MINIMUM,
        versionId .. " mode " .. mode .. " composition draws visible content"
      )
      -- Both native panes carry content: the information surface and the
      -- controls surface are both present, never one flattened pane.
      local upper, lower = halfPixels(frame, rig.width, rig.height)
      Assert.isTrue(upper >= DUAL_HALF_MINIMUM, versionId .. " mode " .. mode .. " draws its upper pane")
      Assert.isTrue(lower >= DUAL_HALF_MINIMUM, versionId .. " mode " .. mode .. " draws its lower pane")
      rig.screen:dispose()
      Assert.equal(rig.releases(), 1, versionId .. " mode " .. mode .. " releases its lease exactly once")
      rig.closeBundles()
    end
  end
end

function T.cursor_blink_follows_its_fixed_step_period(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", {
      mode = 0,
      words = { NULL_WORD, NULL_WORD },
      promptId = 0,
      alwaysConfirm = false,
      inputMode = "buttons",
    })
    waitReady(rig)
    settleEntry(rig)
    local settled = draw(scope, rig):getString()
    for _ = 1, BLINK_HALF_PERIOD do
      rig.screen:updateFixed({})
    end
    local halfPeriod = draw(scope, rig):getString()
    Assert.isTrue(halfPeriod ~= settled, versionId .. " the cursors blink across sixteen updates")
    for _ = 1, BLINK_HALF_PERIOD do
      rig.screen:updateFixed({})
    end
    local fullPeriod = draw(scope, rig):getString()
    Assert.equal(fullPeriod, settled, versionId .. " the blink loops back after thirty-two updates")
    Assert.equal(BLINK_HALF_PERIOD * 2, BLINK_FULL_PERIOD, "the smoke names its blink period honestly")
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the timing screen releases its lease exactly once")
    rig.closeBundles()
  end
end

function T.adaptive_topologies_render_without_error(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    for _, topologyName in ipairs({ "wide", "tall", "native", "tiny" }) do
      local rig = openScreen(scope, versionId, topologyName, {
        mode = 1,
        words = { NULL_WORD, NULL_WORD },
        promptId = 0,
        alwaysConfirm = false,
        inputMode = "buttons",
      })
      waitReady(rig)
      settleEntry(rig)
      local frame = stepDraw(scope, rig)
      local minimum = topologyName == "tiny" and TINY_VISIBLE_MINIMUM or SINGLE_VISIBLE_MINIMUM
      Assert.isTrue(
        visiblePixels(frame) >= minimum,
        versionId .. " " .. topologyName .. " keeps visible controls without cropping them away"
      )
      rig.screen:dispose()
      Assert.equal(rig.releases(), 1, versionId .. " " .. topologyName .. " releases its lease exactly once")
      rig.closeBundles()
    end
  end
end

function T.drawing_allocates_nothing_and_idle_cancel_stays_inert(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", {
      mode = 0,
      words = { NULL_WORD, NULL_WORD },
      promptId = 0,
      alwaysConfirm = false,
      inputMode = "buttons",
    })
    waitReady(rig)
    settleEntry(rig)
    -- One warm-up draw materializes the borrowed text owners' lazy glyph
    -- caches; the steady-state draw below must then realize nothing.
    draw(scope, rig)
    local canvas = scope:own(love.graphics.newCanvas(rig.width, rig.height))
    local counts = countAllocationsDuring(function()
      renderFrame(scope, rig, canvas)
    end)
    for name, count in pairs(counts) do
      Assert.equal(count, 0, versionId .. " drawing never calls love.graphics." .. name)
    end
    -- An idle pointer cancel changes nothing and reports nothing: no
    -- phantom activation reaches the composition.
    local before = rig.screen:status().view.level
    rig.screen:cancelPointerCapture()
    rig.screen:updateFixed({})
    Assert.equal(rig.screen:status().view.level, before, versionId .. " an idle cancel never activates")
    Assert.isNil(rig.screen:takeResult(), versionId .. " an idle cancel publishes no result")
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the allocation screen releases its lease exactly once")
    rig.closeBundles()
  end
end

-- Records every token stream a text owner draws, so the content gate below
-- proves labels, words, prompts, and expanded sentences reach the real
-- draw calls at every editor level instead of only counting lit pixels.
---@param text table borrowed text renderer under observation
---@param counts table<string, integer> per-owner draw tallies
---@param key string tally slot for this owner
local function recordDraws(text, counts, key)
  if text == nil or type(text.drawLineWithPalette) ~= "function" then
    return
  end
  local original = text.drawLineWithPalette
  text.drawLineWithPalette = function(self, tokens, x, y, palette)
    if type(tokens) == "table" and #tokens > 0 then
      counts[key] = (counts[key] or 0) + 1
    end
    return original(self, tokens, x, y, palette)
  end
end

---@param rig table open editor rig
---@return string editor level
local function editorLevel(rig)
  return rig.screen:status().view.level
end

---@param rig table open editor rig
---@param want string editor level
---@param budget integer fixed-tick budget
local function waitLevel(rig, want, budget)
  for _ = 1, budget do
    if editorLevel(rig) == want then
      return
    end
    rig.screen:updateFixed({})
  end
  error("the editor never reaches " .. want .. " (" .. tostring(editorLevel(rig)) .. ")", 0)
end

-- Scans the authored browser for the first group that opens a word list:
-- empty groups reject in place, so the scan steps past them.
---@param rig table open editor rig
local function openFirstList(rig)
  rig.screen:updateFixed({ { type = "confirm" } })
  waitLevel(rig, "categories", 30)
  for _ = 1, 12 do
    rig.screen:updateFixed({ { type = "confirm" } })
    for _ = 1, 30 do
      rig.screen:updateFixed({})
      if editorLevel(rig) == "list" then
        return
      end
    end
    if editorLevel(rig) ~= "categories" then
      return
    end
    rig.screen:updateFixed({ { type = "navigate", direction = "down" } })
  end
  error("the browser never reaches a word list", 0)
end

-- Moves focus to CONFIRM from any composition focus without wrapping.
---@param rig table open editor rig
local function focusConfirmButton(rig)
  for _ = 1, 5 do
    rig.screen:updateFixed({ { type = "navigate", direction = "down" } })
  end
  rig.screen:updateFixed({ { type = "navigate", direction = "up" } })
end

-- The committed bundle carries every static token the renderer needs:
-- button labels on composition, category and initial labels plus tab
-- labels in the browser, word fragments in the list, prompt text over
-- the confirmation, and the expanded sentence for the zero-field
-- template. The two mode-0 journeys share one rig: composition draws,
-- then the browser journey covers list, categories, and prompt without
-- paying a second ROM compile and stage per version.
function T.committed_bundle_tokens_reach_draw_calls(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    do
      local rig = openScreen(scope, versionId, "dual", {
        mode = 0,
        words = { NULL_WORD, NULL_WORD },
        promptId = 0,
        alwaysConfirm = false,
        inputMode = "buttons",
      })
      waitReady(rig)
      settleEntry(rig)
      local status = rig.screen:status()
      local assets = assert(status.assets, versionId .. " commits its bundle before drawing")
      local text0 = assert(assets.text0, versionId .. " commits its list text owner")
      local text1 = assert(assets.text1, versionId .. " commits its sentence text owner")
      local text4 = assert(assets.text4, versionId .. " commits its button text owner")
      Assert.notNil(status.menu, versionId .. " commits its per-open menu slice")
      local statusCatalog = assert(status.catalog, versionId .. " commits its word catalog")
      Assert.notNil(statusCatalog.interface, versionId .. " commits its interface text")
      local counts = {}
      recordDraws(text0, counts, "text0")
      recordDraws(text1, counts, "text1")
      recordDraws(text4, counts, "text4")
      draw(scope, rig)
      Assert.isTrue((counts.text4 or 0) > 0, versionId .. " composition draws its button labels")
      openFirstList(rig)
      counts.text0, counts.text1, counts.text4 = nil, nil, nil
      draw(scope, rig)
      Assert.isTrue((counts.text0 or 0) > 0, versionId .. " the word list draws its word fragments")
      rig.screen:updateFixed({ { type = "cancel" } })
      waitLevel(rig, "categories", 30)
      counts.text0, counts.text1, counts.text4 = nil, nil, nil
      draw(scope, rig)
      Assert.isTrue((counts.text0 or 0) > 0, versionId .. " categories draw their labels")
      Assert.isTrue((counts.text4 or 0) > 0, versionId .. " the browser draws its tab labels")
      rig.screen:updateFixed({ { type = "cancel" } })
      waitLevel(rig, "composition", 30)
      focusConfirmButton(rig)
      rig.screen:updateFixed({ { type = "confirm" } })
      waitLevel(rig, "prompt", 20)
      counts.text0, counts.text1, counts.text4 = nil, nil, nil
      draw(scope, rig)
      Assert.isTrue((counts.text1 or 0) > 0, versionId .. " the prompt draws its prompt text")
      rig.screen:dispose()
      Assert.equal(rig.releases(), 1, versionId .. " the shared screen releases its lease exactly once")
      rig.closeBundles()
    end
    do
      local rig = openScreen(scope, versionId, "dual", {
        mode = 2,
        message = { bank = 4, number = 5, words = { NULL_WORD, NULL_WORD } },
        promptId = 0,
        alwaysConfirm = false,
        inputMode = "buttons",
      })
      waitReady(rig)
      settleEntry(rig)
      local assets = assert(rig.screen:status().assets, versionId .. " commits its bundle before drawing")
      local counts = {}
      recordDraws(assert(assets.text0), counts, "text0")
      recordDraws(assert(assets.text1), counts, "text1")
      recordDraws(assert(assets.text4), counts, "text4")
      draw(scope, rig)
      Assert.isTrue((counts.text1 or 0) > 0, versionId .. " the sentence strip draws its expanded template")
      rig.screen:dispose()
      Assert.equal(rig.releases(), 1, versionId .. " the sentence screen releases its lease exactly once")
      rig.closeBundles()
    end
  end
end

-- Counts non-black pixels inside one host rectangle of a drawn frame.
---@param imageData table
---@param width integer
---@param x0 integer
---@param y0 integer
---@param w integer
---@param h integer
---@return integer
local function regionPixels(imageData, width, x0, y0, w, h)
  local pixels = imageData:getString()
  local stride = width * 4
  local count = 0
  for y = y0, y0 + h - 1 do
    for x = x0, x0 + w - 1 do
      local base = y * stride + x * 4 + 1
      local red, green, blue = pixels:byte(base, base + 2)
      if math.abs(red) > 8 or math.abs(green) > 8 or math.abs(blue) > 8 then
        count = count + 1
      end
    end
  end
  return count
end

-- The initial editor frame is a source composition, not a backdrop plus
-- labels: the staged manifest carries the six native palette variants
-- with all five planes per variant and role-keyed sprite animations,
-- and every mode draws both panes with its sentence window fields and
-- the ordinary instruction reaching real draw calls.
function T.initial_frames_carry_native_backdrops_sentence_fields_and_instruction(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local _, presentation, closeBundles = compileBundles(versionId)
    local manifest = assert(presentation.manifest, versionId .. " the bundle carries its manifest")
    Assert.equal(manifest.schema, "hgss-easy-chat-ui-v3", versionId .. " the staged manifest carries the native schema")
    local variants = assert(manifest.variants, versionId .. " the staged manifest carries its six variants")
    Assert.equal(#variants, 6, versionId .. " the staged variants cover ordinary plus one per bank")
    for _, role in ipairs({
      "controlsBackdrop",
      "categoryPlane",
      "controlsSentence",
      "informationPage",
      "informationSentence",
    }) do
      local plane = variants[1].layers ~= nil and variants[1].layers[role] or nil
      Assert.notNil(plane, versionId .. " the ordinary variant carries its " .. role .. " plane")
    end
    local sequences = assert(manifest.sequences, versionId .. " the staged manifest carries its animations")
    Assert.notNil(sequences.wordSlotCursorActive, versionId .. " the animations expose the word-slot cursor by role")
    closeBundles()
    for _, mode in ipairs({ 0, 1, 2 }) do
      local request = mode == 2
          and {
            mode = 2,
            message = { bank = 0, number = 0, words = { NULL_WORD, NULL_WORD } },
            promptId = 0,
            alwaysConfirm = false,
            inputMode = "buttons",
          }
        or { mode = mode, words = { NULL_WORD, NULL_WORD }, promptId = 0, alwaysConfirm = false, inputMode = "buttons" }
      local rig = openScreen(scope, versionId, "dual", request)
      waitReady(rig)
      settleEntry(rig)
      local assets = assert(rig.screen:status().assets, versionId .. " mode " .. mode .. " commits its bundle")
      Assert.isTrue(
        type(assets.renderer) == "table" and type(assets.renderer.drawPair) == "function",
        versionId .. " mode " .. mode .. " commits its renderer port"
      )
      -- The sentence window sits on the controls pane (the lower native
      -- half): its reserved fields are filled, never the bare backdrop.
      local frame = draw(scope, rig)
      Assert.isTrue(
        regionPixels(frame, rig.width, 24, 192 + 8, 216, 32) >= 200,
        versionId .. " mode " .. mode .. " fills its sentence window fields"
      )
      local text1 = assert(assets.text1, versionId .. " mode " .. mode .. " commits its sentence text owner")
      local counts = {}
      recordDraws(text1, counts, "text1")
      draw(scope, rig)
      Assert.isTrue(
        (counts.text1 or 0) > 0,
        versionId .. " mode " .. mode .. " draws its ordinary instruction through the sentence owner"
      )
      rig.screen:dispose()
      rig.closeBundles()
    end
  end
end

-- The confirmation prompt hides the composition buttons while it answers
-- a complete draft: button-row labels stop while the tab plates persist,
-- the Yes/No choice reports a live selection that toggles, and declining
-- restores the button row. An incomplete draft instead raises the notice,
-- which keeps every persistent control and only swaps the message.
-- Counts pixels that differ between two frames inside one host
-- rectangle of a drawn frame. Defined before the prompt journey so the
-- notice assertion can compare its message region.
---@param a string first frame pixel bytes
---@param b string second frame pixel bytes
---@param width integer canvas width
---@param x0 integer
---@param y0 integer
---@param w integer
---@param h integer
---@return integer differing pixels
local function regionDiff(a, b, width, x0, y0, w, h)
  local stride = width * 4
  local count = 0
  for y = y0, y0 + h - 1 do
    for x = x0, x0 + w - 1 do
      local base = y * stride + x * 4 + 1
      local same = true
      for k = 0, 3 do
        if a:byte(base + k) ~= b:byte(base + k) then
          same = false
          break
        end
      end
      if not same then
        count = count + 1
      end
    end
  end
  return count
end

function T.prompt_hides_its_main_buttons_and_restores_them_on_decline(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", {
      mode = 0,
      words = { 42, NULL_WORD },
      promptId = 0,
      alwaysConfirm = true,
      inputMode = "buttons",
    })
    waitReady(rig)
    settleEntry(rig)
    local assets = assert(rig.screen:status().assets, versionId .. " commits its bundle before drawing")
    local text4 = assert(assets.text4, versionId .. " commits its button text owner")
    local draws = {}
    local original4 = text4.drawLineWithPalette
    text4.drawLineWithPalette = function(self, tokens, x, y, palette)
      if type(tokens) == "table" and #tokens > 0 then
        draws[#draws + 1] = { x = x, y = y }
      end
      return original4(self, tokens, x, y, palette)
    end
    draw(scope, rig)
    local function drawsAt(y)
      local found = 0
      for _, entry in ipairs(draws) do
        if entry.y == y then
          found = found + 1
        end
      end
      return found
    end
    Assert.isTrue(drawsAt(112) > 0, versionId .. " composition draws its CONFIRM label")
    Assert.isTrue(drawsAt(136) > 0, versionId .. " composition draws its CANCEL label")
    focusConfirmButton(rig)
    rig.screen:updateFixed({ { type = "confirm" } })
    waitLevel(rig, "prompt", 20)
    local prompt = assert(rig.screen:status().view.prompt, versionId .. " confirming reaches a prompt")
    Assert.equal(prompt.kind, "answer", versionId .. " the complete draft asks its Yes/No choice")
    Assert.equal(prompt.selected, "yes", versionId .. " the choice starts on YES")
    Assert.isTrue(
      prompt.status ~= nil and prompt.status.active == true,
      versionId .. " the choice reports a live prompt status"
    )
    for index = #draws, 1, -1 do
      draws[index] = nil
    end
    draw(scope, rig)
    Assert.equal(drawsAt(112), 0, versionId .. " the choice draws no CONFIRM label")
    Assert.equal(drawsAt(136), 0, versionId .. " the choice draws no CANCEL label")
    Assert.isTrue(#draws > 0, versionId .. " the tab plates persist under the choice")
    rig.screen:updateFixed({ { type = "navigate", direction = "down" } })
    local toggled = assert(rig.screen:status().view.prompt, versionId .. " the choice stays open")
    Assert.equal(toggled.selected, "no", versionId .. " the choice selection toggles")
    rig.screen:updateFixed({ { type = "cancel" } })
    waitLevel(rig, "composition", 30)
    for index = #draws, 1, -1 do
      draws[index] = nil
    end
    draw(scope, rig)
    Assert.isTrue(drawsAt(112) > 0, versionId .. " declining restores the CONFIRM label")
    text4.drawLineWithPalette = original4
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the prompt screen releases its lease exactly once")
    rig.closeBundles()
    -- The incomplete draft raises the inert notice, never a modal
    -- choice: tabs and buttons stay drawn and only the message swaps.
    local notice = openScreen(scope, versionId, "dual", {
      mode = 0,
      words = { NULL_WORD, NULL_WORD },
      promptId = 0,
      alwaysConfirm = true,
      inputMode = "buttons",
    })
    waitReady(notice)
    settleEntry(notice)
    -- The composition baseline message: the notice must replace these
    -- pixels, never paint under them. A double-drawn ordinary message
    -- would leave this region identical.
    local baseline = draw(scope, notice):getString()
    focusConfirmButton(notice)
    notice.screen:updateFixed({ { type = "confirm" } })
    waitLevel(notice, "prompt", 20)
    local incomplete = assert(notice.screen:status().view.prompt, versionId .. " the empty draft reaches a prompt")
    Assert.equal(incomplete.kind, "incomplete", versionId .. " the empty draft raises the notice")
    local noticeAssets = assert(notice.screen:status().assets, versionId .. " the notice commits its bundle")
    local noticeText4 = assert(noticeAssets.text4, versionId .. " the notice commits its button text owner")
    local noticeFinish, noticeCancel, noticeTabs = 0, 0, 0
    local noticeOriginal = noticeText4.drawLineWithPalette
    noticeText4.drawLineWithPalette = function(self, tokens, x, y, palette)
      if type(tokens) == "table" and #tokens > 0 then
        -- Composition button rows live in the CONFIRM/CANCEL boxes
        -- (x192..248/y112..152); tab labels live in the 72x32 tab plates.
        if x >= 192 and x < 256 and y == 112 then
          noticeFinish = noticeFinish + 1
        elseif x >= 192 and x < 256 and y == 136 then
          noticeCancel = noticeCancel + 1
        else
          noticeTabs = noticeTabs + 1
        end
      end
      return noticeOriginal(self, tokens, x, y, palette)
    end
    local noticeFrame = draw(scope, notice)
    Assert.isTrue(noticeTabs > 0, versionId .. " the notice keeps its persistent tab labels")
    Assert.isTrue(noticeFinish > 0, versionId .. " the notice keeps its Finish button row")
    Assert.isTrue(noticeCancel > 0, versionId .. " the notice keeps its Cancel button row")
    Assert.isTrue(
      regionDiff(baseline, noticeFrame:getString(), notice.width, 16, 192 + 168, 216, 16) > 0,
      versionId .. " the notice replaces the ordinary instruction instead of painting under it"
    )
    noticeText4.drawLineWithPalette = noticeOriginal
    notice.screen:dispose()
    notice.closeBundles()
  end
end


-- Browser commands keep their outgoing content visible through every
-- intermediate frame and gate their arrows by scrollability: opening a
-- word list still draws the outgoing category labels mid-transition,
-- choosing a word still draws the outgoing list words mid-transition,
-- and the settled list draws no up arrow at the first page and a down
-- arrow only when more pages exist. All of it flows through the real
-- ready renderer, never a swapped flat background.
function T.browser_commands_keep_outgoing_content_visible_and_gate_arrows_by_scrollability(scope, context)
  local Renderer = require("libs.hgss.src.ui.EasyChatRenderer")
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", {
      mode = 0,
      words = { NULL_WORD, NULL_WORD },
      promptId = 0,
      alwaysConfirm = false,
      inputMode = "buttons",
    })
    waitReady(rig)
    settleEntry(rig)
    local assets = assert(rig.screen:status().assets, versionId .. " commits its bundle before drawing")
    local text0 = assert(assets.text0, versionId .. " commits its word text owner")
    local counts = {}
    recordDraws(text0, counts, "text0")
    -- Reach the settled categories, then open the first nonempty group
    -- and draw mid-transition: the outgoing category labels stay drawn.
    rig.screen:updateFixed({ { type = "confirm" } })
    waitLevel(rig, "categories", 30)
    local opened = false
    for _ = 1, 12 do
      counts.text0 = nil
      rig.screen:updateFixed({ { type = "confirm" } })
      local frame = draw(scope, rig)
      Assert.isTrue(frame ~= nil, versionId .. " the mid-transition frame draws")
      if editorLevel(rig) == "transition" then
        opened = true
        Assert.isTrue(
          (counts.text0 or 0) > 0,
          versionId .. " opening a word list keeps its outgoing category content visible"
        )
        break
      end
      if editorLevel(rig) ~= "categories" then
        break
      end
      rig.screen:updateFixed({ { type = "navigate", direction = "down" } })
    end
    Assert.isTrue(opened, versionId .. " the browser reaches a word list transition")
    waitLevel(rig, "list", 30)
    -- The settled list gates its scroll arrows: no up arrow rests on
    -- the first page, and the down arrow shows only with more pages.
    local renderer = assert(rig.screen:status().assets.renderer, versionId .. " commits its renderer port")
    local roles = {}
    local originalSequence = Renderer._drawSequenceFrame
    renderer._drawSequenceFrame = function(self, graphics, role, tick, x, y)
      roles[#roles + 1] = { role = role, x = x, y = y }
      return originalSequence(self, graphics, role, tick, x, y)
    end
    draw(scope, rig)
    renderer._drawSequenceFrame = originalSequence
    local seenUp, seenDown = false, false
    for _, entry in ipairs(roles) do
      if entry.role == "listArrowUp" then
        seenUp = true
      elseif entry.role == "listArrowDown" then
        seenDown = true
      end
    end
    local status = rig.screen:status()
    local browser = assert(status.view.browser, versionId .. " the settled list names its browser")
    local offered = #(assert(status.menu, versionId .. " commits its menu").groups)[browser.group + 1].wordIds
    Assert.isFalse(seenUp, versionId .. " the first list page draws no up arrow")
    Assert.equal(seenDown, offered > 10, versionId .. " the down arrow follows page availability")
    -- Choosing a word still draws the outgoing list words
    -- mid-transition, then returns to composition.
    counts.text0 = nil
    rig.screen:updateFixed({ { type = "confirm" } })
    Assert.equal(editorLevel(rig), "transition", versionId .. " choosing a word runs its close command")
    draw(scope, rig)
    Assert.isTrue((counts.text0 or 0) > 0, versionId .. " choosing a word keeps its outgoing list content visible")
    waitLevel(rig, "composition", 60)
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the browser screen releases its lease exactly once")
    rig.closeBundles()
  end
end

-- The browser transfer moves the selected pair onto the information
-- pane through the real preparation path: the settled categories keep
-- the deactivated pair visible, the transferred SUB cursor paints at
-- its calculated anchor, and closing returns the MAIN cursor to the
-- same slot. Every staged token settles exactly once on disposal.
function T.browser_transfer_draws_the_sub_cursor_at_its_anchor(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", {
      mode = 1,
      words = { NULL_WORD, NULL_WORD },
      promptId = 0,
      alwaysConfirm = false,
      inputMode = "buttons",
    })
    -- Cold preparation resolves pending first, then commits: the rig
    -- proves the real demand/pool/commit protocol, not a ready fake.
    Assert.isTrue(rig.screen:status().preparing, versionId .. " the cold open starts pending")
    waitReady(rig)
    settleEntry(rig)
    rig.screen:updateFixed({ { type = "navigate", direction = "right" } })
    Assert.equal(rig.screen:status().view.slot, 2, versionId .. " the pair selects its second field")
    local baseline = draw(scope, rig):getString()
    rig.screen:updateFixed({ { type = "confirm" } })
    waitLevel(rig, "categories", 30)
    local settled = rig.screen:status()
    local sentence = assert(settled.view.panels, versionId .. " the browser projects its panels").sentence
    Assert.isTrue(sentence.cursorVisible, versionId .. " the settled browser keeps the selected pair visible")
    Assert.isFalse(sentence.cursorActive, versionId .. " the settled browser deactivates the selected pair")
    local cursor = assert(
      settled.view.sentenceLayout.slots ~= nil and settled.view.sentenceLayout.slots[2] ~= nil
        and settled.view.sentenceLayout.slots[2].cursor,
      versionId .. " the layout anchors its second slot"
    )
    -- The SUB counterpart rides the transferred plane offset onto the
    -- upper native half (the dual information pane): compare a tight
    -- box around its anchor, where only the cursor sprite can appear.
    local subY = cursor.y - sentence.subOffsetY
    local x0 = math.max(cursor.x - 8, 0)
    local y0 = math.max(math.min(subY - 8, 192 - 24), 0)
    local frame = draw(scope, rig):getString()
    Assert.isTrue(
      regionDiff(baseline, frame, rig.width, x0, y0, 24, 24) > 0,
      versionId .. " the browser transfer draws the SUB cursor at its anchor"
    )
    -- The sequence spy names the exact draw: the deactivated SUB
    -- cursor at the transferred anchor, distinct from the MAIN cursor
    -- riding its own scrolled offset.
    local Renderer = require("libs.hgss.src.ui.EasyChatRenderer")
    local renderer = assert(settled.assets, versionId .. " the settled screen commits its bundle").renderer
    assert(renderer ~= nil, "renderer asserted above")
    local roles = {}
    local originalSequence = Renderer._drawSequenceFrame
    renderer._drawSequenceFrame = function(self, graphics, role, tick, x, y)
      roles[#roles + 1] = { role = role, x = x, y = y }
      return originalSequence(self, graphics, role, tick, x, y)
    end
    draw(scope, rig)
    renderer._drawSequenceFrame = originalSequence
    local anchored = false
    for _, entry in ipairs(roles) do
      if entry.role == "wordSlotCursorInactive" and entry.x == cursor.x and entry.y == subY then
        anchored = true
      end
    end
    Assert.isTrue(anchored, versionId .. " the SUB cursor draws at its transferred anchor")
    rig.screen:updateFixed({ { type = "cancel" } })
    waitLevel(rig, "composition", 60)
    Assert.equal(
      rig.screen:status().view.slot,
      2,
      versionId .. " closing the browser returns to the selected slot"
    )
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the transfer screen releases its lease exactly once")
    local counts = rig.poolCounts()
    Assert.equal(
      counts.releases + counts.cancels,
      counts.requests,
      versionId .. " every staged token settles exactly once"
    )
    Assert.equal(counts.outstanding, 0, versionId .. " no staged token stays outstanding after close")
    Assert.equal(counts.live, 0, versionId .. " no staged borrow stays live after close")
    Assert.isTrue(counts.cancels >= 1, versionId .. " the prompt-only interests settle at commit")
    rig.closeBundles()
  end
end

-- The same preparation owner opens, settles, closes, and reopens: the staged
-- leaf coverage proves per-open token/borrow ownership (tickets consumed on
-- acquire, no outstanding or live leases after each close). This fake models
-- only the staged pool protocol, not the real queue, decoded cache admission,
-- or resident warm reuse; the warm check below is a leaf budget check (the
-- satisfied semantic demand settles without another demand block), not proof
-- of resident reuse or of a real-pool pending cancellation.
function T.warm_reopen_settles_without_new_demand_and_never_leaks(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", {
      mode = 0,
      words = { NULL_WORD, NULL_WORD },
      promptId = 0,
      alwaysConfirm = false,
      inputMode = "buttons",
    })
    waitReady(rig)
    settleEntry(rig)
    -- The first demand blocked once (cold) and the commit settled every
    -- temporary prompt interest: no token outstanding while settled.
    local cold = rig.poolCounts()
    Assert.equal(cold.outstanding, 0, versionId .. " the cold commit leaves no outstanding token")
    Assert.isTrue(cold.cancels >= 1, versionId .. " the cold commit settles its prompt-only interests")
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the cold close releases its lease exactly once")
    local closed = rig.poolCounts()
    Assert.equal(
      closed.releases + closed.cancels,
      closed.requests,
      versionId .. " the cold close settles every token exactly once"
    )
    Assert.equal(closed.live, 0, versionId .. " the cold close leaves no live borrow")
    -- Reopen through the same owner over the same staged bytes: the
    -- semantic demand is already satisfied, so the warm open settles
    -- without another demand block and releases balanced. The warm open
    -- must settle within two ticks: a multi-update warm delay would prove
    -- the demand was not actually warm.
    local demandBeforeWarm = rig.demandCalls()
    local realLease = rig.owner:acquire()
    local lease = {}
    function lease:prepare()
      return realLease:prepare()
    end
    function lease:release()
      return realLease:release()
    end
    rig.runtime._easyChatPreparation.acquire = function()
      return lease
    end
    local Composition = require("game.hgss.src.easychat.EasyChatComposition")
    local warm = Composition.open(rig.runtime, {
      mode = 0,
      words = { NULL_WORD, NULL_WORD },
      promptId = 0,
      alwaysConfirm = false,
      inputMode = "buttons",
    })
    local warmTicks = 0
    for _ = 1, READY_BUDGET do
      warmTicks = warmTicks + 1
      warm:updateFixed({})
      if not warm:status().preparing then
        break
      end
    end
    Assert.isFalse(warm:status().preparing, versionId .. " the warm reopen settles")
    Assert.isTrue(warmTicks <= 2, versionId .. " the warm reopen settles without another demand block")
    Assert.equal(rig.demandCalls(), demandBeforeWarm + 1, versionId .. " the warm open polls demand exactly once")
    Assert.notNil(warm:status().assets, versionId .. " the warm reopen commits its bundle")
    warm:dispose()
    local counts = rig.poolCounts()
    Assert.equal(
      counts.releases + counts.cancels,
      counts.requests,
      versionId .. " the warm close settles every token exactly once"
    )
    Assert.equal(counts.outstanding, 0, versionId .. " the warm close leaves no outstanding token")
    Assert.equal(counts.live, 0, versionId .. " the warm close leaves no live borrow")
    rig.closeBundles()
  end
end

-- The category plane fades as a unit through its projected alpha: the
-- mid-transition top strip differs from the settled categories strip by
-- far more than any cursor blink could move, the strip stays lit (never
-- a black intermediate), repeated draws without an update are identical,
-- and the settled list replaces the faded plane. The top strip holds
-- only tabs and the fading plane while the command hides every cursor,
-- so the strip diff is blink-free: a cursor sprite covers at most
-- 16x16 pixels, and the thresholds below exceed that by an order.
function T.category_plane_fade_composites_as_a_unit(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", {
      mode = 0,
      words = { NULL_WORD, NULL_WORD },
      promptId = 0,
      alwaysConfirm = false,
      inputMode = "buttons",
    })
    waitReady(rig)
    settleEntry(rig)
    rig.screen:updateFixed({ { type = "confirm" } })
    waitLevel(rig, "categories", 30)
    local settled = draw(scope, rig)
    local opened = false
    for _ = 1, 12 do
      rig.screen:updateFixed({ { type = "confirm" } })
      if editorLevel(rig) == "transition" then
        opened = true
        break
      end
      rig.screen:updateFixed({ { type = "navigate", direction = "down" } })
    end
    Assert.isTrue(opened, versionId .. " the browser reaches a word list transition")
    for _ = 1, 6 do
      rig.screen:updateFixed({})
    end
    local midFade = draw(scope, rig)
    -- The label band carries the fading plane content; the top strip
    -- holds only tab plates (identical either side of the fade), so the
    -- unit-composite assertion measures where the plane actually draws.
    local topDiff = regionDiff(settled:getString(), midFade:getString(), rig.width, 0, 192 + 48, 256, 96)
    Assert.isTrue(
      topDiff >= 1000,
      versionId .. " the fading plane moves the label band (" .. topDiff .. " pixels)"
    )
    Assert.isTrue(
      regionPixels(midFade, rig.width, 0, 192 + 48, 256, 96) >= 1000,
      versionId .. " the mid-transition band stays lit"
    )
    local repeated = draw(scope, rig)
    Assert.equal(
      repeated:getString(),
      midFade:getString(),
      versionId .. " repeated draws without an update are identical"
    )
    waitLevel(rig, "list", 30)
    local listed = draw(scope, rig)
    local listDiff = regionDiff(midFade:getString(), listed:getString(), rig.width, 0, 192, 256, 192)
    Assert.isTrue(
      listDiff >= 10000,
      versionId .. " the settled list replaces the faded plane (" .. listDiff .. " pixels)"
    )
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the fade screen releases its lease exactly once")
    rig.closeBundles()
  end
end

local suite = GraphicsSmoke.suite(T, { tags = { "easychat" } })
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = { "field-font:global", "field-ui:global" }
return suite
