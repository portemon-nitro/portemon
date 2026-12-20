-- Native Safari object arrangement presentation: the production
-- screen draws its list and confirmation states from the real
-- compiled art closure on the native displays, the preview
-- rasterizes the selected object's real compiled model under its
-- authored camera (two selections with identical 2D screens draw
-- distinct main-pane silhouettes), drawing allocates nothing,
-- every display topology renders, a failed preparation publishes
-- no frame and releases exactly once, and disposal returns every
-- pool borrow. Both bundles compile from the real dump and stage
-- through the real writers into an isolated generation; only GPU
-- images are realized from staged bytes. No ROM text is asserted.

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
local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
local RomImporter = require("romdump.src.source.RomImporter")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local RomSourcePath = require("tests.rom.support.RomSourcePath")
local SafariZoneCompiler = require("romdump.src.digest.encounters.SafariZoneCompiler")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")

local T = {}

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
    context:skip("the decoration presentation needs a ready user-owned dump")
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

---@param cache table
---@param bundle table
local function stageBundle(cache, bundle)
  local artifact = PreparedArtifact.new({
    cacheFs = cache,
    generationId = "test-generation",
    epoch = 1,
    kind = "safari-decoration",
    key = "global",
    jobKey = "safari-decoration:global",
    stageName = "decoration-smoke",
  })
  local Writer = requireFeature(
    "romdump.src.digest.ui.SafariDecorationCacheWriter",
    "the decoration has no cache writer yet: the staged generation cannot publish"
  )
  Writer.stage(artifact, bundle)
  artifact:finishSuccess({ marker = "decoration-smoke" })
  Assert.isTrue(ResidentArtifactFixture.materialize(artifact), "the decoration scope publishes its isolated generation")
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
  Assert.isTrue(next(paths) ~= nil, "the decoration manifest references its images")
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

---@return table[] catalog entries for the screen
local function catalogEntries()
  local catalog = SafariZoneCompiler.objectData()
  local entries = {}
  for objectId = 0, 23 do
    local record = assert(catalog[objectId])
    local sizeClass = 0
    if record.width == 1 and record.height == 2 then
      sizeClass = 1
    elseif record.width == 2 and record.height == 1 then
      sizeClass = 2
    elseif record.width == 2 and record.height == 2 then
      sizeClass = 3
    end
    entries[#entries + 1] = {
      objectId = objectId,
      width = record.width,
      height = record.height,
      placementRequiresSurf = record.placementRequiresSurf == true,
      sizeClass = sizeClass,
      modelKey = record.modelKey,
      femaleModelKey = record.femaleModelKey,
    }
  end
  return entries
end

---@param scope table
---@param versionId string
---@param topologyName string
---@param behavior table? { failPolls: boolean? }
---@return table rig
local function openScreen(scope, versionId, topologyName, behavior)
  behavior = behavior or {}
  local Compiler = requireFeature(
    "romdump.src.digest.ui.SafariDecorationCompiler",
    versionId .. " has no safari decoration producer yet: the presentation cannot compile"
  )
  local Composition = requireFeature(
    "game.hgss.src.safari.SafariDecorationComposition",
    versionId .. " has no safari decoration factory yet: the presentation cannot open"
  )
  local Owner = requireFeature(
    "game.hgss.src.safari.SafariDecorationPresentationResources",
    versionId .. " has no safari decoration preparation owner yet"
  )
  local Cache = requireFeature(
    "libs.assets.src.SafariDecorationCache",
    versionId .. " has no safari decoration cache yet: the staged generation cannot load"
  )
  local shared = compiledShared[versionId]
  if shared == nil then
    local romFs, source = RomSourcePath.openReader(versionId)
    Assert.notNil(romFs, versionId .. " opens its source reader")
    local bundle, compileErr = Compiler.compile(romFs, versionId)
    Assert.notNil(bundle, versionId .. " compiles the decoration closure: " .. tostring(compileErr))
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
      return "failed", "injected decoration image failure"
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
    handle._released = true
    poolLive[handle] = nil
    return true
  end
  function pool:cancel(token)
    assert(poolTokens[token] ~= nil, "the pool cancels its own outstanding token")
    poolTokens[token] = nil
    return true
  end
  local demandCalls = 0
  local derivedAssets = {
    requestSafariDecoration = function(_)
      demandCalls = demandCalls + 1
      return demandCalls > 1
    end,
    requestSafariObjectModels = function(_)
      return true
    end,
  }
  -- The model pool borrows the real session image owner over the
  -- prepared generated cache, exactly like presented composition
  -- hands the same owner to both the 2D scope and the preview pool.
  local modelRuntime = SelectedAssetRuntimeFixture.new(fontCache, scope)
  local modelImages = ImageAssetPool.new(fontCache, {
    queue = modelRuntime.preparationQueue,
    decoded = modelRuntime.decoded,
  })
  scope:own({
    release = function()
      modelImages:dispose()
    end,
  })
  local frameIndex = behavior.frameIndex or 1
  local owner = Owner.new({
    cacheFs = cache,
    imagePool = pool,
    modelImages = modelImages,
    modelCacheFs = fontCache,
    derivedAssets = derivedAssets,
    uiManifest = uiManifest,
    text0 = text0,
    text1 = text1,
    text4 = text4,
    window = window,
    frameIndex = frameIndex,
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
    presentationDisplay = {
      width = width,
      height = height,
      topology = topology,
      pixelRatio = 1,
      signature = topologyName,
    },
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
    bindSafariDecorationPreparation = function(_)
      return 1
    end,
    unbindSafariDecorationPreparation = function() end,
    _safariDecorationPreparation = {
      id = 1,
      acquire = function()
        return lease
      end,
    },
  }
  local screen = Composition.open(runtime, {
    objects = catalogEntries(),
    slotsLeft = behavior.slotsLeft or 25,
    surfing = false,
    spots = {
      [0] = { valid = true },
      [1] = { valid = true },
      [2] = { valid = true },
      [3] = { valid = true },
    },
    cursorPos = 0,
    gender = "male",
    inputMode = "buttons",
  })
  return {
    screen = screen,
    images = images,
    width = width,
    height = height,
    manifest = manifest,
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
  return assert(rig.screen:status().view, "the decoration screen publishes its view")
end

---@param rig table
local function waitReady(rig)
  for _ = 1, 240 do
    if rig.screen:status().preparing == false then
      return
    end
    rig.screen:updateFixed({})
  end
  error("the decoration screen never becomes ready for input", 0)
end

---@param rig table
---@return table view
local function settle(rig)
  for _ = 1, 240 do
    local status = rig.screen:status()
    local view = assert(status.view, "the decoration screen publishes its view")
    local fadingIn = status.brightness ~= nil and view.exiting ~= true
    if
      view.animating == false
      and not (view.prompt ~= nil and view.prompt.pending == true)
      and not fadingIn
    then
      return view
    end
    rig.screen:updateFixed({})
  end
  error("the decoration animations never settle", 0)
end

-- Steps fixed ticks until the screen publishes the wanted model as
-- its committed preview. Controller settle alone does not prove the
-- preview generation committed (a cold model prepares over several
-- ticks after the cursor settles), so preview readiness reads the
-- published preview key the screen gates on.
---@param rig table
---@param modelKey string
---@return table view
local function waitPreview(rig, modelKey)
  for _ = 1, 240 do
    local view = viewOf(rig)
    if view.previewModelKey == modelKey then
      return view
    end
    rig.screen:updateFixed({})
  end
  error("the decoration preview never commits model " .. modelKey, 0)
end

---@param rig table
---@param event table
---@return table view
local function send(rig, event)
  rig.screen:updateFixed({ event })
  return settle(rig)
end

---@param scope table
---@param rig table
---@return table imageData
local function draw(scope, rig)
  local status = rig.screen:status()
  local plan = assert(status.presentation, "the decoration status publishes its plan")
  local canvas = scope:own(love.graphics.newCanvas(rig.width, rig.height))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 1)
  love.graphics.setColor(1, 1, 1, 1)
  plan.render({ graphics = love.graphics, images = rig.images }, status, plan)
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

-- The native main pane of a dual-display frame (256x192 at the
-- origin, unit scale): every 2D screen there is selection-invariant,
-- so any pixel difference between two selections is the rasterized
-- 3D preview model alone.
---@param imageData table
---@param width integer
---@return string crop
local function mainPaneCrop(imageData, width, frame)
  local pixels = imageData:getString()
  local x0 = math.floor(frame.x + 0.5)
  local y0 = math.floor(frame.y + 0.5)
  local w = math.floor(frame.width + 0.5)
  local h = math.floor(frame.height + 0.5)
  local rows = {}
  for y = y0, y0 + h - 1 do
    local offset = (y * width + x0) * 4
    rows[#rows + 1] = pixels:sub(offset + 1, offset + w * 4)
  end
  return table.concat(rows)
end

---@param rig table
---@return table frame main pane device-pixel frame
local function mainPaneFrame(rig)
  local plan = assert(rig.screen:status().presentation, "the decoration plan publishes")
  for _, pane in ipairs(plan.panes or {}) do
    if pane.id == "main" then
      return assert(pane.placement.frame, "the main pane carries its frame")
    end
  end
  error("the decoration plan has no main pane", 0)
end

---@param a string
---@param b string
---@return integer differing
local function cropDiff(a, b)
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

---@param fontDef table
---@param slot integer
---@return number r, number g, number b
local function fontSlotBytes(fontDef, slot)
  local color = assert(fontDef.palette[slot + 1], "field font palette slot " .. slot .. " resolves")
  local r = assert(tonumber(color.r or color[1]))
  local g = assert(tonumber(color.g or color[2]))
  local b = assert(tonumber(color.b or color[3]))
  if r <= 1 and g <= 1 and b <= 1 then
    return r * 255, g * 255, b * 255
  end
  return r, g, b
end

---@param palette table
---@param fontDef table
---@param foregroundSlot integer
---@param shadowSlot integer
---@param backgroundSlot integer
---@param label string
local function assertTextPalette(palette, fontDef, foregroundSlot, shadowSlot, backgroundSlot, label)
  local function check(role, slot)
    local expectedR, expectedG, expectedB = fontSlotBytes(fontDef, slot)
    local actual = assert(palette[role], label .. " carries its " .. role .. " color")
    local actualR = assert(tonumber(actual.r or actual[1]))
    local actualG = assert(tonumber(actual.g or actual[2]))
    local actualB = assert(tonumber(actual.b or actual[3]))
    Assert.isTrue(
      math.abs(actualR - expectedR) <= 1
        and math.abs(actualG - expectedG) <= 1
        and math.abs(actualB - expectedB) <= 1,
      label .. " " .. role .. " follows MAKE_TEXT_COLOR slot " .. slot
    )
  end
  check("foreground", foregroundSlot)
  check("shadow", shadowSlot)
  check("background", backgroundSlot)
end

-- Records paint primitives and their active scissor while the real
-- render call runs; restores every wrapped method before returning.
---@param rig table
---@param fn fun(recorded: table)
-- @return table[] call order records
local function recordDraw(rig, fn)
  local assets = assert(rig.screen:status().assets, "the ready decoration carries its committed assets")
  local calls = {}
  local restores = {}
  local function push(record)
    record.scissor = { love.graphics.getScissor() }
    calls[#calls + 1] = record
  end
  local function wrap(owner, methodName, makeRecord)
    local original = assert(owner[methodName], "recording wraps existing " .. methodName)
    restores[#restores + 1] = function()
      owner[methodName] = original
    end
    owner[methodName] = function(self, ...)
      local record = makeRecord(...)
      push(record)
      return original(self, ...)
    end
  end
  local function textRecord(tokens, x, y, palette)
    return { type = "text", tokens = tokens, x = x, y = y, palette = palette }
  end
  wrap(assets.text0, "drawLineWithPalette", textRecord)
  wrap(assets.text1, "drawLineWithPalette", textRecord)
  wrap(assets.text4, "drawLineWithPalette", textRecord)
  wrap(assets.window, "drawWindow", function(box, frameIndex, background)
    return { type = "window", box = box, frameIndex = frameIndex, background = background }
  end)
  local PreparedMenuVisual = require("libs.hgss.src.ui.PreparedMenuVisual")
  local originalDrawPrepared = PreparedMenuVisual.drawPrepared
  restores[#restores + 1] = function()
    PreparedMenuVisual.drawPrepared = originalDrawPrepared
  end
  PreparedMenuVisual.drawPrepared = function(graphics, prepared, anchor)
    push({
      type = "image",
      image = assert(prepared.visual, "prepared image visuals carry their source path").image,
      x = anchor.x,
      y = anchor.y,
    })
    return originalDrawPrepared(graphics, prepared, anchor)
  end
  local ok, err = pcall(fn, calls)
  for index = #restores, 1, -1 do
    restores[index]()
  end
  if not ok then
    error(err, 0)
  end
  return calls
end

---@param calls table[]
---@param kind string
---@param predicate fun(record: table): boolean
---@return table? record, integer? index
local function findCall(calls, kind, predicate)
  for index, record in ipairs(calls) do
    if record.type == kind and predicate(record) then
      return record, index
    end
  end
  return nil, nil
end

-- The list state draws real content in both panes and names the
-- opening object's authored preview model and camera; the confirm
-- state draws distinctly; drawing allocates nothing; disposal
-- returns every borrow exactly once.
function T.list_and_confirm_states_draw_distinctly_without_allocating(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual")
    waitReady(rig)
    settle(rig)
    local first = assert(rig.manifest.objects[1], "the first catalog object publishes")
    local view = waitPreview(rig, first.modelKey)
    Assert.equal(view.previewModelKey, first.modelKey, versionId .. " the preview names the selected model")
    local camera = assert(view.previewCamera, versionId .. " the preview names its camera")
    Assert.equal(camera.distance, 277, versionId .. " the shrubbery previews at its authored distance")
    Assert.deepEqual(camera.target, { x = 0, y = -1, z = 0 }, versionId .. " the shrubbery target is authored")
    local listFrame = draw(scope, rig)
    Assert.isTrue(visiblePixels(listFrame) >= 128, versionId .. " the list state draws content")
    -- The preview rasterizes the selected model: moving to the
    -- tree object keeps every 2D screen identical, so the main
    -- pane must change by the model's own silhouette alone.
    local mainFrame = mainPaneFrame(rig)
    local shrubberyCrop = mainPaneCrop(listFrame, rig.width, mainFrame)
    send(rig, { type = "navigate", direction = "right" })
    send(rig, { type = "navigate", direction = "down" })
    local treeView = waitPreview(rig, "saf_to01")
    Assert.equal(treeView.selectedObjectId, 3, versionId .. " navigation selects the tree object")
    Assert.equal(treeView.previewModelKey, "saf_to01", versionId .. " the preview names the tree model")
    local treeFrame = draw(scope, rig)
    local treeCrop = mainPaneCrop(treeFrame, rig.width, mainPaneFrame(rig))
    Assert.isTrue(
      cropDiff(shrubberyCrop, treeCrop) >= 200,
      versionId
        .. " the preview rasterizes distinct models for distinct selections (diff="
        .. cropDiff(shrubberyCrop, treeCrop)
        .. ")"
    )
    send(rig, { type = "navigate", direction = "left" })
    send(rig, { type = "navigate", direction = "up" })
    Assert.equal(viewOf(rig).selectedObjectId, 0, versionId .. " navigation returns to the shrubbery")
    local canvas = scope:own(love.graphics.newCanvas(rig.width, rig.height))
    local counts = countAllocationsDuring(function()
      local status = rig.screen:status()
      local plan = assert(status.presentation, "the decoration status publishes its plan")
      love.graphics.setCanvas(canvas)
      love.graphics.clear(0, 0, 0, 1)
      love.graphics.setColor(1, 1, 1, 1)
      plan.render({ graphics = love.graphics, images = rig.images }, status, plan)
      love.graphics.setCanvas()
    end)
    for name, count in pairs(counts) do
      Assert.equal(count, 0, versionId .. " drawing never calls love.graphics." .. name)
    end
    local beforeStage = viewOf(rig).stage
    rig.screen:cancelPointerCapture()
    rig.screen:updateFixed({})
    Assert.equal(viewOf(rig).stage, beforeStage, versionId .. " an idle cancel never activates")

    send(rig, { type = "confirm" })
    Assert.equal(viewOf(rig).stage, "confirmPlace", versionId .. " confirming an object opens its confirmation")
    local confirmFrame = draw(scope, rig)
    Assert.isTrue(
      diffPixels(listFrame:getString(), confirmFrame:getString()) >= 1000,
      versionId .. " the confirmation draws distinctly from the list"
    )
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the screen releases its lease exactly once")
    Assert.equal(rig.poolLive(), 0, versionId .. " disposal returns every pool borrow")
    rig.closeBundles()
  end
end

function T.all_display_topologies_render(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    for _, topologyName in ipairs({ "wide", "tall", "native" }) do
      local rig = openScreen(scope, versionId, topologyName)
      waitReady(rig)
      settle(rig)
      local frame = draw(scope, rig)
      Assert.isTrue(
        visiblePixels(frame) >= 64,
        versionId .. " the " .. topologyName .. " topology draws the arrangement"
      )
      rig.screen:dispose()
      Assert.equal(rig.releases(), 1, versionId .. " the " .. topologyName .. " screen releases exactly once")
      rig.closeBundles()
    end
  end
end

function T.failed_preparation_publishes_nothing_and_releases_once(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual", { failPolls = true })
    local failed = false
    for _ = 1, 120 do
      rig.screen:updateFixed({})
      if rig.screen:status().preparationError ~= nil then
        failed = true
        break
      end
    end
    Assert.isTrue(failed, versionId .. " the failed candidate surfaces as a preparation error")
    Assert.isNil(rig.screen:status().view, versionId .. " the failed candidate publishes no view")
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the failed screen releases its lease exactly once")
    Assert.equal(rig.poolLive(), 0, versionId .. " the failed candidate holds no pool borrow")
    rig.closeBundles()
  end
end

-- Native display contracts of the arrangement screen: member 2
-- (MAIN_3, priority 3) draws behind member 3 (MAIN_2, priority 1);
-- the description prints on MAIN_1 in Font0 at pixel (16, 144) in
-- its 28x6-tile window with explicit source line breaks clipped to
-- that window; list, confirmation, and refusal prints use their
-- MAKE_TEXT_COLOR triples and fonts; and the refusal fills/frames
-- the opaque Font1 error window over the list before printing it.
function T.list_confirm_and_refusal_follow_native_layers_and_text_contracts(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual")
    waitReady(rig)
    settle(rig)
    local assets = rig.screen:status().assets
    local manifest = assert(assets.manifest, versionId .. " exposes the decoration manifest")
    local listCalls = recordDraw(rig, function()
      draw(scope, rig)
    end)
    local modelImage = assert(findCall(listCalls, "image", function(record)
      return record.image == manifest.screens.model.image
    end), versionId .. " the model screen draws")
    local backdropImage = assert(findCall(listCalls, "image", function(record)
      return record.image == manifest.screens.backdrop.image
    end), versionId .. " the backdrop screen draws")
    local modelIndex, backdropIndex
    for index, record in ipairs(listCalls) do
      if record == modelImage then
        modelIndex = index
      elseif record == backdropImage then
        backdropIndex = index
      end
    end
    Assert.isTrue(
      modelIndex < backdropIndex,
      versionId .. " source member 2 (model) draws behind member 3 (backdrop)"
    )
    Assert.deepEqual(modelImage.scissor, { 0, 0, 256, 192 }, versionId .. " the model screen fills the main pane")
    Assert.deepEqual(backdropImage.scissor, { 0, 0, 256, 192 }, versionId .. " the backdrop fills the main pane")
    Assert.deepEqual(
      { modelImage.x, modelImage.y, backdropImage.x, backdropImage.y },
      { 0, 0, 0, 0 },
      versionId .. " both main screens draw at the native origin"
    )

    local descriptions = {}
    for _, record in ipairs(listCalls) do
      if record.type == "text" and record.x == 16 and record.scissor[1] == 16 and record.scissor[2] == 144 then
        descriptions[#descriptions + 1] = record
      end
    end
    Assert.equal(#descriptions, 3, versionId .. " the description lays out its three authored lines")
    Assert.deepEqual(
      { descriptions[1].y, descriptions[2].y, descriptions[3].y },
      { 144, 160, 176 },
      versionId .. " source line breaks advance the Font0 line height"
    )
    for _, record in ipairs(descriptions) do
      Assert.deepEqual(record.scissor, { 16, 144, 224, 48 }, versionId .. " description clips to MAIN_1 window 5")
      assertTextPalette(record.palette, assets.text0.fontDef, 1, 2, 0, versionId .. " description")
    end

    local nameCall = assert(findCall(listCalls, "text", function(record)
      return record.y == 48 and record.scissor[1] == 8 and record.scissor[2] == 240 and record.scissor[3] == 112
    end), versionId .. " the first object name centers in its cell window")
    Assert.deepEqual(nameCall.scissor, { 8, 240, 112, 16 }, versionId .. " object names clip to their 14x2-tile window")
    assertTextPalette(nameCall.palette, assets.text4.fontDef, 1, 2, 0, versionId .. " object name")

    local capacityCall = assert(findCall(listCalls, "text", function(record)
      return record.x == 16 and record.y == 8 and record.scissor[2] == 200
    end), versionId .. " the capacity line prints in window 0")
    Assert.deepEqual(capacityCall.scissor, { 16, 200, 224, 16 }, versionId .. " capacity clips to its 28x2-tile window")
    assertTextPalette(capacityCall.palette, assets.text0.fontDef, 3, 4, 0, versionId .. " capacity line")

    local pageCall = assert(findCall(listCalls, "text", function(record)
      return record.x >= 104 and record.y == 168 and record.scissor[1] == 104 and record.scissor[2] == 360
    end), versionId .. " the page readout prints in window 3")
    Assert.deepEqual(pageCall.scissor, { 104, 360, 48, 16 }, versionId .. " page readout clips to its 6x2-tile window")
    assertTextPalette(pageCall.palette, assets.text0.fontDef, 3, 4, 0, versionId .. " page readout")

    local listBack = assert(findCall(listCalls, "text", function(record)
      return record.x >= 200 and record.y == 172 and record.scissor[2] == 360 and record.scissor[3] == 48
    end), versionId .. " the list back label prints in window 2")
    Assert.deepEqual(listBack.scissor, { 200, 360, 48, 24 }, versionId .. " back label clips to its 6x3-tile window")
    assertTextPalette(listBack.palette, assets.text4.fontDef, 7, 15, 0, versionId .. " list back label")

    -- The pressed back sequence compiles as a one-shot: it starts on
    -- its first frame and clamps its terminal frame after the total.
    local backSequence = assert(manifest.sprites[4], versionId .. " the back pressed sequence publishes")
    local spriteCalls = recordDraw(rig, function()
      assets.renderer:_drawSprite(love.graphics, 3, 0, 0, 0)
      assets.renderer:_drawSprite(love.graphics, 3, backSequence.totalTicks, 0, 0)
    end)
    local spriteImages = {}
    for _, record in ipairs(spriteCalls) do
      if record.type == "image" then
        spriteImages[#spriteImages + 1] = record.image
      end
    end
    Assert.deepEqual(
      spriteImages,
      { backSequence.frames[1].image, backSequence.frames[#backSequence.frames].image },
      versionId .. " the back pressed clip honors once playback"
    )

    send(rig, { type = "confirm" })
    Assert.equal(viewOf(rig).stage, "confirmPlace", versionId .. " choosing opens the confirmation")
    local confirmCalls = recordDraw(rig, function()
      draw(scope, rig)
    end)
    local confirmBack = assert(findCall(confirmCalls, "text", function(record)
      return record.x >= 200 and record.y == 172 and record.scissor[2] == 360 and record.scissor[3] == 48
    end), versionId .. " the confirmation back label prints in window 2")
    assertTextPalette(confirmBack.palette, assets.text4.fontDef, 1, 2, 0, versionId .. " confirmation back label")
    local confirmMessage = assert(findCall(confirmCalls, "text", function(record)
      return record.x == 16 and record.y == 8 and record.scissor[2] == 200
    end), versionId .. " the confirmation sentence prints in window 0")
    assertTextPalette(confirmMessage.palette, assets.text0.fontDef, 3, 4, 0, versionId .. " confirmation sentence")
    local selectedName = assert(findCall(confirmCalls, "text", function(record)
      return record.x >= 72 and record.y == 64 and record.scissor[1] == 72 and record.scissor[2] == 256
    end), versionId .. " the selected object name prints in window 4")
    Assert.deepEqual(selectedName.scissor, { 72, 256, 112, 16 }, versionId .. " selected name clips to its window")
    assertTextPalette(selectedName.palette, assets.text4.fontDef, 1, 2, 0, versionId .. " selected object name")
    local confirmDescription = 0
    for _, record in ipairs(confirmCalls) do
      if record.type == "text" and record.scissor[1] == 16 and record.scissor[2] == 144 then
        confirmDescription = confirmDescription + 1
      end
    end
    Assert.equal(confirmDescription, 3, versionId .. " the selected description remains on MAIN_1 during confirmation")
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the list rig releases once")
    rig.closeBundles()

    local refused = openScreen(scope, versionId, "dual", { slotsLeft = 0, frameIndex = 1 })
    waitReady(refused)
    settle(refused)
    send(refused, { type = "confirm" })
    Assert.equal(viewOf(refused).stage, "message", versionId .. " a full area opens the refusal message")
    Assert.equal(viewOf(refused).error, "areaFull", versionId .. " the refusal names the full area")
    local refusedAssets = refused.screen:status().assets
    local beforeErrorCalls = recordDraw(refused, function()
      draw(scope, refused)
    end)
    local backBefore, pageBefore = nil, nil
    for index, record in ipairs(beforeErrorCalls) do
      if record.type == "text" and record.y == 172 and record.scissor[2] == 360 then
        backBefore = index
      elseif record.type == "text" and record.y == 168 and record.scissor[1] == 104 then
        pageBefore = index
      end
    end
    local errorWindow = assert(findCall(beforeErrorCalls, "window", function(record)
      return record.box.x == 16 and record.box.y == 168 and record.box.width == 216 and record.box.height == 16
    end), versionId .. " the refusal draws its 27x2-tile error window")
    Assert.equal(errorWindow.frameIndex, 1, versionId .. " the error frame uses the player's selected window frame")
    Assert.deepEqual(
      errorWindow.background,
      refusedAssets.text1:windowBackgroundColor(),
      versionId .. " the error window fills with palette slot 15"
    )
    local errorText = assert(findCall(beforeErrorCalls, "text", function(record)
      return record.x == 16 and record.y == 168 and record.scissor[1] == 16 and record.scissor[2] == 360
    end), versionId .. " the refusal prints in window 1")
    Assert.deepEqual(errorText.scissor, { 16, 360, 216, 16 }, versionId .. " the refusal text clips to window 1")
    assertTextPalette(errorText.palette, refusedAssets.text1.fontDef, 1, 2, 15, versionId .. " refusal text")
    local windowIndex, textIndex
    for index, record in ipairs(beforeErrorCalls) do
      if record == errorWindow then
        windowIndex = index
      elseif record == errorText then
        textIndex = index
      end
    end
    Assert.isTrue(
      backBefore ~= nil and pageBefore ~= nil and backBefore < windowIndex and pageBefore < windowIndex,
      versionId .. " the error window paints after the underlying back and page windows"
    )
    Assert.isTrue(windowIndex < textIndex, versionId .. " the refusal text prints after its filled framed window")
    refused.screen:dispose()
    Assert.equal(refused.releases(), 1, versionId .. " the refused rig releases once")
    refused.closeBundles()
  end
end

-- The entry fade starts fully black over both screens, ramps through
-- the brightness overlay, and the exit fade dwells six fixed ticks
-- before the terminal result publishes.
function T.entry_and_exit_fades_paint_over_the_pair(scope, context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    local rig = openScreen(scope, versionId, "dual")
    local prepared = false
    for _ = 1, 240 do
      local status = rig.screen:status()
      if status.preparing == false then
        prepared = true
        break
      end
      rig.screen:updateFixed({})
    end
    Assert.isTrue(prepared, versionId .. " the decoration prepares")
    Assert.equal(rig.screen:status().brightness, 16, versionId .. " the entry fade begins at full black")
    local blackFrame = draw(scope, rig)
    Assert.equal(visiblePixels(blackFrame), 0, versionId .. " the first entry frame covers both panes in black")
    rig.screen:updateFixed({})
    local brightness = rig.screen:status().brightness
    Assert.isTrue(
      type(brightness) == "number" and brightness > 0 and brightness < 16,
      versionId .. " the entry brightness steps down"
    )
    local dimFrame = draw(scope, rig)
    Assert.isTrue(visiblePixels(dimFrame) >= 64, versionId .. " the dimmed scene still paints through the fade")
    for _ = 1, 8 do
      if rig.screen:status().brightness == nil then
        break
      end
      rig.screen:updateFixed({})
    end
    Assert.isNil(rig.screen:status().brightness, versionId .. " the entry fade finishes after six steps")
    rig.screen:updateFixed({ { type = "cancel" } })
    Assert.isTrue(viewOf(rig).exiting == true, versionId .. " cancel latches the exit fade")
    Assert.isNil(rig.screen:takeResult(), versionId .. " the result waits for the exit fade")
    local exitBrightness = rig.screen:status().brightness
    Assert.isTrue(
      type(exitBrightness) == "number" and exitBrightness > 0 and exitBrightness < 16,
      versionId .. " the exit fade ramps up from clear"
    )
    local exitFrame = draw(scope, rig)
    Assert.isTrue(visiblePixels(exitFrame) >= 64, versionId .. " the scene remains drawn during the exit fade")
    for _ = 1, 4 do
      rig.screen:updateFixed({})
    end
    Assert.isNil(rig.screen:takeResult(), versionId .. " the result still waits mid exit fade")
    for _ = 1, 3 do
      rig.screen:updateFixed({})
    end
    Assert.notNil(rig.screen:takeResult(), versionId .. " the result publishes after six exit steps")
    rig.screen:dispose()
    Assert.equal(rig.releases(), 1, versionId .. " the fade rig releases once")
    rig.closeBundles()
  end
end

local suite = GraphicsSmoke.suite(T, { tags = { "safari" } })
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = { "field-font:global", "field-ui:global", "safari-object-models:global" }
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
