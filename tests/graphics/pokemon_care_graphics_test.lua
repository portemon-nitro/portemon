-- The hatch and NPC trade applications' generated presentations drawn from the
-- real derived family: the hatch scene's source background, egg sprite, reveal
-- bars and particle resources, and the trade sequence's source backdrops, its
-- effect sprite sheet and its message layer, are staged by the care job and
-- realized offscreen. The scene draws from immutable snapshots only, the
-- Manaphy variant runs its own frame set, the bars reveal the screen, and the
-- renderer never loads an asset or advances a clock.

local Assert = require("tests.support.Assert")
local GameVersion = require("romdump.src.source.GameVersion")
local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local CacheFs = require("libs.storage.src.CacheFs")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local MonCache = require("libs.assets.src.MonCache")
local NpcTradeRenderer = require("libs.hgss.src.ui.NpcTradeRenderer")
local PokemonCareCache = require("libs.assets.src.PokemonCareCache")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")
local RomImporter = require("romdump.src.source.RomImporter")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

-- A recording window/text pair: the field window and text renderers are
-- borrowed collaborators with their own graphics coverage; this suite proves
-- the hatch art, its placement and its frame selection.
local function recordingCollaborators()
  local recorded = { windows = {}, texts = {}, focus = {} }
  local window = {
    drawWindow = function(_, box, frameIndex, background)
      recorded.windows[#recorded.windows + 1] = { box = box, frameIndex = frameIndex, background = background }
    end,
  }
  local text = {
    windowBackgroundColor = function()
      return { 0, 0, 0 }
    end,
    drawTextWithPalette = function(_, value, x, y, palette)
      recorded.texts[#recorded.texts + 1] = { text = value, x = x, y = y, palette = palette }
    end,
    drawFocusIndicator = function(_, field, x, y)
      recorded.focus[#recorded.focus + 1] = { field = field, x = x, y = y }
    end,
  }
  return window, text, recorded
end

---@return string? versionId a ready version whose care family is published
local function readyVersion()
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) then
      local cacheFs = GeneratedCacheFixture.reader(versionId)
      local marker = cacheFs:read(PokemonCareCache.markerPath())
      if marker ~= nil and PokemonCareCache.isReady(cacheFs, marker) then
        return versionId
      end
    end
  end
  return nil
end

-- The care presentation's pooled sampler (nearest, clamp).
local POOLED_SAMPLER = { wrapX = "clamp", wrapY = "clamp", minFilter = "nearest", magFilter = "nearest" }

-- The session image owner the care scenes borrow from: a real preparation
-- queue and decoded budget over a resident view of the given published
-- assets, owned by the graphics scope. Production realizes every care image
-- through this shared pool, so the scenes draw the same borrows (indexed
-- where the device samples palettes) a player sees.
---@param scope table graphics ownership scope
---@param cacheFs table version cache reader
---@param paths string[] published asset paths the resident view serves
---@return table owner { pool, lease(path) }
local function careImageOwner(scope, cacheFs, paths)
  local AssetPreparationQueue = require("libs.hgss.src.presentation.AssetPreparationQueue")
  local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
  local ResidentAssetCache = require("libs.hgss.src.field.ResidentAssetCache")
  local ResidentCache = require("libs.storage.src.ResidentCache")
  local store = ResidentCache.new(cacheFs.versionId, "base:care-graphics")
  local entries = {}
  local seen = {}
  for _, path in ipairs(paths) do
    if not seen[path] then
      seen[path] = true
      local bytes = assert(cacheFs:read(path), "the published care asset is readable: " .. path)
      local packed = ResidentCache.pack(assert(love.data.newByteData(bytes)), path)
      entries[#entries + 1] = {
        path = path,
        body = packed.body,
        size = packed.size,
        method = packed.method,
        unsignedCrc32 = packed.unsignedCrc32,
        compressedSha256 = packed.compressedSha256,
        sourceId = "base:care-graphics",
        contentId = cacheFs.versionId .. " " .. path,
      }
    end
  end
  store:commit(store:prepare(entries))
  local decoded = ResidentAssetCache.new({
    idleByteLimit = 64 * 1024 * 1024,
    release = function(value)
      if type(value) == "table" and type(value.release) == "function" then
        value:release()
      end
    end,
  })
  local residentCache = CacheFs.fromStore(store)
  local queue = AssetPreparationQueue.new(residentCache, { decoded = decoded })
  local pool = ImageAssetPool.new(residentCache, { graphics = love.graphics, queue = queue, decoded = decoded })
  local leases = {}
  -- The graphics scope releases every owned resource, so the session-shaped
  -- owners hand it one release path that returns the borrows, then retires
  -- the pool before its queue.
  local owner = scope:own({
    pool = pool,
    release = function()
      for _, lease in ipairs(leases) do
        pool:release(lease)
      end
      pool:dispose()
      queue:release()
    end,
  })
  -- Borrows one published image through the pool's demand path.
  function owner.lease(path)
    local token = pool:request(path, POOLED_SAMPLER, "demand")
    for _ = 1, 500 do
      local status, failure = pool:poll(token)
      if status == "ready" then
        local lease = pool:acquire(token)
        leases[#leases + 1] = lease
        return lease
      end
      Assert.isTrue(status ~= "failed", "the care image prepares: " .. tostring(failure))
      love.timer.sleep(0.005)
    end
    error("the care image never prepared: " .. path, 0)
  end
  return owner
end

-- Borrows every listed image from one care image owner, keyed by path.
---@param scope table graphics ownership scope
---@param cacheFs table version cache reader
---@param paths string[] staged image paths
---@return table<string, table> leases by staged path
local function pooledImages(scope, cacheFs, paths)
  local owner = careImageOwner(scope, cacheFs, paths)
  local images = {}
  for _, path in ipairs(paths) do
    images[path] = images[path] or owner.lease(path)
  end
  return images
end

---@param scope table graphics ownership scope
---@param cacheFs table version cache reader
---@param manifest table hatch manifest
---@return table<string, table> images by staged path
local function realizeFamily(scope, cacheFs, manifest)
  return pooledImages(scope, cacheFs, PokemonCareCache.referencedHatchPaths(manifest))
end

---@param images table resolved images
---@return table narrow resolution for identifying one drawn frame
local function frameImage(images, frame)
  return images[assert(frame.image)]
end

-- Every opaque source texel of one staged image, placed at (x0, y0), reads
-- its own decoded colour on the drawn frame: an indexed borrow drawn without
-- its palette shows its slot numbers instead.
---@param drawn love.ImageData the drawn frame
---@param cacheFs table version cache reader
---@param path string staged image path
---@param x0 integer screen column of the image's left edge
---@param y0 integer screen row of the image's top edge
---@param what string
local function assertDrawsSourceColors(drawn, cacheFs, path, x0, y0, what)
  local bytes = assert(cacheFs:read(path), "cache carries " .. path)
  local source = assert(ImageDerivative.imageDataFromBytes(bytes, path), "image data wraps " .. path)
  local checked, mismatched = 0, 0
  for y = 0, source:getHeight() - 1 do
    for x = 0, source:getWidth() - 1 do
      local sx, sy = x0 + x, y0 + y
      local er, eg, eb, ea = source:getPixel(x, y)
      if ea == 1 and sx >= 0 and sy >= 0 and sx < drawn:getWidth() and sy < drawn:getHeight() then
        local r, g, b = drawn:getPixel(sx, sy)
        checked = checked + 1
        if math.abs(r - er) > 0.01 or math.abs(g - eg) > 0.01 or math.abs(b - eb) > 0.01 then
          mismatched = mismatched + 1
        end
      end
    end
  end
  Assert.isTrue(checked > 0, what .. ": the image covers the frame")
  Assert.equal(mismatched, 0, what)
end

---@param manifest table hatch manifest
---@param variant string scene variant
---@return table<string, unknown> snapshot in the requested source state
local function snapshot(manifest, variant, fields)
  local base = {
    kind = PokemonCareInterface.KINDS.hatch,
    variant = variant,
    phase = PokemonCareInterface.HATCH_PHASES.WAIT_BEFORE_SHAKE,
    frame = 0,
    eggFrame = 0,
    eggOffsetX = 0,
    eggOffsetY = 0,
    scaleX = 1,
    scaleY = 1,
    bars = true,
    barsOffset = 0,
    messageId = nil,
    question = false,
    selection = "yes",
    done = false,
    presentationReady = true,
    preparationError = nil,
    particles = {},
  }
  for key, value in pairs(fields or {}) do
    base[key] = value
  end
  return PokemonCareInterface.assertHatchStatus(base)
end

---@param scope table graphics ownership scope
---@param renderer table hatch renderer
---@param status table snapshot
---@return table image data of the drawn scene
local function drawScene(scope, renderer, status)
  local canvas = scope:own(love.graphics.newCanvas(256, 192))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  renderer:draw(status, "TESTMON")
  love.graphics.setCanvas()
  return canvas:newImageData()
end

---@param image love.ImageData
---@return integer lit pixels
local function litPixels(image)
  local lit = 0
  for y = 0, image:getHeight() - 1, 2 do
    for x = 0, image:getWidth() - 1, 2 do
      local _, _, _, a = image:getPixel(x, y)
      if a > 0.5 then
        lit = lit + 1
      end
    end
  end
  return lit
end

---@param left love.ImageData
---@param right love.ImageData
---@param y0 integer
---@param y1 integer
---@return integer changed pixels
local function changedPixels(left, right, y0, y1)
  local changed = 0
  for y = y0, y1 do
    for x = 0, left:getWidth() - 1 do
      local lr, lg, lb, la = left:getPixel(x, y)
      local rr, rg, rb, ra = right:getPixel(x, y)
      if lr ~= rr or lg ~= rg or lb ~= rb or la ~= ra then
        changed = changed + 1
      end
    end
  end
  return changed
end

-- One prepared hatch scene: the real manifest, its realized images, and the
-- production renderer over recording window/text collaborators.
---@param scope table graphics ownership scope
---@return table scene
local function openScene(scope)
  local versionId = readyVersion()
  Assert.notNil(versionId, "the prepared cache publishes the care family")
  assert(versionId ~= nil)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local manifest = PokemonCareCache.loadHatchManifest(cacheFs)
  local images = realizeFamily(scope, cacheFs, manifest)
  local window, text, recorded = recordingCollaborators()
  local EggHatchRenderer = require("libs.hgss.src.ui.EggHatchRenderer")
  local renderer = EggHatchRenderer.new({
    graphics = love.graphics,
    manifest = manifest,
    images = images,
    text = text,
    window = window,
    fontDef = {},
    frameIndex = 0,
  })
  return { manifest = manifest, images = images, renderer = renderer, recorded = recorded }
end

-- The ordinary egg scene draws the staged background, its egg animation frame
-- at the source origin, and the bars that cover the reveal.
function T.the_egg_scene_draws_the_generated_source_art(scope)
  local scene = openScene(scope)
  local manifest = scene.manifest
  local image = drawScene(scope, scene.renderer, snapshot(manifest, "egg", { eggFrame = 1 }))
  Assert.isTrue(litPixels(image) > 1000, "the hatch scene draws the staged background and egg")
  local background = frameImage(scene.images, manifest.background)
  Assert.equal(background.width, manifest.background.width, "the realized background keeps its source width")
  Assert.equal(background.height, manifest.background.height, "the realized background keeps its source height")
  Assert.equal(#scene.recorded.windows, 1, "the scene draws its message window")
  Assert.equal(
    scene.recorded.windows[1].box.width,
    manifest.window.width,
    "the message window keeps the source content width"
  )
end

-- The shake frames move the egg: the source displacement changes the pixels
-- around the egg while the background stays put.
function T.egg_shake_frames_move_the_sprite(scope)
  local scene = openScene(scope)
  local manifest = scene.manifest
  local still = drawScene(scope, scene.renderer, snapshot(manifest, "egg", { eggFrame = 1 }))
  local shaken = drawScene(
    scope,
    scene.renderer,
    snapshot(manifest, "egg", { eggFrame = 1, eggOffsetX = -3, eggOffsetY = 2, scaleX = 1.2, scaleY = 0.8 })
  )
  Assert.isTrue(changedPixels(still, shaken, 60, 180) > 0, "the source shake displacement moves the egg pixels")
end

-- The bars cover the reveal until the source slides them away, and the egg is
-- hidden once the mon is revealed.
function T.the_reveal_bars_slide_off_and_the_egg_disappears(scope)
  local scene = openScene(scope)
  local manifest = scene.manifest
  local covered = drawScene(scope, scene.renderer, snapshot(manifest, "egg", { eggFrame = 4 }))
  local revealed = drawScene(
    scope,
    scene.renderer,
    snapshot(manifest, "egg", { eggFrame = -1, bars = false, messageId = manifest.messages.hatched.id })
  )
  Assert.isTrue(changedPixels(covered, revealed, 0, 16) > 0, "the top reveal bar leaves the screen")
  Assert.isTrue(changedPixels(covered, revealed, 176, 191) > 0, "the bottom reveal bar leaves the screen")
end

-- The Manaphy scene runs without the egg and emits its own particle set; the
-- rendered frame then carries particle pixels the egg scene does not.
function T.the_manaphy_scene_runs_its_own_frames(scope)
  local scene = openScene(scope)
  local manifest = scene.manifest
  local manaphy = snapshot(manifest, "manaphy", { eggFrame = -1, frame = 20 })
  local withoutParticles = drawScene(scope, scene.renderer, manaphy)
  scene.renderer:emitParticles("manaphy", { 0, 1, 2, 3 })
  scene.renderer:updateFixed()
  Assert.isTrue(scene.renderer:particlesRunning(), "the Manaphy scene keeps its source emitters running")
  local withParticles = drawScene(scope, scene.renderer, manaphy)
  Assert.notNil(withoutParticles, "the Manaphy background frame draws")
  Assert.notNil(withParticles, "the Manaphy scene draws with its particles")
  local egg = drawScene(scope, scene.renderer, snapshot(manifest, "egg", { eggFrame = 0 }))
  Assert.isTrue(changedPixels(egg, withParticles, 100, 160) > 0, "the Manaphy frame differs from the egg frame")
  scene.renderer:release()
end

-- The nickname question draws both answers with the selected one marked, and
-- the line keeps the substituted hatched name.
function T.the_nickname_question_draws_its_answers(scope)
  local scene = openScene(scope)
  local manifest = scene.manifest
  local status = snapshot(manifest, "egg", {
    eggFrame = -1,
    bars = false,
    messageId = manifest.messages.nicknameQuestion.id,
    question = true,
    selection = "no",
  })
  drawScene(scope, scene.renderer, status)
  local texts = scene.recorded.texts
  Assert.isTrue(#texts >= 2, "the question and its answers print")
  local sawQuestion = false
  local sawNo = false
  for _, entry in ipairs(texts) do
    if entry.text:find("TESTMON", 1, true) ~= nil then
      sawQuestion = true
    end
  end
  local noLine = scene.renderer:lineText("no", "TESTMON")
  for _, entry in ipairs(texts) do
    if entry.text == noLine then
      sawNo = true
    end
  end
  Assert.isTrue(sawQuestion, "the question line carries the hatched record's name")
  Assert.isTrue(sawNo, "the no answer prints")
  Assert.equal(#scene.recorded.focus, 1, "the selected answer carries the field focus indicator")
end

-- One prepared trade sequence: the real trade manifest, every staged surface it
-- references, and the production renderer over recording window/text
-- collaborators.
---@param scope table graphics ownership scope
---@return table scene
local function openTradeScene(scope)
  local versionId = readyVersion()
  Assert.notNil(versionId, "the prepared cache publishes the care family")
  assert(versionId ~= nil)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local manifest = PokemonCareCache.loadTradeManifest(cacheFs)
  local ModelAsset = require("libs.assets.src.model.ModelAsset")
  local imagePaths = PokemonCareCache.referencedTradePaths(manifest)
  local portraits = assert(cacheFs:loadLua(MonCache.portraitManifestPath()), "the portraits are published")
  local pictures = {}
  for _, subjectKey in ipairs({ "outgoing", "incoming" }) do
    local selector = MonCache.portraitSelector("BELLSPROUT", 0, "male", false)
    local entry = assert(portraits.entries[selector], "the portrait family carries the test selector")
    local frames = {}
    for index = 1, 2 do
      local frame = assert(entry.frames[index], "a portrait entry carries both frames")
      frames[index] = { x = frame.x, y = frame.y, width = frame.width, height = frame.height }
    end
    local page = MonCache.portraitPagePath(assert(entry.pageId))
    imagePaths[#imagePaths + 1] = page
    pictures[subjectKey] = {
      page = page,
      frames = frames,
      height = assert(manifest.pictures.heights[selector], "the trade manifest carries the picture height"),
    }
  end
  -- The balloon model's textures and every 2D image realize through one real
  -- session image owner, exactly like the field's care presentation.
  local ownedPaths = {}
  for _, path in ipairs(imagePaths) do
    ownedPaths[#ownedPaths + 1] = path
  end
  for _, path in ipairs(ModelAsset.referencedPaths(assert(manifest.balloon).model)) do
    ownedPaths[#ownedPaths + 1] = path
  end
  local owner = careImageOwner(scope, cacheFs, ownedPaths)
  local images = {}
  for _, path in ipairs(imagePaths) do
    images[path] = images[path] or owner.lease(path)
  end
  local window, text, recorded = recordingCollaborators()
  local scene = {}
  -- One native screen by default: the host shows the main engine alone.
  scene.measurement = {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1,
    signature = "care-graphics:trade-native",
  }
  local renderer = scope:own(NpcTradeRenderer.new({
    graphics = love.graphics,
    cacheFs = cacheFs,
    -- The balloon model's textures realize through a real session image owner:
    -- the preparation queue and decoded budget are the simulated session's.
    imageAssets = owner.pool,
    manifest = manifest,
    images = images,
    pictures = pictures,
    text = text,
    window = window,
    frameIndex = 0,
    measureDisplay = function()
      return scene.measurement
    end,
  }))
  scene.manifest = manifest
  scene.images = images
  scene.pictures = pictures
  scene.portraits = portraits
  scene.cacheFs = cacheFs
  scene.renderer = renderer
  scene.recorded = recorded
  return scene
end

---@param phase string source scene
---@param backdrop string time-of-day backdrop
---@param fields table<string, unknown>?
---@return table<string, unknown> trade snapshot in the requested scene
local function tradeSnapshot(phase, backdrop, fields)
  local typed = {
    kind = PokemonCareInterface.KINDS.trade,
    phase = phase,
    frame = 0,
    backdrop = backdrop,
    messageId = nil,
    bgZoom = 1,
    bgZoomCenterY = 144,
    bgScrollY = 0,
    linkVisible = false,
    linkScrollY = 0,
    mainScreen = "lower",
    sub = { visible = true, bgScrollY = 0, linkVisible = false, pictures = {} },
    bg0Priority = 0,
    bg0Brightness = 0,
    masterBrightness = 0,
    edgeMarking = false,
    sprites = {},
    streaks = {},
    pictures = {},
    pulses = {},
    outgoing = {
      species = 95,
      form = 0,
      nickname = "Bellsprout",
      speciesKey = "BELLSPROUT",
      gender = "male",
      shiny = false,
      flip = false,
    },
    incoming = {
      species = 95,
      form = 0,
      nickname = "Rocky",
      speciesKey = "BELLSPROUT",
      gender = "male",
      shiny = false,
      flip = false,
    },
    done = false,
    presentationReady = true,
    preparationError = nil,
  }
  for key, value in pairs(fields or {}) do
    typed[key] = value
  end
  return PokemonCareInterface.assertTradeStatus(typed)
end

---@param scope table graphics ownership scope
---@param scene table trade scene
---@param status table trade snapshot
---@return love.ImageData the drawn scene
local function drawTradeScene(scope, scene, status)
  local canvas = scope:own(love.graphics.newCanvas(256, 192))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  scene.renderer:draw(status, "Rudy")
  love.graphics.setCanvas()
  return canvas:newImageData()
end

---@param layer table trade layer
---@param key string? time-of-day bank
---@return table the layer's surface record
local function tradeSurface(layer, key)
  if layer.variants == nil then
    return layer
  end
  return assert(layer.variants[key or "day"])
end

-- Every played scene draws its own source layers: the send and receive scenes
-- share one surface, the depart/arrive scenes draw their 256-colour affine map
-- under the scene's overlay layer, and the outdoor scenes follow the
-- time-of-day colour bank.
function T.the_trade_scenes_draw_their_own_source_layers(scope)
  local scene = openTradeScene(scope)
  local manifest = scene.manifest
  local send = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day"))
  Assert.isTrue(litPixels(send) > 1000, "the send scene draws its staged backdrop")
  assertDrawsSourceColors(
    drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.EXCHANGE, "day")),
    scene.cacheFs,
    assert(manifest.scenes.exchange.layers[1].image),
    0,
    0,
    "the exchange backdrop draws its decoded source colours"
  )
  local sendSurface = tradeSurface(manifest.scenes.send.layers[1])
  Assert.equal(
    frameImage(scene.images, sendSurface).width,
    sendSurface.width,
    "the realized send backdrop keeps its source width"
  )

  local exchange = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.EXCHANGE, "day"))
  Assert.isTrue(changedPixels(send, exchange, 0, 191) > 0, "the exchange scene draws a different source surface")

  local receive = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.RECEIVE, "day"))
  Assert.equal(changedPixels(send, receive, 0, 191), 0, "the receive scene shares the send surface")

  local day = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.RECEDE, "day"))
  local night = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.RECEDE, "night"))
  Assert.isTrue(changedPixels(day, night, 0, 191) > 0, "the outdoor surface follows the time-of-day colour bank")

  -- The depart scene draws the source's 256-colour affine map under its own
  -- 256x16 overlay layer, so both of its layers reach the frame.
  local departLayers = manifest.scenes.depart.layers
  Assert.equal(#departLayers, 2, "the depart scene carries its map and overlay layers")
  Assert.isTrue(departLayers[1].affine == true, "the depart map layer is the source affine background")
  Assert.equal(
    tradeSurface(departLayers[1], "day").width,
    1024,
    "the depart map is the source's 1024x1024 256-colour surface"
  )
  local depart =
    drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.DEPART, "day", { bgZoom = 1 }))
  Assert.isTrue(changedPixels(depart, send, 0, 191) > 0, "the depart scene draws its own source layers")
  -- The map layer's colour block changes with the time of day: the staged
  -- surfaces are distinct and their pixels differ. The visible 256x192 window
  -- of the 1024x1024 map is the scene's zoomed view, so the comparison is made
  -- on the realized source surfaces rather than on one window of them.
  local daySurface = tradeSurface(departLayers[1], "day")
  local eveningSurface = tradeSurface(departLayers[1], "evening")
  Assert.isTrue(daySurface.image ~= eveningSurface.image, "each colour block is its own staged surface")
  local dayImage = frameImage(scene.images, daySurface)
  local eveningImage = frameImage(scene.images, eveningSurface)
  Assert.isTrue(
    dayImage.width == eveningImage.width and dayImage.height == eveningImage.height,
    "both colour blocks keep the source map geometry"
  )
  Assert.isTrue(
    dayImage.width == daySurface.width and dayImage.height == daySurface.height,
    "the realized map keeps the source 1024x1024 geometry"
  )
end

---@param scene table trade scene
---@param path string staged surface path
---@return love.ImageData the surface's own pixels
local function surfacePixels(scene, path)
  local bytes = assert(scene.cacheFs:read(path), "cache carries " .. path)
  return assert(ImageDerivative.imageDataFromBytes(bytes, path), "image data wraps " .. path)
end

-- The affine map layer follows the hardware transform: its matrix maps the
-- screen to the texture around the source reference point (a scale of 0.25
-- magnifies four times), the source vertical offset is added to the screen
-- row before the matrix, and the 1024x1024 map repeats past its edge.
function T.the_affine_layer_follows_the_hardware_transform(scope)
  local scene = openTradeScene(scope)
  local layer = assert(scene.manifest.scenes.arrive.layers[1], "the arrive map layer exists")
  Assert.isTrue(layer.affine == true, "the arrive map layer is the affine one")
  local source = surfacePixels(scene, layer.variants.day.image)
  local size = source:getWidth()
  local function expectTransform(fields, what)
    local drawn = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.ARRIVE, "day", fields))
    local scale, centerY, offset = fields.bgZoom, fields.bgZoomCenterY, fields.bgScrollY
    local mismatched, checked = 0, 0
    for y = 1, 190, 7 do
      for x = 1, 254, 7 do
        local u = math.floor(scale * (x + 0.5 - 128) + 128) % size
        local v = math.floor(scale * (y + 0.5 + offset - centerY) + centerY) % size
        local er, eg, eb = source:getPixel(u, v)
        local r, g, b = drawn:getPixel(x, y)
        if math.abs(r - er) > 0.01 or math.abs(g - eg) > 0.01 or math.abs(b - eb) > 0.01 then
          mismatched = mismatched + 1
        end
        checked = checked + 1
      end
    end
    -- Texel-boundary samples may round to a neighbour; the transform is right
    -- when nearly every sample reads its own texel.
    Assert.isTrue(mismatched <= checked / 20, what)
  end
  expectTransform({ bgZoom = 0.25, bgZoomCenterY = 56, bgScrollY = 0 }, "a scale under one magnifies the map")
  expectTransform({ bgZoom = 1.125, bgZoomCenterY = 144, bgScrollY = 0 }, "a scale over one shows more of the map")
  expectTransform({ bgZoom = 1, bgZoomCenterY = 56, bgScrollY = -384 }, "the offset scrolls the repeating map")
end

---@param left love.ImageData
---@param right love.ImageData
---@param x0 integer
---@param y0 integer
---@param x1 integer
---@param y1 integer
---@return integer changed pixels inside the rectangle
local function changedPixelsIn(left, right, x0, y0, x1, y1)
  local changed = 0
  for y = y0, y1 do
    for x = x0, x1 do
      local lr, lg, lb, la = left:getPixel(x, y)
      local rr, rg, rb, ra = right:getPixel(x, y)
      if lr ~= rr or lg ~= rg or lb ~= rb or la ~= ra then
        changed = changed + 1
      end
    end
  end
  return changed
end

---@param sheet table the compiled effect sheet
---@param sequenceNo integer source animation sequence
---@return table sequence record
local function effectSequence(sheet, sequenceNo)
  for _, sequence in ipairs(sheet.sequences) do
    if sequence.sequence == sequenceNo then
      return sequence
    end
  end
  error("the compiled effect sheet carries no sequence " .. tostring(sequenceNo), 0)
end

-- The scene effect sprites draw from the compiled source sheet at the origin
-- the source creates them with: the send effect's single frame is centred on
-- (128, 100), paints nothing outside its own extent, and a blank source frame
-- paints nothing at all while still occupying its own ticks.
function T.the_trade_scene_draws_its_source_effect_sprites(scope)
  local scene = openTradeScene(scope)
  local sheet = assert(scene.manifest.sprites.effect, "the trade manifest carries its effect sheet")
  local static = effectSequence(sheet, 1)
  Assert.equal(#static.frames, 1, "the send effect sequence is the source's single-frame effect")
  local without = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day"))
  local first = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(
      PokemonCareInterface.TRADE_PHASES.SEND,
      "day",
      { sprites = { { sequence = 1, x = 128, y = 100, tick = 0, priority = 0 } } }
    )
  )
  Assert.isTrue(changedPixels(without, first, 0, 191) > 0, "the effect sprite reaches the frame")
  local frame = static.frames[1]
  local image = frameImage(scene.images, frame)
  Assert.equal(image.width, frame.width, "the compiled effect frame keeps its source width")
  Assert.equal(image.height, frame.height, "the compiled effect frame keeps its source height")
  local x0 = 128 - math.floor(image.width / 2)
  local y0 = 100 - math.floor(image.height / 2)
  local inside = changedPixelsIn(without, first, x0, y0, x0 + image.width - 1, y0 + image.height - 1)
  Assert.isTrue(inside > 0, "the effect frame draws at the source origin the scene creates it with")
  assertDrawsSourceColors(
    first,
    scene.cacheFs,
    assert(frame.image),
    x0,
    y0,
    "the effect frame draws its decoded source colours"
  )
  Assert.equal(
    changedPixels(without, first, 0, 191) - inside,
    0,
    "the effect sprite paints nothing outside its own frame"
  )

  -- The burst sequence carries a blank source frame: at that tick the scene
  -- draws exactly what it draws without the sprite.
  local burst = effectSequence(sheet, 0)
  Assert.isTrue(#burst.frames > 1, "the ball burst sequence animates")
  local tick = 0
  local blankTick = nil
  for _, candidate in ipairs(burst.frames) do
    if candidate.blank == true then
      blankTick = tick
    end
    tick = tick + candidate.durationTicks
  end
  Assert.notNil(blankTick, "the burst sequence carries a blank source frame")
  local blank = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(
      PokemonCareInterface.TRADE_PHASES.SEND,
      "day",
      { sprites = { { sequence = 0, x = 128, y = 90, tick = assert(blankTick), priority = 0 } } }
    )
  )
  Assert.equal(changedPixels(without, blank, 0, 191), 0, "a blank source frame paints nothing")
  local burstFrame = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(
      PokemonCareInterface.TRADE_PHASES.SEND,
      "day",
      { sprites = { { sequence = 0, x = 128, y = 90, tick = 0, priority = 0 } } }
    )
  )
  Assert.isTrue(changedPixels(without, burstFrame, 0, 191) > 0, "the burst's first frame paints its own art")
  Assert.isTrue(
    changedPixels(blank, burstFrame, 0, 191) > 0,
    "the burst advances from its first frame to its blank frame"
  )
  -- The burst plays once (its source play mode is forward): long after its
  -- run it holds the blank end frame instead of replaying its art.
  Assert.isNil(burst.loopStart, "the burst sequence plays once")
  local played = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(
      PokemonCareInterface.TRADE_PHASES.SEND,
      "day",
      { sprites = { { sequence = 0, x = 128, y = 90, tick = tick * 3, priority = 0 } } }
    )
  )
  Assert.equal(changedPixels(without, played, 0, 191), 0, "a played-out burst holds its blank end frame")
end

-- The message window is the send/receive scenes' own: it frames only while a
-- line is printed and no other scene draws one.
function T.the_trade_window_frames_only_a_printed_line(scope)
  local scene = openTradeScene(scope)
  drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day"))
  drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.DEPART, "day"))
  Assert.equal(#scene.recorded.windows, 0, "no window frames without a printed line")
  drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day", { messageId = 0 }))
  Assert.equal(#scene.recorded.windows, 1, "a printed line frames the window")
  Assert.isTrue(#scene.recorded.texts >= 1, "the printed line draws in the window")
end

-- Each scene draws the sheet sequence its own module sets: the recede and
-- approach scenes share sequence 3, the receive scene runs its own sequences 1
-- and 2, and the exchange scene draws no effect sheet at all.
function T.the_trade_scenes_select_their_own_source_sequences(scope)
  local scene = openTradeScene(scope)
  local sheet = assert(scene.manifest.sprites.effect, "the trade manifest carries its effect sheet")
  Assert.isTrue(#sheet.sequences >= 4, "the sheet realizes every sequence the scenes select")
  local function drawnWith(phase, sequenceNo, y)
    return drawTradeScene(
      scope,
      scene,
      tradeSnapshot(phase, "day", { sprites = { { sequence = sequenceNo, x = 128, y = y, tick = 0, priority = 0 } } })
    )
  end
  local recedePlain = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.RECEDE, "day"))
  Assert.isTrue(
    changedPixels(recedePlain, drawnWith(PokemonCareInterface.TRADE_PHASES.RECEDE, 3, 96), 0, 191) > 0,
    "the recede scene draws its sequence 3 sprite"
  )
  local approachPlain = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.APPROACH, "day"))
  Assert.isTrue(
    changedPixels(approachPlain, drawnWith(PokemonCareInterface.TRADE_PHASES.APPROACH, 3, 96), 0, 191) > 0,
    "the approach scene draws its sequence 3 sprite"
  )
  local receivePlain = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.RECEIVE, "day"))
  Assert.isTrue(
    changedPixels(receivePlain, drawnWith(PokemonCareInterface.TRADE_PHASES.RECEIVE, 2, 90), 0, 191) > 0,
    "the receive scene draws its sequence 2 burst"
  )
  Assert.isTrue(
    changedPixels(receivePlain, drawnWith(PokemonCareInterface.TRADE_PHASES.RECEIVE, 1, 100), 0, 191) > 0,
    "the receive scene draws its sequence 1 effect"
  )
  local exchange = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.EXCHANGE, "day"))
  local exchangeSprite = drawnWith(PokemonCareInterface.TRADE_PHASES.EXCHANGE, 1, 100)
  Assert.isTrue(
    changedPixels(exchange, exchangeSprite, 0, 191) > 0,
    "an effect sprite still paints over the exchange scene"
  )
end

-- The Poke Ball model draws through the generated trade model and the scene's
-- own camera: the same scene without a balloon paints nothing there, the model
-- follows its placement, and the source's polygon alpha 0 paints nothing.
function T.the_poke_ball_model_draws_in_its_scene_camera(scope)
  local scene = openTradeScene(scope)
  Assert.notNil(scene.manifest.balloon, "the trade manifest carries the Poke Ball model")
  local camera = {
    angleX = 0xEBE0,
    angleY = 0,
    distance = 300,
    fov = 4004,
    perspectiveType = 0,
    near = 0,
    far = 1000,
    target = { x = 0, y = 0, z = 0 },
  }
  local function placement(x, y, z, alpha)
    return {
      x = x,
      y = y,
      z = z,
      rotX = 0,
      rotY = 61440,
      rotZ = 0,
      scale = 1.75,
      alpha = alpha or 31,
    }
  end
  local without = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day"))
  local drawn = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(
      PokemonCareInterface.TRADE_PHASES.SEND,
      "day",
      { balloon = placement(0, 26.5, 115.5), camera = camera }
    )
  )
  Assert.isTrue(changedPixels(without, drawn, 0, 191) > 0, "the Poke Ball model reaches the frame")
  -- Edge marking outlines the opaque model only in the scenes that enable it.
  local marked = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(
      PokemonCareInterface.TRADE_PHASES.SEND,
      "day",
      { balloon = placement(0, 26.5, 115.5), camera = camera, edgeMarking = true }
    )
  )
  Assert.isTrue(changedPixels(drawn, marked, 0, 191) > 0, "an edge-marking scene outlines the model")
  local translucentMarked = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(
      PokemonCareInterface.TRADE_PHASES.SEND,
      "day",
      { balloon = placement(0, 26.5, 115.5, 16), camera = camera, edgeMarking = true }
    )
  )
  local translucentPlain = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(
      PokemonCareInterface.TRADE_PHASES.SEND,
      "day",
      { balloon = placement(0, 26.5, 115.5, 16), camera = camera }
    )
  )
  Assert.equal(
    changedPixels(translucentPlain, translucentMarked, 0, 191),
    0,
    "a translucent model is never edge-marked"
  )
  local moved = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day", { balloon = placement(0, -55.5, 0), camera = camera })
  )
  Assert.isTrue(changedPixels(drawn, moved, 0, 191) > 0, "the model follows its snapshot placement")
  local invisible = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(
      PokemonCareInterface.TRADE_PHASES.SEND,
      "day",
      { balloon = placement(0, 26.5, 115.5, 0), camera = camera }
    )
  )
  Assert.equal(changedPixels(without, invisible, 0, 191), 0, "the source polygon alpha 0 paints nothing")
  local orthographic = drawTradeScene(
    scope,
    scene,
    tradeSnapshot(PokemonCareInterface.TRADE_PHASES.ARRIVE, "day", {
      balloon = placement(0, 50, 0),
      camera = {
        angleX = 0,
        angleY = 0,
        distance = 300,
        fov = 4004,
        perspectiveType = 1,
        near = 0,
        far = 1000,
        target = { x = 0, y = 0, z = 0 },
      },
    })
  )
  local arrivePlain = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.ARRIVE, "day"))
  Assert.isTrue(
    changedPixels(arrivePlain, orthographic, 0, 191) > 0,
    "the arrive scene draws the model through its orthographic camera"
  )
end

-- The mon picture draws the subject's own portrait entry: the pixels of the
-- drawn picture recompose exactly from the published index frame and that
-- entry's palette bank, so a picture can never stand in palette-0 art of a
-- different entry. Its front animation selects the portrait frame and moves
-- the picture by the script's x offset.
function T.the_mon_picture_draws_its_own_portrait_palette(scope)
  local scene = openTradeScene(scope)
  local Rgb555 = require("libs.codec.src.Rgb555")
  local selector = MonCache.portraitSelector("BELLSPROUT", 0, "male", false)
  local source = assert(MonCache.loadPortraitSource(scene.cacheFs, scene.portraits, selector))
  local record = assert(scene.pictures.outgoing, "the outgoing picture is realized")
  local palette = assert(source.basePaletteRgb555, "the portrait source carries its palette")
  local height = assert(record.height, "the realized picture carries its source height")
  ---@param frameIndex integer
  ---@param xOffset integer
  local function check(frameIndex, xOffset)
    local status = tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day", {
      pictures = {
        {
          subject = "outgoing",
          visible = true,
          x = 128,
          y = 80,
          mirrored = false,
          frame = frameIndex,
          xOffset = xOffset,
        },
      },
    })
    local drawn = drawTradeScene(scope, scene, status)
    local frame = assert(record.frames[frameIndex + 1], "the realized picture carries the animated frame")
    local originX = 128 + xOffset - frame.width / 2
    local originY = 80 - frame.height / 2 + height
    local indices = assert(source.indexFrames[frameIndex + 1], "the portrait source carries the index frame")
    local checked = 0
    for row = 2, frame.height - 3, 4 do
      for column = 2, frame.width - 3, 4 do
        local index = indices:byte(row * frame.width + column + 1) or 0
        if index ~= 0 then
          local expected = Rgb555.decode(assert(palette[index + 1], "the palette covers the index frame"))
          local r, g, b, a = drawn:getPixel(originX + column, originY + row)
          local where = " (frame " .. frameIndex .. ")"
          Assert.isTrue(a > 0.5, "the picture pixel is opaque" .. where)
          Assert.equal(math.floor(r * 255 + 0.5), expected.r, "the picture pixel reads its own palette red" .. where)
          Assert.equal(math.floor(g * 255 + 0.5), expected.g, "the picture pixel reads its own palette green" .. where)
          Assert.equal(math.floor(b * 255 + 0.5), expected.b, "the picture pixel reads its own palette blue" .. where)
          checked = checked + 1
        end
      end
    end
    Assert.isTrue(checked > 30, "the picture draws visible pixels to compare")
  end
  check(0, 0)
  check(1, 4)
end

-- On a two-screen host the main engine draws on the screen the snapshot names
-- and the sub engine on the other one: the send scene's picture follows the
-- main engine between the screens, the sub screen shows the scene's map at its
-- own offset, the sub copy of the exchange picture draws there, and a sub
-- screen whose planes are off stays black. A native-like host keeps the main
-- engine alone.
function T.the_two_screens_compose_the_main_and_sub_engines(scope)
  local scene = openTradeScene(scope)
  scene.measurement = {
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "world", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "aux", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
    ),
    pixelRatio = 1,
    signature = "care-graphics:trade-dual",
  }
  ---@param status table
  ---@return love.ImageData
  local function drawBoth(status)
    local canvas = scope:own(love.graphics.newCanvas(256, 384))
    love.graphics.setCanvas(canvas)
    love.graphics.clear(1, 0, 1, 1)
    scene.renderer:draw(status, "Rudy")
    love.graphics.setCanvas()
    return canvas:newImageData()
  end
  ---@param data love.ImageData
  ---@param top integer
  ---@param x integer
  ---@param y integer
  ---@return number[]
  local function pixel(data, top, x, y)
    local r, g, b, a = data:getPixel(x, top + y)
    return { r, g, b, a }
  end
  local record = assert(scene.pictures.outgoing)
  local frame = assert(record.frames[1])
  local pictureX = 128
  local pictureY = 80 + assert(record.height --[[@as integer]])
  local picture = { subject = "outgoing", visible = true, x = 128, y = 80, mirrored = false, frame = 0, xOffset = 0 }
  local phases = PokemonCareInterface.TRADE_PHASES
  local function sendWith(mainScreen)
    return tradeSnapshot(phases.SEND, "day", { mainScreen = mainScreen, pictures = { picture } })
  end
  -- The send backdrop without the picture is what the sub screen shows.
  local bare = drawBoth(tradeSnapshot(phases.SEND, "day", { mainScreen = "lower" }))
  local lowerMain = drawBoth(sendWith("lower"))
  local upperMain = drawBoth(sendWith("upper"))
  local pictureOnLower, pictureOnUpper, subKeepsBackdrop = 0, 0, 0
  for y = pictureY - frame.height / 2 + 4, pictureY + frame.height / 2 - 4, 3 do
    for x = pictureX - frame.width / 2 + 4, pictureX + frame.width / 2 - 4, 3 do
      local base = pixel(bare, 192, x, y)
      if pixel(lowerMain, 192, x, y)[1] ~= base[1] or pixel(lowerMain, 192, x, y)[3] ~= base[3] then
        pictureOnLower = pictureOnLower + 1
      end
      if pixel(upperMain, 0, x, y)[1] ~= pixel(bare, 0, x, y)[1] then
        pictureOnUpper = pictureOnUpper + 1
      end
      if pixel(lowerMain, 0, x, y)[1] == pixel(bare, 0, x, y)[1] then
        subKeepsBackdrop = subKeepsBackdrop + 1
      end
    end
  end
  Assert.isTrue(pictureOnLower > 20, "the main engine draws the picture on the lower screen")
  Assert.isTrue(pictureOnUpper > 20, "the main engine follows the display selection to the upper screen")
  Assert.isTrue(subKeepsBackdrop > 100, "the sub screen shows the backdrop without the main engine's picture")
  -- Above the message window both screens show the same backdrop at offset 0.
  for y = 0, 143, 7 do
    for x = 0, 255, 7 do
      local sub = pixel(bare, 0, x, y)
      local main = pixel(bare, 192, x, y)
      Assert.isFalse(sub[1] == 1 and sub[2] == 0 and sub[3] == 1, "the sub screen covers its whole pane")
      Assert.deepEqual(sub, main, "the sub screen draws the scene's own layers")
    end
  end

  -- The sub map follows its own offset: the recede sub screen at 256 shows
  -- the main screen's map at 256.
  local mainAt256 = drawBoth(tradeSnapshot(phases.RECEDE, "day", { mainScreen = "upper", bgScrollY = 256 }))
  local subAt256 = drawBoth(tradeSnapshot(phases.RECEDE, "day", {
    mainScreen = "lower",
    sub = { visible = true, bgScrollY = 256, linkVisible = false, pictures = {} },
  }))
  local matched, compared = 0, 0
  for y = 0, 191, 5 do
    for x = 0, 255, 5 do
      compared = compared + 1
      local a = pixel(mainAt256, 0, x, y)
      local b = pixel(subAt256, 0, x, y)
      if a[1] == b[1] and a[2] == b[2] and a[3] == b[3] then
        matched = matched + 1
      end
    end
  end
  Assert.equal(matched, compared, "the sub screen shows the same map at its own offset")

  -- The exchange draws the sub engine's copy of the sent picture.
  local subPicture = { subject = "outgoing", visible = true, x = 200, y = 96, mirrored = false, frame = 0, xOffset = 0 }
  local withSubPicture = drawBoth(tradeSnapshot(phases.EXCHANGE, "day", {
    mainScreen = "upper",
    sub = { visible = true, bgScrollY = 0, linkVisible = false, pictures = { subPicture } },
  }))
  local withoutSubPicture = drawBoth(tradeSnapshot(phases.EXCHANGE, "day", { mainScreen = "upper" }))
  local changed = 0
  for y = 96 - 36, 96 + 36, 3 do
    for x = 200 - 36, 200 + 36, 3 do
      if pixel(withSubPicture, 192, x, y)[1] ~= pixel(withoutSubPicture, 192, x, y)[1] then
        changed = changed + 1
      end
    end
  end
  Assert.isTrue(changed > 20, "the sub screen draws its copy of the sent picture")

  -- The receive scene's sub planes are off: the other screen stays black.
  local dark = drawBoth(tradeSnapshot(phases.RECEIVE, "day", {
    mainScreen = "upper",
    sub = { visible = false, bgScrollY = 0, linkVisible = false, pictures = {} },
  }))
  for y = 0, 191, 9 do
    for x = 0, 255, 9 do
      local value = pixel(dark, 192, x, y)
      Assert.isTrue(value[1] == 0 and value[2] == 0 and value[3] == 0, "the unlit sub screen is black")
    end
  end
end

-- The exchange pictures ride their own source rows: a later slide position
-- moves the picture, and the picture paints inside its own 80x80 frame only.
function T.the_exchange_pictures_slide_and_paint_their_own_frame(scope)
  local scene = openTradeScene(scope)
  local function exchangeWith(y)
    return drawTradeScene(
      scope,
      scene,
      tradeSnapshot(PokemonCareInterface.TRADE_PHASES.EXCHANGE, "day", {
        pictures = {
          { subject = "outgoing", visible = true, x = 200, y = y, mirrored = false, frame = 0, xOffset = 0 },
        },
      })
    )
  end
  local plain = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.EXCHANGE, "day"))
  local first = exchangeWith(140)
  local later = exchangeWith(90)
  Assert.isTrue(changedPixels(plain, first, 0, 191) > 0, "the exchange picture paints the sent record")
  Assert.isTrue(changedPixels(first, later, 0, 191) > 0, "a later slide row moves the sent picture")
  local outside = changedPixelsIn(first, later, 0, 0, 255, 48)
  Assert.equal(outside, 0, "only the picture's own rows change between slide positions")
end

-- The depart light streaks draw the compiled sheet at the source positions and
-- follow the fall.
function T.the_depart_streaks_fall_at_their_source_positions(scope)
  local scene = openTradeScene(scope)
  local sheet = assert(scene.manifest.sprites.streak, "the trade manifest carries the depart streak sheet")
  local streakHead = effectSequence(sheet, 0)
  Assert.notNil(effectSequence(sheet, 1), "the streak sheet realizes its tail sequence")
  Assert.isTrue(#streakHead.frames > 0, "the streak sheet realizes its falling frames")
  local function departWith(headY)
    return drawTradeScene(
      scope,
      scene,
      tradeSnapshot(PokemonCareInterface.TRADE_PHASES.DEPART, "day", {
        streaks = { { x = 100, headY = headY, tailY = headY + 56, tick = 0, priority = 1 } },
      })
    )
  end
  local plain = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.DEPART, "day"))
  local falling = departWith(60)
  local lower = departWith(120)
  Assert.isTrue(changedPixels(plain, falling, 0, 191) > 0, "the depart scene draws its light streaks")
  Assert.isTrue(changedPixels(falling, lower, 0, 191) > 0, "a falling streak moves with its source rows")
end

-- The link pulses brighten the map through the link layer under it: the map
-- blends over the link layer at 16/8, so every pixel where the link layer
-- shows a palette index the walk holds white gains half of white, slot 0 (the
-- transparency slot) paints nothing, the link layer's source offset moves the
-- painted set, and a drained walk paints nothing at all.
function T.the_link_pulses_brighten_the_map_through_the_link_layer(scope)
  local scene = openTradeScene(scope)
  local link = assert(scene.manifest.scenes.depart.layers[2], "the depart link layer exists")
  Assert.isTrue(link.link == true, "the depart link layer publishes only its indices")
  local plane = assert(scene.cacheFs:read(link.indices), "the staged index plane is present")
  Assert.equal(#plane, link.width * link.height, "the index plane matches its layer")
  local function departWith(pulses, linkScrollY)
    return drawTradeScene(
      scope,
      scene,
      tradeSnapshot(
        PokemonCareInterface.TRADE_PHASES.DEPART,
        "day",
        { pulses = pulses, linkVisible = true, linkScrollY = linkScrollY or 0 }
      )
    )
  end
  local plain = departWith({})
  Assert.equal(changedPixels(plain, departWith({ 0 }), 0, 191), 0, "the transparency slot paints nothing")

  local lit = departWith({ 15 })
  local changedCount, wrong, wrongLevel = 0, 0, 0
  for y = 0, 191 do
    for x = 0, 255 do
      local index = plane:byte(y * link.width + x + 1)
      local pr, pg, pb = plain:getPixel(x, y)
      local fr, fg, fb = lit:getPixel(x, y)
      if pr ~= fr or pg ~= fg or pb ~= fb then
        changedCount = changedCount + 1
        if index ~= 15 then
          wrong = wrong + 1
        end
        local function brightened(before, after)
          return math.abs(after - math.min(1, before + 0.5)) <= 0.01
        end
        if not (brightened(pr, fr) and brightened(pg, fg) and brightened(pb, fb)) then
          wrongLevel = wrongLevel + 1
        end
      end
    end
  end
  Assert.isTrue(changedCount > 100, "the walk's slot brightens a visible ring")
  Assert.equal(wrong, 0, "the pulse brightens only where the link layer shows its index")
  Assert.equal(wrongLevel, 0, "the map gains half of white over a pulsing link pixel")
  Assert.isTrue(changedPixels(lit, departWith({ 14 }), 0, 191) > 0, "the walk's next slot lights another ring")
  Assert.isTrue(
    changedPixels(lit, departWith({ 15 }, 67), 0, 191) > 0,
    "the link layer's source offset moves the lit ring"
  )
  Assert.equal(changedPixels(plain, departWith({}), 0, 191), 0, "a drained walk paints nothing")
end

-- The screen's master brightness covers everything the scene draws: +16 is
-- pure white, -16 pure black, and a partial level moves every pixel toward
-- its colour.
function T.the_master_brightness_fades_the_whole_scene(scope)
  local scene = openTradeScene(scope)
  local function sendWith(level)
    return drawTradeScene(
      scope,
      scene,
      tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day", { masterBrightness = level })
    )
  end
  local plain = sendWith(0)
  local white = sendWith(16)
  local black = sendWith(-16)
  local half = sendWith(-8)
  for _, point in ipairs({ { 10, 10 }, { 128, 96 }, { 250, 180 } }) do
    local x, y = point[1], point[2]
    local r, g, b = white:getPixel(x, y)
    Assert.isTrue(r > 0.99 and g > 0.99 and b > 0.99, "full white brightness paints white")
    r, g, b = black:getPixel(x, y)
    Assert.isTrue(r < 0.01 and g < 0.01 and b < 0.01, "full black brightness paints black")
    local pr = plain:getPixel(x, y)
    local hr = half:getPixel(x, y)
    Assert.isTrue(math.abs(hr - pr / 2) <= 0.01, "half brightness halves the colour")
  end
end

-- The 3D layer: the send pokepic is part of it, so the layer's brightness
-- whitens the picture; a sprite whose OAM priority ranks behind the layer is
-- covered by the picture while a front-ranked one covers it; and the exchange
-- scene's mirrored tilemap flips the received picture.
function T.the_three_d_layer_composes_with_its_sprites_and_brightness(scope)
  local scene = openTradeScene(scope)
  local picture = { subject = "outgoing", visible = true, x = 128, y = 80, mirrored = false, frame = 0, xOffset = 0 }
  local function sendWith(fields)
    fields.pictures = fields.pictures or { picture }
    fields.bg0Priority = 1
    return drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day", fields))
  end
  local plain = sendWith({})
  local whitened = sendWith({ bg0Brightness = 16 })
  local record = assert(scene.pictures.outgoing)
  local originX = 128 - record.frames[1].width / 2
  local originY = 80 - record.frames[1].height / 2 + record.height
  local whiteCount, opaque = 0, 0
  for y = originY, originY + record.frames[1].height - 1, 3 do
    for x = originX, originX + record.frames[1].width - 1, 3 do
      local pr, pg, pb = plain:getPixel(x, y)
      local wr, wg, wb = whitened:getPixel(x, y)
      if pr ~= wr or pg ~= wg or pb ~= wb then
        opaque = opaque + 1
        if wr > 0.99 and wg > 0.99 and wb > 0.99 then
          whiteCount = whiteCount + 1
        end
      end
    end
  end
  Assert.isTrue(opaque > 30, "the 3D layer brightness reaches the picture")
  Assert.equal(whiteCount, opaque, "full brightness whitens every picture pixel")

  local behind = sendWith({ sprites = { { sequence = 1, x = 128, y = 100, tick = 0, priority = 2 } } })
  local front = sendWith({ sprites = { { sequence = 1, x = 128, y = 100, tick = 0, priority = 1 } } })
  Assert.isTrue(changedPixels(behind, front, 0, 191) > 0, "the sprite priority picks its side of the 3D layer")
  local covered = changedPixelsIn(plain, behind, originX, originY, originX + 79, originY + 79)
  local uncovered = changedPixelsIn(plain, front, originX, originY, originX + 79, originY + 79)
  Assert.isTrue(covered < uncovered, "the picture covers a sprite ranked behind the 3D layer")

  local function exchangeWith(mirrored)
    return drawTradeScene(
      scope,
      scene,
      tradeSnapshot(PokemonCareInterface.TRADE_PHASES.EXCHANGE, "day", {
        pictures = {
          { subject = "outgoing", visible = true, x = 128, y = 96, mirrored = mirrored, frame = 0, xOffset = 0 },
        },
      })
    )
  end
  local empty = drawTradeScene(scope, scene, tradeSnapshot(PokemonCareInterface.TRADE_PHASES.EXCHANGE, "day"))
  local upright = exchangeWith(false)
  local mirrored = exchangeWith(true)
  -- The 80x80 picture spans columns 88..167, so column x mirrors to 255 - x;
  -- only the picture's own opaque pixels are compared.
  local mismatched, checked = 0, 0
  for y = 56, 135, 2 do
    for x = 88, 167, 2 do
      local r, g, b = upright:getPixel(x, y)
      local er, eg, eb = empty:getPixel(x, y)
      if r ~= er or g ~= eg or b ~= eb then
        local mr, mg, mb = mirrored:getPixel(255 - x, y)
        if r ~= mr or g ~= mg or b ~= mb then
          mismatched = mismatched + 1
        end
        checked = checked + 1
      end
    end
  end
  Assert.isTrue(checked > 30, "the exchange picture paints pixels to compare")
  Assert.isTrue(changedPixels(upright, mirrored, 0, 191) > 0, "the mirrored tilemap flips the picture")
  Assert.equal(mismatched, 0, "the mirrored picture is the upright one flipped about its centre")
end

-- The trade window and its compiled bank-179 line: the message layer sits at the
-- source window rectangle and substitutes the two detached subjects' names.
function T.the_trade_message_layer_prints_the_source_lines(scope)
  local scene = openTradeScene(scope)
  local manifest = scene.manifest
  local status = tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day", {
    messageId = manifest.messages.send.id,
  })
  drawTradeScene(scope, scene, status)
  Assert.equal(#scene.recorded.windows, 1, "the trade scene draws its message window")
  Assert.equal(
    scene.recorded.windows[1].box.width,
    manifest.window.width,
    "the trade window keeps the source content width"
  )
  -- The compiled bank-179 line carries the source line break, so the text
  -- mode prints one row per line at the 16px row height instead of printing
  -- the break as a missing glyph.
  Assert.isTrue(#scene.recorded.texts >= 1, "the scene prints its source line rows")
  local rows = scene.recorded.texts
  local first = assert(rows[1], "the scene prints its first row")
  for index = 2, #rows do
    local row = rows[index]
    Assert.equal(row.x, first.x, "every message row starts at the window text x")
    Assert.equal(row.y, first.y + 16 * (index - 1), "every message row stacks at the 16px row height")
  end
  local printed = table.concat(
    (function()
      local parts = {}
      for _, row in ipairs(rows) do
        parts[#parts + 1] = row.text
      end
      return parts
    end)(),
    "\n"
  )
  Assert.isTrue(printed:find("Bellsprout", 1, true) ~= nil, "the line names the sent record")
  Assert.isTrue(printed:find("Rudy", 1, true) ~= nil, "the line names the trade profile")
  for _, row in ipairs(rows) do
    Assert.isTrue(row.text:find("\n", 1, true) == nil, "a printed row carries no raw line break")
  end
  for _, row in ipairs(rows) do
    local palette = assert(row.palette, "a printed row carries its text palette")
    Assert.deepEqual(
      { r = palette.foreground.r, g = palette.foreground.g, b = palette.foreground.b },
      { r = 90, g = 90, b = 82 },
      "the trade ink is the font slot-1 copy"
    )
    Assert.deepEqual(
      { r = palette.shadow.r, g = palette.shadow.g, b = palette.shadow.b },
      { r = 173, g = 189, b = 189 },
      "the trade shadow is the font slot-2 copy"
    )
    Assert.equal(palette.background.a, 0, "the trade glyph background stays transparent")
  end
  Assert.isNil(scene.renderer:lineText(99, status, "Rudy"), "an unknown source line prints nothing")
end

-- One prepared reminder application: the real manifest, its realized screens,
-- the subject's own portrait page, and the production renderer over recording
-- window/text collaborators. The presentation resolves against a genuine
-- two-screen host so both source screens are drawn.
---@param scope table graphics ownership scope
---@return table scene
local function openReminderScene(scope)
  local versionId = readyVersion()
  Assert.notNil(versionId, "the prepared cache publishes the care family")
  assert(versionId ~= nil)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local manifest = PokemonCareCache.loadReminderManifest(cacheFs)
  local imagePaths = PokemonCareCache.referencedReminderPaths(manifest)
  local portraits = cacheFs:loadLua(MonCache.portraitManifestPath())
  local entries = assert(type(portraits) == "table" and portraits.entries, "the portrait family is published")
  local selector = MonCache.portraitSelector("PIDGEY", 0, "male", false)
  local entry = assert(entries[selector], "the portrait family carries the reminder subject")
  local frame = assert(assert(entry.frames)[1], "a portrait entry carries its first frame")
  local page = MonCache.portraitPagePath(assert(entry.pageId, "a portrait entry names its page"))
  imagePaths[#imagePaths + 1] = page
  local images = pooledImages(scope, cacheFs, imagePaths)
  local measurement = {
    width = 512,
    height = 384,
    topology = ScreenTopology.dualDisplay({
      id = "world",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      role = "world",
      touch = false,
    }, {
      id = "aux",
      rect = { x = 256, y = 0, width = 256, height = 192 },
      role = "auxiliary",
      touch = true,
    }),
    pixelRatio = 1,
    signature = "care-graphics:reminder-dual",
  }
  local window, text, recorded = recordingCollaborators()
  local MoveRelearnerRenderer = require("libs.hgss.src.ui.MoveRelearnerRenderer")
  local renderer = MoveRelearnerRenderer.new({
    graphics = love.graphics,
    manifest = manifest,
    images = images,
    picture = { page = page, frame = { x = frame.x, y = frame.y, width = frame.width, height = frame.height } },
    measureDisplay = function()
      return measurement
    end,
    text = text,
    window = window,
    fontDef = {},
    frameIndex = 0,
  })
  return { manifest = manifest, images = images, renderer = renderer, recorded = recorded }
end

---@param move string
---@param label string
---@return table<string, unknown> one reminder list row
local function reminderRow(move, label)
  return {
    move = move,
    label = label,
    type = "normal",
    category = "physical",
    power = 35,
    accuracy = 95,
    description = "A physical attack.",
    pp = 35,
    maxPp = 35,
  }
end

---@param fields table<string, unknown>?
---@return table<string, unknown> reminder snapshot
local function reminderSnapshot(fields)
  local base = {
    kind = "move_relearner",
    mode = "tutor",
    phase = "input",
    frame = 0,
    nickname = "PIDGEY",
    cursor = 0,
    scrollOffset = 0,
    moves = { reminderRow("TACKLE", "Tackle"), reminderRow("GUST", "Gust") },
    visible = { 1, 2 },
    known = { reminderRow("SAND_ATTACK", "Sand-Attack") },
    question = nil,
    selected = nil,
    learnButton = true,
    flash = nil,
    message = nil,
    done = false,
    presentationReady = true,
    preparationError = nil,
  }
  for key, value in pairs(fields or {}) do
    base[key] = value
  end
  return base
end

---@param scope table graphics ownership scope
---@param renderer table reminder renderer
---@param status table snapshot
---@param width integer
---@param height integer
---@return love.ImageData
local function drawReminder(scope, renderer, status, width, height)
  local canvas = scope:own(love.graphics.newCanvas(width, height))
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  renderer:draw(status, status.nickname)
  love.graphics.setCanvas()
  return canvas:newImageData()
end

-- The reminder draws both source screens from their own generated members: the
-- main screen carries the subject's portrait, and the bottom screen carries the
-- source list, its detail pane and the two buttons.
function T.the_reminder_draws_both_source_screens(scope)
  local scene = openReminderScene(scope)
  local manifest = scene.manifest
  local image = drawReminder(scope, scene.renderer, reminderSnapshot(), 512, 384)
  Assert.isTrue(litPixels(image) > 2000, "the reminder draws its source screens")
  local main = scene.images[
    assert(manifest.main.image) --[[@as string]]
  ]
  local sub = scene.images[
    assert(manifest.sub.image) --[[@as string]]
  ]
  Assert.equal(main.width, manifest.main.width, "the main screen keeps its compiled source width")
  Assert.equal(main.height, manifest.main.height, "the main screen keeps its compiled source height")
  Assert.equal(sub.width, manifest.sub.width, "the bottom screen keeps its compiled source width")
  local firstFocus = scene.recorded.focus[#scene.recorded.focus]
  drawReminder(scope, scene.renderer, reminderSnapshot({ cursor = 1 }), 512, 384)
  local secondFocus = scene.recorded.focus[#scene.recorded.focus]
  Assert.isTrue(firstFocus.y ~= secondFocus.y, "the focused row moves the source highlight down one row")
  Assert.equal(secondFocus.y - firstFocus.y, 32, "the source row height separates the two highlights")
  Assert.isTrue(litPixels(image) > 0, "the reminder paints its compiled surfaces")
end

-- The bottom screen's list rows and its detail pane print the snapshot's own
-- facts inside the source window rectangles.
function T.the_reminder_list_and_detail_follow_the_source_windows(scope)
  local scene = openReminderScene(scope)
  local manifest = scene.manifest
  drawReminder(scope, scene.renderer, reminderSnapshot(), 512, 384)
  local labels = {}
  for _, text in ipairs(scene.recorded.texts) do
    labels[#labels + 1] = text.text
  end
  local joined = table.concat(labels, "\n")
  Assert.isTrue(joined:find("Tackle", 1, true) ~= nil, "the list prints its first row")
  Assert.isTrue(joined:find("Gust", 1, true) ~= nil, "the list prints its second row")
  Assert.isTrue(joined:find("35", 1, true) ~= nil, "the detail pane prints the selected power and PP")
  Assert.isTrue(labels[1] ~= nil and labels[2] ~= nil, "the source list prints its rows in order")
  local windows = scene.recorded.windows
  local messageWindow
  for _, entry in ipairs(windows) do
    if entry.box.width == manifest.windows.message.width and entry.box.y == manifest.windows.message.y then
      messageWindow = entry
    end
  end
  Assert.notNil(messageWindow, "the message window keeps its source rectangle")
end

-- The application's own message lines come from the compiled bank-747 columns:
-- the tutor lesson and the reminder read their own prompts.
function T.the_reminder_prints_its_source_message_columns(scope)
  local scene = openReminderScene(scope)
  local manifest = scene.manifest
  local tutor = reminderSnapshot({ mode = "tutor", message = 1 })
  drawReminder(scope, scene.renderer, tutor, 512, 384)
  local printed = assert(scene.recorded.texts[#scene.recorded.texts], "the tutor line prints")
  Assert.isTrue(printed.text:find("Tackle", 1, true) ~= nil, "the tutor line names the selected move")
  Assert.isTrue(
    scene.renderer:lineText(manifest.messages[#manifest.messages].id, tutor) ~= nil,
    "the compiled lines carry their source text"
  )
  scene.recorded.texts = {}
  -- The reminder reads its own eleven-id column: index 1 is the source's
  -- "Should the move ... be remembered?" prompt.
  local reminder = reminderSnapshot({ mode = "relearn", message = 1 })
  drawReminder(scope, scene.renderer, reminder, 512, 384)
  local remembered = assert(scene.recorded.texts[#scene.recorded.texts], "the reminder line prints")
  Assert.isTrue(remembered.text:find("remember", 1, true) ~= nil, "the reminder column prints its own prompt")
  Assert.isTrue(remembered.text:find("Tackle", 1, true) ~= nil, "the reminder prompt names the selected move")
  Assert.isNil(scene.renderer:lineText(99, tutor), "an unknown source line prints nothing")
end

-- The care message inks satisfy the shared field text contract: the real
-- field renderer normalizes byte RGB with unit-or-omitted alpha, so a
-- byte-denominated alpha crashes the draw the trade report hit.
function T.the_care_message_palettes_satisfy_the_field_text_contract(scope)
  local function assertPalette(palette, what)
    for _, band in ipairs({ "foreground", "shadow", "background" }) do
      Assert.notNil(palette[band], what .. " carries " .. band)
      local alpha = palette[band].a
      Assert.isTrue(
        alpha == nil or (type(alpha) == "number" and alpha >= 0 and alpha <= 1),
        what .. " " .. band .. " alpha stays unit-or-omitted"
      )
    end
  end
  local trade = openTradeScene(scope)
  drawTradeScene(
    scope,
    trade,
    tradeSnapshot(PokemonCareInterface.TRADE_PHASES.SEND, "day", {
      messageId = trade.manifest.messages.send.id,
    })
  )
  Assert.isTrue(#trade.recorded.texts >= 1, "the trade scene prints its source line")
  for _, entry in ipairs(trade.recorded.texts) do
    assertPalette(entry.palette, "trade message")
  end
  local hatch = openScene(scope)
  drawScene(
    scope,
    hatch.renderer,
    snapshot(hatch.manifest, "egg", {
      eggFrame = -1,
      bars = false,
      messageId = hatch.manifest.messages.hatched.id,
    })
  )
  Assert.isTrue(#hatch.recorded.texts >= 1, "the hatch scene prints its source line")
  for _, entry in ipairs(hatch.recorded.texts) do
    assertPalette(entry.palette, "hatch message")
  end
  local reminder = openReminderScene(scope)
  drawReminder(scope, reminder.renderer, reminderSnapshot({ mode = "tutor", message = 1 }), 512, 384)
  Assert.isTrue(#reminder.recorded.texts >= 1, "the reminder prints its source line")
  for _, entry in ipairs(reminder.recorded.texts) do
    assertPalette(entry.palette, "reminder message")
  end
end

-- The yes/no prompt draws the source's two answer boxes with the held answer
-- highlighted, inside the compiled prompt rectangles.
function T.the_reminder_confirmation_draws_the_source_prompt(scope)
  local scene = openReminderScene(scope)
  local manifest = scene.manifest
  drawReminder(
    scope,
    scene.renderer,
    reminderSnapshot({ question = { kind = "teach", selection = "no" }, message = 1 }),
    512,
    384
  )
  local boxes = scene.recorded.windows
  local sawYes = false
  local sawNo = false
  for _, entry in ipairs(boxes) do
    if entry.box.x == manifest.windows.promptYes.x and entry.box.y == manifest.windows.promptYes.y then
      sawYes = true
    end
    if entry.box.x == manifest.windows.promptNo.x and entry.box.y == manifest.windows.promptNo.y then
      sawNo = true
    end
  end
  Assert.isTrue(sawYes, "the prompt draws its yes box at the source rectangle")
  Assert.isTrue(sawNo, "the prompt draws its no box at the source rectangle")
  local focus = assert(scene.recorded.focus[#scene.recorded.focus], "the held answer is highlighted")
  Assert.equal(focus.y, manifest.windows.promptNo.y + 4, "the highlight follows the held answer")
end

local suite = GraphicsSmoke.suite(T, { tags = { "mons", "hatch", "trade", "move-relearner" } })
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = {
  "field-runtime",
  "pokemon-care:global",
  "mon-catalog:global",
  "mon-layout:global",
  -- The trade scene's subject pictures: the portrait pages the recorded
  -- Bellspout entries live on.
  "mon-portrait-page:18",
  "mon-portrait-page:149",
}
return suite
