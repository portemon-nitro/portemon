-- Native Safari area customizer presentation: the production screen
-- draws both unlock variants from the real overlay-108 art closure
-- on both native panes, distinct editor states (slot overview
-- versus second area page) draw distinctly, every display topology
-- renders, drawing allocates nothing, an idle pointer cancel stays
-- inert, a failed preparation candidate publishes no frame and
-- releases exactly once, and every per-open lease returns its pool
-- borrows. The bundle compiles from the real dump and stages through
-- the real writer into an isolated generation; only GPU images are
-- realized from staged bytes. No ROM text is asserted and no draw
-- call is attempted until the harness owns graphics.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local FieldInput = require("libs.hgss.src.field.FieldInput")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")
local GameVersion = require("romdump.src.source.GameVersion")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local PreparedArtifact = require("romdump.src.build.PreparedArtifact")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")
local RomImporter = require("romdump.src.source.RomImporter")
local RomSourcePath = require("tests.rom.support.RomSourcePath")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")

local T = {}

-- Loads a producer or screen module that does not exist yet at this
-- baseline. The failure names the missing behavior instead of
-- surfacing as a suite load error, so the red stays attributable.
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
    context:skip("the area customizer presentation needs a ready user-owned dump")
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

local function decoratedSet()
  local ages = {}
  for areaType = 0, 11 do
    ages[areaType] = 10 + areaType * 7
  end
  return {
    areas = {
      { areaType = 0, objects = { { id = 1, x = 10, y = 11, z = 12 }, { id = 3, x = 20, y = 21, z = 22 } } },
      { areaType = 7, objects = { { id = 5, x = 30, y = 31, z = 32 } } },
      { areaType = 1, objects = {} },
      { areaType = 5, objects = {} },
      { areaType = 3, objects = {} },
      { areaType = 6, objects = {} },
    },
    ages = ages,
  }
end

local OBJECT_DATA = {
  [1] = { objectType = 1 },
  [3] = { objectType = 0 },
  [5] = { objectType = 2 },
}

---@param cache table
---@param bundle table
local function stageBundle(cache, bundle)
  local artifact = PreparedArtifact.new({
    cacheFs = cache,
    generationId = "test-generation",
    epoch = 1,
    kind = "safari-area-customizer",
    key = "global",
    jobKey = "safari-area-customizer:global",
    stageName = "area-customizer-smoke",
  })
  local Writer = requireFeature(
    "romdump.src.digest.ui.SafariAreaCustomizerCacheWriter",
    "the area customizer has no cache writer yet: the staged generation cannot publish"
  )
  Writer.stage(artifact, bundle)
  artifact:finishSuccess({ marker = "area-customizer-smoke" })
  Assert.isTrue(ResidentArtifactFixture.materialize(artifact), "the customizer scope publishes its isolated generation")
end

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

---@param scope table
---@param cache table
---@param manifest table
---@return table<string, table> images
-- Compiling and staging the bundle from the dump on every screen open
-- dominated this suite's cost; the compiled bundle and staged cache are
-- immutable, so they build once per version and share. Decoded images
-- likewise persist suite-side (per-open pool handles stay fresh);
-- readers release in the suite afterAll.
local compiledShared = {}
local suiteImages = {}
local suiteOwned = {}
local noopRelease = function() end

local function realizeImages(_scope, cache, manifest)
  local paths = {}
  collectImagePaths(manifest, paths)
  Assert.isTrue(next(paths) ~= nil, "the customizer manifest references its images")
  local images = {}
  for path in pairs(paths) do
    local key = tostring(cache) .. "\0" .. path
    local image = suiteImages[key]
    if image == nil then
      local bytes = cache:read(path)
      Assert.notNil(bytes, "the staged scope carries image " .. path)
      local data = ImageDerivative.imageDataFromBytes(assert(bytes), path)
      image = love.graphics.newImage(data)
      suiteImages[key] = image
      suiteOwned[#suiteOwned + 1] = image
    end
    images[path] = image
  end
  return images
end

-- Opens one production customizer screen over the staged generation
-- with a recording per-open lease over a scripted pool double. Every
-- composed owner stays real except the GPU bundle the pool hands out
-- from staged bytes.
---@param scope table
---@param versionId string
---@param topologyName string
---@param objectsUnlocked boolean
---@param behavior table? { failPolls: boolean? }
---@return table rig
local function openScreen(scope, versionId, topologyName, objectsUnlocked, behavior)
  behavior = behavior or {}
  local Compiler = requireFeature(
    "romdump.src.digest.ui.SafariAreaCustomizerCompiler",
    versionId .. " has no safari area customizer producer yet: the presentation cannot compile"
  )
  local Composition = requireFeature(
    "game.hgss.src.safari.SafariAreaCustomizerComposition",
    versionId .. " has no safari area customizer factory yet: the presentation cannot open"
  )
  local Owner = requireFeature(
    "game.hgss.src.safari.SafariAreaCustomizerPresentationResources",
    versionId .. " has no safari area customizer preparation owner yet"
  )
  local Cache = requireFeature(
    "libs.assets.src.SafariAreaCustomizerCache",
    versionId .. " has no safari area customizer cache yet: the staged generation cannot load"
  )
  local shared = compiledShared[versionId]
  if shared == nil then
    local romFs, source = RomSourcePath.openReader(versionId)
    Assert.notNil(romFs, versionId .. " opens its source reader")
    local bundle, compileErr = Compiler.compile(romFs, versionId)
    Assert.notNil(bundle, versionId .. " compiles the customizer closure: " .. tostring(compileErr))
    local stagedCache = CacheFs.forVersion(versionId, FakeCache.new())
    stageBundle(stagedCache, assert(bundle))
    shared = {
      cache = stagedCache,
      close = function()
        romFs:close()
        if source ~= nil then
          source:release()
        end
      end,
    }
    compiledShared[versionId] = shared
  end
  local cache = shared.cache
  local manifest = Cache.loadManifest(cache)
  local images = realizeImages(scope, cache, assert(manifest))
  local fontCache = GeneratedCacheFixture.reader(versionId)
  local uiManifest = assert(fontCache:loadLua(FieldUiAssetCache.manifestPath()))

  local topology, width, height = makeTopology(topologyName)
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
    if behavior.failPolls then
      return "failed", "injected customizer image failure"
    end
    return "ready"
  end
  function pool:acquire(token)
    local path = assert(poolTokens[token], "the pool acquires its own request token")
    poolTokens[token] = nil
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
    requestSafariAreaCustomizer = function(_)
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
    cacheFs = fontCache,
    presentationDisplay = measurement(topology, width, height, topologyName),
    input = FieldInput.new(),
    audio = {
      play = function() end,
    },
    uiManifest = uiManifest,
    presentationOverrides = {},
    eventState = {
      isFlagSet = function()
        return false
      end,
    },
    bindSafariAreaCustomizerPreparation = function(_, acquire)
      assert(acquire ~= nil, "the preparation binding carries its acquisition")
      return 1
    end,
    unbindSafariAreaCustomizerPreparation = function() end,
    _safariAreaCustomizerPreparation = {
      id = 1,
      acquire = function()
        return lease
      end,
    },
  }
  local screen = Composition.open(runtime, {
    set = decoratedSet(),
    objectsUnlocked = objectsUnlocked,
    objectData = OBJECT_DATA,
    inputMode = "buttons",
  })
  return {
    screen = screen,
    images = images,
    width = width,
    height = height,
    releases = function()
      return releases
    end,
    poolLive = function()
      local live = 0
      for _ in pairs(poolLive) do
        live = live + 1
      end
      return live
    end,
    closeBundles = noopRelease,
  }
end

---@param rig table
---@return table view
local function viewOf(rig)
  return assert(rig.screen:status().view, "the customizer publishes its view")
end

---@param rig table
local function waitReady(rig)
  for _ = 1, 240 do
    local status = rig.screen:status()
    if status.preparing == false then
      return
    end
    rig.screen:updateFixed({})
  end
  error("the area customizer never becomes ready for input", 0)
end

---@param rig table
---@return table view
local function settle(rig)
  for _ = 1, 240 do
    local view = viewOf(rig)
    -- The entry fade runs six input-free steps before the slot stage
    -- accepts input, so settling pumps through it (an exit fade is
    -- not entry: exiting views settle immediately as before).
    local fadingIn = rig.screen:status().brightness ~= nil and view.exiting ~= true
    if
      view.animating == false
      and not (view.prompt ~= nil and view.prompt.pending == true)
      and view.menuLatchedIndex == nil
      and not fadingIn
    then
      return view
    end
    rig.screen:updateFixed({})
  end
  error("the customizer animations never settle", 0)
end

---@param rig table
---@param event table
---@return table view
local function send(rig, event)
  rig.screen:updateFixed({ event })
  return settle(rig)
end

-- Steps fixed ticks until the published view satisfies the
-- predicate, feeding no input: latched choices and animations
-- advance on their own clocks into the captured transition.
---@param rig table
---@param label string
---@param predicate fun(view: table): boolean
---@return table view
local function stepUntil(rig, label, predicate)
  for _ = 1, 240 do
    local view = viewOf(rig)
    if predicate(view) then
      return view
    end
    rig.screen:updateFixed({})
  end
  error("the customizer never reaches " .. label, 0)
end

-- One host pointer press on the dual-display rig: the interactive
-- MAIN pane is the lower canvas half, so a logical MAIN point
-- lands 192 host pixels below its logical y.
---@param rig table
---@param x integer logical MAIN x
---@param y integer logical MAIN y
---@param id string pointer identity
---@return table view
local function tapMain(rig, x, y, id)
  rig.screen:updateFixed({ { type = "pointer_down", pointerId = id, x = x, y = y + 192 } })
  rig.screen:updateFixed({ { type = "pointer_up", pointerId = id, x = x, y = y + 192 } })
  return viewOf(rig)
end

---@param scope table
---@param rig table
---@param canvas table
---@return table imageData
local function renderFrame(scope, rig, canvas)
  local status = rig.screen:status()
  local plan = assert(status.presentation, "the customizer status publishes its plan")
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

---@param imageData table
---@param width integer
---@return integer upper, integer lower
local function halfPixels(imageData, width)
  local pixels = imageData:getString()
  local upper, lower = 0, 0
  local stride = width * 4
  for y = 0, #pixels / stride - 1 do
    for x = 0, width - 1 do
      local base = y * stride + x * 4 + 1
      local red, green, blue = pixels:byte(base, base + 2)
      if math.abs(red) > 8 or math.abs(green) > 8 or math.abs(blue) > 8 then
        if y < 192 then
          upper = upper + 1
        else
          lower = lower + 1
        end
      end
    end
  end
  return upper, lower
end

---@param a string
---@param b string
---@return integer differing
local function diffPixels(a, b)
  local count = 0
  for index = 1, #a, 4 do
    if a:sub(index, index + 2) ~= b:sub(index, index + 2) then
      count = count + 1
    end
  end
  return count
end

-- Differing pixels inside one canvas rectangle: the witness that
-- a painted element appeared, moved, or (for opaque stationary
-- chrome) provably did not survive a transition.
---@param imageData table
---@param other table
---@param width integer canvas width
---@param x integer canvas x
---@param y integer canvas y
---@param w integer rectangle width
---@param h integer rectangle height
---@return integer differing
local function regionDiffPixels(imageData, other, width, x, y, w, h)
  local a, b = imageData:getString(), other:getString()
  local stride = width * 4
  local count = 0
  for row = y, y + h - 1 do
    local base = row * stride + x * 4 + 1
    for offset = 0, (w - 1) * 4, 4 do
      local index = base + offset
      if a:sub(index, index + 2) ~= b:sub(index, index + 2) then
        count = count + 1
      end
    end
  end
  return count
end

---@param fn fun()
---@return table<string, integer>
local function countAllocationsDuring(fn)
  local names = { "newImage", "newImageData", "newCanvas", "newQuad", "newMesh", "newShader" }
  local originals, counts = {}, {}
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

-- Both unlock variants draw real content on both native panes; the
-- locked variant hides its category counts. Disposal returns every
-- pool borrow and releases the per-open lease exactly once.
function T.both_unlock_variants_draw_both_panes(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    for _, unlocked in ipairs({ true, false }) do
      local rig = openScreen(scope, versionId, "dual", unlocked)
      waitReady(rig)
      settle(rig)
      local view = viewOf(rig)
      if unlocked then
        Assert.notNil(view.counts, versionId .. " the unlocked variant shows category counts")
      else
        Assert.isNil(view.counts, versionId .. " the locked variant hides category counts")
      end
      local frame = draw(scope, rig)
      local upper, lower = halfPixels(frame, rig.width)
      Assert.isTrue(upper >= 64, versionId .. " the customizer draws its upper pane")
      Assert.isTrue(lower >= 64, versionId .. " the customizer draws its lower pane")
      rig.screen:dispose()
      Assert.equal(rig.releases(), 1, versionId .. " the screen releases its lease exactly once")
      Assert.equal(rig.poolLive(), 0, versionId .. " disposal returns every pool borrow")
      rig.closeBundles()
    end
  end
end

-- The slot overview and the second area page are distinct drawn
-- states; drawing them allocates no graphics resources, and an idle
-- pointer cancel changes nothing. The same journey paints the cold
-- native slot menu (frame, labels, latched row, dead border and
-- separator taps), catches the outgoing and return scroll frames
-- after each modal is destroyed, and witnesses both cursor roles
-- in the picker and the move source marker.
function T.editor_states_draw_distinctly_without_allocating(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", true)
    waitReady(rig)
    settle(rig)
    local slotsFrame = draw(scope, rig)
    local canvas = scope:own(love.graphics.newCanvas(rig.width, rig.height))
    local counts = countAllocationsDuring(function()
      renderFrame(scope, rig, canvas)
    end)
    for name, count in pairs(counts) do
      Assert.equal(count, 0, versionId .. " drawing never calls love.graphics." .. name)
    end
    local beforeStage = viewOf(rig).stage
    rig.screen:cancelPointerCapture()
    rig.screen:updateFixed({})
    Assert.equal(viewOf(rig).stage, beforeStage, versionId .. " an idle cancel never activates")

    send(rig, { type = "confirm" })
    Assert.equal(viewOf(rig).stage, "slotMenu", versionId .. " confirming a slot opens its menu")

    -- The cold first paint of the native list menu, counted around
    -- that first draw rather than a warmed frame: the prepared
    -- tile strip builds at admission and the finite Font4 label
    -- glyph sets materialize through their font owner there, so
    -- painting the open list acquires no graphics resource, and
    -- the frame the shared renderer paints is really on screen.
    local assets = assert(rig.screen:status().assets, versionId .. " the ready bundle commits")
    local menuWidthTiles = assert(assets.menuWidthTiles, versionId .. " the bundle carries the measured menu width")
    local menuWidthPx = (menuWidthTiles + 2) * 8
    local menuFrame = nil
    local coldCounts = countAllocationsDuring(function()
      menuFrame = renderFrame(scope, rig, canvas)
    end)
    for name, count in pairs(coldCounts) do
      Assert.equal(count, 0, versionId .. " the cold slot-menu paint never calls love.graphics." .. name)
    end
    local menuFrameData = assert(menuFrame, versionId .. " the cold slot-menu paint publishes a frame")
    Assert.isTrue(
      regionDiffPixels(menuFrameData, slotsFrame, rig.width, 96, 192 + 16, menuWidthPx, 80) >= 200,
      versionId .. " the slot menu paints its native frame and labels over the slot"
    )

    -- Touch samples the painted plan: the frame border and the
    -- separator between rows are dead, the inner row latches.
    local afterBorder = tapMain(rig, 100, 20, versionId .. ":menu-border")
    Assert.equal(afterBorder.stage, "slotMenu", versionId .. " the menu stays open")
    Assert.isNil(afterBorder.menuLatchedIndex, versionId .. " a frame-border tap activates nothing")
    local afterSeparator = tapMain(rig, 108, 44, versionId .. ":menu-separator")
    Assert.isNil(afterSeparator.menuLatchedIndex, versionId .. " a separator tap activates nothing")
    local rowCenterX = 96 + 8 + math.floor(menuWidthTiles * 8 / 2)
    local latchedView = tapMain(rig, rowCenterX, 32, versionId .. ":menu-row")
    Assert.equal(latchedView.menuLatchedIndex, 0, versionId .. " an inner-row tap latches the replace row")
    local latchedFrame = draw(scope, rig)
    Assert.isTrue(
      regionDiffPixels(latchedFrame, menuFrameData, rig.width, 96 + 8, 192 + 24, menuWidthTiles * 8, 16) >= 100,
      versionId .. " the latched row blinks on its selected palette"
    )

    -- The latch elapses into the outgoing scroll: the list menu is
    -- destroyed at that boundary, so its opaque top border cannot
    -- ride stationary over the first or middle scroll frames (a
    -- surviving menu would leave the strip pixel-identical).
    local scrollView = stepUntil(rig, "the outgoing page scroll", function(candidate)
      return candidate.animating == true and candidate.animKind == "pageScroll"
    end)
    Assert.equal(scrollView.animTarget, "selectArea", versionId .. " the scroll lands on the area picker")
    local firstScrollFrame = draw(scope, rig)
    for _ = 1, 3 do
      rig.screen:updateFixed({})
    end
    local midScrollFrame = draw(scope, rig)
    for _, frame in ipairs({ firstScrollFrame, midScrollFrame }) do
      Assert.isTrue(
        regionDiffPixels(frame, menuFrameData, rig.width, 96, 192 + 16, menuWidthPx, 8) >= 40,
        versionId .. " the destroyed list menu never rides the outgoing scroll"
      )
    end
    settle(rig)
    Assert.equal(viewOf(rig).stage, "selectArea", versionId .. " the scroll lands on the area stage")
    -- The scroll arrived under touch modality, which rests the
    -- cursors hidden; a button excursion out and back restores
    -- button modality on the first cell for the cursor witness.
    send(rig, { type = "navigate", direction = "right" })
    send(rig, { type = "navigate", direction = "left" })
    Assert.equal(viewOf(rig).cursorPos, 0, versionId .. " the excursion returns to the first cell")
    local areasFrame0 = draw(scope, rig)
    Assert.isTrue(
      regionDiffPixels(areasFrame0, menuFrameData, rig.width, 96, 192 + 16, menuWidthPx, 80) >= 200,
      versionId .. " the settled picker carries no list menu"
    )

    -- Cursor roles in the picker: the MAIN candidate cursor moves
    -- cell to cell while the SUB selected-slot marker stays pinned
    -- to its slot. Both frames align to one cursor-animation phase
    -- so only the roles themselves differ.
    local cursorClip = assert(assets.manifest.cursors[1], versionId .. " cursor sequences publish")
    local cursorTotal = cursorClip.totalTicks
    if type(cursorTotal) ~= "number" or cursorTotal <= 0 then
      cursorTotal = 0
      for _, frame in ipairs(cursorClip.frames) do
        cursorTotal = cursorTotal + (frame.ticks or 1)
      end
    end
    local cursorPhase = viewOf(rig).tickCount % cursorTotal
    send(rig, { type = "navigate", direction = "right" })
    for _ = 1, cursorTotal do
      if viewOf(rig).tickCount % cursorTotal == cursorPhase then
        break
      end
      rig.screen:updateFixed({})
    end
    local areasFrame1 = draw(scope, rig)
    Assert.isTrue(
      regionDiffPixels(areasFrame1, areasFrame0, rig.width, 16, 192 + 24, 64, 64) >= 24,
      versionId .. " the candidate cursor leaves the first area cell"
    )
    Assert.isTrue(
      regionDiffPixels(areasFrame1, areasFrame0, rig.width, 96, 192 + 24, 64, 64) >= 24,
      versionId .. " the candidate cursor arrives at the second area cell"
    )
    Assert.equal(
      regionDiffPixels(areasFrame1, areasFrame0, rig.width, 24, 24, 64, 64),
      0,
      versionId .. " the selected-slot marker stays pinned on the upper pane"
    )

    -- Confirming a different type opens the prompt; accepting it
    -- clears the prompt, its strip, and its text before the return
    -- scroll starts, so none of that opaque chrome rides the
    -- first or middle return frames.
    rig.screen:updateFixed({ { type = "confirm" } })
    Assert.equal(viewOf(rig).stage, "confirmArea", versionId .. " choosing a new type opens the confirmation")
    Assert.notNil(viewOf(rig).prompt, versionId .. " the confirmation prompt is live")
    local confirmFrame = draw(scope, rig)
    rig.screen:updateFixed({ { type = "confirm" } })
    Assert.isTrue(
      viewOf(rig).prompt ~= nil and viewOf(rig).prompt.pending == true,
      versionId .. " the confirming press latches through its blink"
    )
    local returnView = stepUntil(rig, "the return scroll after yes", function(candidate)
      return candidate.animating == true and candidate.animKind == "pageScroll"
    end)
    Assert.isNil(returnView.prompt, versionId .. " accepting disposes the prompt before the return scroll")
    local firstReturnFrame = draw(scope, rig)
    for _ = 1, 3 do
      rig.screen:updateFixed({})
    end
    local midReturnFrame = draw(scope, rig)
    for _, frame in ipairs({ firstReturnFrame, midReturnFrame }) do
      Assert.isTrue(
        regionDiffPixels(frame, confirmFrame, rig.width, 208, 192 + 128, 48, 64) >= 100,
        versionId .. " no prompt buttons survive into the return scroll"
      )
      Assert.isTrue(
        regionDiffPixels(frame, confirmFrame, rig.width, 0, 192 + 152, 192, 16) >= 100,
        versionId .. " no confirmation strip or text survives into the return scroll"
      )
    end
    settle(rig)
    Assert.equal(viewOf(rig).areas[1].areaType, 1, versionId .. " the accepted replacement lands on the slot")
    local slotsFrame2 = draw(scope, rig)
    Assert.isTrue(
      regionDiffPixels(slotsFrame2, confirmFrame, rig.width, 0, 192 + 152, 192, 16) >= 100,
      versionId .. " the settled slots carry no confirmation chrome"
    )

    -- Move mode: the MAIN source marker remains on the original
    -- slot while the destination cursor leaves it, same row first
    -- and then across rows. The reference frame has the same slot
    -- picture with no marker at all, so any difference in the cell
    -- is the marker itself.
    send(rig, { type = "navigate", direction = "right" })
    send(rig, { type = "navigate", direction = "right" })
    Assert.equal(viewOf(rig).selectedSlot, 2, versionId .. " the third slot takes the cursor")
    send(rig, { type = "confirm" })
    Assert.equal(viewOf(rig).stage, "slotMenu", versionId .. " confirming the slot opens its menu again")
    send(rig, { type = "navigate", direction = "down" })
    send(rig, { type = "confirm" })
    Assert.equal(viewOf(rig).stage, "moveArea", versionId .. " the move row opens move mode")
    Assert.equal(viewOf(rig).cursorPos, 2, versionId .. " move mode starts on the source slot")
    send(rig, { type = "navigate", direction = "right" })
    Assert.equal(viewOf(rig).cursorPos, 0, versionId .. " the destination wraps within the source row")
    local moveAwayFrame = draw(scope, rig)
    Assert.isTrue(
      regionDiffPixels(moveAwayFrame, slotsFrame2, rig.width, 168, 192 + 24, 64, 64) >= 24,
      versionId .. " the source marker remains on its slot within the row"
    )
    send(rig, { type = "navigate", direction = "down" })
    Assert.equal(viewOf(rig).cursorPos, 3, versionId .. " the destination crosses to the other row")
    local moveDownFrame = draw(scope, rig)
    Assert.isTrue(
      regionDiffPixels(moveDownFrame, slotsFrame2, rig.width, 168, 192 + 24, 64, 64) >= 24,
      versionId .. " the source marker remains on its slot across rows"
    )
    send(rig, { type = "confirm" })
    Assert.equal(viewOf(rig).stage, "selectSlot", versionId .. " the completed swap returns to the slots")
    Assert.equal(viewOf(rig).selectedSlot, 3, versionId .. " the selection follows the swap destination")

    send(rig, { type = "confirm" })
    Assert.equal(viewOf(rig).stage, "slotMenu", versionId .. " confirming a slot opens its menu")
    send(rig, { type = "confirm" })
    Assert.equal(viewOf(rig).stage, "selectArea", versionId .. " the replace row opens the area stage")
    for _ = 1, 7 do
      send(rig, { type = "navigate", direction = "right" })
    end
    local view = viewOf(rig)
    Assert.equal(view.page, 1, versionId .. " the cursor wraps onto the second page")
    local areasFrame = draw(scope, rig)
    Assert.isTrue(
      diffPixels(slotsFrame:getString(), areasFrame:getString()) >= 1000,
      versionId .. " the second area page draws distinctly from the slot overview"
    )
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the states screen releases its lease exactly once")
    Assert.equal(rig.poolLive(), 0, versionId .. " disposal returns every pool borrow")
    rig.closeBundles()
  end
end

-- Wide, tall, and native-like topologies all render the one semantic
-- screen: the published plan is the only geometry, resized rather
-- than redrawn per display class.
function T.all_display_topologies_render(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    for _, topologyName in ipairs({ "wide", "tall", "native" }) do
      local rig = openScreen(scope, versionId, topologyName, true)
      waitReady(rig)
      settle(rig)
      local frame = draw(scope, rig)
      Assert.isTrue(
        visiblePixels(frame) >= 64,
        versionId .. " the " .. topologyName .. " topology draws the customizer"
      )
      rig.screen:dispose()
      Assert.equal(rig.releases(), 1, versionId .. " the " .. topologyName .. " screen releases exactly once")
      rig.closeBundles()
    end
  end
end

-- A failed image candidate never publishes a frame: the screen
-- reports the preparation failure, the live pool holds no borrow,
-- and disposal still releases the lease exactly once.
function T.failed_preparation_publishes_nothing_and_releases_once(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", true, { failPolls = true })
    local failed = false
    for _ = 1, 120 do
      rig.screen:updateFixed({})
      if rig.screen:status().preparationError ~= nil then
        failed = true
        break
      end
    end
    Assert.isTrue(failed, versionId .. " the failed candidate surfaces as a preparation error")
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the failed screen releases its lease exactly once")
    Assert.equal(rig.poolLive(), 0, versionId .. " the failed candidate holds no pool borrow")
    rig.closeBundles()
  end
end

-- Input edges are fresh-only, diagonal axes both land in the slot
-- and move stages, modality flips only on stepped batches, and
-- both fades run the native six steps: held repeats never move the
-- cursor, a tap during a page scroll changes neither cursor nor
-- modality, and the exit fade dwells six ticks before publishing.
function T.input_edges_and_fades_follow_the_native_timing(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", true)
    waitReady(rig)
    local faded = {}
    for tick = 1, 8 do
      -- Input during the entry fade is never evaluated: a cancel on
      -- the second fade step leaves the editor untouched.
      rig.screen:updateFixed(tick == 2 and { { type = "cancel" } } or {})
      faded[#faded + 1] = rig.screen:status().brightness
    end
    Assert.isFalse(viewOf(rig).exiting, versionId .. " a cancel during the entry fade does not exit")
    Assert.equal(viewOf(rig).stage, "selectSlot", versionId .. " the entry fade lands on the slot stage")
    Assert.isTrue(type(faded[5]) == "number" and faded[5] > 0, versionId .. " the sixth entry-fade step still shows")
    Assert.equal(faded[6], 0, versionId .. " the entry fade lands on the sixth step")
    Assert.isNil(faded[7], versionId .. " the entry fade is done after six steps")
    settle(rig)

    rig.screen:updateFixed({ { type = "navigate", direction = "right" }, { type = "navigate", direction = "down" } })
    Assert.equal(viewOf(rig).selectedSlot, 4, versionId .. " a diagonal edge moves both axes")
    settle(rig)
    send(rig, { type = "navigate", direction = "right" })
    Assert.equal(viewOf(rig).selectedSlot, 5, versionId .. " a fresh edge moves the cursor")
    for _ = 1, 3 do
      rig.screen:updateFixed({ { type = "navigate", direction = "right", ["repeat"] = true } })
    end
    Assert.equal(viewOf(rig).selectedSlot, 5, versionId .. " held repeats never move the cursor")

    send(rig, { type = "confirm" })
    rig.screen:updateFixed({ { type = "confirm" } })
    stepUntil(rig, "page scroll", function(view)
      return view.animating == true and view.animKind == "pageScroll"
    end)
    tapMain(rig, 56, 56, "scroll-tap-" .. versionId)
    local landed = settle(rig)
    Assert.equal(landed.stage, "selectArea", versionId .. " the scroll lands on the area picker")
    Assert.equal(landed.inputMode, "buttons", versionId .. " a tap during the scroll flips no modality")
    send(rig, { type = "cancel" })
    Assert.equal(viewOf(rig).stage, "selectSlot", versionId .. " cancel returns to the slots")
    -- The slot-menu latch likewise never evaluates the modality
    -- switch: a tap inside the blink keeps the saved button mode.
    send(rig, { type = "confirm" })
    Assert.equal(viewOf(rig).stage, "slotMenu", versionId .. " confirming the slot opens its menu")
    rig.screen:updateFixed({ { type = "confirm" } })
    Assert.isTrue(viewOf(rig).menuLatchedIndex ~= nil, versionId .. " the menu choice latches")
    tapMain(rig, 56, 56, "latch-tap-" .. versionId)
    Assert.equal(viewOf(rig).inputMode, "buttons", versionId .. " a tap during the menu latch flips no modality")
    settle(rig)
    send(rig, { type = "cancel" })
    Assert.equal(viewOf(rig).stage, "selectSlot", versionId .. " cancel returns to the slots after the menu")

    rig.screen:updateFixed({ { type = "cancel" } })
    Assert.isTrue(viewOf(rig).exiting, versionId .. " the exit latches")
    Assert.isNil(rig.screen:takeResult(), versionId .. " the result waits for the exit fade")
    local exitBright = rig.screen:status().brightness
    Assert.isTrue(
      type(exitBright) == "number" and exitBright > 0 and exitBright < 16,
      versionId .. " the exit fade is running"
    )
    for _ = 1, 4 do
      rig.screen:updateFixed({})
    end
    Assert.isNil(rig.screen:takeResult(), versionId .. " the result still waits mid-fade")
    for _ = 1, 3 do
      rig.screen:updateFixed({})
    end
    Assert.notNil(rig.screen:takeResult(), versionId .. " the result publishes after the six-step fade")
    rig.screen:dispose()
    rig.closeBundles()
  end
end

local suite = GraphicsSmoke.suite(T, { tags = { "safari" } })
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = { "field-font:global", "field-ui:global" }
suite.afterAll = function()
  for _, shared in pairs(compiledShared) do
    shared.close()
  end
  compiledShared = {}
  for index = #suiteOwned, 1, -1 do
    pcall(suiteOwned[index].release, suiteOwned[index])
  end
  suiteOwned = {}
  suiteImages = {}
end
return suite
