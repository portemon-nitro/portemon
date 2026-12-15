-- Feature-local presenter over the generated League ending bundle: plans and
-- draws are built from the bundle's plain records, never from serialized
-- callbacks. An unready presentation draws nothing and reports zero frames;
-- a prepared one exposes the source member cadence, credit timelines and the
-- recorded party surfaces through borrowed text/window/icon/image owners.

local Assert = require("tests.support.Assert")
local HallOfFamePresentation = require("game.hgss.src.ending.HallOfFamePresentation")
local RasterEncoder = require("tests.support.RasterEncoder")

local T = { tests = {} }

local CREDIT_FRAMES = 4976
local MUSIC_BOX_WAIT = 380

local function bundle()
  return {
    signature = "ending-cache-v1:rom:deps",
    registration = {
      messageBank = 180,
    },
    showcase = {
      messageBank = 181,
      mainBg = { path = "show-main", sha1 = "aa" },
      subBg = { path = "show-sub", sha1 = "bb" },
    },
    credits = {
      frames = CREDIT_FRAMES,
      musicBoxWaitFrames = MUSIC_BOX_WAIT,
      messageBank = 440,
      titleMessages = { heartgold = 0, soulsilver = 1 },
      sceneTransitionTimings = { 890, 1780, 2615, 3030, 4295 },
      screenFlipTimings = { 890, 1780, 2615, 3030, 4295 },
      spriteResources = { charMember = 1, paletteMember = 0, cellMember = 2, animMember = 3 },
      cutsceneResources = { charBaseMember = 20, paletteMember = 149, count = 16 },
      scenes = {
        {
          index = 0,
          lower = { path = "data/generated/ending/images/a.png", sha1 = "aa" },
          upper = { path = "data/generated/ending/images/b.png", sha1 = "bb" },
        },
      },
      pages = {
        { page = 0, startTime = 0, duration = 105, lines = { { x = 0, y = 70, message = 0 } } },
        { page = 1, startTime = 110, duration = 105, lines = { { x = 20, y = 80, message = 3 } } },
      },
      theEnd = { path = "data/generated/ending/images/end.png", sha1 = "ee" },
    },
  }
end

local function showcaseStatus()
  return {
    app = "hallOfFame",
    section = "showcase",
    phase = "browsing",
    recordNumber = 7,
    total = 7,
    retained = 1,
    date = { year = 2000, month = 1, day = 1 },
    partySize = 2,
    party = {
      { species = "TYPHLOSION", level = 60, form = 0 },
      { species = "PIDGEOT", level = 55, form = 0 },
    },
    cursor = 0,
    exitSelected = false,
    selectedMon = 0,
    page = "grid",
    mon = nil,
  }
end

-- Valid blank PNG bytes so silhouette admission can decode them through
-- the real image decoder while the fake graphics stack stays non-rendering.
local function blankPng(width, height)
  local pixels = {}
  for _ = 1, (width or 80) * (height or 80) do
    pixels[#pixels + 1] = string.char(0, 0, 0, 0)
  end
  local data = love.image.newImageData(width or 80, height or 80)
  return data:encode("png"):getString()
end

local BLANK_PNG = blankPng(80, 80)
-- Generated rasters decode through the shared G4IM contract, so generated
-- paths serve canonical raster bytes while legacy PNG paths keep real PNG.
local BLANK_G4IM = RasterEncoder.encode(80, 80, string.rep("\0", 80 * 80 * 4))

local function fakeResources(sink)
  local images = {}
  return {
    graphics = {
      draw = function(first, second, third, fourth, fifth, sixth, seventh)
        -- Host calls use dot syntax (no self): (image, x, y),
        -- (image, quad, x, y) or scaled (image, quad, x, y, r, sx, sy).
        local image, x, y, scaleX, scaleY
        if seventh ~= nil or sixth ~= nil or fifth ~= nil then
          image, x, y, scaleX, scaleY = first, third, fourth, sixth, seventh
        elseif fourth ~= nil then
          image, x, y = first, third, fourth
        else
          image, x, y = first, second, third
        end
        sink.images = sink.images or {}
        sink.images[#sink.images + 1] = { image = image, x = x, y = y, scaleX = scaleX, scaleY = scaleY }
      end,
      rectangle = function(_, mode, x, y, w, h)
        sink.overlays = sink.overlays or {}
        sink.overlays[#sink.overlays + 1] = { mode = mode, x = x, y = y }
      end,
      newQuad = function(_, x, y, w, h, iw, ih)
        return { x = x, y = y, width = w, height = h }
      end,
      newImage = function(_, fileData)
        local image = { fileData = fileData }
        function image:setFilter() end
        function image:release() end
        function image:getWidth()
          return 256
        end
        function image:getHeight()
          return 256
        end
        return image
      end,
    },
    textRenderer = {
      drawText = function(_, text, x, y)
        sink.text[#sink.text + 1] = { text = text, x = x, y = y }
      end,
    },
    windowRenderer = {
      drawStandardWindow = function(_, box)
        sink.windows[#sink.windows + 1] = box
      end,
    },
    icons = {
      handleFor = function(_, key)
        return {
          drawQuad = function(_, graphics, quad, x, y)
            sink.icons = sink.icons or {}
            sink.icons[#sink.icons + 1] = { key = key, x = x, y = y }
          end,
        }
      end,
      quadFor = function(_, key, frame)
        return { key = key, frame = frame }
      end,
    },
    monCatalog = {
      iconSelection = function(_, mon)
        return "icon:" .. tostring(mon.species)
      end,
      species = function(_, key)
        return { name = tostring(key), nativeId = 157, genderRatio = 31 }
      end,
      move = function(_, key)
        return { nativeId = 33 }
      end,
    },
    messageProvider = {
      acquireBank = function()
        return {}
      end,
      get = function(_, bank, id)
        return { bankId = bank, messageId = id, text = "msg" .. tostring(bank) .. ":" .. tostring(id), tokens = {} }
      end,
      format = function(_, template)
        return { text = template.text, tokens = {} }
      end,
      releaseBank = function() end,
    },
    images = images,
    cacheFs = {
      read = function(_, path)
        if type(path) == "string" and path:sub(-5) == ".g4im" then
          return BLANK_G4IM
        end
        return BLANK_PNG
      end,
      newFileData = function(_, bytes, path)
        return love.filesystem.newFileData(bytes, path)
      end,
      exists = function()
        return true
      end,
    },
  }
end

function T.tests.unready_presentation_draws_nothing_and_reports_zero_frames()
  local presentation = HallOfFamePresentation.new(nil)
  Assert.isFalse(presentation:isReady(), "a presentation without a bundle is not ready")
  Assert.equal(presentation:creditFrames(), 0, "an unready presentation owns no credit frames")
  local ok, err = pcall(function()
    return presentation:presentationPlan(showcaseStatus())
  end)
  Assert.isFalse(ok, "an unready presentation builds no showcase plan")
  Assert.isTrue(
    tostring(err):find("FIELD_ENDING_ASSET_MISSING", 1, true) ~= nil,
    "the missing bundle is attributed, not an assertion: " .. tostring(err)
  )
  local sink = { text = {}, windows = {} }
  local drawOk, drawErr = pcall(function()
    presentation:draw(fakeResources(sink), showcaseStatus())
  end)
  Assert.isFalse(drawOk, "an unready presentation draws nothing")
  Assert.equal(#sink.text, 0, "no text is drawn before readiness")
end

function T.tests.prepared_presentation_reports_source_timelines()
  local presentation = HallOfFamePresentation.new(bundle())
  Assert.isTrue(presentation:isReady(), "a prepared presentation is ready")
  Assert.equal(presentation:creditFrames(), CREDIT_FRAMES, "the roll keeps the source credit frames")
  Assert.equal(presentation:musicBoxWaitFrames(), MUSIC_BOX_WAIT, "The End keeps the source music-box wait")
end

function T.tests.prepared_showcase_plan_draws_record_party_and_credit_layers()
  local presentation = HallOfFamePresentation.new(bundle())
  local status = showcaseStatus()
  local plan = assert(presentation:presentationPlan(status), "a prepared presentation plans the showcase")
  Assert.equal(plan.inputKey, "hall-of-fame-showcase", "the showcase plan names its input geometry")
  Assert.isTrue(type(plan.render) == "function", "the showcase plan carries its render callback")
  local sink = { text = {}, windows = {} }
  local drawResources = fakeResources(sink)
  -- The draw receipt admits outside draw: static text, the record header
  -- with its real number/date, and the party's localized names. A steady
  -- draw then performs no bank acquisition.
  local admitted, admitFailure = presentation:admitImages(drawResources, { "showcase" })
  Assert.isTrue(admitted, "showcase text admits before the first draw: " .. tostring(admitFailure))
  local headerAdmitted, headerFailure =
    presentation:admitShowcaseHeader(status.recordNumber, status.date, drawResources)
  Assert.isTrue(headerAdmitted, "showcase header admits before the first draw: " .. tostring(headerFailure))
  local partyAdmitted, partyFailure = presentation:admitParty(status.party, drawResources)
  Assert.isTrue(partyAdmitted, "showcase party admits before the first draw: " .. tostring(partyFailure))
  plan.render(drawResources, status, plan)
  local joined = {}
  for _, entry in ipairs(sink.text) do
    joined[#joined + 1] = tostring(entry.text)
  end
  local painted = table.concat(joined, "\n")
  Assert.isTrue(painted:find("7", 1, true) ~= nil, "the showcase paints the source record number")
  Assert.isTrue(painted:find("msg181:0", 1, true) ~= nil, "the showcase paints its source header from bank 181")
  Assert.isTrue((sink.icons ~= nil and #sink.icons == 2), "the showcase draws the recorded party's own icons")
end

function T.tests.prepared_registration_draws_congratulations_party()
  local tracks = {}
  local steps = {}
  for index = 1, 10 do
    steps[index] = { next = 0, duration = 1, xOffset = 0 }
  end
  tracks.TYPHLOSION = {
    front = { cryDelay = 5, steps = steps },
    back = { cryDelay = 7, steps = steps },
    heights = { [0] = { male = 40, female = 40 } },
  }
  local function frame(path)
    return {
      frames = { { path = path, width = 32, height = 32, origin = { x = 0, y = 0 }, durationTicks = 1 } },
      playMode = "forward",
      loopStart = 0,
    }
  end
  local bundle = {
    signature = "ending-cache-v1:rom:deps",
    registration = {
      messageBank = 180,
      bgIndiv = { { path = "bg0", sha1 = "aa" }, { path = "bg1", sha1 = "bb" }, { path = "bg2", sha1 = "cc" } },
      bgWhole = { { path = "bgw0", sha1 = "dd" }, { path = "bgw1", sha1 = "ee" } },
      twinkle = { [0] = frame("tw") },
      twinkleShadow = { [0] = frame("tws") },
      shadow = { [0] = frame("sh") },
      playerEthan = { [0] = frame("pl") },
      playerLyra = { [0] = frame("pl") },
      monTracks = tracks,
      spotlightColors = {
        { 31, 31, 12 },
        { 31, 31, 16 },
        { 31, 28, 8 },
        { 31, 31, 12 },
        { 31, 31, 16 },
        { 31, 28, 8 },
        { 31, 31, 12 },
        { 31, 31, 12 },
      },
      confettiColors = {
        { 31, 0, 0 },
        { 0, 31, 0 },
        { 0, 0, 31 },
        { 31, 31, 0 },
        { 0, 31, 31 },
        { 31, 0, 31 },
        { 31, 31, 31 },
        { 16, 16, 16 },
      },
      flashFrames = 40,
      reflashFrames = 15,
      fadeFrames = 15,
      flashSe = "SEQ_SE_GS_DENDOUIRI_FLASH",
      kanseiSe = "SEQ_SE_GS_DENDOUIRI_KANSEI",
      bgm = "SEQ_GS_E_DENDOUIRI",
    },
    showcase = {
      messageBank = 181,
      mainBg = { path = "show-main", sha1 = "aa" },
      subBg = { path = "show-sub", sha1 = "bb" },
    },
    credits = {
      frames = CREDIT_FRAMES,
      musicBoxWaitFrames = MUSIC_BOX_WAIT,
      messageBank = 440,
      titleMessages = { heartgold = 0, soulsilver = 1 },
      sceneTransitionTimings = { 890 },
      screenFlipTimings = { 890 },
      scenes = {},
      pages = { { page = 0, startTime = 0, duration = 105, lines = {} } },
      theEnd = { path = "data/generated/ending/images/end.png", sha1 = "ee" },
    },
  }
  local presentation = HallOfFamePresentation.new(bundle)
  local status = {
    section = "registration",
    phase = "congratulations",
    party = {
      {
        species = "TYPHLOSION",
        level = 60,
        form = 0,
        personality = 0,
        nickname = "TYPHLOSION",
        otName = "GOLD",
        origin = { trainerId = 1, trainerName = "GOLD", game = "heartgold" },
        met = { location = 1 },
        egg = { location = 0 },
      },
    },
    playerName = "GOLD",
    trainerId = 1,
    playHours = 1,
    playMinutes = 2,
  }
  local sink = { text = {}, windows = {} }
  local drawResources = fakeResources(sink)
  drawResources.monCatalog.form = function(_, _)
    return { portrait = "TYPHLOSION/f0/male/plain" }
  end
  drawResources.cacheFs.loadLua = function(_, path)
    if tostring(path):find("portraits", 1, true) ~= nil then
      return {
        entries = {
          ["TYPHLOSION/f0/male/plain"] = {
            pageId = 0,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["TYPHLOSION/f0/male/plain/back"] = {
            pageId = 0,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["TYPHLOSION/f0/female/plain"] = {
            pageId = 0,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["TYPHLOSION/f0/female/plain/back"] = {
            pageId = 0,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["TYPHLOSION/f0/female/shiny"] = {
            pageId = 0,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["TYPHLOSION/f0/female/shiny/back"] = {
            pageId = 0,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["TYPHLOSION/f0/male/plain/back"] = {
            pageId = 0,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
        },
      }
    end
    return {
      memo = {
        landmarks = { wildByLocation = { [1] = "TOWN" }, giftByLocation = {}, fallback = "NOWHERE" },
      },
    }
  end
  drawResources.graphics.newQuad = function(_, x, y, w, h, iw, ih)
    return { x = x, y = y, width = w, height = h, imageWidth = iw, imageHeight = ih }
  end
  local HallOfFamePresentation = require("game.hgss.src.ending.HallOfFamePresentation")
  local admitted, admitFailure = presentation:admitImages(drawResources, { "registration" })
  Assert.isTrue(admitted, "registration art and text admit before the first draw: " .. tostring(admitFailure))
  local partyAdmitted, partyFailure = presentation:admitParty(status.party, drawResources)
  Assert.isTrue(partyAdmitted, "registration party admits before the first draw: " .. tostring(partyFailure))
  presentation:noteIconsAdmitted()
  local portraitsAdmitted, portraitsFailure = presentation:admitPortraits(drawResources, status.party)
  Assert.isTrue(portraitsAdmitted, "registration portraits admit before the first draw: " .. tostring(portraitsFailure))
  presentation:notePortraitsAdmitted()
  local _, memoFailure = presentation:admitMemoMaps(drawResources.cacheFs)
  Assert.isNil(memoFailure, "memo landmarks admit before the first draw")
  local memo = assert(presentation:memoMaps(), "memo landmarks admit before the first draw")
  local detailAdmitted, detailFailure =
    presentation:admitRegistrationDetail(status.party[1], drawResources, memo, { name = "GOLD", trainerId = 1 }, nil)
  Assert.isTrue(detailAdmitted, "registration detail admits before the first draw: " .. tostring(detailFailure))
  local wholeAdmitted, wholeFailure = presentation:admitWholePartyLines("GOLD", 1, 1, 2, drawResources)
  Assert.isTrue(wholeAdmitted, "whole-party lines admit before the first draw: " .. tostring(wholeFailure))
  presentation:noteDetailsAdmitted()
  -- Drive the scene to its whole-party photo wait, then draw one frame of
  -- the group photo: no bank acquisition, no missing art, no crash.
  local RegistrationScene = require("game.hgss.src.ending.RegistrationScene")
  local scene = RegistrationScene.new({ party = status.party, tracks = tracks })
  local guard = 0
  while not scene:status().photoWait and guard < 5000 do
    scene:step(nil)
    guard = guard + 1
  end
  Assert.isTrue(scene:status().photoWait, "the reveal reaches its photo wait")
  status.registration = scene:status()
  local drawOk, drawErr = pcall(presentation.draw, presentation, drawResources, status)
  Assert.isTrue(drawOk, "the whole-party photo draws its admitted bundle: " .. tostring(drawErr))
  local joined = {}
  for _, entry in ipairs(sink.text) do
    joined[#joined + 1] = tostring(entry.text)
  end
  Assert.isTrue(
    table.concat(joined, "\n"):find("msg180:16", 1, true) ~= nil,
    "the whole-party photo paints its congratulations line"
  )
  Assert.isTrue(#sink.windows > 0, "the whole-party photo paints its windows")
  Assert.isTrue(sink.images ~= nil and #sink.images > 0, "the whole-party photo draws its admitted art")
end

function T.tests.prepared_credits_draw_paints_current_page_lines()
  local presentation = HallOfFamePresentation.new(bundle())
  local status = { section = "credits", phase = "credits", timer = 115, page = 1 }
  local sink = { text = {}, windows = {} }
  local drawResources = fakeResources(sink)
  -- Images admit outside draw; a steady draw then performs no filesystem or
  -- GPU work and still paints the admitted layers.
  local admitted, admitFailure = presentation:admitImages(drawResources)
  Assert.isTrue(admitted, "credit images admit before the first draw: " .. tostring(admitFailure))
  presentation:draw(drawResources, status)
  local joined = {}
  for _, entry in ipairs(sink.text) do
    joined[#joined + 1] = tostring(entry.text)
  end
  Assert.isTrue(
    table.concat(joined, "\n"):find("msg440:", 1, true) ~= nil,
    "the roll paints the current page's source message line from bank 440"
  )
  Assert.isTrue(sink.images ~= nil and #sink.images >= 2, "the roll draws its source background layers")
  for _, line in ipairs(sink.text) do
    Assert.isNil(tostring(line.text):find("scene ", 1, true), "the roll never paints a diagnostic scene label")
    Assert.isNil(tostring(line.text):find("bank", 1, true), "the roll never paints a bank identity stand-in")
  end
end

function T.tests.credits_draw_paints_dancers_clouds_and_cutscenes()
  local staged = bundle()
  local function baked(path)
    return { frames = { { path = path, blank = false, durationTicks = 2 } }, playMode = "forward_loop" }
  end
  staged.credits.danceSequences = { [6] = baked("dance"), [7] = baked("cloud") }
  staged.credits.danceSeqsByScene = { 6, 1, 2, 4, 3, 5 }
  staged.credits.cloudSeq = 7
  staged.credits.cutscenes = {
    {
      uniqueSprites = 1,
      totalSprites = 1,
      spriteIds = { 0 },
      params = { { spriteIdx = 0, animSeq = 2, x = 128, y = 96, activateTime = 4 } },
    },
  }
  staged.credits.cutsceneSprites = {
    [0] = { sequences = { [2] = baked("cutscene") } },
  }
  local presentation = HallOfFamePresentation.new(staged)
  local sink = { text = {}, windows = {} }
  local drawResources = fakeResources(sink)
  local admitted, admitFailure = presentation:admitImages(drawResources, { "credits" })
  Assert.isTrue(admitted, "choreography art admits before the first draw: " .. tostring(admitFailure))
  local status = {
    phase = "credits",
    timer = 890,
    versionId = "soulsilver",
    credits = {
      timer = 890,
      sceneIdx = 0,
      danceSeq = 6,
      danceClock = 890,
      cloudSeq = 7,
      cloudsVisible = true,
      cloudClock = 0,
      screensFlipped = false,
      flipCount = 1,
      cutsceneIdx = 0,
      cutsceneSprites = { { spriteId = 0, animSeq = 2, x = 128, y = 96, active = true, elapsed = 1 } },
      gender = "male",
      done = false,
    },
  }
  local drawOk, drawErr = pcall(presentation.draw, presentation, drawResources, status)
  Assert.isTrue(drawOk, "the choreography draws its admitted bundle: " .. tostring(drawErr))
  local images = sink.images or {}
  -- Two background layers plus six dancers, six transition clouds and one
  -- active cutscene sprite, all from the admitted bundle.
  Assert.equal(#images, 15, "the roll draws its backgrounds, dancers, clouds and cutscene")
  local cutscene = false
  local dancer = false
  for _, entry in ipairs(images) do
    if entry.x == 128 and entry.y == 96 then
      cutscene = true
    end
    if entry.x == 16 and entry.y == 16 then
      dancer = true
    end
  end
  Assert.isTrue(cutscene, "the active cutscene sprite draws at its source anchor")
  Assert.isTrue(dancer, "the visible dance set draws at its source formation")
end

function T.tests.save_status_draw_paints_the_reported_message()
  local presentation = HallOfFamePresentation.new(bundle())
  local sink = { text = {}, windows = {} }
  presentation:draw(fakeResources(sink), { phase = "save_failed", saveMessage = "Save failed: disk" })
  local joined = {}
  for _, entry in ipairs(sink.text) do
    joined[#joined + 1] = tostring(entry.text)
  end
  Assert.isTrue(
    table.concat(joined, "\n"):find("Save failed: disk", 1, true) ~= nil,
    "the save-status surface paints the retryable failure"
  )
end

function T.tests.the_end_draw_paints_without_party()
  local presentation = HallOfFamePresentation.new(bundle())
  local sink = { text = {}, windows = {} }
  local drawResources = fakeResources(sink)
  local admitted, admitFailure = presentation:admitImages(drawResources)
  Assert.isTrue(admitted, "The End admits before the first draw: " .. tostring(admitFailure))
  presentation:draw(drawResources, { phase = "the_end" })
  -- The source disables text/OBJ layers over The End and prints no edition
  -- title on top of it (the title ran at credit init).
  Assert.equal(#sink.text, 0, "The End draws its source art, not overlaid text")
  Assert.isTrue(sink.images ~= nil and #sink.images == 1, "The End draws its published source art")
  Assert.equal(#sink.windows, 0, "The End draws its source art, not a generic window")
end

function T.tests.prepare_rejects_a_bundle_missing_a_section()
  local presentation = HallOfFamePresentation.new(nil)
  local bad = bundle()
  bad.showcase = nil
  local ok, err = pcall(function()
    presentation:prepare(bad)
  end)
  Assert.isFalse(ok, "a bundle missing a section never becomes ready")
  Assert.isFalse(presentation:isReady(), "a rejected bundle leaves the presentation unready")
  Assert.isTrue(tostring(err):find("showcase", 1, true) ~= nil, "the rejection names the section")
end

-- The semantic demand distinguishes pending from terminal: an explicit
-- demand failure is terminal, a ready receipt with a missing bundle is
-- terminal, and only an unready receipt without a failure stays pending.
function T.tests.showcase_preparation_distinguishes_pending_from_terminal()
  local HallOfFameScreenState = require("game.hgss.src.ending.HallOfFameScreenState")
  local HallOfFameState = require("libs.hgss.src.save.HallOfFameState")
  local function screen()
    return HallOfFameScreenState.new({ app = "hallOfFame" }, {
      hallOfFame = HallOfFameState.empty(),
      presentation = HallOfFamePresentation.new(nil),
    })
  end
  -- Pending demand + missing bundle: pending, never a failure.
  do
    local state = screen()
    local ready, failure = state:preparePresentation({
      cacheFs = {
        loadLua = function()
          error("missing index")
        end,
      },
      requestEnding = function()
        return nil, nil
      end,
    })
    Assert.isFalse(ready == true, "a cold bundle stays pending")
    Assert.isNil(failure, "pending carries no failure")
  end
  -- Explicit demand failure: terminal.
  do
    local state = screen()
    local ready, failure = state:preparePresentation({
      requestEnding = function()
        return nil, "worker boom"
      end,
    })
    Assert.isFalse(ready == true, "a failed demand never reads ready")
    Assert.isTrue(tostring(failure):find("boom", 1, true) ~= nil, "the demand failure is attributed")
  end
  -- Ready receipt but missing bundle: terminal, not an endless pending.
  do
    local state = screen()
    local ready, failure = state:preparePresentation({
      cacheFs = {
        loadLua = function()
          error("missing index")
        end,
      },
      requestEnding = function()
        return true, nil
      end,
    })
    Assert.isFalse(ready == true, "a ready receipt with no bundle never reads ready")
    Assert.isTrue(failure ~= nil, "the published-but-missing bundle is terminal")
  end
end

function T.tests.co_resident_portrait_selectors_share_one_page_with_distinct_quads()
  local staged = bundle()
  staged.registration.shadow = { [0] = { frames = { { path = "sh", width = 8, height = 8, durationTicks = 1 } } } }
  local presentation = HallOfFamePresentation.new(staged)
  local sink = { text = {}, windows = {} }
  local resources = fakeResources(sink)
  resources.monCatalog.form = function(_, _)
    return { portrait = "SPECIES/f0/male/plain" }
  end
  resources.cacheFs.loadLua = function(_, path)
    if tostring(path):find("portrait", 1, true) ~= nil then
      return {
        entries = {
          ["SPECIES/f0/male/plain"] = {
            pageId = 7,
            width = 320,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/male/plain/back"] = {
            pageId = 7,
            width = 320,
            height = 80,
            frames = { { x = 80, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/female/plain"] = {
            pageId = 7,
            width = 320,
            height = 80,
            frames = { { x = 160, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/female/plain/back"] = {
            pageId = 7,
            width = 320,
            height = 80,
            frames = { { x = 240, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/male/shiny"] = {
            pageId = 7,
            width = 320,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/male/shiny/back"] = {
            pageId = 7,
            width = 320,
            height = 80,
            frames = { { x = 80, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/female/shiny"] = {
            pageId = 7,
            width = 320,
            height = 80,
            frames = { { x = 160, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/female/shiny/back"] = {
            pageId = 7,
            width = 320,
            height = 80,
            frames = { { x = 240, y = 0, width = 80, height = 80 } },
          },
        },
      }
    end
    return { memo = { landmarks = { wildByLocation = {}, giftByLocation = {}, fallback = "NOWHERE" } } }
  end
  resources.graphics.newQuad = function(x, y, w, h, iw, ih)
    return { x = x, y = y, width = w, height = h }
  end
  resources.monCatalog.form = function(_, _)
    return { portrait = "SPECIES/f0/male/plain" }
  end
  local party = {
    { species = "SPECIES", level = 5, form = 0, personality = 0, origin = { trainerId = 1 } },
  }
  -- Coerce the shared selector owner onto one page with distinct rects.
  local HallOfFame = require("game.hgss.src.ending.HallOfFamePresentation")
  local pair = HallOfFame.portraitSelectorsFor(party[1], {
    species = function()
      return { name = "SPECIES", nativeId = 1, genderRatio = 31 }
    end,
    form = function()
      return { portrait = "SPECIES/f0/male/plain" }
    end,
  })
  Assert.isTrue(pair ~= nil, "the selector owner resolves its pair")
  local imagesAdmitted, imagesFailure = presentation:admitImages(resources, { "registration" })
  Assert.isTrue(imagesAdmitted, "registration images admit: " .. tostring(imagesFailure))
  local admitted, failure = presentation:admitPortraits(resources, party)
  Assert.isTrue(admitted, "co-resident portraits admit: " .. tostring(failure))
  local pages = 0
  for _ in pairs(presentation._portraitPages) do
    pages = pages + 1
  end
  Assert.equal(pages, 1, "co-resident selectors share one uploaded page")
  local frontImage, frontQuad = presentation:_portraitFrame(resources, pair.front, 1, "normal")
  local backImage, backQuad = presentation:_portraitFrame(resources, pair.back, 1, "normal")
  Assert.isTrue(frontImage == backImage, "one page backs both selectors")
  Assert.isTrue(frontQuad ~= backQuad, "distinct rectangles sample distinct quads")
  Assert.isTrue(frontQuad.x ~= backQuad.x, "the sampled cells differ on the shared page")
end

function T.tests.portrait_draw_applies_the_scene_scale()
  local stagedScale = bundle()
  stagedScale.registration.shadow = { [0] = { frames = { { path = "sh", width = 8, height = 8, durationTicks = 1 } } } }
  local presentation = HallOfFamePresentation.new(stagedScale)
  local sink = { text = {}, windows = {} }
  local resources = fakeResources(sink)
  resources.graphics.newQuad = function(x, y, w, h, iw, ih)
    return { x = x, y = y, width = w, height = h }
  end
  resources.monCatalog.form = function(_, _)
    return { portrait = "SPECIES/f0/male/plain" }
  end
  resources.cacheFs.loadLua = function(_, path)
    if tostring(path):find("portrait", 1, true) ~= nil then
      return {
        entries = {
          ["SPECIES/f0/male/plain"] = {
            pageId = 3,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/male/plain/back"] = {
            pageId = 3,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/female/plain"] = {
            pageId = 3,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/female/plain/back"] = {
            pageId = 3,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/male/shiny"] = {
            pageId = 3,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/male/shiny/back"] = {
            pageId = 3,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/female/shiny"] = {
            pageId = 3,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
          ["SPECIES/f0/female/shiny/back"] = {
            pageId = 3,
            width = 80,
            height = 80,
            frames = { { x = 0, y = 0, width = 80, height = 80 } },
          },
        },
      }
    end
    return { memo = { landmarks = { wildByLocation = {}, giftByLocation = {}, fallback = "NOWHERE" } } }
  end
  local party = {
    { species = "SPECIES", level = 5, form = 0, personality = 0, origin = { trainerId = 1 } },
  }
  local HallOfFame = require("game.hgss.src.ending.HallOfFamePresentation")
  local pair = HallOfFame.portraitSelectorsFor(party[1], {
    species = function()
      return { name = "SPECIES", nativeId = 1, genderRatio = 31 }
    end,
    form = function()
      return { portrait = "SPECIES/f0/male/plain" }
    end,
  })
  local imagesAdmitted = presentation:admitImages(resources, { "registration" })
  Assert.isTrue(imagesAdmitted, "registration images admit before the scale draw")
  local admitted = presentation:admitPortraits(resources, party)
  Assert.isTrue(admitted, "portraits admit before the scale draw")
  sink.images = {}
  presentation:_drawPortrait(resources, pair.front, 1, 10, 20, "normal", 1, 0.5)
  local drawn = assert(sink.images[#sink.images], "a scaled portrait draws")
  Assert.equal(drawn.scaleX, 0.5, "the scene scale reaches the draw")
  Assert.equal(drawn.scaleY, 0.5, "the scene scale stays uniform")
end

function T.tests.save_fade_retains_the_success_surface()
  local presentation = HallOfFamePresentation.new(bundle())
  local sink = { text = {}, windows = {} }
  local resources = fakeResources(sink)
  local admitted, failure = presentation:admitImages(resources, { "save" })
  Assert.isTrue(admitted, "save art admits: " .. tostring(failure))
  local saveAdmitted, saveFailure = presentation:admitSaveResult("GOLD", resources)
  Assert.isTrue(saveAdmitted, "save result admits: " .. tostring(saveFailure))
  sink.text = {}
  presentation:draw(resources, { phase = "save_fade", playerName = "GOLD", fadeAlpha = 0.5 })
  local joined = {}
  for _, entry in ipairs(sink.text) do
    joined[#joined + 1] = tostring(entry.text)
  end
  local painted = table.concat(joined, "\n")
  Assert.isTrue(painted:find("msg40:16", 1, true) ~= nil, "the fade retains the success line, not the saving line")
end

function T.tests.credits_draw_uses_the_choreography_snapshot_not_the_reset_timer()
  local presentation = HallOfFamePresentation.new(bundle())
  local sink = { text = {}, windows = {} }
  local resources = fakeResources(sink)
  local staged = bundle()
  staged.credits.danceSequences = {
    [1] = { frames = { { durationTicks = 1, path = "dance", blank = false } }, playMode = "forward" },
    [7] = { frames = { { durationTicks = 1, path = "cloud", blank = false } }, playMode = "forward" },
  }
  presentation = HallOfFamePresentation.new(staged)
  local admitted, failure = presentation:admitImages(resources, { "credits" })
  Assert.isTrue(admitted, "credit art admits: " .. tostring(failure))
  sink.images = {}
  -- A choreography deep in the roll with the reset fade timer: the
  -- background must follow the frozen snapshot, not timer 0.
  local choreo = {
    timer = 2000,
    sceneIdx = 2,
    danceSeq = 1,
    danceClock = 0,
    cloudSeq = 7,
    cloudsVisible = false,
    cloudClock = 0,
    screensFlipped = true,
    flipCount = 1,
    cutsceneIdx = 0,
    cutsceneSprites = {},
    gender = "male",
  }
  presentation:draw(resources, {
    phase = "credits_fade",
    timer = 0,
    fadeAlpha = 0.5,
    credits = choreo,
  })
  Assert.isTrue(#(sink.images or {}) >= 2, "the frozen roll still draws its scene layers")
end

function T.tests.showcase_paints_all_four_moves_without_icon_overlap()
  -- F03: a history record with four distinct moves shows every move in
  -- its own rectangle, and the detail panel never overlaps the icon grid.
  local staged = bundle()
  staged.showcase.mainBg = { path = "show-main", sha1 = "aa" }
  staged.showcase.subBg = { path = "show-sub", sha1 = "bb" }
  local presentation = HallOfFamePresentation.new(staged)
  local sink = { text = {}, windows = {} }
  local resources = fakeResources(sink)
  -- Admit images through the real path so mainBg/subBg upload.
  resources.cacheFs.read = function(_, _)
    return BLANK_PNG
  end
  local admitted, failure = presentation:admitImages(resources, { "showcase" })
  Assert.isTrue(admitted, "showcase art admits: " .. tostring(failure))
  local status = showcaseStatus()
  status.party = {
    {
      species = "TYPHLOSION",
      level = 60,
      form = 0,
      personality = 0,
      otId = 1,
      otName = "VERYLONGOTNAME",
      nickname = "VERYLONGNICKNAME",
      moves = { "A", "BB", "CCC", "DDDD" },
    },
  }
  status.mon = status.party[1]
  status.cursor = 0
  status.exitSelected = false
  -- Move names resolve through the catalog: distinct lengths give distinct
  -- native ids, and the fake bank paints msg750:<id>. Override before
  -- admission so warmed text matches drawn text.
  resources.monCatalog.move = function(_, key)
    return { nativeId = string.len(tostring(key)) }
  end
  local headerAdmitted, headerFailure = presentation:admitShowcaseHeader(status.recordNumber, status.date, resources)
  Assert.isTrue(headerAdmitted, "showcase header admits: " .. tostring(headerFailure))
  local partyAdmitted, partyFailure = presentation:admitParty({
    { species = "TYPHLOSION", level = 60, form = 0, moves = { "A", "BB", "CCC", "DDDD" } },
  }, resources)
  Assert.isTrue(partyAdmitted, "showcase party admits: " .. tostring(partyFailure))
  sink.text = {}
  sink.icons = {}
  presentation:draw(resources, status)
  local painted = {}
  for _, entry in ipairs(sink.text) do
    painted[#painted + 1] = tostring(entry.text)
  end
  local joined = table.concat(painted, "\n")
  for _, id in ipairs({ 1, 2, 3, 4 }) do
    -- Each distinct move id paints; the fourth slot is never dropped.
    Assert.isTrue(joined:find("msg750:" .. tostring(id), 1, true) ~= nil, "move " .. id .. " paints")
  end
  -- Detail rows stay at/below y=116 while icons stay at/above y=100.
  local detailTop = 1e9
  for _, entry in ipairs(sink.text) do
    if tostring(entry.text):find("msg750:", 1, true) ~= nil then
      detailTop = math.min(detailTop, tonumber(entry.y) or 1e9)
    end
  end
  Assert.isTrue(detailTop >= 140, "moves paint inside the detail panel")
  for _, icon in ipairs(sink.icons or {}) do
    Assert.isTrue((tonumber(icon.y) or 0) + 32 <= 112, "icons never enter the detail panel")
  end
end

function T.tests.credits_overlay_applies_during_page_gaps()
  -- F01: the fade overlay paints even when no text page displays, so
  -- page gaps and the opening title fade together with paged frames.
  local staged = bundle()
  staged.credits.pages = {
    { page = 0, startTime = 200, duration = 10, lines = { { x = 8, y = 24, message = 0 } } },
  }
  staged.credits.scenes = {}
  local presentation = HallOfFamePresentation.new(staged)
  local sink = { text = {}, windows = {} }
  local resources = fakeResources(sink)
  local admitted, failure = presentation:admitImages(resources, { "credits" })
  Assert.isTrue(admitted, "credit art admits: " .. tostring(failure))
  sink.overlays = {}
  presentation:draw(resources, {
    phase = "credits_fade",
    timer = 0,
    fadeAlpha = 0.5,
    credits = { timer = 0, sceneIdx = 0, danceSeq = nil },
  })
  Assert.isTrue(#(sink.overlays or {}) >= 1, "the fade paints with no active page")
end

local function admittedShowcase(status)
  local presentation = HallOfFamePresentation.new(bundle())
  local sink = { text = {}, windows = {} }
  local resources = fakeResources(sink)
  local admitted, failure = presentation:admitImages(resources, { "showcase" })
  Assert.isTrue(admitted, "showcase art admits: " .. tostring(failure))
  local headerAdmitted, headerFailure = presentation:admitShowcaseHeader(status.recordNumber, status.date, resources)
  Assert.isTrue(headerAdmitted, "showcase header admits: " .. tostring(headerFailure))
  local partyAdmitted, partyFailure = presentation:admitParty(status.party, resources)
  Assert.isTrue(partyAdmitted, "showcase party admits: " .. tostring(partyFailure))
  return presentation, sink, resources
end

-- Retail hides the detail panel on empty slots and keeps it on exit
-- (ShowMonDetail/HideMonDetail); the Return line belongs only to the exit
-- target in the grid, never to the detail panel.
function T.tests.empty_slot_hides_detail_and_keeps_cursor_marker()
  local status = showcaseStatus()
  status.cursor = 5
  status.selectedMon = nil
  local presentation, sink, resources = admittedShowcase(status)
  presentation:draw(resources, status)
  local returnLines = 0
  local cursorPainted = false
  for _, entry in ipairs(sink.text) do
    if entry.text == "msg181:6" and entry.y == 116 then
      returnLines = returnLines + 1
    end
    if entry.text == ">" and entry.x == 190 and entry.y == 76 then
      cursorPainted = true
    end
  end
  Assert.equal(returnLines, 0, "an empty slot paints no Return line in the detail panel")
  Assert.isTrue(cursorPainted, "the cursor marker paints on the empty slot")
end

-- A mon whose icon cannot resolve fails the draw closed; it must never
-- compact the party and shift later icons into earlier slots.
function T.tests.unresolvable_icon_fails_instead_of_shifting_slots()
  local status = showcaseStatus()
  local presentation, sink, resources = admittedShowcase(status)
  resources.monCatalog.iconSelection = function(_, mon)
    if mon.species == "TYPHLOSION" then
      error("no icon for slot zero", 0)
    end
    return "icon:" .. tostring(mon.species)
  end
  local ok, err = pcall(function()
    presentation:draw(resources, status)
  end)
  Assert.isFalse(ok, "an unresolvable slot-zero icon faults the draw: " .. tostring(err))
end

-- Localized names come from the message banks; a species the catalog cannot
-- resolve is a terminal asset fault, never the raw catalog key painted as
-- plausible UI.
function T.tests.unknown_species_name_fails_instead_of_painting_raw_key()
  local presentation, sink, resources = admittedShowcase(showcaseStatus())
  local status = showcaseStatus()
  status.party = {
    { species = "MISSINGNO", level = 60, form = 0, nickname = "MISSINGNO", otName = "OT", moves = { "", "", "", "" } },
  }
  status.mon = status.party[1]
  resources.monCatalog.species = function(_, key)
    if key == "MISSINGNO" then
      return nil
    end
    return { name = tostring(key), nativeId = 157, genderRatio = 31 }
  end
  local ok, err = pcall(function()
    presentation:draw(resources, status)
  end)
  Assert.isFalse(ok, "an unknown species faults instead of painting its raw key: " .. tostring(err))
  Assert.isTrue(
    tostring(err):find("MISSINGNO", 1, true) ~= nil,
    "the fault names the unresolvable species, got: " .. tostring(err)
  )
end

-- The recorded nickname prints verbatim (retail prints the nickname buffer
-- on its own window); only an empty nickname falls back to the species
-- name, never a mon nicknamed exactly its catalog key.
function T.tests.recorded_nickname_paints_verbatim()
  local status = showcaseStatus()
  status.party = {
    {
      species = "TYPHLOSION",
      level = 60,
      form = 0,
      nickname = "TYPHLOSION",
      otName = "GOLD",
      personality = 1,
      otId = 1,
      moves = { "", "", "", "" },
    },
  }
  status.mon = status.party[1]
  local presentation, sink, resources = admittedShowcase(status)
  presentation:draw(resources, status)
  local found = false
  for _, entry in ipairs(sink.text) do
    if entry.y == 116 and string.find(entry.text, "TYPHLOSION", 1, true) ~= nil then
      found = true
    end
  end
  Assert.isTrue(found, "the detail line paints the recorded nickname verbatim")
end

-- The header reads the record's own number and date; a status without them
-- is a programming fault, never a fabricated page zero dated year 0.
function T.tests.showcase_header_requires_record_number_and_date()
  local status = showcaseStatus()
  status.date = nil
  local presentation, sink, resources = admittedShowcase(showcaseStatus())
  local ok, err = pcall(function()
    presentation:draw(resources, status)
  end)
  Assert.isFalse(ok, "a header without a date faults instead of inventing year 0: " .. tostring(err))
  Assert.isTrue(
    tostring(err):lower():find("date", 1, true) ~= nil,
    "the fault names the missing record date, got: " .. tostring(err)
  )
end

local function bakedSequence(prefix, frameCount, duration)
  local frames = {}
  for i = 1, frameCount do
    frames[i] = {
      path = prefix .. "-frame" .. i,
      width = 32,
      height = 32,
      durationTicks = duration or 6,
      origin = { x = 0, y = 0 },
    }
  end
  return { playMode = "forward_loop", loopStart = 0, frames = frames }
end

-- The baked follower icons tick on the showcase clock, honor the shiny
-- palette variant, and gate draw readiness until the open party's frames
-- admit (only that party, never the whole species library).
function T.tests.baked_showcase_icons_tick_and_gate_readiness()
  local staged = bundle()
  local function iconEntry(prefix)
    return {
      large = false,
      normal = bakedSequence(prefix .. "-normal", 2, 6),
      shiny = bakedSequence(prefix .. "-shiny", 2, 6),
    }
  end
  staged.showcase.icons = {
    TYPHLOSION = { [0] = { male = iconEntry("typhlosion"), female = iconEntry("typhlosion-f") } },
    PIDGEOT = { [0] = { male = iconEntry("pidgeot"), female = iconEntry("pidgeot-f") } },
  }
  staged.showcase.cursorSprites = {
    [0] = bakedSequence("prev", 1),
    [1] = bakedSequence("next", 1),
    [2] = bakedSequence("exit", 1),
    [3] = bakedSequence("cursor-party", 2, 4),
    [4] = bakedSequence("cursor-exit", 1),
  }
  staged.showcase.shadow = { [0] = bakedSequence("shadow", 1) }
  local presentation = HallOfFamePresentation.new(staged)
  local sink = { text = {}, windows = {} }
  local resources = fakeResources(sink)
  resources.monCatalog.species = function(_, key)
    return { name = tostring(key), nativeId = 157, genderRatio = 0 }
  end
  local status = showcaseStatus()
  status.party[1].otId = 0
  status.party[1].personality = 0
  local admitted, failure = presentation:admitImages(resources, { "showcase" })
  Assert.isTrue(admitted, "showcase art admits: " .. tostring(failure))
  local headerAdmitted, headerFailure = presentation:admitShowcaseHeader(status.recordNumber, status.date, resources)
  Assert.isTrue(headerAdmitted, "showcase header admits: " .. tostring(headerFailure))
  local partyAdmitted, partyFailure = presentation:admitParty(status.party, resources)
  Assert.isTrue(partyAdmitted, "showcase party admits: " .. tostring(partyFailure))
  presentation:notePortraitsAdmitted()
  Assert.isFalse(presentation:isDrawReady({ "showcase" }), "cold baked icons hold the showcase")
  local readPaths = {}
  local originalRead = resources.cacheFs.read
  resources.cacheFs.read = function(self, path)
    readPaths[path] = true
    return originalRead(self, path)
  end
  local iconsAdmitted, iconsFailure = presentation:admitShowcaseIcons(status.party, resources)
  Assert.isTrue(iconsAdmitted, "the open party's icons admit: " .. tostring(iconsFailure))
  Assert.isTrue(readPaths["typhlosion-shiny-frame1"] == true, "the shiny member's shiny frames admit")
  Assert.isTrue(readPaths["pidgeot-normal-frame1"] == true, "the normal member's normal frames admit")
  Assert.isNil(readPaths["typhlosion-normal-frame1"], "the unselected normal variant never admits")
  Assert.isTrue(presentation:isDrawReady({ "showcase" }), "admitted baked icons release the showcase")
  local function iconImages()
    -- Draw order: main/sub backgrounds, then the two party icons, then
    -- the cursor sprite (no portrait provider in this fake).
    local images = sink.images or {}
    return images[3] and images[3].image or nil, images[4] and images[4].image or nil
  end
  status.tick = 0
  presentation:draw(resources, status)
  local firstZero, secondZero = iconImages()
  Assert.isTrue(firstZero ~= nil and secondZero ~= nil, "both party icons paint")
  sink.images = {}
  status.tick = 6
  presentation:draw(resources, status)
  local firstSix = iconImages()
  Assert.isTrue(firstSix ~= nil and firstSix ~= firstZero, "the icon sequence ticks to its second frame")
end

return T
