-- Native catch comparison presentation: the production screen draws
-- both modes from the real overlay art closure on both native panes,
-- the prompt answers touch through the published plan, drawing
-- allocates nothing, and every per-open lease returns its pool
-- borrows. The bundle compiles from the real dump and stages through
-- the real writer into an isolated generation; only GPU images are
-- realized from staged bytes. No ROM text is asserted and no draw
-- call is attempted until the harness owns graphics.

local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FakeCache = require("tests.support.FakeCache")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local FieldWindowRenderer = require("libs.hgss.src.ui.FieldWindowRenderer")
local GameVersion = require("romdump.src.source.GameVersion")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local ItemCache = require("libs.assets.src.ItemCache")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local MonCache = require("libs.assets.src.MonCache")
local MonCatalog = require("libs.mons.src.MonCatalog")
local MonIconAssetProvider = require("libs.hgss.src.presentation.MonIconAssetProvider")
local MonStats = require("libs.mons.src.gen4.MonStats")
local Personality = require("libs.mons.src.gen4.Personality")
local PreparedArtifact = require("romdump.src.build.PreparedArtifact")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local PreparedMonIcons = require("tests.support.PreparedMonIcons")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")
local RomImporter = require("romdump.src.source.RomImporter")
local RomSourcePath = require("tests.rom.support.RomSourcePath")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local SourceTick = require("libs.hgss.src.field.SourceTick")
local FieldUiAssetCache = require("libs.assets.src.field.FieldUiAssetCache")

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
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  if #versions == 0 then
    context:skip("the comparison presentation needs a ready user-owned dump")
  end
  return versions
end

---@param signature string
---@return table measurement, integer width, integer height
local function dualMeasurement(signature)
  local topology = ScreenTopology.dualDisplay(
    { id = "world", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
    { id = "aux", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
  )
  return { width = 512, height = 384, topology = topology, pixelRatio = 1, signature = signature }, 512, 384
end

---@param signature string
---@return table measurement, integer width, integer height
local function wideMeasurement(signature)
  local topology = ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 1000, height = 600 },
    touch = true,
    role = "world",
  })
  return { width = 1000, height = 600, topology = topology, pixelRatio = 1, signature = signature }, 1000, 600
end

---@param cache table
---@param bundle table
---@param versionId string
local function stageBundle(cache, bundle, versionId)
  local artifact = PreparedArtifact.new({
    cacheFs = cache,
    generationId = "test-generation",
    epoch = 1,
    kind = "bug-contest-swap",
    key = "global",
    jobKey = "bug-contest-swap:global",
    stageName = "comparison-smoke",
  })
  local Writer = requireFeature(
    "romdump.src.digest.ui.BugContestSwapCacheWriter",
    versionId .. " has no catch comparison cache writer yet: the staged generation cannot publish"
  )
  local stage = Writer.stagePresentation or Writer.stage
  Assert.isTrue(type(stage) == "function", versionId .. " cache writer exposes its staging entry point")
  assert(type(stage) == "function", "stage entry asserted above")
  stage(artifact, bundle)
  artifact:finishSuccess({ marker = "comparison-smoke" })
  Assert.isTrue(ResidentArtifactFixture.materialize(artifact), "the comparison scope publishes its isolated generation")
end

---@param node table
---@param out table<string, boolean>
local function collectImagePaths(node, out)
  if type(node) ~= "table" then
    return
  end
  if type(node.path) == "string" and node.path:sub(1, 7) == "assets/" then
    out[node.path] = true
    return
  end
  for key, value in pairs(node) do
    if key ~= "path" and type(value) == "table" then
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
  Assert.isTrue(next(paths) ~= nil, "the comparison manifest references its images")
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

-- The pure display derivation over the real prepared catalog.
---@param monCatalog table
---@return fun(mon: table): table
local function deriveMonFor(monCatalog)
  return function(mon)
    local derived = MonStats.derive(mon, monCatalog)
    local species = monCatalog:species(mon.species)
    return {
      species = mon.species,
      speciesName = species.name,
      name = species.name,
      form = mon.form,
      level = derived.level,
      maxHp = derived.maxHp,
      currentHp = mon.condition.currentHp,
      hp = mon.condition.currentHp,
      gender = Personality.gender(species.genderRatio, mon.personality),
      iconKey = monCatalog:iconSelection(mon),
    }
  end
end

---@param factory table
---@param species string
---@param gender string
---@param hpFraction number
---@return table mon
local function makeMon(factory, species, gender, hpFraction)
  local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 9 }))
  if gender ~= "genderless" then
    local low = mon.personality % 256
    local wantFemale = gender == "female"
    if (low < 31) ~= wantFemale then
      mon.personality = mon.personality - low + (wantFemale and 10 or 200)
    end
  end
  local maxHp = MonStats.derive(mon, CatalogFixture.makeCatalog()).maxHp
  if hpFraction < 1 then
    mon.condition.currentHp = math.max(1, math.floor(maxHp * hpFraction))
  end
  return mon
end

-- Opens one production comparison screen over the staged generation
-- with a recording per-open lease over a scripted pool handing out
-- real staged images. Every composed owner stays real except the GPU
-- bundle the pool hands out from staged bytes.
---@param scope table
---@param versionId string
---@param request table
---@param behavior table? { failPolls: boolean? }
---@return table rig
local function openScreen(scope, versionId, request, behavior)
  behavior = behavior or {}
  local Compiler = requireFeature(
    "romdump.src.digest.ui.BugContestSwapCompiler",
    versionId .. " has no catch comparison producer yet: the presentation cannot compile"
  )
  local compile = Compiler.compilePresentation or Compiler.compile
  Assert.isTrue(type(compile) == "function", versionId .. " presentation compiler exposes its compile entry point")
  assert(type(compile) == "function", "compile entry asserted above")
  local Owner = requireFeature(
    "game.hgss.src.bugcontest.BugContestSwapPresentationResources",
    versionId .. " has no catch comparison preparation owner yet"
  )
  local Cache = requireFeature(
    "libs.assets.src.BugContestSwapCache",
    versionId .. " has no catch comparison cache yet: the staged generation cannot load"
  )
  local Screen = requireFeature(
    "game.hgss.src.bugcontest.BugContestSwapScreenState",
    versionId .. " has no catch comparison screen yet: the presentation cannot open"
  )
  local shared = compiledShared[versionId]
  if shared == nil then
    local romFs, source = RomSourcePath.openReader(versionId)
    Assert.notNil(romFs, versionId .. " opens its source reader")
    local bundle, compileErr = compile(romFs, versionId)
    Assert.notNil(bundle, versionId .. " compiles the comparison closure: " .. tostring(compileErr))
    local stagedCache = CacheFs.forVersion(versionId, FakeCache.new())
    stageBundle(stagedCache, assert(bundle), versionId)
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

  local text0 = FieldTextRenderer.new({ cacheFs = fontCache, fontId = 0 })
  local text1 = FieldTextRenderer.new({ cacheFs = fontCache, fontId = 1 })
  local window = FieldWindowRenderer.new({ cacheFs = fontCache, manifest = uiManifest })
  scope:own(text0)
  scope:own(text1)
  scope:own(window)

  local monCatalog = MonCatalog.new(MonCache.loadCatalog(fontCache), ItemCatalog.new(ItemCache.loadCatalog(fontCache)))
  local iconPool = PreparedMonIcons.scopedImagePool(scope, fontCache)
  local iconProvider = scope:own(MonIconAssetProvider.new(fontCache, {
    imagePool = iconPool,
    derivedAssets = {
      requestIconPage = function()
        return true
      end,
    },
    graphics = love.graphics,
  }))
  local deriveMon = deriveMonFor(monCatalog)
  local iconKeys = {}
  for _, mon in ipairs({ request.previous, request.new }) do
    if mon ~= nil then
      iconKeys[#iconKeys + 1] = deriveMon(mon).iconKey
    end
  end
  local iconsReady, iconsFailure
  local deadline = os.clock() + 120
  while true do
    iconsReady, iconsFailure = iconProvider:prepareKeys(iconKeys)
    if iconsReady or iconsFailure ~= nil then
      break
    end
    Assert.isTrue(os.clock() < deadline, "demanded icon pages prepare without stalling")
    if love.timer ~= nil and love.timer.sleep ~= nil then
      love.timer.sleep(0.005)
    end
  end
  Assert.isTrue(iconsReady, "demanded icon pages prepare: " .. tostring(iconsFailure))

  local poolTokens, nextToken = {}, 0
  local poolLive = {}
  local pool = {}
  function pool:request(path)
    nextToken = nextToken + 1
    poolTokens[nextToken] = path
    return nextToken
  end
  function pool:poll(token)
    assert(poolTokens[token] ~= nil, "the pool resolves its own request token")
    if behavior.failPolls then
      return "failed", "injected comparison image failure"
    end
    return "ready"
  end
  function pool:acquire(token)
    local path = assert(poolTokens[token], "the pool acquires its own request token")
    poolTokens[token] = nil
    local image = images[path]
    if image == nil then
      local bytes = fontCache:read(path)
      assert(bytes, "the prepared shared scope carries image " .. path)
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
    handle._released = true
    poolLive[handle] = nil
    return true
  end
  function pool:cancel(token)
    assert(poolTokens[token] ~= nil, "the pool cancels its own outstanding token")
    poolTokens[token] = nil
    return true
  end

  local cues = {}
  local function recordCue(sequence)
    cues[#cues + 1] = tostring(sequence)
  end
  local owner = Owner.new({
    cacheFs = cache,
    graphics = love.graphics,
    imagePool = pool,
    derivedAssets = {
      requestBugContestSwap = function()
        return true
      end,
      requestIconPage = function()
        return true
      end,
    },
    uiManifest = uiManifest,
    text0 = text0,
    text1 = text1,
    window = window,
    audio = {
      play = function(_, sequence)
        recordCue(sequence)
      end,
    },
    effect = recordCue,
    monIconProvider = iconProvider,
  })
  local releases = 0
  local realLease = owner:acquire(request)
  local lease = {}
  function lease:prepare(...)
    return realLease:prepare(...)
  end
  function lease:release()
    releases = releases + 1
    return realLease:release()
  end

  local measurement, width, height = dualMeasurement("comparison-dual")
  local rig = {
    width = width,
    height = height,
    cues = cues,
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
    setMeasurement = function(self, nextMeasurement, nextWidth, nextHeight)
      measurement = nextMeasurement
      self.width, self.height = nextWidth, nextHeight
    end,
  }
  rig.screen = Screen.new({
    request = request,
    lease = lease,
    monCatalog = monCatalog,
    deriveMon = deriveMon,
    measureDisplay = function()
      return measurement
    end,
    text = text1,
    text0 = text0,
    text1 = text1,
    windows = window,
    window = window,
    audio = {
      play = function(_, sequence)
        recordCue(sequence)
      end,
    },
    effect = recordCue,
    monIconProvider = iconProvider,
    options = {
      textFrame = 3,
      textSpeed = "mid",
      battleStyle = "shift",
      battleScene = true,
      soundMode = "stereo",
      battleSpeed = 1,
    },
    uiManifest = uiManifest,
  })
  rig.images = images
  rig.cache = cache
  rig.manifest = manifest
  return rig
end

---@param rig table
---@return table status
local function statusOf(rig)
  local status = rig.screen:status()
  if type(status) == "string" then
    return { phase = status }
  end
  assert(type(status) == "table", "the screen publishes its status")
  return status
end

---@param rig table
---@return string phase
local function phaseOf(rig)
  local status = statusOf(rig)
  local phase = status.phase or status.status or status.state or status.kind or status.mode
  Assert.isTrue(type(phase) == "string", "the status names its phase")
  assert(type(phase) == "string", "phase asserted above")
  return phase
end

---@param rig table
---@return table? result
local function resultOf(rig)
  local status = statusOf(rig)
  if type(status.result) == "table" then
    return status.result
  end
  if phaseOf(rig) == "complete" and type(rig.screen.takeResult) == "function" then
    local taken = rig.screen.takeResult(rig.screen)
    if type(taken) == "table" then
      return taken
    end
  end
  return nil
end

---@param rig table
---@param events table[]?
local function step(rig, events)
  if events ~= nil and #events > 0 and type(rig.screen.input) == "function" then
    rig.screen:input(events)
  end
  rig.screen:updateFixed(SourceTick.DT)
end

---@param rig table
---@param predicate fun(): boolean
---@param label string
local function waitUntil(rig, predicate, label)
  for _ = 1, 9600 do
    if predicate() then
      return
    end
    step(rig, {})
  end
  Assert.isTrue(predicate(), label .. " (phase=" .. phaseOf(rig) .. ")")
end

---@param rig table
---@param phase string
local function waitPhase(rig, phase)
  waitUntil(rig, function()
    return phaseOf(rig) == phase
  end, "the screen reaches " .. phase)
end

---@param rig table
local function confirm(rig)
  step(rig, { { type = "confirm" } })
end

---@param rig table
---@return table? plan
local function planOf(rig)
  if type(rig.screen.presentationPlan) == "function" then
    local ok, plan = pcall(rig.screen.presentationPlan, rig.screen)
    if ok and type(plan) == "table" then
      return plan
    end
  end
  local status = statusOf(rig)
  if type(status.presentation) == "table" then
    return status.presentation
  end
  return nil
end

---@param rig table
---@param nativeX number
---@param nativeY number
---@return number hostX, number hostY
local function hostPoint(rig, nativeX, nativeY)
  local plan = planOf(rig)
  if plan ~= nil and type(plan.panes) == "table" then
    for index = #plan.panes, 1, -1 do
      local pane = plan.panes[index]
      if pane.interactive == true and type(pane.placement) == "table" then
        return LayoutGeometry.logicalToHost(pane.placement, nativeX, nativeY)
      end
    end
  end
  return nativeX, nativeY
end

---@param scope table
---@param rig table
---@return table imageData
local function drawFrame(scope, rig)
  local canvas = scope:own(love.graphics.newCanvas(rig.width, rig.height))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 1)
  love.graphics.setColor(1, 1, 1, 1)
  rig.screen:draw({ graphics = love.graphics, images = rig.images })
  love.graphics.setCanvas()
  return scope:own(canvas:newImageData())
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

---@param factory table
---@return table request
local function firstCatchRequest(factory)
  return {
    sessionId = "contest-presented-a",
    choiceId = "contest-presented-a:choice:1",
    previous = nil,
    new = makeMon(factory, "EEVEE", "female", 0.8),
    sportBalls = 17,
  }
end

---@param factory table
---@return table request
local function compareRequest(factory)
  return {
    sessionId = "contest-presented-b",
    choiceId = "contest-presented-b:choice:2",
    previous = makeMon(factory, "SHEDINJA", "genderless", 1),
    new = makeMon(factory, "CHIKORITA", "male", 0.5),
    sportBalls = 16,
  }
end

-- Decodes one staged manifest image into RGBA bytes, expanding an
-- indexed raster through its carried palette.
---@param cache table
---@param record table
---@return integer width, string pixels
local function stagedPixels(cache, record)
  local bytes = assert(cache:read(record.path), "the staged scope carries image " .. record.path)
  local raster = RasterImageFormat.read(assert(bytes), function()
    return "comparison-fixture-hash"
  end)
  if raster.representation == "rgba8" then
    return raster.width, raster.indexData
  end
  local palette = assert(raster.paletteData, "indexed raster carries its palette")
  local indexed = assert(raster.indexData)
  local rgba = {}
  for index = 1, raster.width * raster.height do
    local slot = assert(string.byte(indexed, index), "indexed raster carries every pixel")
    rgba[index] = palette:sub(slot * 4 + 1, slot * 4 + 4)
  end
  return raster.width, table.concat(rgba)
end

---@param pixels string
---@param width integer
---@param x integer
---@param y integer
---@return integer r, integer g, integer b, integer a
local function pixelAt(pixels, width, x, y)
  local base = (y * width + x) * 4
  return assert(string.byte(pixels, base + 1)),
    assert(string.byte(pixels, base + 2)),
    assert(string.byte(pixels, base + 3)),
    assert(string.byte(pixels, base + 4))
end

-- The first-catch screen paints real source art on both panes,
-- drawing allocates no graphics resources, acknowledgement completes
-- with the stamped result, and disposal returns every borrow.
function T.first_catch_draws_both_panes_and_releases(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local factory = CatalogFixture.makeFactory(0xB1601004, CatalogFixture.makeCatalog())
    local rig = openScreen(scope, versionId, firstCatchRequest(factory))
    waitPhase(rig, "show_caught")
    waitUntil(rig, function()
      return phaseOf(rig) == "show_caught"
    end, "the caught panel settles")
    for _ = 1, 120 do
      if phaseOf(rig) == "show_caught" then
        break
      end
      step(rig, {})
    end
    local canvas = scope:own(love.graphics.newCanvas(rig.width, rig.height))
    local counts = countAllocationsDuring(function()
      love.graphics.setCanvas(canvas)
      love.graphics.clear(0, 0, 0, 1)
      love.graphics.setColor(1, 1, 1, 1)
      rig.screen:draw({ graphics = love.graphics, images = rig.images })
      love.graphics.setCanvas()
    end)
    for name, count in pairs(counts) do
      Assert.equal(count, 0, versionId .. " drawing never calls love.graphics." .. name)
    end
    local frame = scope:own(canvas:newImageData())
    local upper, lower = halfPixels(frame, rig.width)
    Assert.isTrue(upper >= 64, versionId .. " the first-catch screen draws its upper pane")
    Assert.isTrue(lower >= 64, versionId .. " the first-catch screen draws its lower pane")

    -- Panel window backing is transparent in the retail layering:
    -- BG2/BG3 windows (priority 1) sit in front of the OBJ panel
    -- frame (bgPriority 2) over the BG0 backdrop (priority 3), and
    -- their text buffers carry ink only. Backing-only points inside
    -- the windows therefore present the frame pixel where the frame
    -- is opaque and the main screen pixel where it is transparent,
    -- while glyph ink paints over the opaque frame interior.
    local manifest = assert(rig.manifest, versionId .. " the staged manifest resolves")
    local frameRecord = manifest.animations.panel.frames[1]
    local frameWidth, framePixels = stagedPixels(rig.cache, frameRecord)
    local _, mainPixels = stagedPixels(rig.cache, manifest.screens.main)
    local frameData = frame:getString()
    local function framePixelAt(nativeX, nativeY)
      local fx = nativeX - 128 - frameRecord.origin.x
      local fy = nativeY - 72 - frameRecord.origin.y
      return pixelAt(framePixels, frameWidth, fx, fy)
    end
    local function drawnPixelAt(nativeX, nativeY)
      local hostX, hostY = hostPoint(rig, nativeX, nativeY)
      return pixelAt(frameData, rig.width, math.floor(hostX + 0.5), math.floor(hostY + 0.5))
    end
    local function backingExpectation(nativeX, nativeY)
      local fr, fg, fb, fa = framePixelAt(nativeX, nativeY)
      if fa == 255 then
        return fr, fg, fb
      end
      local mr, mg, mb = pixelAt(mainPixels, 256, nativeX, nativeY)
      return mr, mg, mb
    end
    for _, point in ipairs({ { 170, 64 }, { 175, 56 }, { 65, 84 } }) do
      local er, eg, eb = backingExpectation(point[1], point[2])
      local dr, dg, db = drawnPixelAt(point[1], point[2])
      Assert.isTrue(
        math.abs(dr - er) <= 4 and math.abs(dg - eg) <= 4 and math.abs(db - eb) <= 4,
        versionId
          .. " window backing at "
          .. point[1]
          .. ","
          .. point[2]
          .. " presents the frame or backdrop pixel through the transparent window"
      )
    end
    -- The level window interior is fully opaque frame pixels, so the
    -- level digit ink (panel foreground) must paint over the frame:
    -- the rect carries its ink color and differs from the bare frame.
    local ink = manifest.palette.panel.foreground
    local inkPixels, changedPixels = 0, 0
    for nativeY = 80, 87 do
      for nativeX = 64, 103 do
        local dr, dg, db = drawnPixelAt(nativeX, nativeY)
        local fr, fg, fb = framePixelAt(nativeX, nativeY)
        if math.abs(dr - fr) > 8 or math.abs(dg - fg) > 8 or math.abs(db - fb) > 8 then
          changedPixels = changedPixels + 1
        end
        if math.abs(dr - ink.r) <= 4 and math.abs(dg - ink.g) <= 4 and math.abs(db - ink.b) <= 4 then
          inkPixels = inkPixels + 1
        end
      end
    end
    Assert.isTrue(changedPixels >= 10, versionId .. " level glyph ink paints over the opaque panel frame interior")
    Assert.isTrue(inkPixels >= 5, versionId .. " level glyph ink carries the panel foreground color")

    -- Acknowledge through printing waits, then the result publishes.
    for _ = 1, 9600 do
      if phaseOf(rig) == "complete" then
        break
      end
      confirm(rig)
    end
    Assert.equal(phaseOf(rig), "complete", versionId .. " acknowledgement completes the presented screen")
    local result = assert(resultOf(rig), versionId .. " the presented screen publishes its result")
    Assert.equal(result.choice, "keep_new", versionId .. " the first catch keeps the new mon")
    Assert.equal(result.choiceId, "contest-presented-a:choice:1", versionId .. " the result carries the choice")
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the screen releases its lease exactly once")
    Assert.equal(rig.poolLive(), 0, versionId .. " disposal returns every pool borrow")
    rig.closeBundles()
  end
end

-- The comparison screen presents the prompt, answers a touch on the
-- No row through the published plan, scrolls, and completes; a second
-- open at a resized measurement draws again and a mid-choice disposal
-- publishes nothing.
function T.compare_prompt_touch_scroll_and_repeat_open(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local factory = CatalogFixture.makeFactory(0xB1601005, CatalogFixture.makeCatalog())
    local rig = openScreen(scope, versionId, compareRequest(factory))
    waitPhase(rig, "choose")
    for _ = 1, 9600 do
      local status = statusOf(rig)
      local prompt = status.prompt or status.yesNo
      if type(prompt) == "table" then
        break
      end
      step(rig, {})
    end
    local beforeToggle = drawFrame(scope, rig)
    step(rig, { { type = "navigate", direction = "down" } })
    local afterToggle = drawFrame(scope, rig)
    Assert.isTrue(
      diffPixels(beforeToggle:getString(), afterToggle:getString()) >= 50,
      versionId .. " toggling the prompt changes the presented pixels"
    )

    local hostX, hostY = hostPoint(rig, 224, 128)
    step(rig, { { type = "pointer_down", pointerId = 7, x = hostX, y = hostY } })
    step(rig, { { type = "pointer_up", pointerId = 7, x = hostX, y = hostY } })
    waitUntil(rig, function()
      return phaseOf(rig) == "scrolling" or phaseOf(rig) == "acknowledge"
    end, "touching No starts the scroll")
    local scrollingFrame = drawFrame(scope, rig)
    Assert.isTrue(
      diffPixels(scrollingFrame:getString(), afterToggle:getString()) >= 50,
      versionId .. " the scroll visibly moves the panels"
    )
    for _ = 1, 9600 do
      if phaseOf(rig) == "complete" then
        break
      end
      local status = statusOf(rig)
      if phaseOf(rig) == "acknowledge" and not (status.printerWaiting or status.printing) then
        confirm(rig)
      else
        step(rig, {})
      end
    end
    Assert.equal(phaseOf(rig), "complete", versionId .. " the comparison completes after its acknowledgement")
    local result = assert(resultOf(rig), versionId .. " the comparison publishes its result")
    Assert.equal(result.choice, "keep_previous", versionId .. " touching No keeps the previous mon")
    Assert.equal(result.choiceId, "contest-presented-b:choice:2", versionId .. " the result carries the choice")
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the first open releases its lease exactly once")
    Assert.equal(rig.poolLive(), 0, versionId .. " the first open returns every borrow")

    -- Repeat open at a resized single-pane measurement: the same
    -- screen draws, and a mid-choice disposal publishes no result.
    local reopened = openScreen(scope, versionId, compareRequest(factory))
    local wide, wideWidth, wideHeight = wideMeasurement("comparison-wide")
    reopened:setMeasurement(wide, wideWidth, wideHeight)
    if type(reopened.screen.cancelPointerCapture) == "function" then
      reopened.screen:cancelPointerCapture()
    end
    waitPhase(reopened, "choose")
    local wideFrame = drawFrame(scope, reopened)
    Assert.isTrue(visiblePixels(wideFrame) >= 64, versionId .. " the resized screen draws the comparison")
    reopened.screen:dispose()
    Assert.isNil(resultOf(reopened), versionId .. " mid-choice disposal publishes no result")
    Assert.equal(reopened.releases(), 1, versionId .. " the reopened screen releases exactly once")
    Assert.equal(reopened.poolLive(), 0, versionId .. " the reopened screen returns every borrow")
    reopened.closeBundles()
    rig.closeBundles()
  end
end

-- A failed image candidate never publishes a frame: the screen
-- reports the failure, the live pool holds no borrow, and disposal
-- still releases the lease exactly once.
function T.failed_preparation_publishes_nothing_and_releases_once(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local factory = CatalogFixture.makeFactory(0xB1601006, CatalogFixture.makeCatalog())
    local rig = openScreen(scope, versionId, firstCatchRequest(factory), { failPolls = true })
    local failed = false
    for _ = 1, 480 do
      step(rig, {})
      local status = statusOf(rig)
      if phaseOf(rig) == "failed" or status.error ~= nil or status.preparationError ~= nil then
        failed = true
        break
      end
    end
    Assert.isTrue(failed, versionId .. " the failed candidate surfaces as a preparation failure")
    Assert.isNil(resultOf(rig), versionId .. " the failed screen publishes no result")
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the failed screen releases its lease exactly once")
    Assert.equal(rig.poolLive(), 0, versionId .. " the failed candidate holds no pool borrow")
    rig.closeBundles()
  end
end

local suite = GraphicsSmoke.suite(T, {
  capabilities = { "graphics", "rom_dump" },
  tags = { "bug-contest" },
})
suite.metadata.derivedAssets = {
  "field-font:global",
  "field-ui:global",
  "mon-catalog:global",
  "mon-layout:global",
  "mon-icon-page:4",
  "mon-icon-page:7",
  "mon-icon-page:24",
  "pc:global",
}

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
