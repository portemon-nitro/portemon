-- The selected-edition loading stage is one continuous themed scene that is
-- already distinct before generated sprite art arrives: warm gold for the
-- selected HeartGold, cool silver for SoulSilver, and a subdued neutral
-- stage with no selection. The scene paints every pixel of the drawable and
-- keeps animating; no outlined card or generic headline is ever composed.

local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local Assert = require("tests.support.Assert")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local RasterEncoder = require("tests.support.RasterEncoder")
local Presentation = require("libs.hgss.src.ui.HgssLoadingPresentation")
local SourceTick = require("libs.hgss.src.field.SourceTick")
local WalkingPoolFixture = require("tests.support.WalkingPoolFixture")

local WIDTH, HEIGHT = 480, 360

local T = {}

local function renderStage(scope, presentation)
  local canvas = scope:own(love.graphics.newCanvas(WIDTH, HEIGHT))
  love.graphics.push("all")
  love.graphics.setCanvas(canvas)
  love.graphics.clear(0, 0, 0, 0)
  presentation:draw()
  love.graphics.setCanvas()
  love.graphics.pop()
  return scope:own(canvas:newImageData())
end

local function cornerAlpha(image)
  local minimum = 1
  for _, corner in ipairs({ { 0, 0 }, { WIDTH - 1, 0 }, { 0, HEIGHT - 1 }, { WIDTH - 1, HEIGHT - 1 } }) do
    local _, _, _, alpha = image:getPixel(corner[1], corner[2])
    minimum = math.min(minimum, alpha)
  end
  return minimum
end

function T.selected_edition_stages_differ_without_card_outlines(scope)
  local presentations = {}
  local function stage(versionId)
    local presentation = Presentation.new({ versionId = versionId, width = WIDTH, height = HEIGHT })
    presentations[#presentations + 1] = presentation
    return presentation
  end
  scope:own({
    release = function()
      for _, presentation in ipairs(presentations) do
        presentation:dispose()
      end
    end,
  })
  local gold = stage("heartgold")
  local silver = stage("soulsilver")
  local neutral = stage(nil)
  local outlined = 0
  local originalRectangle = love.graphics.rectangle
  local ok, err = xpcall(function()
    love.graphics.rectangle = function(mode, ...)
      if mode == "line" then
        outlined = outlined + 1
      end
      return originalRectangle(mode, ...)
    end
    local goldPixels = renderStage(scope, gold)
    local silverPixels = renderStage(scope, silver)
    local neutralPixels = renderStage(scope, neutral)
    Assert.isTrue(goldPixels:getString() ~= silverPixels:getString(), "gold and silver stages render distinct pixels")
    Assert.isTrue(goldPixels:getString() ~= neutralPixels:getString(), "the gold stage differs from neutral")
    Assert.isTrue(silverPixels:getString() ~= neutralPixels:getString(), "the silver stage differs from neutral")
    Assert.isTrue(cornerAlpha(goldPixels) > 0, "the gold stage covers the full drawable")
    Assert.isTrue(cornerAlpha(silverPixels) > 0, "the silver stage covers the full drawable")
    Assert.isTrue(cornerAlpha(neutralPixels) > 0, "the neutral stage covers the full drawable")
    gold:update(0.2)
    local laterGold = renderStage(scope, gold)
    Assert.isTrue(laterGold:getString() ~= goldPixels:getString(), "the pre-art stage keeps animating")
  end, debug.traceback)
  love.graphics.rectangle = originalRectangle
  if not ok then
    error(err, 0)
  end
  Assert.equal(outlined, 0, "the continuous stage draws no outlined card")
end

local function startupPairVisual(frameWidth, frameHeight)
  return {
    render = { kind = "atlas", frameWidth = frameWidth, frameHeight = frameHeight, frameCount = 2 },
    pivot = { x = 0.5, y = 1 },
    directions = {
      east = {
        walk = {
          frames = {
            { frameIndex = 1, ticks = 1 },
            { frameIndex = 2, ticks = 3 },
          },
        },
      },
    },
  }
end

-- Two-frame atlas bytes with transparent margins around an opaque sprite
-- block; the second frame shifts by one pixel so clip ticks are observable.
local function startupTransparentAtlas(frameWidth, frameHeight)
  local width = frameWidth * 2
  local parts = {}
  for y = 0, frameHeight - 1 do
    for x = 0, width - 1 do
      local localX = x % frameWidth
      local shift = math.floor(x / frameWidth)
      local inSprite = localX >= 2 + shift and localX < frameWidth - 2 + shift and y >= 2 and y < frameHeight - 2
      if inSprite then
        parts[#parts + 1] = string.char(240, 200, 120, 255)
      else
        parts[#parts + 1] = string.char(0, 0, 0, 0)
      end
    end
  end
  return RasterEncoder.encode(width, frameHeight, table.concat(parts))
end

local function startupPairCacheFs(versionId)
  local heroes = {
    ethan = {
      atlasPath = "assets/generated/startup/loader/subjects/heroes/ethan.g4im",
      visual = startupPairVisual(16, 24),
    },
    lyra = {
      atlasPath = "assets/generated/startup/loader/subjects/heroes/lyra.g4im",
      visual = startupPairVisual(16, 24),
    },
  }
  local followers = {}
  local files = {}
  for _, path in ipairs({
    "assets/generated/startup/loader/subjects/heroes/ethan.g4im",
    "assets/generated/startup/loader/subjects/heroes/lyra.g4im",
  }) do
    files[path] = startupTransparentAtlas(16, 24)
  end
  for _, speciesId in ipairs(WalkingPoolFixture.followerSpeciesIds()) do
    local path = "assets/generated/startup/loader/subjects/followers/" .. speciesId .. ".g4im"
    followers[tostring(speciesId)] = { atlasPath = path, visual = startupPairVisual(12, 20) }
    files[path] = startupTransparentAtlas(12, 20)
  end
  local manifest = {
    schema = "g4-startup-walker-v2",
    versionId = versionId,
    generationId = "test-generation",
    heroes = heroes,
    followers = followers,
  }
  return {
    loadLua = function()
      return manifest
    end,
    exists = function()
      return true
    end,
    resolveAsset = function(_, path)
      return {
        path = path,
        size = #assert(files[path], "unexpected generated read " .. tostring(path)),
        physicalPath = "__package/" .. path,
      }
    end,
    readData = function(_, path)
      return assert(love.data.newByteData(assert(files[path], "unexpected generated read " .. tostring(path))))
    end,
  }
end

local function startupDiffBytes(left, right)
  Assert.equal(#left, #right, "compared stages share their dimensions")
  local changed = 0
  for index = 1, #left do
    if left:byte(index) ~= right:byte(index) then
      changed = changed + 1
    end
  end
  return changed
end

function T.startup_pair_paints_transparent_sprites_over_the_live_stage(scope)
  local presentation = Presentation.new({
    versionId = "heartgold",
    width = WIDTH,
    height = HEIGHT,
    pairIndex = 5,
    random = function()
      return 0.25
    end,
  })
  scope:own({
    release = function()
      presentation:dispose()
    end,
  })
  local pre = renderStage(scope, presentation)
  Assert.isTrue(
    presentation:adoptGeneratedAssets(startupPairCacheFs("heartgold")),
    "the chosen pair adopts its two transparent atlases"
  )
  local post = renderStage(scope, presentation)
  local total = WIDTH * HEIGHT * 4
  local changed = startupDiffBytes(pre:getString(), post:getString())
  Assert.isTrue(changed > 0, "the adopted pair is visible over the live stage")
  Assert.isTrue(changed < total * 0.05, "transparent sprite margins leave the live stage visible around the pair")
  presentation:update(1 / 30)
  local advanced = renderStage(scope, presentation)
  Assert.isTrue(advanced:getString() ~= post:getString(), "the adopted stage keeps animating through source walk ticks")
  Assert.isTrue(cornerAlpha(advanced) > 0, "the adopted stage still covers the full drawable")
end

function T.startup_stage_opens_on_a_random_line_and_stays_animated(scope)
  local presentations = {}
  local function present(firstRandom)
    local presentation = Presentation.new({
      versionId = "heartgold",
      width = WIDTH,
      height = HEIGHT,
      pairIndex = 5,
      random = function()
        return firstRandom
      end,
    })
    presentations[#presentations + 1] = presentation
    return presentation
  end
  scope:own({
    release = function()
      for _, presentation in ipairs(presentations) do
        presentation:dispose()
      end
    end,
  })
  local first = present(0.1)
  local second = present(0.9)
  local firstPixels = renderStage(scope, first)
  local secondPixels = renderStage(scope, second)
  Assert.isTrue(
    firstPixels:getString() ~= secondPixels:getString(),
    "the opening flavor line follows the injected random stream"
  )
  Assert.isTrue(
    first:adoptGeneratedAssets(startupPairCacheFs("heartgold")),
    "the chosen pair adopts its two transparent atlases"
  )
  local adopted = renderStage(scope, first)
  first:update(1 / 60)
  local moved = renderStage(scope, first)
  Assert.isTrue(moved:getString() ~= adopted:getString(), "the scenery keeps moving behind the adopted pair")
end

function T.walking_pair_keeps_source_cadence_with_lift(scope)
  local presentation = Presentation.new({
    versionId = "heartgold",
    width = WIDTH,
    height = HEIGHT,
    pairIndex = 5,
    random = function()
      return 0.25
    end,
  })
  scope:own({
    release = function()
      presentation:dispose()
    end,
  })
  Assert.isTrue(
    presentation:adoptGeneratedAssets(startupPairCacheFs("heartgold")),
    "the chosen pair adopts its two transparent atlases"
  )
  local heroFrameWidth, followerFrameWidth = 16, 12
  local totalTicks = 4
  local tickSeconds = 1 / 30
  local originalDraw = love.graphics.draw
  local samples = {}
  local ok, err = xpcall(function()
    for tickIndex = 0, totalTicks do
      presentation.elapsed = (tickIndex + 0.5) * tickSeconds
      local draws = {}
      love.graphics.draw = function(drawable, quad, x, y, rotation, scaleX, scaleY, ...)
        if quad ~= nil and type(x) == "number" and type(drawable.getWidth) == "function" then
          local atlasWidth = drawable:getWidth()
          if atlasWidth == heroFrameWidth * 2 or atlasWidth == followerFrameWidth * 2 then
            draws[#draws + 1] = { atlasWidth = atlasWidth, quad = quad, x = x, y = y, scale = scaleX or 1 }
          end
        end
        return originalDraw(drawable, quad, x, y, rotation, scaleX, scaleY, ...)
      end
      local canvas = scope:own(love.graphics.newCanvas(WIDTH, HEIGHT))
      love.graphics.push("all")
      love.graphics.setCanvas(canvas)
      love.graphics.clear(0, 0, 0, 0)
      presentation:draw()
      love.graphics.setCanvas()
      love.graphics.pop()
      love.graphics.draw = originalDraw
      local heroDraw, followerDraw
      for _, draw in ipairs(draws) do
        if draw.atlasWidth == heroFrameWidth * 2 then
          heroDraw = draw
        else
          followerDraw = draw
        end
      end
      Assert.notNil(heroDraw, "the hero sprite draws on tick " .. tickIndex)
      Assert.notNil(followerDraw, "the follower sprite draws on tick " .. tickIndex)
      samples[tickIndex] = { hero = heroDraw, follower = followerDraw }
    end
  end, debug.traceback)
  love.graphics.draw = originalDraw
  if not ok then
    error(err, 0)
  end
  for tickIndex = 0, totalTicks - 1 do
    local heroDraw = samples[tickIndex].hero
    local followerDraw = samples[tickIndex].follower
    Assert.equal(heroDraw.scale, followerDraw.scale, "the pair shares one stage scale")
  end
  local step = samples[0].follower.scale
  local restY = samples[0].follower.y
  local liftY = samples[1].follower.y
  Assert.isTrue(liftY ~= restY, "the follower lifts off the baseline between source walk frames")
  Assert.near(math.abs(liftY - restY), step, 0.001, "the gait lift is one source pixel")
  Assert.near(samples[totalTicks].follower.y, restY, 0.001, "the follower lands back on the baseline at gait rest")
  Assert.isTrue(samples[0].hero.quad ~= samples[1].hero.quad, "the hero walk clip advances on source tick cadence")
  Assert.isTrue(
    samples[0].follower.quad ~= samples[1].follower.quad,
    "the follower walk clip advances on source tick cadence"
  )
end

function T.tall_flavor_caption_sits_beside_pair_with_readable_type(scope)
  local presentations = {}
  scope:own({
    release = function()
      for _, presentation in ipairs(presentations) do
        presentation:dispose()
      end
    end,
  })
  local function paintedGeometry(presentation, width, height)
    local spriteBottom, captionTop, fontHeight
    local lines = {}
    local originalDraw, originalPrint, originalPrintf = love.graphics.draw, love.graphics.print, love.graphics.printf
    local ok, err = xpcall(function()
      love.graphics.draw = function(drawable, quad, x, y, rotation, scaleX, scaleY, ...)
        if quad ~= nil and type(x) == "number" and type(y) == "number" then
          local _, _, quadWidth, quadHeight = quad:getViewport()
          local bottom = y + quadHeight * (scaleY or scaleX or 1)
          if spriteBottom == nil or bottom > spriteBottom then
            spriteBottom = bottom
          end
        end
        return originalDraw(drawable, quad, x, y, rotation, scaleX, scaleY, ...)
      end
      local function record(value, textY)
        lines[#lines + 1] = tostring(value)
        if captionTop == nil or textY < captionTop then
          captionTop = textY
        end
        local textHeight = love.graphics.getFont():getHeight()
        if fontHeight == nil or textHeight > fontHeight then
          fontHeight = textHeight
        end
      end
      love.graphics.print = function(value, x, y, ...)
        if type(x) == "number" and type(y) == "number" then
          record(value, y)
        else
          lines[#lines + 1] = tostring(value)
        end
        return originalPrint(value, x, y, ...)
      end
      love.graphics.printf = function(value, x, y, ...)
        record(value, y)
        return originalPrintf(value, x, y, ...)
      end
      local canvas = scope:own(love.graphics.newCanvas(width, height))
      love.graphics.push("all")
      love.graphics.setCanvas(canvas)
      love.graphics.clear(0, 0, 0, 0)
      presentation:draw()
      love.graphics.setCanvas()
      love.graphics.pop()
    end, debug.traceback)
    love.graphics.draw, love.graphics.print, love.graphics.printf = originalDraw, originalPrint, originalPrintf
    if not ok then
      error(err, 0)
    end
    return { spriteBottom = spriteBottom, captionTop = captionTop, fontHeight = fontHeight, lines = lines }
  end
  local function checkCaption(presentation, width, height, label)
    presentation.elapsed = 0
    local geometry = paintedGeometry(presentation, width, height)
    Assert.notNil(geometry.spriteBottom, label .. " paints its sprite pair")
    Assert.notNil(geometry.captionTop, label .. " paints its flavor line")
    Assert.notNil(geometry.fontHeight, label .. " measures its flavor type")
    Assert.equal(#geometry.lines, 1, label .. " paints only the single flavor line")
    Assert.isTrue(geometry.fontHeight >= 16, label .. " keeps flavor type readable, got " .. geometry.fontHeight)
    local gap = geometry.captionTop - geometry.spriteBottom
    Assert.isTrue(gap >= 0, label .. " never overlaps the pair, got gap " .. gap)
    Assert.isTrue(gap <= 40, label .. " keeps flavor beside the pair without a gulf, got gap " .. gap)
    local bounds = presentation.secondaryBounds or presentation.primaryBounds
    Assert.notNil(bounds, label .. " exposes its active pane")
    Assert.isTrue(
      geometry.captionTop + geometry.fontHeight <= bounds.y + bounds.height,
      label .. " never clips its flavor line"
    )
  end
  local shapes = {
    { width = 360, height = 640 },
    { width = 800, height = 450 },
    { width = 480, height = 360 },
  }
  for _, shape in ipairs(shapes) do
    for _, firstRandom in ipairs({ 0.5, 0.65 }) do
      local presentation = Presentation.new({
        versionId = "heartgold",
        width = shape.width,
        height = shape.height,
        pairIndex = 5,
        random = function()
          return firstRandom
        end,
      })
      presentations[#presentations + 1] = presentation
      Assert.isTrue(
        presentation:adoptGeneratedAssets(startupPairCacheFs("heartgold")),
        "the chosen pair adopts its two transparent atlases"
      )
      checkCaption(
        presentation,
        shape.width,
        shape.height,
        shape.width .. "x" .. shape.height .. " flavor " .. firstRandom
      )
    end
  end
  local resized = Presentation.new({
    versionId = "heartgold",
    width = 480,
    height = 360,
    pairIndex = 5,
    random = function()
      return 0.5
    end,
  })
  presentations[#presentations + 1] = resized
  Assert.isTrue(
    resized:adoptGeneratedAssets(startupPairCacheFs("heartgold")),
    "the chosen pair adopts its two transparent atlases"
  )
  resized:resize(360, 640)
  Assert.equal(resized.configuration, "tall", "the portrait window keeps the tall arrangement")
  checkCaption(resized, 360, 640, "resized tall flavor")
end

function T.decorative_stage_prints_only_flavor_without_progress_copy(scope)
  local presentation = Presentation.new({
    versionId = "heartgold",
    width = WIDTH,
    height = HEIGHT,
    pairIndex = 5,
    random = function()
      return 0.25
    end,
  })
  scope:own({
    release = function()
      presentation:dispose()
    end,
  })
  Assert.isTrue(
    presentation:adoptGeneratedAssets(startupPairCacheFs("heartgold")),
    "the chosen pair adopts its two transparent atlases"
  )
  local function renderedLinesAndPixels(status)
    local lines = {}
    local originalPrint, originalPrintf = love.graphics.print, love.graphics.printf
    local pixels
    local ok, err = xpcall(function()
      love.graphics.print = function(value, ...)
        lines[#lines + 1] = tostring(value)
        return originalPrint(value, ...)
      end
      love.graphics.printf = function(value, ...)
        lines[#lines + 1] = tostring(value)
        return originalPrintf(value, ...)
      end
      presentation.elapsed = 0
      local canvas = scope:own(love.graphics.newCanvas(WIDTH, HEIGHT))
      love.graphics.push("all")
      love.graphics.setCanvas(canvas)
      love.graphics.clear(0, 0, 0, 0)
      presentation:draw(status)
      love.graphics.setCanvas()
      love.graphics.pop()
      pixels = scope:own(canvas:newImageData()):getString()
    end, debug.traceback)
    love.graphics.print, love.graphics.printf = originalPrint, originalPrintf
    if not ok then
      error(err, 0)
    end
    return lines, pixels
  end
  local plainLines, plainPixels = renderedLinesAndPixels(nil)
  Assert.equal(#plainLines, 1, "the quiet stage paints its single flavor line")
  local flavor = plainLines[1]
  local statusLines, statusPixels = renderedLinesAndPixels({
    label = "Preparing",
    detail = "Waiting",
    fraction = 0.4,
    error = "Something failed",
  })
  Assert.equal(#statusLines, 1, "a passed status adds no extra line to the decorative stage")
  Assert.equal(statusLines[1], flavor, "a passed status never replaces the flavor line")
  for _, leak in ipairs({ "Preparing", "Waiting", "Loading", "Something failed" }) do
    Assert.isTrue(
      statusLines[1]:find(leak, 1, true) == nil,
      "the decorative stage never prints status copy, found: " .. leak
    )
  end
  Assert.isTrue(statusPixels == plainPixels, "a passed status never paints progress pixels")
  local stringLines, stringPixels = renderedLinesAndPixels("Loading your game")
  Assert.equal(#stringLines, 1, "a passed string status adds no extra line")
  Assert.equal(stringLines[1], flavor, "a passed string status never replaces the flavor line")
  Assert.isTrue(stringPixels == plainPixels, "a passed string status never paints progress pixels")
end

function T.startup_handoff_enters_ready_movie_without_import_dwell(scope)
  local StartupTitleState = require("app.src.launcher.StartupTitleState")
  local LauncherLoadingPresentation = require("app.src.launcher.LauncherLoadingPresentation")
  local LauncherRenderer = require("app.src.launcher.LauncherRenderer")
  local Movie = require("libs.hgss.src.presentation.HgssOpeningMovie")
  local TitleScene = require("libs.hgss.src.presentation.HgssTitleScene")
  local staged = {}
  local savedNew, savedScenes = Movie.new, Movie.loadValidatedScenes
  -- This scenario owns the loading/movie handoff, not title asset decoding: the
  -- title build realizes on its first advance while the staged opening keeps
  -- the loader beat under test independent of title preparation.
  local savedTitleBegin = TitleScene.begin
  TitleScene.begin = function()
    local ready = false
    return {
      isReady = function()
        return ready
      end,
      advance = function()
        ready = true
        return 1
      end,
      takeResult = function()
        return {
          bundle = { crySpeciesId = 25 },
          resize = function() end,
          updateFixed = function() end,
          draw = function() end,
          dispose = function() end,
        }
      end,
      release = function() end,
    }
  end
  Movie.loadValidatedScenes = function()
    local scenes = {}
    for sceneNumber = 1, 5 do
      scenes[sceneNumber] = { sceneNumber = sceneNumber }
    end
    return scenes, nil
  end
  Movie.new = function(options)
    assert(type(options.scenes) == "table" and #options.scenes == 5, "the movie needs all five scene packages")
    local movie = { ticks = 0, draws = 0, disposed = 0 }
    function movie:updateFixed()
      self.ticks = self.ticks + 1
    end
    function movie:draw()
      self.draws = self.draws + 1
      love.graphics.setColor(1, 1, 1, 1)
      love.graphics.rectangle("fill", 0, 0, WIDTH, HEIGHT)
    end
    function movie:resize() end
    function movie:requestSkip()
      return false
    end
    function movie:isFinished()
      return false
    end
    function movie:sceneNumber()
      return 1
    end
    function movie:dispose()
      self.disposed = self.disposed + 1
    end
    staged[#staged + 1] = movie
    return movie
  end
  local host = {
    requestOpeningScene = function(_, _)
      return true, nil
    end,
    requestMilestone = function(name, _)
      if name == "startup-title" or name == "startup-audio" then
        return true, nil
      end
      return false, nil
    end,
  }
  local renderer = LauncherRenderer.new()
  scope:own({
    release = function()
      renderer:dispose()
    end,
  })
  local function build()
    local presentation = LauncherLoadingPresentation.new({
      renderer = renderer,
      versionId = "heartgold",
      label = "HeartGold",
      width = WIDTH,
      height = HEIGHT,
      onCancel = function() end,
    })
    local AssetPreparationQueue = require("libs.hgss.src.presentation.AssetPreparationQueue")
    local ResidentAssetCache = require("libs.hgss.src.field.ResidentAssetCache")
    local view = GeneratedCacheFixture.resident("heartgold")
    local cacheFs = view.reader
    local decoded = ResidentAssetCache.new({
      idleByteLimit = 64 * 1024 * 1024,
      release = function(value)
        value:release()
      end,
    })
    local queue = AssetPreparationQueue.new(cacheFs, { decoded = decoded })
    scope:own({
      release = function()
        queue:release()
        decoded:clear()
        GeneratedCacheFixture.close(view)
      end,
    })
    return StartupTitleState.new({
      versionId = "heartgold",
      epoch = 7,
      cacheFs = cacheFs,
      assetRuntime = { cacheFs = cacheFs, decoded = decoded, preparationQueue = queue },
      derivedAssets = host,
      stageMenu = function()
        return { draw = function() end, dispose = function() end }
      end,
      onFinished = function() end,
      isCurrent = function()
        return true
      end,
      width = WIDTH,
      height = HEIGHT,
      loading = presentation,
      audio = {
        openingReady = function()
          return true
        end,
      },
    })
  end
  local function renderFrame(state)
    local canvas = scope:own(love.graphics.newCanvas(WIDTH, HEIGHT))
    love.graphics.push("all")
    love.graphics.setCanvas(canvas)
    love.graphics.clear(0, 0, 0, 0)
    state:draw()
    love.graphics.setCanvas()
    love.graphics.pop()
    return scope:own(canvas:newImageData()):getString()
  end
  local blankCanvas = scope:own(love.graphics.newCanvas(WIDTH, HEIGHT))
  love.graphics.push("all")
  love.graphics.setCanvas(blankCanvas)
  love.graphics.clear(0, 0, 0, 0)
  love.graphics.setCanvas()
  love.graphics.pop()
  local blank = scope:own(blankCanvas:newImageData()):getString()
  local ok, err = xpcall(function()
    local state = build()
    local loaderPixels = renderFrame(state)
    Assert.isTrue(loaderPixels ~= blank, "the neutral loader paints before source work completes")
    state:update(SourceTick.DT)
    Assert.equal(#staged, 1, "the ready opening stages behind the transferred loader")
    state:update(SourceTick.DT)
    Assert.equal(state.phase, "movie", "readiness starts the movie without an import dwell")
    for _ = 1, 2 do
      state:update(SourceTick.DT)
    end
    local moviePixels = renderFrame(state)
    Assert.isTrue(staged[1].draws >= 1, "the entered movie paints its first frame")
    Assert.isTrue(moviePixels ~= blank, "the transition frame is playable pixels")
    Assert.isTrue(moviePixels ~= loaderPixels, "the transition swaps directly from loader to movie")
    state:dispose()
    Assert.equal(staged[1].disposed, 1, "leaving releases the staged movie exactly once")
  end, debug.traceback)
  Movie.new = savedNew
  Movie.loadValidatedScenes = savedScenes
  TitleScene.begin = savedTitleBegin
  if not ok then
    error(err, 0)
  end
end

-- The boot wait paints its animated themed stage from the very first frame,
-- before the boot-source gate answers: two draws around one update already
-- differ, and no plaintext preparing headline is ever the first frame.
function T.failed_pair_adoption_releases_staged_art_without_half_published_sprites(scope)
  local good = startupPairCacheFs("heartgold")
  local followerPath = "assets/generated/startup/loader/subjects/followers/155.g4im"
  local bad = {
    loadLua = good.loadLua,
    exists = good.exists,
    resolveAsset = good.resolveAsset,
    readData = function(_, path)
      if path == followerPath then
        return nil
      end
      return good.readData(_, path)
    end,
  }
  local presentation = Presentation.new({
    versionId = "heartgold",
    width = WIDTH,
    height = HEIGHT,
    pairIndex = 5,
    random = function()
      return 0.25
    end,
  })
  scope:own({
    release = function()
      presentation:dispose()
    end,
  })
  local originalNewImage = love.graphics.newImage
  local staged = {}
  local ok, err = xpcall(function()
    love.graphics.newImage = function(...)
      local image = originalNewImage(...)
      staged[#staged + 1] = image
      return image
    end
    local adopted, failure = presentation:adoptGeneratedAssets(bad)
    Assert.isFalse(adopted, "a missing follower atlas fails adoption")
    Assert.notNil(failure, "a missing follower atlas carries a diagnosis")
    Assert.isNil(presentation.hero, "no half-published hero survives a failed adoption")
    Assert.isNil(presentation.follower, "no half-published follower survives a failed adoption")
  end, debug.traceback)
  love.graphics.newImage = originalNewImage
  if not ok then
    error(err, 0)
  end
  Assert.equal(#staged, 1, "only the hero atlas stages before the follower read fails")
  Assert.throws(function()
    staged[1]:getWidth()
  end, "the staged hero image is released on failure")
  local pixels = renderStage(scope, presentation)
  Assert.isTrue(cornerAlpha(pixels) > 0, "the stage stays drawable after a failed adoption")
  Assert.isTrue(presentation:adoptGeneratedAssets(good), "a later read of both atlases still adopts")
  Assert.notNil(presentation.hero, "the retried adoption publishes the hero")
  Assert.notNil(presentation.follower, "the retried adoption publishes the follower")
end

function T.walker_phase_survives_adoption_and_resize_at_the_pool_edges(scope)
  local presentation = Presentation.new({
    versionId = "heartgold",
    width = WIDTH,
    height = HEIGHT,
    pairIndex = 5,
    random = function()
      return 0.25
    end,
  })
  scope:own({
    release = function()
      presentation:dispose()
    end,
  })
  presentation.elapsed = 0.05
  Assert.isTrue(
    presentation:adoptGeneratedAssets(startupPairCacheFs("heartgold")),
    "the chosen pair adopts its two transparent atlases"
  )
  local heroBefore = presentation:_frameIndex("hero")
  local followerBefore = presentation:_frameIndex("follower")
  Assert.notNil(heroBefore, "adoption preserves the hero walk position")
  Assert.notNil(followerBefore, "adoption preserves the follower walk position")
  presentation:resize(360, 640)
  Assert.equal(presentation.elapsed, 0.05, "resize never touches the walk clock")
  Assert.equal(presentation:_frameIndex("hero"), heroBefore, "resize never resets the hero walk position")
  Assert.equal(presentation:_frameIndex("follower"), followerBefore, "resize never resets the follower walk position")
  presentation:update(1 / 30)
  Assert.near(presentation.elapsed, 0.05 + 1 / 30, 1e-9, "the walk clock keeps advancing after resize")
  local resized = scope:own(love.graphics.newCanvas(360, 640))
  love.graphics.push("all")
  love.graphics.setCanvas(resized)
  love.graphics.clear(0, 0, 0, 0)
  presentation:draw()
  love.graphics.setCanvas()
  love.graphics.pop()
  local shared = scope:own(love.graphics.newCanvas(WIDTH, HEIGHT))
  -- The pool's hero boundary and both ends: drawing depends only on the
  -- adopted atlas geometry, so the whole pool is not re-drawn here. Every
  -- pair resolves through the compiled catalog in the ROM layer.
  local pairCount = Presentation.walkerPairCount()
  for _, pairIndex in ipairs({ 1, pairCount / 2, pairCount / 2 + 1, pairCount }) do
    local choice = Presentation.new({
      versionId = "heartgold",
      width = WIDTH,
      height = HEIGHT,
      pairIndex = pairIndex,
      random = function()
        return 0.1
      end,
    })
    Assert.isTrue(
      choice:adoptGeneratedAssets(startupPairCacheFs("heartgold")),
      "walker choice " .. pairIndex .. " adopts its two transparent atlases"
    )
    love.graphics.push("all")
    love.graphics.setCanvas(shared)
    love.graphics.clear(0, 0, 0, 0)
    choice:draw()
    love.graphics.setCanvas()
    love.graphics.pop()
    choice:dispose()
  end
end

local function sizedPairCacheFs(followerWidth, versionId)
  local heroes = {
    ethan = {
      atlasPath = "assets/generated/startup/loader/subjects/heroes/ethan.g4im",
      visual = startupPairVisual(16, 24),
    },
    lyra = {
      atlasPath = "assets/generated/startup/loader/subjects/heroes/lyra.g4im",
      visual = startupPairVisual(16, 24),
    },
  }
  local followers = {}
  local files = {}
  for _, path in ipairs({
    "assets/generated/startup/loader/subjects/heroes/ethan.g4im",
    "assets/generated/startup/loader/subjects/heroes/lyra.g4im",
  }) do
    files[path] = startupTransparentAtlas(16, 24)
  end
  for _, speciesId in ipairs(WalkingPoolFixture.followerSpeciesIds()) do
    local path = "assets/generated/startup/loader/subjects/followers/" .. speciesId .. ".g4im"
    followers[tostring(speciesId)] = { atlasPath = path, visual = startupPairVisual(followerWidth, 20) }
    files[path] = startupTransparentAtlas(followerWidth, 20)
  end
  local manifest = {
    schema = "g4-startup-walker-v2",
    versionId = versionId,
    generationId = "test-generation",
    heroes = heroes,
    followers = followers,
  }
  return {
    loadLua = function()
      return manifest
    end,
    exists = function()
      return true
    end,
    resolveAsset = function(_, path)
      return {
        path = path,
        size = #assert(files[path], "unexpected generated read " .. tostring(path)),
        physicalPath = "__package/" .. path,
      }
    end,
    readData = function(_, path)
      return assert(love.data.newByteData(assert(files[path], "unexpected generated read " .. tostring(path))))
    end,
  }
end

function T.pair_frames_stay_centered_on_stage(scope)
  for _, followerWidth in ipairs({ 12, 28 }) do
    for _, geometry in ipairs({ { width = 480, height = 360 }, { width = 360, height = 640 } }) do
      local presentation = Presentation.new({
        versionId = "heartgold",
        width = geometry.width,
        height = geometry.height,
        pairIndex = 5,
        random = function()
          return 0.25
        end,
      })
      scope:own({
        release = function()
          presentation:dispose()
        end,
      })
      Assert.isTrue(
        presentation:adoptGeneratedAssets(sizedPairCacheFs(followerWidth, "heartgold")),
        "follower width " .. followerWidth .. " adopts"
      )
      local heroFrameWidth, pivotX = 16, 0.5
      local label = "follower " .. followerWidth .. " in " .. geometry.width .. "x" .. geometry.height
      local originalDraw = love.graphics.draw
      local heroDraw, followerDraw
      local ok, err = xpcall(function()
        presentation.elapsed = 0.05
        love.graphics.draw = function(drawable, quad, x, y, rotation, scaleX, scaleY, ...)
          if quad ~= nil and type(x) == "number" and type(drawable.getWidth) == "function" then
            local atlasWidth = drawable:getWidth()
            if atlasWidth == heroFrameWidth * 2 then
              heroDraw = { x = x, scale = scaleX or 1 }
            elseif atlasWidth == followerWidth * 2 then
              followerDraw = { x = x, scale = scaleX or 1 }
            end
          end
          return originalDraw(drawable, quad, x, y, rotation, scaleX, scaleY, ...)
        end
        local canvas = scope:own(love.graphics.newCanvas(geometry.width, geometry.height))
        love.graphics.push("all")
        love.graphics.setCanvas(canvas)
        love.graphics.clear(0, 0, 0, 0)
        presentation:draw()
        love.graphics.setCanvas()
        love.graphics.pop()
      end, debug.traceback)
      love.graphics.draw = originalDraw
      if not ok then
        error(err, 0)
      end
      Assert.notNil(followerDraw, label .. " draws its follower")
      Assert.notNil(heroDraw, label .. " draws its hero")
      Assert.equal(heroDraw.scale, followerDraw.scale, label .. " shares one stage scale")
      local scale = heroDraw.scale
      local bounds = presentation.primaryBounds
      Assert.notNil(bounds, label .. " exposes its pane")
      local stageHeight = presentation.configuration == "tall" and bounds.height * 0.66 or bounds.height
      local expectedScale = math.max(1, math.floor(math.min(bounds.width / 256, stageHeight / 192)))
      Assert.equal(scale, expectedScale, label .. " uses the stage scale")
      local originX = math.floor(bounds.x + (bounds.width - 256 * scale) / 2)
      local followerLeft = (followerDraw.x - originX) / scale
      local heroLeft = (heroDraw.x - originX) / scale
      Assert.isTrue(followerLeft < heroLeft, label .. " walks the follower behind the hero")
      Assert.near((followerLeft + heroLeft + heroFrameWidth) / 2, 128, 0.001, label .. " centers its group")
      Assert.isTrue(followerLeft >= 0, label .. " stays inside the left edge")
      Assert.isTrue(heroLeft + heroFrameWidth <= 256, label .. " stays inside the right edge")
      presentation:dispose()
    end
  end
end

return GraphicsSmoke.suite(T, { tags = { "startup" } })
