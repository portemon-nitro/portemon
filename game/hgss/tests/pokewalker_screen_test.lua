-- Companion screen boundaries over a real offline session: confirmation
-- waits for a fresh device observation before settling (departure
-- revalidates and never credits pre-send steps; a failed fresh recall
-- leaves the stroll active behind retry / explicit last-known choices),
-- a failed offline reconciliation retries the
-- same observation exactly once instead of being abandoned, reads stay
-- observational, and the mod-appearance fingerprint decides retail vs
-- converted art through the composed screen. The session, mon service,
-- walker state, and store are production code over the synthetic fixture.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokewalkerFixture")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MonCache = require("libs.assets.src.MonCache")
local PcStorageGeometry = require("libs.hgss.src.ui.PcStorageGeometry")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local PokewalkerComposition = require("game.hgss.src.pokewalker.PokewalkerComposition")
local PokewalkerDevice = require("game.hgss.src.pokewalker.PokewalkerDevice")
local PokewalkerLcd = require("game.hgss.src.pokewalker.PokewalkerLcd")
local PokewalkerPages = require("game.hgss.src.pokewalker.PokewalkerPages")
local PokewalkerVisuals = require("game.hgss.src.pokewalker.PokewalkerVisuals")
local RasterImageFormat = require("libs.assets.src.RasterImageFormat")
local Screen = require("game.hgss.src.pokewalker.PokewalkerScreen")
local PcCache = require("libs.assets.src.PcCache")
local PcPresentationFixture = require("tests.support.PcPresentationFixture")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local T = {}

local measuring = Fixture.measuring

local function screenModule()
  local ok, module = pcall(require, "game.hgss.src.pokewalker.PokewalkerScreen")
  Assert.isTrue(ok, "the companion screen must compose over the walker session: " .. tostring(module))
  return module
end

-- A source whose boundary goes outstanding (pending) until the test
-- publishes the arrived sample as a new generation, mirroring the
-- real ledger contract.
local function pendingSource(total)
  local source = Fixture.fakeSource(total)
  function source:requestCommitBoundary()
    self.pending = true
    return {
      generation = self.generation,
      requestedAt = self.sampledAt,
      failed = false,
      status = "ready",
    }
  end
  return source
end

local function arrive(source, total)
  source.total = total
  source.sampledAt = source.sampledAt + 60
  source.generation = source.generation + 1
  source.pending = false
end

-- A screen with the LCD art family but no score catalog: the device is
-- ready while paid activities stay unoffered.
local function openScreen(world, session, source, extra)
  local opts = {
    session = session,
    stepSource = source,
    origin = "title",
    measureDisplay = measuring(256, 192),
    lcd = Fixture.lcdCatalog().lcd,
    pcManifest = PcPresentationFixture.manifest(),
  }
  for key, value in pairs(extra or {}) do
    opts[key] = value
  end
  if opts.lcd == false then
    opts.lcd = nil
  end
  local okScreen, screen = pcall(screenModule().new, opts)
  Assert.isTrue(okScreen, "the companion screen composes: " .. tostring(screen))
  return screen
end

local function act(screen, actionId, payload)
  screen:activateAction(actionId, payload)
  screen:updateFixed({})
end

local function offeredActions(screen)
  local offered = {}
  for _, id in ipairs(screen:status().actions or {}) do
    offered[id] = true
  end
  return offered
end

-- One device input batch: "left"/"right"/"center" are the device
-- buttons through their keyboard equivalents, "back" is B.
local function device(screen, input)
  if input == "center" then
    screen:applyEvents({ { type = "confirm" } })
  elseif input == "back" then
    screen:applyEvents({ { type = "cancel" } })
  else
    screen:applyEvents({ { type = "navigate", direction = input } })
  end
  return screen:status()
end

-- Presses the device button until the LCD page satisfies the predicate.
local function deviceUntil(screen, input, label, predicate)
  for _ = 1, 40 do
    if predicate(screen:status().lcd) then
      return screen:status()
    end
    device(screen, input)
  end
  Assert.isTrue(false, "the device never reached " .. label)
  return screen:status()
end

local function lcdText(screen)
  local lcd = screen:status().lcd
  return table.concat(lcd.lines or {}, "\n")
end

-- Every line a paged LCD view shows, read page by page with the right
-- button from its first page.
local function pagedText(screen)
  local lines = {}
  local count = screen:status().lcd.count or 1
  for _ = 1, count do
    lines[#lines + 1] = lcdText(screen)
    device(screen, "right")
  end
  return table.concat(lines, "\n")
end

-- Every CARD line, read from home through the menu; returns home.
local function cardText(screen)
  if screen:status().lcd.page == "message" then
    device(screen, "back")
  end
  device(screen, "center")
  deviceUntil(screen, "right", "the CARD item", function(lcd)
    return lcd.item == "card"
  end)
  device(screen, "center")
  local text = pagedText(screen)
  device(screen, "back")
  device(screen, "back")
  return text
end

function T.confirmation_waits_for_a_fresh_sample_before_departure_and_recall()
  local world = Fixture.newWorld({ total = 100 })
  local source = pendingSource(100)
  world.source = source
  local session = world:openOffline({ stepSource = source })
  local screen = openScreen(world, session, source)

  act(screen, "depart")
  act(screen, "select_mon", { box = 0, slot = 0 })
  act(screen, "select_course", { courseId = 0 })
  Assert.equal(screen:status().phase, "confirm_depart", "setup reaches the departure confirmation")

  -- Steps recorded before the send arrive only after the confirm input:
  -- the transfer must not settle against the stale baseline.
  act(screen, "confirm_depart")
  Assert.equal(screen:status().phase, "confirm_depart", "confirmation holds while the refresh is outstanding")
  Assert.isNil(session:view().active, "no stroll settles before the fresh sample lands")

  arrive(source, 150)
  screen:updateFixed({})
  local active = session:view().active
  Assert.notNil(active, "the fresh sample settles exactly one departure")
  Assert.equal(active.checkpoint.total, 150, "the baseline is the fresh observation, not the stale one")
  Assert.equal(active.steps, 0, "pre-send steps are never credited to the new stroll")

  -- Repeated confirmation while pending settles once, never twice.
  -- Departure feedback gates input for its short sequence; let it drain.
  for _ = 1, 8 do
    screen:updateFixed({})
  end
  act(screen, "recall")
  act(screen, "confirm_recall")
  act(screen, "confirm_recall")
  Assert.notNil(session:view().active, "recall holds while its refresh is outstanding")
  arrive(source, 170)
  screen:updateFixed({})
  local settled = session:view()
  Assert.isNil(settled.active, "the fresh recall sample settles exactly one recall")
  screen:dispose()
end

function T.failed_reconciliation_retries_the_same_observation_exactly_once()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "setup departs against the opening sample")
  local screen = openScreen(world, session, world.source)

  world.source.total = 130
  world.wrappedStore.failSave = true
  screen:updateFixed({})
  Assert.equal(session:view().active.steps, 0, "a failed write adopts no checkpoint")
  Assert.isTrue(
    type(screen:status().error) == "string"
      and screen:status().error:find("Could not save companion progress", 1, true) ~= nil,
    "the failed reconciliation is surfaced, not swallowed"
  )
  local savesAfterFailure = world.wrappedStore.saves
  screen:updateFixed({})
  Assert.equal(world.wrappedStore.saves, savesAfterFailure, "the retry is bounded, never per-frame")

  world.wrappedStore.failSave = false
  for _ = 1, 200 do
    screen:updateFixed({})
  end
  Assert.equal(session:view().active.steps, 30, "the same observation lands exactly once on retry")
  Assert.equal(
    world.wrappedStore.saves,
    savesAfterFailure + 1,
    "exactly one successful publication follows the failure"
  )
  Assert.isNil(screen:status().error, "the surfaced error clears once the observation lands")
  screen:dispose()
end

function T.status_and_paint_are_observational_after_publication()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openScreen(world, session, world.source)
  screen:updateFixed({})

  local viewCalls = 0
  local originalView = session.view
  session.view = function(self)
    viewCalls = viewCalls + 1
    return originalView(self)
  end
  local first = screen:status()
  local second = screen:status()
  local plan = screen:presentationPlan()
  screen:draw({ graphics = {} })
  Assert.isTrue(first == second, "repeated status reads return the published snapshot")
  Assert.isTrue(plan == first.presentation, "the presentation plan is the published candidate")
  Assert.equal(viewCalls, 0, "reads and paint perform no session view, preparation, or publication work")
  session.view = originalView
  screen:dispose()
end

local function djb2(text)
  local hash = 5381
  for index = 1, #text do
    hash = (hash * 33 + string.byte(text, index)) % 4294967296
  end
  return string.format("%08x:%d", hash, #text)
end

-- A generated view holding flat gray 2x2 rasters at the given paths
-- (118 decodes to LCD index 2, 190 to index 1).
local function grayCacheFs(grays)
  local cacheFs = {}
  function cacheFs:read(path)
    local gray = grays[path]
    if gray == nil then
      return nil
    end
    return RasterImageFormat.encode(2, 2, string.rep(string.char(gray, gray, gray, 255), 4))
  end
  return cacheFs
end

local function flatLcd(index)
  return string.rep(string.char(index), 32 * 24)
end

-- The first home walk frame the screen draws for its away companion.
local function drawnCompanion(screen)
  screen:updateFixed({})
  local frames = screen._lcdArt ~= nil and screen._lcdArt.companion or nil
  return frames ~= nil and frames[1].pixels or nil
end

local function convertedLcd(pixels)
  local frames = PokewalkerVisuals.lcdFramesFrom(nil, {
    identity = "converted",
    fingerprint = "converted",
    originalAppearance = false,
    icon = { frames = { { width = 2, height = 2, durationTicks = 3, pixels = pixels } } },
  })
  return assert(frames)[1].pixels
end

local function iconProviderOf(pixels)
  local provider = {}
  function provider:decodedFrames()
    return { frames = { { width = 2, height = 2, durationTicks = 3, pixels = pixels } } }
  end
  function provider:prepareKeys()
    return true
  end
  return provider
end

local function departedCompanion(world, session)
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup puts a companion away"
  )
  local mon = session:view().active.mon
  return MonCache.iconSelector(mon.species, mon.form or 0, mon.isEgg == true)
end

local RETAIL_PATH = "assets/generated/pokewalker/retail-fixture.g4im"
local OVERRIDE_PATH = "assets/generated/pokewalker/authored-fixture.g4im"

function T.effective_icon_fingerprint_decides_retail_vs_converted()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local selector = departedCompanion(world, session)
  local retailPixels = string.rep(string.char(200, 30, 30, 255), 4)
  local moddedPixels = string.rep(string.char(30, 30, 200, 255), 4)
  local function companionFor(effectivePixels)
    local screen = openScreen(world, session, world.source, {
      cacheFs = grayCacheFs({ [RETAIL_PATH] = 118 }),
      iconProvider = iconProviderOf(effectivePixels),
      walkerIcons = {
        {
          selector = selector,
          iconFingerprint = djb2(djb2(retailPixels)),
          frames = { { image = RETAIL_PATH, width = 2, height = 2, durationTicks = 3 } },
        },
      },
    })
    local drawn = drawnCompanion(screen)
    screen:dispose()
    return drawn
  end
  Assert.isTrue(convertedLcd(moddedPixels) ~= flatLcd(2), "setup tells the conversion from the retail frame")
  Assert.equal(companionFor(retailPixels), flatLcd(2), "an unchanged effective icon keeps its retail walker sprite")
  Assert.equal(
    companionFor(moddedPixels),
    convertedLcd(moddedPixels),
    "a modified effective icon converts instead of taking the retail sprite"
  )
end

function T.authored_override_takes_precedence_over_a_changed_icon()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local selector = departedCompanion(world, session)
  local retailPixels = string.rep(string.char(200, 30, 30, 255), 4)
  local moddedPixels = string.rep(string.char(30, 30, 200, 255), 4)
  local screen = openScreen(world, session, world.source, {
    cacheFs = grayCacheFs({ [OVERRIDE_PATH] = 190 }),
    iconProvider = iconProviderOf(moddedPixels),
    walkerIcons = {
      {
        selector = selector,
        iconFingerprint = djb2(djb2(retailPixels)),
        override = true,
        frames = { { image = OVERRIDE_PATH, width = 2, height = 2, durationTicks = 3 } },
      },
    },
  })
  Assert.equal(drawnCompanion(screen), flatLcd(1), "an authored override paints even though the ordinary icon changed")
  screen:dispose()
end

-- The override declaration travels the production boundary: a catalog
-- record loaded from the effective cache view (as a mounted mod
-- package would replace it) reaches the screen through the
-- composition owner, with no fixture injecting appearance fields.
function T.catalog_override_record_reaches_the_screen_through_composition()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local selector = departedCompanion(world, session)
  local manifest = {
    schema = PokewalkerCache.SCHEMA,
    courses = {},
    lcd = Fixture.lcdCatalog().lcd,
    scores = Fixture.lcdScores(),
    walkerIcons = {
      {
        selector = selector,
        override = true,
        frames = { { image = OVERRIDE_PATH, width = 2, height = 2, durationTicks = 3 } },
      },
    },
  }
  local cacheFs = grayCacheFs({ [OVERRIDE_PATH] = 190 })
  cacheFs.versionId = "heartgold"
  function cacheFs:loadLua(path)
    return path == PcCache.manifestPath() and PcPresentationFixture.manifest() or manifest
  end
  local screen = PokewalkerComposition.open({
    session = session,
    stepSource = world.source,
    cacheFs = cacheFs,
    origin = "title",
    measureDisplay = measuring(256, 192),
    lcd = Fixture.lcdCatalog().lcd,
  })
  Assert.equal(drawnCompanion(screen), flatLcd(1), "an authored catalog override paints through the composition")
  screen:dispose()
end

function T.screen_dispose_releases_only_a_provider_it_owns()
  local session = {
    view = function()
      return {
        mode = "live",
        eligible = false,
        active = nil,
        lifetimeSteps = 0,
        lifetimeWatts = 0,
        revision = 0,
        sourceStatus = "unavailable",
        courses = {},
        unlockedCourses = {},
        boxRevision = 0,
        partyRevision = 0,
        boxes = {},
      }
    end,
  }
  local function countingProvider()
    local provider = { releases = 0 }
    function provider:prepareKeys()
      return true
    end
    function provider:release()
      self.releases = self.releases + 1
    end
    return provider
  end

  -- Live preparation borrows the field's shared icon provider through
  -- the preparation resources; closing the child must never release it.
  local borrowed = countingProvider()
  local measureDisplay = measuring(256, 192)
  local liveScreen = Screen.new({
    session = session,
    measureDisplay = measureDisplay,
    pcManifest = PcPresentationFixture.manifest(),
  })
  liveScreen:preparePresentation({ monIconProvider = borrowed })
  liveScreen:dispose()
  Assert.equal(borrowed.releases, 0, "a borrowed field icon provider survives companion close")

  -- A provider composed for one screen is released exactly once by it.
  local owned = countingProvider()
  local ownedScreen = Screen.new({
    session = session,
    iconProvider = owned,
    measureDisplay = measureDisplay,
    pcManifest = PcPresentationFixture.manifest(),
  })
  ownedScreen:dispose()
  ownedScreen:dispose()
  Assert.equal(owned.releases, 1, "a screen-owned icon provider is released exactly once")
end

function T.backing_out_of_a_held_confirmation_cancels_the_source_boundary()
  local world = Fixture.newWorld({ total = 100 })
  local source = pendingSource(100)
  world.source = source
  local session = world:openOffline({ stepSource = source })
  local screen = openScreen(world, session, source)
  act(screen, "depart")
  act(screen, "select_mon", { box = 0, slot = 0 })
  act(screen, "select_course", { courseId = 0 })
  act(screen, "confirm_depart")
  Assert.equal(screen:status().phase, "confirm_depart", "setup holds at the confirmation")
  local cancellations = source.boundaryCancellations
  act(screen, "back")
  Assert.isTrue(source.boundaryCancellations > cancellations, "backing out cancels the scheduled source cutoff")
  Assert.equal(screen:status().phase, "course", "back returns to course selection without mutation")
  Assert.isNil(session:view().active, "no stroll settled through the cancelled confirmation")
  screen:dispose()
end

function T.box_icon_pages_adopt_once_their_tokens_are_ready()
  local world = Fixture.newWorld({ total = 100 })
  -- A distinct occupant in box 1 proves a box change re-demands its own
  -- grid even when the selected species is unchanged.
  local extra = Fixture.makeMon(world.catalog, "TOTODILE", 5, "SPLASH")
  local record = world:reload()
  record.mons.boxes.boxes[2].slots[1] = Fixture.copy(extra)
  world.store:save(record)
  local session = world:openOffline()

  local adopted = {}
  local provider = { ready = false, quadCalls = 0 }
  local pixels = string.rep(string.char(30, 30, 200, 255), 4)
  function provider:decodedFrames()
    return { frames = { { width = 2, height = 2, durationTicks = 3, pixels = pixels } } }
  end
  function provider:prepareKeys(selectors)
    if not self.ready then
      return false
    end
    for _, selector in ipairs(selectors) do
      adopted[selector] = true
    end
    return true
  end
  function provider:isPrepared(selector)
    return adopted[selector] == true
  end
  function provider:quadFor(selector)
    self.quadCalls = self.quadCalls + 1
    return { selector = selector }
  end
  local screen = openScreen(world, session, world.source, {
    imagePool = SharedImagePoolFake.new(),
    graphics = {
      newImageData = function(_, _, _, framePixels)
        return { pixels = framePixels }
      end,
      newImage = function(data)
        return data
      end,
    },
    iconProvider = provider,
  })
  act(screen, "depart")
  Assert.equal(screen:status().phase, "box", "setup reaches the box picker")
  local gridSelector = MonCache.iconSelector("EEVEE", 0, false)
  Assert.isFalse(provider:isPrepared(gridSelector), "the pending grid page is not adopted yet")

  -- The token becomes ready with the selection unchanged: the next
  -- pass adopts the page.
  provider.ready = true
  screen:updateFixed({})
  Assert.isTrue(provider:isPrepared(gridSelector), "the pending grid page adopts on the next pass")
  Assert.isTrue(provider:isPrepared(MonCache.iconSelector("CHIKORITA", 0, false)), "the selected page adopts too")
  Assert.isTrue(provider.quadCalls > 0, "quads realize in preparation, before any paint")

  provider.ready = false
  screen:_switchToBox(screen:_view(), 1, "next")
  screen:updateFixed({})
  local boxSelector = MonCache.iconSelector("TOTODILE", 0, false)
  Assert.isFalse(provider:isPrepared(boxSelector), "the new box page starts pending")
  provider.ready = true
  screen:updateFixed({})
  Assert.isTrue(provider:isPrepared(boxSelector), "the new box grid adopts after the box change")
  screen:dispose()
end

local function failedBoundarySource(total)
  local source = Fixture.fakeSource(total)
  function source:requestCommitBoundary()
    return { generation = self.generation, requestedAt = self.sampledAt, failed = true, status = "error" }
  end
  return source
end

function T.failed_fresh_recall_never_settles_without_the_explicit_last_known_choice()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs the companion"
  )
  session:close()
  world.source.total = 300
  local faulty = failedBoundarySource(100)
  local recallSession = world:openOffline({ stepSource = faulty })
  local screen = openScreen(world, recallSession, faulty)
  act(screen, "recall")
  act(screen, "confirm_recall")
  Assert.equal(screen:status().phase, "confirm_recall", "the failed fresh read returns to the confirmation")
  Assert.notNil(recallSession:view().active, "the stroll stays active after the failed fresh read")
  Assert.notNil(world:reload().pokewalker.active, "no recall transaction is written by the failure alone")
  local offered = {}
  for _, id in ipairs(screen:status().actions) do
    offered[id] = true
  end
  Assert.isTrue(offered.confirm_recall == true, "retry stays on offer after the failure")
  Assert.isTrue(offered.recall_last_good == true, "last-known recall is the explicit recovery choice")
  Assert.isTrue(offered.back == true, "back stays on offer after the failure")
  Assert.isTrue(screen:status().recallRecoveryOffered == true, "the recovery choice is published state")

  act(screen, "recall_last_good")
  Assert.isNil(recallSession:view().active, "the explicit recovery choice recalls exactly once")
  Assert.notNil(world:reload().mons.boxes.boxes[1].slots[1], "the companion returns to storage")
  screen:dispose()
  recallSession:close()
end

function T.timed_out_fresh_recall_can_be_cancelled_and_retried()
  local world = Fixture.newWorld({ total = 100 })
  local source = pendingSource(100)
  world.source = source
  local session = world:openOffline({ stepSource = source })
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs against the opening sample"
  )
  local screen = openScreen(world, session, source)
  act(screen, "recall")
  act(screen, "confirm_recall")
  for _ = 1, 610 do
    screen:updateFixed({})
  end
  Assert.equal(screen:status().phase, "confirm_recall", "the timeout returns to the confirmation")
  Assert.notNil(session:view().active, "the timed-out fresh read strands nothing and settles nothing")
  Assert.isTrue(screen:status().recallRecoveryOffered == true, "the timeout offers the recovery choice")

  act(screen, "back")
  Assert.equal(screen:status().phase, "home", "cancelling the timed-out confirmation returns home")
  Assert.notNil(session:view().active, "cancellation leaves the stroll active for a later retry")

  arrive(source, 260)
  act(screen, "recall")
  act(screen, "confirm_recall")
  arrive(source, 280)
  screen:updateFixed({})
  Assert.isNil(session:view().active, "a later successful retry recalls with the fresh sample")
  screen:dispose()
end

function T.unavailable_source_confirmation_is_the_last_known_choice()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs the companion"
  )
  session:close()
  world.source.status = "unavailable"
  local deadSession = world:openOffline()
  local screen = openScreen(world, deadSession, world.source)
  act(screen, "recall")
  -- A source already known unavailable offers only the explicitly
  -- labeled last-known action: pressing the old fresh identity
  -- settles nothing, and the labeled choice settles exactly once.
  local offered = {}
  for _, id in ipairs(screen:status().actions) do
    offered[id] = true
  end
  Assert.isTrue(offered.recall_last_good == true, "the unavailable prompt labels the last-known choice")
  Assert.isNil(offered.confirm_recall, "the fresh identity is not offered against a dead source")
  act(screen, "confirm_recall")
  Assert.notNil(deadSession:view().active, "the unoffered fresh identity settles nothing")
  act(screen, "recall_last_good")
  Assert.isNil(deadSession:view().active, "the already-unavailable confirmation recalls from last known steps")
  Assert.equal(screen:status().phase, "result", "the recovery recall reaches the reunion result")
  screen:dispose()
  deadSession:close()
end

function T.source_dying_after_the_ready_prompt_never_converts_a_fresh_recall()
  local function departedScreen()
    local world = Fixture.newWorld({ total = 100 })
    local session = world:openOffline()
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
      "setup departs the companion"
    )
    local screen = openScreen(world, session, world.source)
    act(screen, "recall")
    Assert.equal(screen:status().phase, "confirm_recall", "the ready prompt is drawn")
    return world, session, screen
  end

  -- Pointer: the source capability changes after the prompt was drawn
  -- but before the affirmative input. A press on the previously
  -- rendered fresh rectangle must still attempt (and fail) a fresh
  -- boundary, never silently settle on last known steps.
  do
    local world, session, screen = departedScreen()
    local rect = screen:status().targets.confirm_recall
    Assert.notNil(rect, "the ready prompt publishes the fresh recall target")
    local offered = {}
    for _, id in ipairs(screen:status().actions) do
      offered[id] = true
    end
    Assert.isTrue(offered.confirm_recall == true, "the ready prompt offers the fresh recall")
    Assert.isNil(offered.recall_last_good, "the ready prompt does not offer last-known recall")
    local savesBefore = world.wrappedStore.saves
    world.source.status = "denied"
    screen:applyEvents({
      {
        type = "pointer_down",
        pointerId = "mouse:1",
        x = rect.x + rect.width / 2,
        y = rect.y + rect.height / 2,
      },
    })
    Assert.notNil(session:view().active, "the press on the drawn fresh target leaves the stroll active")
    Assert.equal(world.wrappedStore.saves, savesBefore, "no recall transaction is written by the converted press")
    Assert.notNil(world:reload().pokewalker.active, "the saved stroll is unchanged by the converted press")
    Assert.isTrue(
      screen:status().recallRecoveryOffered == true,
      "the failed fresh read offers the explicit recovery choice"
    )
    act(screen, "recall_last_good")
    Assert.isNil(session:view().active, "only the explicit labeled choice settles on last known steps")
    screen:dispose()
    session:close()
  end

  -- Device: the same dying-source transition through a confirm event,
  -- which republishes before it activates the selected choice.
  do
    local world, session, screen = departedScreen()
    world.source.status = "denied"
    screen:updateFixed({})
    Assert.equal(
      screen:status().lcd.selected,
      "confirm_recall",
      "the selected choice stays the drawn fresh recall, never the last-known choice"
    )
    local offeredAfterDeath = {}
    for _, id in ipairs(screen:status().actions) do
      offeredAfterDeath[id] = true
    end
    Assert.isTrue(offeredAfterDeath.confirm_recall == true, "the drawn fresh prompt stays fresh after the source dies")
    Assert.isNil(offeredAfterDeath.recall_last_good, "last-known recall is not offered by the dying source")
    screen:applyEvents({ { type = "confirm" } })
    Assert.notNil(session:view().active, "the dying source leaves the stroll active")
    Assert.notNil(world:reload().pokewalker.active, "no recall transaction is written by the converted confirmation")
    Assert.isTrue(screen:status().recallRecoveryOffered == true, "the failure offers the explicit recovery choice")
    act(screen, "back")
    Assert.equal(screen:status().phase, "home", "back cancels the failed confirmation")
    Assert.notNil(session:view().active, "cancellation leaves the stroll active for a later retry")
    screen:dispose()
    session:close()
  end
end

function T.last_known_choice_supersedes_a_pending_retry_exactly_once()
  local world = Fixture.newWorld({ total = 100 })
  local source = pendingSource(100)
  local attempts = 0
  local pendingBoundary = source.requestCommitBoundary
  function source:requestCommitBoundary()
    attempts = attempts + 1
    if attempts == 1 then
      return { generation = self.generation, requestedAt = self.sampledAt, failed = true, status = "error" }
    end
    return pendingBoundary(self)
  end
  world.source = source
  local session = world:openOffline({ stepSource = source })
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
    "setup departs against the opening sample"
  )
  local screen = openScreen(world, session, source)
  act(screen, "recall")
  act(screen, "confirm_recall")
  Assert.isTrue(screen:status().recallRecoveryOffered == true, "the failed fresh read offers recovery")
  -- Retry: the fresh boundary is now outstanding, so the last-known
  -- command is not offered while it runs.
  act(screen, "confirm_recall")
  Assert.isTrue(screen:status().pendingCommit == true, "the retry boundary is held")
  local offered = {}
  for _, id in ipairs(screen:status().actions) do
    offered[id] = true
  end
  Assert.isNil(offered.recall_last_good, "last-known recall is not offered during a pending retry")
  -- A stale-plan dispatch of the labeled choice abandons the held
  -- boundary atomically and settles exactly once.
  local cancellations = source.boundaryCancellations
  screen:_dispatch("recall_last_good", {})
  screen:updateFixed({})
  Assert.isTrue(source.boundaryCancellations > cancellations, "the held boundary is cancelled")
  Assert.isNil(session:view().active, "the explicit choice settles the stroll once")
  Assert.equal(screen:status().phase, "result", "the settlement reaches the reunion result")
  arrive(source, 400)
  for _ = 1, 4 do
    screen:updateFixed({})
  end
  Assert.equal(screen:status().phase, "result", "the abandoned boundary never settles a second time")
  Assert.isNil(screen:status().error, "no later failed second settlement overwrites the result")
  screen:dispose()
  session:close()
end

-- A departed stroll held at a pending fresh-recall boundary, with the
-- published confirm_recall targets captured before the boundary settles.
local function heldRecallScreen()
  local world = Fixture.newWorld({ total = 100 })
  local source = pendingSource(100)
  world.source = source
  local session = world:openOffline({ stepSource = source })
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
    "setup departs the companion"
  )
  local screen = openScreen(world, session, source)
  act(screen, "recall")
  act(screen, "confirm_recall")
  Assert.isTrue(screen:status().pendingCommit == true, "setup holds the fresh boundary")
  return world, source, session, screen
end

local function failHeldBoundary(source)
  source.status = "error"
  source.pending = false
end

local function pressAtScreen(screen, x, y)
  screen:applyEvents({ { type = "pointer_down", pointerId = "mouse:1", x = x, y = y } })
end

-- Settles through the explicitly presented last-known choice from
-- whatever state a pointer press left the confirmation in (cancelled
-- home, a held retry, or the offered recovery).
local function settleExplicitly(screen, session, source)
  if screen:status().phase == "home" then
    -- Re-enter against a known-unavailable source so the prompt
    -- latches the labeled last-known choice.
    failHeldBoundary(source)
    screen:updateFixed({})
    act(screen, "recall")
  elseif screen:status().pendingCommit == true then
    failHeldBoundary(source)
    screen:updateFixed({})
  end
  act(screen, "recall_last_good")
  Assert.isNil(session:view().active, "the explicitly presented last-known choice settles exactly once")
end

function T.held_fresh_failure_keeps_the_drawn_targets_under_a_pointer_press()
  -- Failure: a press on the drawn Back target, in the part of that
  -- rectangle a reflowed three-action row would hand to the new
  -- last-known choice, must cancel instead of settling the stroll.
  do
    local world, source, session, screen = heldRecallScreen()
    local back = screen:status().targets.back
    local savesBefore = world.wrappedStore.saves
    failHeldBoundary(source)
    pressAtScreen(screen, back.x + 2, back.y + back.height / 2)
    Assert.notNil(
      session:view().active,
      "a press drawn on Back cannot settle on the unpresented last-known choice when the boundary fails"
    )
    Assert.equal(world.wrappedStore.saves, savesBefore, "no recall transaction is written by the converted press")
    Assert.notNil(world:reload().pokewalker.active, "the saved stroll is unchanged by the converted press")
    settleExplicitly(screen, session, source)
    screen:dispose()
    session:close()
  end

  -- Failure: the same press on the drawn fresh Recall target's edge
  -- that a reflowed row would hand to the last-known choice must
  -- retry the fresh boundary, never settle on last known steps.
  do
    local world, source, session, screen = heldRecallScreen()
    local confirm = screen:status().targets.confirm_recall
    local savesBefore = world.wrappedStore.saves
    failHeldBoundary(source)
    pressAtScreen(screen, confirm.x + confirm.width - 2, confirm.y + confirm.height / 2)
    Assert.notNil(
      session:view().active,
      "a press drawn on Recall cannot settle on the unpresented last-known choice when the boundary fails"
    )
    Assert.equal(world.wrappedStore.saves, savesBefore, "no recall transaction is written by the converted press")
    Assert.notNil(world:reload().pokewalker.active, "the saved stroll is unchanged by the converted press")
    settleExplicitly(screen, session, source)
    screen:dispose()
    session:close()
  end

  -- Timeout: the press batch itself crosses the bounded wait, so the
  -- failure settles and republishes inside that same batch.
  do
    local world, source, session, screen = heldRecallScreen()
    local back = screen:status().targets.back
    local savesBefore = world.wrappedStore.saves
    for _ = 1, 599 do
      screen:updateFixed({})
    end
    Assert.isTrue(screen:status().pendingCommit == true, "the boundary is still held before the crossing batch")
    screen:updateFixed({
      {
        type = "pointer_down",
        pointerId = "mouse:1",
        x = back.x + 2,
        y = back.y + back.height / 2,
      },
    })
    Assert.notNil(
      session:view().active,
      "a press drawn on Back cannot settle on the unpresented last-known choice when the boundary times out"
    )
    Assert.equal(world.wrappedStore.saves, savesBefore, "no recall transaction is written by the timed-out press")
    Assert.notNil(world:reload().pokewalker.active, "the saved stroll is unchanged by the timed-out press")
    settleExplicitly(screen, session, source)
    screen:dispose()
    session:close()
  end
end

function T.failed_retry_keeps_the_drawn_targets_under_a_pointer_press()
  local world, source, session, screen = heldRecallScreen()
  local savesBefore = world.wrappedStore.saves
  local heldTargets = screen:status().targets
  failHeldBoundary(source)
  screen:updateFixed({})
  Assert.isTrue(screen:status().recallRecoveryOffered == true, "the failed fresh read offers recovery")
  local offeredBack = screen:status().targets.back
  Assert.deepEqual(offeredBack, heldTargets.back, "Back keeps its drawn LCD rect when the boundary settles")
  Assert.deepEqual(
    screen:status().targets.confirm_recall,
    heldTargets.confirm_recall,
    "the fresh Recall keeps its drawn LCD rect when the boundary settles"
  )
  -- Retry: the held retry withdraws the last-known choice again. The
  -- drawn Back rectangle must not move while that slot is reserved
  -- but unoffered.
  source.status = "ready"
  act(screen, "confirm_recall")
  Assert.isTrue(screen:status().pendingCommit == true, "the retry boundary is held")
  local heldBack = screen:status().targets.back
  Assert.equal(heldBack.x, offeredBack.x, "Back keeps its presented position while the retry is held")
  Assert.equal(heldBack.width, offeredBack.width, "Back keeps its presented width while the retry is held")
  failHeldBoundary(source)
  pressAtScreen(screen, heldBack.x + 2, heldBack.y + heldBack.height / 2)
  Assert.notNil(
    session:view().active,
    "a press drawn on Back during a retry cannot settle on the last-known choice the failure re-offers"
  )
  Assert.equal(world.wrappedStore.saves, savesBefore, "no recall transaction is written by the converted press")
  Assert.notNil(world:reload().pokewalker.active, "the saved stroll is unchanged by the converted press")
  settleExplicitly(screen, session, source)
  screen:dispose()
  session:close()
end

-- A confirmation with a notice pages its prompt and then the notice
-- above the choice row on a fixed cadence, marking the page shown:
-- every line is read while the drawn choices and their targets never
-- move.
function T.long_confirmation_notices_page_above_fixed_choices()
  local _, source, session, screen = heldRecallScreen()
  failHeldBoundary(source)
  screen:updateFixed({})
  local status = screen:status()
  Assert.isTrue(status.recallRecoveryOffered == true, "setup offers the recovery choice")
  Assert.isTrue(status.lcd.count > 2, "the prompt and the long failure notice span several body pages")
  Assert.equal(status.lcd.index, 1, "the notice opens on the prompt page")
  Assert.equal(status.lcd.lines[1], "RETURN HOME?", "the prompt question stays readable")
  local function corner()
    local frame = screen._lcdImageFrame
    local bytes = {}
    for y = 56, 63 do
      bytes[#bytes + 1] = frame:sub(y * 96 + 89, y * 96 + 96)
    end
    return table.concat(bytes)
  end
  local corners = {}
  for _ = 1, 60 do
    corners[corner()] = true
    screen:updateFixed({})
  end
  Assert.notNil(next(corners, next(corners)), "the next prompt blinks while the notice pages")
  local targets = {}
  for _, id in ipairs({ "confirm_recall", "recall_last_good", "back" }) do
    targets[id] = assert(status.targets[id], id .. " is drawn")
  end
  local pages = {}
  for _ = 1, 1200 do
    local lcd = screen:status().lcd
    Assert.equal(#lcd.choices, 3, "the choice row stays while the notice pages")
    Assert.isTrue(#lcd.lines <= 3, "each page is the question and one message box")
    -- The question titles every page; the notice reads across the boxes.
    pages[lcd.index] = table.concat(lcd.lines, " ", 2)
    for id, rect in pairs(targets) do
      Assert.deepEqual(screen:status().targets[id], rect, id .. " keeps its rect while the notice pages")
    end
    screen:updateFixed({})
  end
  local read = {}
  for index = 1, status.lcd.count do
    read[index] = assert(pages[index], "body page " .. index .. " is shown")
  end
  Assert.isTrue(
    table.concat(read, " "):find("recall using last known steps", 1, true) ~= nil,
    "the whole notice is readable"
  )
  Assert.notNil(session:view().active, "paging the notice settles nothing")
  screen:dispose()
  session:close()
end

function T.late_walker_catalog_adopts_override_and_next_fallback()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local selector = departedCompanion(world, session)
  local retailPixels = string.rep(string.char(200, 30, 30, 255), 4)
  local screen = openScreen(world, session, world.source, {
    cacheFs = grayCacheFs({ [RETAIL_PATH] = 118, [OVERRIDE_PATH] = 190 }),
    iconProvider = iconProviderOf(retailPixels),
  })
  Assert.equal(drawnCompanion(screen), convertedLcd(retailPixels), "the opening without a catalog converts the icon")

  screen:setWalkerIcons({
    {
      selector = selector,
      iconFingerprint = djb2(djb2(retailPixels)),
      frames = { { image = RETAIL_PATH, width = 2, height = 2, durationTicks = 3 } },
    },
  })
  Assert.equal(drawnCompanion(screen), flatLcd(2), "the late compatible retail record replaces the conversion")

  screen:setWalkerIcons({
    {
      selector = selector,
      override = true,
      frames = { { image = OVERRIDE_PATH, width = 2, height = 2, durationTicks = 3 } },
    },
  })
  Assert.equal(drawnCompanion(screen), flatLcd(1), "a late authored override takes precedence")
  Assert.notNil(session:view().active, "late catalog adoption never strands the companion")
  screen:dispose()
end

function T.unusable_override_falls_through_to_the_converted_icon()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local selector = departedCompanion(world, session)
  local moddedPixels = string.rep(string.char(30, 30, 200, 255), 4)
  for _, case in ipairs({
    { label = "a malformed override", frames = { { width = 2, height = 2, durationTicks = 3 } } },
    {
      label = "a missing override image",
      frames = {
        { image = "assets/generated/pokewalker/missing-override.g4im", width = 2, height = 2, durationTicks = 3 },
      },
    },
  }) do
    local screen = openScreen(world, session, world.source, {
      cacheFs = grayCacheFs({}),
      iconProvider = iconProviderOf(moddedPixels),
      walkerIcons = { { selector = selector, override = true, frames = case.frames } },
    })
    Assert.equal(drawnCompanion(screen), convertedLcd(moddedPixels), case.label .. " converts the effective icon")
    Assert.notNil(session:view().active, case.label .. " never strands the companion")
    screen:dispose()
  end
end

-- Native activity routes over the synthetic walker catalog: paid
-- entry waits for its own confirmation, the logical frame publishes
-- through the screen status, receive-only shares the fresh-sample
-- boundary with no last-known choice, and a pending result owns the
-- home actions until it is resumed, replaced, or declined. The
-- session and store are production code over the synthetic fixture.

-- Fake graphics implementing the full presented-LCD contract the
-- screen stages against: CPU image data with setPixel, and an image
-- accepting replacePixels updates over that data.
local function fakeLcdGraphics()
  return {
    newImageData = function(width, height, _, pixels)
      local data = { width = width, height = height, pixels = pixels }
      function data:setPixel()
        return self
      end
      function data:release()
        return self
      end
      return data
    end,
    newImage = function(data)
      local image = { data = data }
      function image:replacePixels(nextData)
        self.data = nextData
        return self
      end
      function image:setFilter()
        return self
      end
      function image:release()
        return self
      end
      return image
    end,
  }
end

local function openCatalogScreen(world, session, source, extra)
  local cacheFs = Fixture.walkerCacheFs()
  local opts = {
    session = session,
    stepSource = source,
    cacheFs = cacheFs,
    imagePool = SharedImagePoolFake.new(),
    graphics = fakeLcdGraphics(),
    origin = "title",
    measureDisplay = measuring(256, 192),
  }
  for key, value in pairs(extra or {}) do
    opts[key] = value
  end
  local screen = PokewalkerComposition.open(opts)
  screen:updateFixed({})
  return screen
end

local function tickUntil(screen, label, predicate, ticks)
  for _ = 1, ticks or 600 do
    screen:updateFixed({})
    local status = screen:status()
    if predicate(status) then
      return status
    end
  end
  Assert.isTrue(false, "timed out waiting for " .. label)
  return screen:status()
end

local function earnSteps(world, session, steps)
  world.source.total = world.source.total + steps
  world.source.daySteps = world.source.daySteps + steps
  Assert.isTrue(session:refresh().ok, "setup credits steps")
end

local function activityPixel(screen, x, y)
  local frame = screen:status().activity.frame
  return string.byte(frame, y * 96 + x + 1)
end

function T.dowsing_starts_at_once_and_publishes_the_lcd_frame()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 100)
  local screen = openCatalogScreen(world, session, world.source)

  local offered = offeredActions(screen)
  Assert.isTrue(offered.dowsing, "the away home offers Dowsing")
  Assert.isTrue(offered.radar, "the away home offers Radar")
  Assert.isTrue(offered.receive_gifts, "the away home offers receive-only")
  Assert.isTrue(offered.recall, "the away home keeps recall")

  Assert.equal(session:view().active.watts, 5, "setup holds five Watts")
  act(screen, "dowsing")
  local status = tickUntil(screen, "the Dowsing attempt to open", function(s)
    return s.phase == "dowsing"
  end)
  Assert.equal(session:view().active.watts, 2, "Dowsing starts at once and debits the three-Watt fee exactly once")
  Assert.notNil(status.activity, "the open attempt publishes its activity state")
  Assert.equal(status.activity.phase, "select", "the attempt opens in patch selection")
  Assert.equal(#status.activity.frame, 6144, "the published frame is one logical LCD frame")
  Assert.equal(activityPixel(screen, 4, 40), 1, "the cursor opens on its first blink variant")

  local firstFrame = status.activity.frame
  status = tickUntil(screen, "the first logical refresh", function(s)
    return s.phase == "dowsing" and s.activity.frame ~= firstFrame
  end, 120)
  Assert.equal(activityPixel(screen, 4, 40), 2, "one logical refresh advances the blink variant")
  local secondFrame = status.activity.frame
  tickUntil(screen, "the second logical refresh", function(s)
    return s.phase == "dowsing" and s.activity.frame ~= secondFrame
  end, 120)
  Assert.equal(activityPixel(screen, 4, 40), 1, "the blink variant cycles on the logical cadence")

  -- Exiting mid-attempt keeps the fee and settles as abandoned on the
  -- next owning refresh, exactly like a process exit.
  screen:dispose()
  session:close()
  local reopenedSession = world:openOffline()
  reopenedSession:refresh()
  Assert.isNil(reopenedSession:view().active.activity, "the unfinished attempt is settled as abandoned")
  Assert.equal(reopenedSession:view().active.watts, 2, "the spent fee is never refunded")
  reopenedSession:close()
end

local function departNow(world, session)
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
end

local function centreOf(rect)
  return rect.x + rect.width / 2, rect.y + rect.height / 2
end

local function tapAt(screen, rect)
  local x, y = centreOf(rect)
  screen:applyEvents({ { type = "pointer_down", pointerId = "mouse:1", x = x, y = y } })
  screen:applyEvents({ { type = "pointer_up", pointerId = "mouse:1", x = x, y = y } })
  screen:updateFixed({})
end

-- Every menu item in device order, read from home: the right button
-- opens the menu on its first item and leaves it after the last.
local function menuItems(screen)
  local items, seen = {}, {}
  Assert.equal(screen:status().lcd.page, "home", "the menu is read from home")
  device(screen, "right")
  for _ = 1, 10 do
    local lcd = screen:status().lcd
    if lcd.page ~= "menu" then
      break
    end
    seen[lcd.item] = true
    items[#items + 1] = lcd.item
    device(screen, "right")
  end
  Assert.equal(screen:status().lcd.page, "home", "right from the last item returns home")
  return items, seen
end

-- The device face paint op's value in the published plan.
local function deviceFace(screen)
  local face = nil
  MenuSurface.emit(screen:status().menuPlan, "scene", {
    fill = function() end,
    text = function() end,
    custom = function(op)
      if op.name == "walkerDevice" then
        face = op.value
      end
    end,
  })
  return assert(face, "the device face is painted")
end

-- The resting companion is drawn large and alternates its first two
-- walk frames every two UI frames (half a second); new steps drive the
-- firmware entry walk to the right edge, then the small sprite
-- oscillates on its quarter-second cadence and returns to rest.
function T.home_companion_animates_on_the_firmware_frame_clock()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  departedCompanion(world, session)
  local provider = {}
  function provider:decodedFrames()
    return {
      frames = {
        { width = 2, height = 2, durationTicks = 2, pixels = string.rep(string.char(20, 20, 20, 255), 4) },
        { width = 2, height = 2, durationTicks = 5, pixels = string.rep(string.char(240, 240, 240, 255), 4) },
      },
    }
  end
  function provider:prepareKeys()
    return true
  end
  local screen = openScreen(world, session, world.source, { iconProvider = provider })
  local seen = {}
  for _ = 1, 120 do
    screen:updateFixed({})
    seen[#seen + 1] = tostring(screen:status().visualFrameIndex)
  end
  local run = table.concat(seen)
  Assert.isTrue(
    run:find(string.rep("1", 29) .. string.rep("2", 30) .. "1", 1, true) ~= nil,
    "half-second frames: " .. run
  )
  Assert.isFalse(screen._homeAnim.small, "the resting companion starts large")
  Assert.equal(screen._homeAnim.x, 32, "the resting companion stands at the left edge")
  local frame = assert(screen._lcdImageFrame, "home is on the LCD")
  local sky = false
  for y = 0, 23 do
    for x = 32, 95 do
      sky = sky or string.byte(frame, y * 96 + x + 1) ~= 0
    end
  end
  Assert.isTrue(sky, "the resting companion is drawn large from the top")
  earnSteps(world, session, 30)
  for _ = 1, 30 do
    screen:updateFixed({})
  end
  Assert.isFalse(screen._homeAnim.small, "motion starts the large entry walk before any switch")
  Assert.isTrue(screen._homeAnim.x > 32, "the large sprite advances right on the UI refresh")
  for _ = 1, 300 do
    screen:updateFixed({})
  end
  Assert.isTrue(screen._homeAnim.small, "the entry walk switches to the small sprite at the right edge")
  Assert.isTrue(
    screen._homeAnim.x >= 32 and screen._homeAnim.x <= 96,
    "the small sprite stays inside its motion band"
  )
  seen = {}
  for _ = 1, 30 do
    screen:updateFixed({})
    seen[#seen + 1] = tostring(screen:status().visualFrameIndex)
  end
  run = table.concat(seen)
  Assert.isTrue(
    run:find(string.rep("1", 14), 1, true) ~= nil and run:find(string.rep("2", 14), 1, true) ~= nil,
    "quarter-second frames: " .. run
  )
  for _ = 1, 2000 do
    screen:updateFixed({})
    if not screen._homeAnim.small and screen._homeAnim.x == 32 then
      break
    end
  end
  Assert.isFalse(screen._homeAnim.small, "lost motion returns to the large sprite")
  Assert.equal(screen._homeAnim.x, 32, "the large sprite settles back at the left edge")
  screen:dispose()
end

-- Fixed-facing species keep their unmirrored walker frame while the
-- small sprite walks right; flippable species mirror.
function T.home_walk_mirrors_only_flippable_species()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  departedCompanion(world, session)
  local pixels = string.char(240, 240, 240, 255, 20, 20, 20, 255, 20, 20, 20, 255, 20, 20, 20, 255)
  local provider = {}
  function provider:decodedFrames()
    return { frames = { { width = 2, height = 2, durationTicks = 2, pixels = pixels } } }
  end
  function provider:prepareKeys()
    return true
  end
  local names = {
    monCatalog = {
      species = function(_, key)
        return { name = key, flip = key == "CHIKORITA" }
      end,
    },
  }
  local screen = openScreen(world, session, world.source, { iconProvider = provider, names = names })
  screen:updateFixed({})
  screen._homeAnim.small = true
  screen._homeAnim.movingRight = true
  screen._homeAnim.x = 40
  local view = session:view()
  local frameIndex = screen:_walkFrameIndex(view)
  local raw = assert(screen:_lcdRasters(view).companion)[frameIndex]
  local fixedModel = screen:_homeModel(view)
  Assert.deepEqual(
    fixedModel.view.companion.pixels,
    raw.pixels,
    "a fixed-facing species keeps its unmirrored frame while walking right"
  )
  names.monCatalog.species = function(_, key)
    return { name = key, flip = false }
  end
  local flipModel = screen:_homeModel(view)
  Assert.deepEqual(
    flipModel.view.companion.pixels,
    PokewalkerLcd.mirror(raw).pixels,
    "a flippable species mirrors while walking right"
  )
  screen:dispose()
end

-- A failed non-activity LCD upload blanks the LCD with its notice and
-- retrieves the page once the host accepts the frame again.
function T.failed_non_activity_upload_blanks_instead_of_showing_stale_pixels()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  departNow(world, session)
  local failUploads = false
  local graphics = fakeLcdGraphics()
  local newImage = graphics.newImage
  graphics.newImage = function(data)
    local image = newImage(data)
    function image:replacePixels(nextData)
      if failUploads then
        error("upload refused", 0)
      end
      self.data = nextData
      return self
    end
    return image
  end
  local screen = openCatalogScreen(world, session, world.source, { graphics = graphics })
  Assert.isNil(screen:status().lcd.notice, "the initial page uploads")
  failUploads = true
  device(screen, "center")
  screen:updateFixed({})
  Assert.equal(screen:status().lcd.notice, "DISPLAY UNAVAILABLE", "a refused replacement blanks the LCD")
  failUploads = false
  screen:updateFixed({})
  Assert.isNil(screen:status().lcd.notice, "the next accepted upload clears the blank notice")
  screen:dispose()
  session:close()
end

-- A device button looks pressed while the pointer holds it, and
-- briefly after a keyboard press.
function T.device_buttons_look_pressed_while_held_or_just_pressed()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  Assert.isNil(deviceFace(screen).pressed, "no button looks pressed at rest")
  local x, y = centreOf(PokewalkerDevice.BUTTON_RECTS.center)
  screen:applyEvents({ { type = "pointer_down", pointerId = "mouse:1", x = x, y = y } })
  for _ = 1, 30 do
    screen:updateFixed({})
  end
  Assert.deepEqual(deviceFace(screen).pressed, { center = true }, "a held button stays pressed")
  screen:applyEvents({ { type = "pointer_up", pointerId = "mouse:1", x = x, y = y } })
  screen:updateFixed({})
  Assert.isNil(deviceFace(screen).pressed, "a released button pops back up")
  screen:applyEvents({ { type = "navigate", direction = "right" } })
  Assert.deepEqual(deviceFace(screen).pressed, { right = true }, "a key press shows on its button")
  for _ = 1, 12 do
    screen:updateFixed({})
  end
  Assert.isNil(deviceFace(screen).pressed, "the key press look is brief")
  screen:dispose()
  session:close()
end

-- CONNECT starts the transfer the stroll state offers: the walk with
-- no companion, and with one away the return or the gifts, chosen on
-- its own LCD choice page.
function T.connect_starts_the_offered_transfers()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  local status = screen:status()
  Assert.equal(status.lcd.page, "home", "the walker opens on its home page")
  Assert.isNil(status.targets.depart, "nothing on home is a transfer target")
  status = device(screen, "center")
  Assert.equal(status.lcd.item, "connect", "the centre button opens the menu on CONNECT")
  device(screen, "center")
  Assert.equal(screen:status().phase, "box", "CONNECT with no companion walks: the box picker opens")
  screen:dispose()

  departNow(world, session)
  earnSteps(world, session, 100)
  screen = openCatalogScreen(world, session, world.source)
  device(screen, "center")
  status = device(screen, "center")
  Assert.equal(status.lcd.page, "connect", "two offered transfers ask which")
  Assert.deepEqual(status.lcd.choices, { "RETURN", "GIFTS" }, "the return and the gifts share the choice row")
  Assert.notNil(status.targets.recall, "RETURN is a touch target")
  Assert.notNil(status.targets.receive_gifts, "GIFTS is a touch target")
  Assert.equal(device(screen, "back").lcd.item, "connect", "B returns to CONNECT on the menu")
  device(screen, "center")
  device(screen, "right")
  device(screen, "center")
  Assert.equal(screen:status().phase, "confirm_receive_gifts", "GIFTS asks first")
  device(screen, "back")
  device(screen, "center")
  device(screen, "center")
  tapAt(screen, screen:status().targets.recall)
  Assert.equal(screen:status().phase, "confirm_recall", "tapping RETURN asks first")
  screen:dispose()
  session:close()

  -- Nothing carried and no Watts: there are no gifts to offer.
  world = Fixture.newWorld({ total = 0 })
  session = world:openOffline()
  departNow(world, session)
  screen = openCatalogScreen(world, session, world.source)
  Assert.isTrue(offeredActions(screen).receive_gifts, "the session still offers receiving gifts")
  device(screen, "center")
  device(screen, "center")
  Assert.equal(screen:status().phase, "confirm_recall", "with no gifts CONNECT asks straight about the return")
  screen:dispose()
  session:close()
end

-- The home buttons open the menu where the firmware does (right on
-- RADAR, left on the last item, centre on CONNECT), and the arrows leave
-- the menu for home past either end.
function T.home_buttons_open_the_menu_where_the_firmware_does()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  earnSteps(world, session, 100)
  local screen = openCatalogScreen(world, session, world.source)
  local status = device(screen, "right")
  Assert.equal(status.lcd.page, "menu", "the right button opens the menu")
  Assert.equal(status.lcd.item, "radar", "right opens on RADAR")
  Assert.equal(status.phase, "home", "menu pages are navigation, not a session phase")
  Assert.equal(device(screen, "left").lcd.page, "home", "left from the first item returns home")
  status = device(screen, "left")
  Assert.equal(status.lcd.item, "items", "left opens on the last item")
  Assert.equal(device(screen, "right").lcd.page, "home", "right from the last item returns home")
  status = device(screen, "center")
  Assert.equal(status.lcd.item, "connect", "the centre button opens on CONNECT")
  Assert.equal(device(screen, "left").lcd.item, "dowsing", "left steps back an item")
  Assert.equal(device(screen, "right").lcd.item, "connect", "right steps forward an item")
  Assert.equal(device(screen, "back").lcd.page, "home", "B returns home from the menu")
  Assert.notNil(screen:presentationPlan(), "backing out of the menu does not close the walker")
  screen:dispose()
  session:close()
end

-- Every activity item stays on the menu; picking one that cannot run
-- shows the firmware's reason in the bottom panel until any button,
-- and runs nothing.
function T.unavailable_menu_items_explain_themselves()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  local items = menuItems(screen)
  Assert.deepEqual(items, { "radar", "dowsing", "connect", "card", "items" }, "the menu always draws its five items")
  local status = device(screen, "right")
  status = device(screen, "center")
  Assert.equal(status.lcd.page, "menu", "an unavailable item keeps the menu")
  Assert.equal(status.lcd.error, 20, "RADAR without Watts reports the fee before the companion check")
  Assert.equal(status.phase, "home", "nothing runs")
  status = device(screen, "right")
  Assert.isNil(status.lcd.error, "any button dismisses the reason")
  Assert.equal(status.lcd.item, "radar", "dismissing does not move the selection")
  status = device(screen, "left")
  status = device(screen, "left")
  Assert.equal(status.lcd.item, "items", "setup reaches ITEMS")
  status = device(screen, "center")
  Assert.equal(status.lcd.error, 22, "ITEMS with nothing carried says there are no items")
  Assert.equal(device(screen, "back").lcd.page, "menu", "B dismisses the reason too")
  screen:dispose()

  departNow(world, session)
  earnSteps(world, session, 100)
  Assert.isTrue(session:view().active.watts < 10, "setup holds fewer Watts than RADAR costs")
  screen = openCatalogScreen(world, session, world.source)
  device(screen, "right")
  status = device(screen, "center")
  Assert.equal(status.lcd.error, 20, "RADAR short of Watts says so")
  Assert.equal(status.phase, "home", "a short balance asks nothing")
  device(screen, "center")
  status = device(screen, "right")
  Assert.equal(status.lcd.item, "dowsing", "setup reaches DOWSING")
  local wattsBefore = session:view().active.watts
  device(screen, "center")
  status = tickUntil(screen, "the affordable Dowsing to open", function(s)
    return s.phase == "dowsing"
  end)
  Assert.equal(status.lcd.page, "activity", "an affordable item starts without a question")
  Assert.equal(session:view().active.watts, wattsBefore - 3, "the menu start debits the fee once")
  screen:dispose()
  session:close()
end

function T.card_pages_reach_erase_records_without_a_companion()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  local _, seen = menuItems(screen)
  Assert.isTrue(seen.card, "CARD is always on the menu")
  device(screen, "center")
  device(screen, "right")
  local status = device(screen, "center")
  Assert.equal(status.lcd.page, "card", "the centre button opens CARD")
  Assert.equal(status.lcd.index, 1, "CARD opens on its totals page")
  Assert.isTrue(lcdText(screen):find("STEPS", 1, true) ~= nil, "the totals page names lifetime steps")
  status = deviceUntil(screen, "right", "the last CARD page", function(lcd)
    return lcd.index == lcd.count
  end)
  Assert.isTrue(lcdText(screen):find("ERASE", 1, true) ~= nil, "the last CARD page is ERASE RECORDS")
  Assert.equal(device(screen, "right").lcd.index, status.lcd.count, "right stops on the last CARD page")
  device(screen, "center")
  Assert.equal(screen:status().phase, "confirm_erase", "the centre button enters the erase confirmation")
  Assert.equal(screen:status().lcd.page, "confirm", "the confirmation is an LCD page")
  Assert.equal(screen:status().lcd.selected, "back", "erase starts on NO")
  device(screen, "back")
  Assert.equal(screen:status().phase, "home", "B leaves the confirmation")
  device(screen, "center")
  device(screen, "right")
  status = device(screen, "center")
  Assert.equal(status.lcd.page, "card", "setup reopens CARD")
  status = device(screen, "left")
  Assert.equal(status.lcd.page, "menu", "left from the first CARD page returns to the menu")
  Assert.equal(status.lcd.item, "card", "the menu keeps CARD selected")
  screen:dispose()
  session:close()
end

function T.status_item_appears_only_when_permission_or_shortcut_is_offered()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  local _, seen = menuItems(screen)
  Assert.isNil(seen.status, "a ready source with no shortcut offers no status item")
  Assert.isFalse(screen:status().lcd.alert == true, "no status alert is shown")
  screen:dispose()

  world.source.status = "denied"
  local requests = 0
  function world.source:requestPermission()
    requests = requests + 1
    return "denied"
  end
  screen = openCatalogScreen(world, session, world.source)
  _, seen = menuItems(screen)
  Assert.isTrue(seen.status, "a denied source puts the status item on the menu")
  status = device(screen, "left")
  Assert.equal(status.lcd.item, "status", "STATUS is the last item")
  device(screen, "center")
  Assert.equal(requests, 1, "the single offer runs its permission request directly")
  screen:dispose()
  session:close()
end

function T.semantic_actions_work_from_any_lcd_page()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  earnSteps(world, session, 100)
  local screen = openCatalogScreen(world, session, world.source)
  device(screen, "center")
  deviceUntil(screen, "right", "the CARD item", function(lcd)
    return lcd.item == "card"
  end)
  device(screen, "center")
  Assert.equal(screen:status().lcd.page, "card", "setup reaches CARD")
  act(screen, "recall")
  Assert.equal(screen:status().phase, "confirm_recall", "a semantic action works from a CARD page")
  device(screen, "back")
  Assert.equal(screen:status().lcd.page, "home", "backing out of the confirmation lands on home")
  screen:dispose()
  session:close()
end

function T.items_pages_name_each_carried_gift()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  earnSteps(world, session, 100)
  session:close()
  local catchRecord = Fixture.copy(Fixture.courses()[0].encounters[1])
  catchRecord.receiptSeed = 42
  Fixture.stageRewards(world, { items = { "POTION" }, catches = { catchRecord } })
  session = world:openOffline()
  world.source.status = "denied"
  local screen = openCatalogScreen(world, session, world.source)
  device(screen, "center")
  deviceUntil(screen, "right", "the ITEMS item", function(lcd)
    return lcd.item == "items"
  end)
  local status = device(screen, "center")
  Assert.equal(status.lcd.page, "items", "the centre button opens ITEMS")
  Assert.isTrue(status.lcd.alert == true, "ITEMS shows the status alert like the other pages")
  Assert.equal(status.lcd.count, 3, "the held companion, one entry per carried catch and item")
  Assert.isTrue(lcdText(screen):find("LEAF", 1, true) ~= nil, "the held companion is named first")
  device(screen, "right")
  Assert.equal(screen:status().lcd.index, 2, "right moves to the catch")
  Assert.isTrue(lcdText(screen) ~= "", "the carried catch is named second")
  device(screen, "right")
  Assert.equal(screen:status().lcd.index, 3, "right moves to the item")
  Assert.isTrue(lcdText(screen):find("POTION", 1, true) ~= nil, "the carried item is named")
  Assert.equal(device(screen, "right").lcd.index, 3, "right stops on the last entry")
  device(screen, "left")
  device(screen, "left")
  Assert.equal(device(screen, "left").lcd.page, "menu", "left from the first entry returns to the menu")
  device(screen, "center")
  Assert.equal(device(screen, "back").lcd.page, "menu", "B steps back to the menu")
  screen:dispose()
  session:close()
end

function T.depart_flow_through_device()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  device(screen, "center")
  device(screen, "center")
  Assert.equal(screen:status().phase, "box", "CONNECT opens the box picker")
  act(screen, "select_mon", { box = 0, slot = 0 })
  local status = screen:status()
  Assert.equal(status.lcd.page, "course", "picking a companion opens the course picker")
  Assert.isTrue(status.lcd.count > 1, "setup unlocks more than one course")
  local first = status.lcd.index
  status = device(screen, "right")
  Assert.isTrue(status.lcd.index ~= first, "the right button cycles the course")
  local courseId = status.unlockedCourses[status.lcd.index]
  status = device(screen, "center")
  Assert.equal(status.phase, "confirm_depart", "the centre button selects the course")
  Assert.equal(status.lcd.page, "confirm", "departure asks on the LCD")
  Assert.equal(status.lcd.selected, "confirm_depart", "the question starts on YES")
  device(screen, "center")
  local active = session:view().active
  Assert.notNil(active, "YES departs")
  assert(active ~= nil)
  Assert.equal(active.courseId, courseId, "the companion walks the picked course")
  screen:dispose()
  session:close()
end

function T.depart_and_reunion_feedback_read_on_the_lcd()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "depart")
  act(screen, "select_mon", { box = 0, slot = 0 })
  act(screen, "select_course", { courseId = 0 })
  act(screen, "confirm_depart")
  local status = screen:status()
  Assert.isTrue(status.feedbackActive == true, "the departure locks input briefly")
  Assert.equal(status.lcd.page, "feedback", "the lock shows its own LCD page")
  Assert.deepEqual(status.lcd.lines, { "DEPARTED!" }, "the departure page reads one line")
  tickUntil(screen, "the departure feedback to settle", function(s)
    return s.feedbackActive == nil
  end, 30)
  Assert.equal(screen:status().lcd.page, "message", "the departure message follows the lock")

  earnSteps(world, session, 100)
  act(screen, "recall")
  act(screen, "confirm_recall")
  status = screen:status()
  Assert.isTrue(status.feedbackActive == true, "the reunion locks input briefly")
  Assert.equal(status.lcd.page, "feedback", "the reunion lock shows its own LCD page")
  Assert.deepEqual(status.lcd.lines, { "WELCOME HOME!" }, "the reunion page reads one line")
  tickUntil(screen, "the reunion feedback to settle", function(s)
    return s.feedbackActive == nil
  end, 30)
  Assert.equal(screen:status().lcd.page, "result", "the result pages follow the lock")
  screen:dispose()
  session:close()
end

function T.recall_choices_keep_their_ink_inside_their_choice_rects()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  departNow(world, session)
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "recall")
  world.source.status = "error"
  act(screen, "confirm_recall")
  local status = screen:status()
  Assert.isTrue(status.recallRecoveryOffered == true, "setup offers the recovery choice")
  Assert.equal(#status.lcd.choices, 3, "fresh, last-known and back share the choice row")
  local frame = assert(screen._lcdImageFrame, "the confirmation is uploaded to the LCD")
  local page = { kind = "text", lines = status.lcd.lines, choices = status.lcd.choices, cursor = status.lcd.cursor }
  for index = 2, #status.lcd.choices do
    -- The leading cursor inset of every unselected choice is blank:
    -- the previous choice's label never bleeds past its own rect.
    local rect = PokewalkerPages.choiceRect(page, index)
    for y = rect.y, rect.y + rect.height - 1 do
      for x = rect.x, rect.x + 7 do
        Assert.equal(string.byte(frame, y * 96 + x + 1), 0, "choice " .. (index - 1) .. " ink stays in its rect")
      end
    end
  end
  for _, id in ipairs({ "confirm_recall", "recall_last_good", "back" }) do
    local target = assert(status.targets[id], id .. " publishes its choice target")
    local lcdRect = PokewalkerDevice.LCD_RECT
    Assert.isTrue(
      target.x >= lcdRect.x and target.x + target.width <= lcdRect.x + lcdRect.width,
      id .. " target lies on the LCD"
    )
  end
  screen:dispose()
  session:close()
end

function T.device_buttons_drive_the_activity_unless_held()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  earnSteps(world, session, 100)
  local failUploads = false
  local graphics = fakeLcdGraphics()
  local newImage = graphics.newImage
  graphics.newImage = function(data)
    local image = newImage(data)
    function image:replacePixels(nextData)
      if failUploads then
        error("upload refused", 0)
      end
      self.data = nextData
      return self
    end
    return image
  end
  local screen = openCatalogScreen(world, session, world.source, { graphics = graphics, audioMuted = true })
  act(screen, "dowsing")
  Assert.equal(screen:status().lcd.page, "activity", "the attempt owns the LCD")
  local before = screen:status().activity.selectedPatch
  tapAt(screen, PokewalkerDevice.BUTTON_RECTS.right)
  local moved = tickUntil(screen, "the right button to move the patch", function(s)
    return s.activity ~= nil and s.activity.selectedPatch ~= before
  end, 300)
  local heldPatch = moved.activity.selectedPatch
  failUploads = true
  tickUntil(screen, "the failed upload to hold the attempt", function(s)
    return type(s.error) == "string"
  end, 300)
  for _ = 1, 3 do
    tapAt(screen, PokewalkerDevice.BUTTON_RECTS.right)
    tapAt(screen, PokewalkerDevice.BUTTON_RECTS.center)
    for _ = 1, 30 do
      screen:updateFixed({})
    end
  end
  Assert.equal(screen:status().activity.selectedPatch, heldPatch, "held device buttons queue no edge")
  Assert.equal(#screen._edgeQueue, 0, "no blind edge waits for the release")
  screen:dispose()
  session:close()
end

function T.display_staging_failure_refuses_dowsing_before_the_fee()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 100)
  local screen = openCatalogScreen(world, session, world.source, {
    graphics = {
      newImageData = function()
        error("display allocation refused", 0)
      end,
      newImage = function()
        error("display allocation refused", 0)
      end,
    },
  })
  act(screen, "dowsing")
  for _ = 1, 4 do
    screen:updateFixed({})
  end
  Assert.equal(screen:status().phase, "home", "an unrealizable display never opens the attempt")
  Assert.equal(session:view().active.watts, 5, "the balance is untouched when staging refuses")
  Assert.isNil(session:view().active.activity, "no paid attempt exists behind the refusal")
  Assert.isTrue(
    type(screen:status().error) == "string" and screen:status().error:find("display", 1, true) ~= nil,
    "the staging refusal is diagnosed"
  )
  screen:dispose()
  session:close()
end

function T.post_admission_upload_failure_holds_input_score_and_time_until_the_retry_lands()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 100)
  local failUploads = false
  local graphics = {
    newImageData = function(width, height)
      local data = { width = width, height = height }
      function data:setPixel()
        return self
      end
      function data:release()
        return self
      end
      return data
    end,
    newImage = function(data)
      local image = { data = data }
      function image:replacePixels()
        if failUploads then
          error("upload refused", 0)
        end
        return self
      end
      function image:setFilter()
        return self
      end
      function image:release()
        return self
      end
      return image
    end,
  }
  local recording = { plays = 0, stops = 0 }
  local audioHost = { audio = {}, sound = {} }
  function audioHost.sound.newSoundData(frames)
    local data = { frames = frames }
    function data:setSample()
      return self
    end
    function data:release()
      return self
    end
    return data
  end
  function audioHost.audio.newSource(data)
    local source = { data = data }
    function source:setLooping()
      return self
    end
    function source:play()
      recording.plays = recording.plays + 1
      return self
    end
    function source:stop()
      recording.stops = recording.stops + 1
      return self
    end
    function source:release()
      return self
    end
    return source
  end
  -- Score zero becomes one long pitched note so the cue is still
  -- sounding when the first refresh upload fails, many ticks later.
  local scores = Fixture.lcdScores()
  scores[0] = {
    events = {
      { durationNumerator = 200000, durationDenominator = 32768, periodTicks = 64, frequency = 512, legato = false },
      { durationNumerator = 321, durationDenominator = 32768, periodTicks = 321, frequency = 0, legato = false },
    },
    repeatFrom = false,
  }
  local screen =
    openCatalogScreen(world, session, world.source, { graphics = graphics, audioHost = audioHost, scores = scores })
  act(screen, "dowsing")
  Assert.equal(screen:status().phase, "dowsing", "the paid attempt opened")
  Assert.equal(session:view().active.watts, 2, "the fee landed exactly once before the failure")
  local score = assert(screen._activityScore, "the open attempt owns its score")
  score:play(0)
  Assert.equal(recording.plays, 1, "a cue is sounding when the display fails")
  failUploads = true
  local suspended = tickUntil(screen, "the failed upload to suspend the attempt", function(s)
    return type(s.error) == "string" and s.error:find("walker display is unavailable", 1, true) ~= nil
  end, 300)
  Assert.isTrue(recording.stops >= 1, "suspension holds the sounding output instead of leaving it droning")
  Assert.equal(suspended.lcd.notice, "DISPLAY UNAVAILABLE", "the held display names itself")
  local drawn = {}
  local textRenderer = {}
  function textRenderer:drawText(value)
    drawn[#drawn + 1] = value
  end
  screen:draw({
    graphics = {
      rectangle = function() end,
      setColor = function() end,
      draw = function() end,
      polygon = function() end,
      circle = function() end,
      newMesh = function()
        return { setVertexMap = function() end }
      end,
      getLineStyle = function()
        return "rough"
      end,
      setLineStyle = function() end,
      getLineWidth = function()
        return 1
      end,
      setLineWidth = function() end,
    },
    textRenderer = textRenderer,
  })
  Assert.isTrue(table.concat(drawn, "\n"):find("DISPLAY UNAVAILABLE", 1, true) ~= nil, "the blank LCD says why")
  local playsAtHold = recording.plays
  local frozenElapsed = assert(score:position(), "the held score keeps its timeline position").elapsedTicks
  local heldPatch = suspended.activity.selectedPatch
  local heldAttempts = suspended.activity.attemptsLeft
  -- Blind presses against the held display: accessory edges are
  -- rejected outright, and the host cancel still opens (and backs
  -- out of) the abandon question without releasing the hold.
  for _ = 1, 3 do
    screen:applyEvents({ { type = "confirm" } })
    screen:applyEvents({ { type = "navigate", direction = "right" } })
    for _ = 1, 5 do
      screen:updateFixed({})
    end
  end
  screen:applyEvents({ { type = "cancel" } })
  Assert.equal(screen:status().phase, "confirm_abandon", "host cancel still reaches the abandon question while held")
  screen:applyEvents({ { type = "cancel" } })
  Assert.equal(screen:status().phase, "dowsing", "backing out returns to the still-held attempt")
  local heldNow = screen:status().activity
  Assert.equal(heldNow.selectedPatch, heldPatch, "no blind edge moved the selection while held")
  Assert.equal(heldNow.attemptsLeft, heldAttempts, "no blind confirm spent an attempt while held")
  Assert.equal(score:position().elapsedTicks, frozenElapsed, "logical score time stays frozen while held")
  Assert.equal(recording.plays, playsAtHold, "no held note restarts while suspended")
  Assert.equal(session:view().active.watts, 2, "the held attempt never re-charges")
  failUploads = false
  tickUntil(screen, "the retrying upload to land", function(s)
    return s.error == nil and s.activity ~= nil
  end, 300)
  local recovered = screen:status().activity
  Assert.equal(recovered.selectedPatch, heldPatch, "recovery replays no blind edge")
  Assert.equal(recovered.attemptsLeft, heldAttempts, "recovery spends no attempt")
  Assert.equal(session:view().active.watts, 2, "recovery never charges a second fee")
  Assert.equal(recording.plays, playsAtHold + 1, "the held note resumes once at recovery")
  screen:dispose()
  session:close()
end

function T.radar_refuses_a_pending_effective_page_instead_of_taking_retail_art()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 2000)
  local active = assert(session:view().active, "setup keeps the companion away")
  local retailPixels = string.rep(string.char(200, 30, 30, 255), 4)
  local moddedPixels = string.rep(string.char(30, 30, 200, 255), 4)
  local selectors = {}
  local function addSelector(record)
    selectors[#selectors + 1] = MonCache.iconSelector(record.species, record.form or 0, record.isEgg == true)
  end
  addSelector(assert(active.mon, "setup names the companion"))
  for _, record in ipairs(assert(active.encounters, "setup selects the trio")) do
    addSelector(record)
  end
  local walkerIcons = {}
  for _, selector in ipairs(selectors) do
    walkerIcons[#walkerIcons + 1] = {
      selector = selector,
      iconFingerprint = djb2(djb2(retailPixels)),
      frames = {
        { image = "assets/generated/pokewalker/fixture-icon.g4im", width = 32, height = 24, durationTicks = 3 },
        { image = "assets/generated/pokewalker/fixture-icon.g4im", width = 32, height = 24, durationTicks = 3 },
      },
    }
  end
  local pending = true
  local provider = {}
  function provider:decodedFrames()
    if pending then
      return nil
    end
    return {
      frames = {
        { width = 2, height = 2, durationTicks = 3, pixels = moddedPixels },
        { width = 2, height = 2, durationTicks = 3, pixels = moddedPixels },
      },
    }
  end
  function provider:prepareKeys()
    return true
  end
  local cacheFs, manifest = Fixture.walkerCacheFs()
  local screen = screenModule().new({
    session = session,
    stepSource = world.source,
    cacheFs = cacheFs,
    pcManifest = PcPresentationFixture.manifest(),
    imagePool = SharedImagePoolFake.new(),
    graphics = fakeLcdGraphics(),
    iconProvider = provider,
    walkerIcons = walkerIcons,
    lcd = manifest.lcd,
    scores = manifest.scores,
    catalog = manifest,
    origin = "title",
    measureDisplay = measuring(256, 192),
  })
  screen:updateFixed({})
  local wattsBefore = session:view().active.watts
  act(screen, "radar")
  for _ = 1, 4 do
    screen:updateFixed({})
  end
  Assert.equal(screen:status().phase, "home", "a pending effective page refuses Radar before the fee")
  Assert.equal(session:view().active.watts, wattsBefore, "the pending page charges nothing")
  Assert.isNil(session:view().active.activity, "no attempt opens behind the pending page")
  Assert.isTrue(
    type(screen:status().error) == "string" and screen:status().error:find("Radar art is unavailable", 1, true) ~= nil,
    "the refusal is diagnosed as missing art"
  )
  pending = false
  act(screen, "radar")
  local opened = tickUntil(screen, "Radar to open on the arrived modded page", function(s)
    return s.phase == "dowsing" and s.activity ~= nil
  end, 120)
  Assert.notNil(opened.activity, "the arrived effective page opens Radar")
  Assert.equal(session:view().active.watts, wattsBefore - 10, "the arrived page charges the Radar fee exactly once")
  Assert.notNil(session:view().active.activity, "the attempt is durable behind the opened Radar")
  screen:dispose()
  session:close()
end

function T.score_active_polls_follow_pitch_boundaries_and_muted_polls_follow_timer_b1()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 100)
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "dowsing")
  tickUntil(screen, "the Dowsing attempt to open", function(s)
    return s.phase == "dowsing"
  end)
  local score = assert(screen._activityScore, "the open attempt owns its score")
  score:play(0)
  screen:applyEvents({ { type = "navigate", direction = "right" } })
  screen:updateFixed({})
  Assert.equal(
    screen:status().activity.selectedPatch,
    1,
    "one score-active poll at the 64-tick pitch boundary consumes the edge within a single host tick"
  )
  screen:dispose()
  session:close()

  local mutedWorld = Fixture.newWorld({ total = 0 })
  local mutedSession = mutedWorld:openOffline()
  Assert.isTrue(
    mutedSession:depart(0, 0, 0, mutedSession:view().revision, { observation = mutedWorld.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(mutedWorld, mutedSession, 100)
  local mutedScreen = openCatalogScreen(mutedWorld, mutedSession, mutedWorld.source, { audioMuted = true })
  act(mutedScreen, "dowsing")
  tickUntil(mutedScreen, "the muted Dowsing attempt to open", function(s)
    return s.phase == "dowsing"
  end)
  mutedScreen:applyEvents({ { type = "navigate", direction = "right" } })
  mutedScreen:updateFixed({})
  Assert.equal(
    mutedScreen:status().activity.selectedPatch,
    0,
    "no main-task poll is due before the 2048-tick Timer B1 boundary"
  )
  mutedScreen:updateFixed({})
  Assert.equal(
    mutedScreen:status().activity.selectedPatch,
    1,
    "the muted attempt polls on the main-task cadence and still steps"
  )
  mutedScreen:dispose()
  mutedSession:close()
end

function T.rest_polls_follow_timer_b1_and_the_b1_phase_survives_a_score()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 100)
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "dowsing")
  tickUntil(screen, "the Dowsing attempt to open", function(s)
    return s.phase == "dowsing"
  end)
  local score = assert(screen._activityScore, "the open attempt owns its score")
  -- A long zero-compare rest first: its 1-tick Timer W compares are
  -- buzzer ISR cadence only, never foreground wakes.
  screen._scores[12] = {
    events = {
      { durationNumerator = 200000, durationDenominator = 32768, periodTicks = 1, frequency = 0, legato = false },
      { durationNumerator = 321, durationDenominator = 32768, periodTicks = 321, frequency = 0, legato = false },
    },
    repeatFrom = false,
  }
  screen._pollAcc = 0
  score:play(12)
  Assert.isFalse(score:position().foregroundWakes, "the rest event carries a zero compare")
  screen:applyEvents({ { type = "navigate", direction = "right" } })
  screen:updateFixed({})
  Assert.equal(
    screen:status().activity.selectedPatch,
    0,
    "one host tick inside a rest performs no poll: the 1-tick compare rate never reaches the foreground"
  )
  tickUntil(screen, "the rest to poll on the Timer B1 boundary", function(s)
    return s.activity ~= nil and s.activity.selectedPatch == 1
  end, 6)

  -- Timer B1's counter is never gated or restarted by score
  -- playback: with the phase parked 148 ticks before a boundary, a
  -- 1345-tick pitched score plays straight through that boundary
  -- (its interrupt stays gated off), and the next main-task poll is
  -- still due on the original phase, 851 ticks after the score
  -- ends -- not a fresh 2048.
  screen._pollAcc = 1900
  score:play(0)
  local endGuard = 0
  while score:active() do
    endGuard = endGuard + 1
    Assert.isTrue(endGuard <= 8, "the pitched score ends within a few host ticks")
    screen:updateFixed({})
  end
  local patchAtScoreEnd = screen:status().activity.selectedPatch
  screen:applyEvents({ { type = "navigate", direction = "right" } })
  screen:updateFixed({})
  Assert.equal(
    screen:status().activity.selectedPatch,
    patchAtScoreEnd,
    "no main-task poll is due one host tick after the score ends (851 ticks remain on the free-running phase)"
  )
  screen:updateFixed({})
  Assert.equal(
    screen:status().activity.selectedPatch,
    patchAtScoreEnd + 1,
    "the next poll lands on the original Timer B1 phase, not a restarted one"
  )
  screen:dispose()
  session:close()
end

function T.explicit_mute_through_composition_selects_no_score()
  for _, volume in ipairs({ 0, 80 }) do
    local world = Fixture.newWorld({ total = 0 })
    local session = world:openOffline()
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
      "setup departs"
    )
    earnSteps(world, session, 100)
    local port = {}
    function port.current()
      return { volumePercent = volume }
    end
    local screen = openCatalogScreen(world, session, world.source, { devicePreferences = port })
    act(screen, "dowsing")
    tickUntil(screen, "the Dowsing attempt to open", function(s)
      return s.phase == "dowsing"
    end)
    local score = assert(screen._activityScore, "the open attempt owns its score")
    screen:applyEvents({ { type = "navigate", direction = "right" } })
    tickUntil(screen, "the move edge to land", function(s)
      return s.activity ~= nil and s.activity.selectedPatch == 1
    end, 120)
    if volume == 0 then
      Assert.isFalse(score:active(), "committed volume zero maps to explicit mute: no logical score loads")
    else
      Assert.isTrue(score:active(), "a nonzero committed volume loads the move cue logically")
    end
    screen:dispose()
    session:close()
  end
end

function T.historical_day_is_labeled_last_known_until_a_fresh_sample_lands()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 100)
  session:close()
  local todayStart = Fixture.dayStartOf(os.time())
  local yesterdayStart = todayStart - 86400
  local record = world:reload()
  local stored = assert(record.pokewalker.active, "setup keeps the companion away")
  stored.dayStart = yesterdayStart
  stored.dailySteps = 777
  record.pokewalker.companionSince = yesterdayStart + 3300
  world.store:save(record)
  world.source.total = stored.checkpoint.total
  world.source.status = "denied"
  world.source.complete = true
  world.source.dayStart = yesterdayStart
  world.source.daySteps = 777
  world.source.sampledAt = yesterdayStart + 3600
  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  screen:updateFixed({})
  device(screen, "center")
  deviceUntil(screen, "right", "the CARD item", function(lcd)
    return lcd.item == "card"
  end)
  device(screen, "center")
  Assert.isFalse(session:view().active.dailyFresh, "yesterday's count under a denied source is not fresh")
  Assert.isTrue(
    lcdText(screen):find("LAST KNOWN 777", 1, true) ~= nil,
    "a known historical day is labeled last known, never today"
  )
  world.source.status = "ready"
  world.source.dayStart = todayStart
  world.source.sampledAt = os.time()
  screen:updateFixed({})
  Assert.isTrue(session:view().active.dailyFresh, "today's trusted complete sample restores freshness")
  Assert.isTrue(lcdText(screen):find("TODAY 777", 1, true) ~= nil, "the fresh current day is labeled today")
  screen:dispose()
  session:close()
end

function T.abandon_modal_holds_and_resumes_the_sounding_note()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 100)
  local recording = { plays = 0, stops = 0 }
  local audioHost = { audio = {}, sound = {} }
  function audioHost.sound.newSoundData(frames)
    local data = { frames = frames }
    function data:setSample()
      return self
    end
    function data:release()
      return self
    end
    return data
  end
  function audioHost.audio.newSource(data)
    local source = { data = data }
    function source:setLooping()
      return self
    end
    function source:play()
      recording.plays = recording.plays + 1
      return self
    end
    function source:stop()
      recording.stops = recording.stops + 1
      return self
    end
    function source:release()
      return self
    end
    return source
  end
  local screen = openCatalogScreen(world, session, world.source, { audioHost = audioHost })
  act(screen, "dowsing")
  tickUntil(screen, "the Dowsing attempt to open", function(s)
    return s.phase == "dowsing"
  end)
  local score = assert(screen._activityScore, "the open attempt owns its score")
  score:play(0)
  Assert.equal(recording.plays, 1, "the cue sounds through the host output")
  act(screen, "back")
  Assert.equal(screen:status().phase, "confirm_abandon", "back opens the abandon question")
  Assert.isTrue(recording.stops >= 1, "the modal silences the looping note")
  local playsAtModal = recording.plays
  act(screen, "back")
  Assert.equal(screen:status().phase, "dowsing", "backing out returns to the live attempt")
  Assert.equal(recording.plays, playsAtModal + 1, "returning resumes the held note")
  screen:dispose()
  session:close()
end

function T.dowsing_refusals_charge_nothing()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 40)
  Assert.equal(session:view().active.watts, 2, "setup banks two Watts, short of the fee")
  local screen = openCatalogScreen(world, session, world.source)
  Assert.isTrue(offeredActions(screen).dowsing, "the away home offers Dowsing before it can refuse entry")
  act(screen, "dowsing")
  -- The shortage surfaces either as the diagnosed host refusal at
  -- home or as the original not-enough-Watts LCD message; neither
  -- path may charge a fee or start an attempt.
  local function messageId(frame)
    return string.byte(frame, 49 * 96 + 2) + string.byte(frame, 49 * 96 + 3) * 4 + string.byte(frame, 49 * 96 + 4) * 16
  end
  tickUntil(screen, "the short-balance refusal to surface", function(s)
    return (s.phase == "home" and type(s.error) == "string" and #s.error > 0)
      or (s.activity ~= nil and s.activity.frame ~= nil and messageId(s.activity.frame) == 20)
  end, 300)
  Assert.equal(session:view().active.watts, 2, "a refused entry debits nothing")
  Assert.isNil(session:view().active.pendingReward, "a refused entry offers nothing")
  if screen:status().activity ~= nil then
    Assert.isNil(session:view().active.activity, "the shortage message starts no paid attempt")
    screen:applyEvents({ { type = "confirm" } })
    tickUntil(screen, "the shortage message to dismiss home", function(s)
      return s.phase == "home" and s.activity == nil
    end, 300)
  else
    Assert.isNil(session:view().active.activity, "a refused entry starts no attempt")
  end
  screen:dispose()

  local plain = openScreen(world, session, world.source)
  plain:updateFixed({})
  Assert.isFalse(offeredActions(plain).dowsing, "without the score catalog Dowsing is not offered")
  Assert.isFalse(offeredActions(plain).receive_gifts, "without the score catalog receive-only is not offered")
  Assert.equal(session:view().active.watts, 2, "the score-less home charges nothing")
  plain:dispose()
  session:close()
end

function T.receive_gifts_waits_for_a_fresh_sample_and_keeps_the_stroll()
  local world = Fixture.newWorld({ total = 100 })
  local source = pendingSource(100)
  world.source = source
  local session = world:openOffline({ stepSource = source })
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 160)
  Assert.equal(session:view().active.watts, 8, "setup banks eight Watts")
  local screen = openCatalogScreen(world, session, source)

  act(screen, "receive_gifts")
  Assert.equal(screen:status().phase, "confirm_receive_gifts", "receive-only asks before it settles")
  for id in pairs(offeredActions(screen)) do
    Assert.isTrue(id:find("last", 1, true) == nil, "receive-only never offers a last-known choice")
  end
  act(screen, "confirm_receive_gifts")
  screen:updateFixed({})
  Assert.equal(screen:status().phase, "confirm_receive_gifts", "the receipt holds while its sample is outstanding")
  Assert.equal(session:view().active.watts, 8, "nothing settles against the stale sample")

  arrive(source, 300)
  local status = tickUntil(screen, "the settled receipt", function(s)
    return s.phase == "home"
  end, 300)
  Assert.isNil(status.error, "the settled receipt clears the boundary error")
  Assert.equal(status.lcd.page, "message", "the receipt report owns the LCD")
  local report = pagedText(screen)
  Assert.isTrue(report:find("GIFTS RECEIVED", 1, true) ~= nil, "the report names the received gifts")
  Assert.isTrue(report:find("STEPS 200", 1, true) ~= nil, "the report carries the received steps")
  Assert.isTrue(report:find("WATTS 10", 1, true) ~= nil, "the report carries the received Watts")
  local active = session:view().active
  Assert.notNil(active, "receive-only keeps the companion away")
  Assert.equal(active.watts, 0, "the net balance leaves the stroll")
  Assert.equal(active.steps, 200, "the fresh sample credits before the transfer")
  Assert.equal(world:reload().pokewalker.lifetimeWatts, 10, "the received net balance lands exactly once")
  Assert.isTrue(offeredActions(screen).recall, "recall remains offered after a receipt")
  screen:dispose()
  session:close()
end

local function departForActivity(world)
  local session = world:openOffline()
  local result = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(result.ok, "setup departs: " .. tostring(result.reason))
  return session
end

local function stagePendingItem(world, session, index)
  local descriptor = Fixture.activityDescriptor(Fixture.beginActivity(session, "dowsing", session:view().revision))
  Assert.isTrue(
    Fixture.applyActivity(session, descriptor.id, { kind = "offer_item", index = index }, session:view().revision).ok,
    "setup persists the pending item"
  )
  return descriptor
end

function T.pending_reward_owns_home_and_overflows_through_the_screen()
  local world = Fixture.newWorld({ total = 0 })
  local session = departForActivity(world)
  earnSteps(world, session, 200)
  session:close()
  Fixture.stageRewards(world, { watts = 10, items = { "POTION", "ETHER", "SITRUS_BERRY" } })
  session = world:openOffline()
  local descriptor = stagePendingItem(world, session, 1)
  local offeredKey = world.courses[0].items[1].item
  Assert.notNil(descriptor, "setup holds the paid attempt")

  local screen = openCatalogScreen(world, session, world.source)
  local offered = offeredActions(screen)
  Assert.isTrue(offered.resume_reward, "the pending result offers its resume action")
  Assert.isFalse(offered.dowsing, "no new paid game starts over a pending result")
  Assert.isFalse(offered.receive_gifts, "no receipt starts over a pending result")
  Assert.isFalse(offered.recall, "no recall starts over a pending result")

  act(screen, "resume_reward")
  local status = tickUntil(screen, "the resumed overflow", function(s)
    return s.activity ~= nil and s.activity.phase == "overflow"
  end)
  Assert.equal(status.activity.slot, 1, "the resumed picker starts in the middle")
  screen:applyEvents({ { type = "navigate", direction = "left" } })
  status = tickUntil(screen, "the picker to reach the first slot", function(s)
    return s.activity ~= nil and s.activity.slot == 0
  end, 300)
  Assert.equal(status.activity.slot, 0, "the left edge moves to the first slot")
  screen:applyEvents({ { type = "navigate", direction = "right" } })
  screen:applyEvents({ { type = "navigate", direction = "right" } })
  status = tickUntil(screen, "the picker to reach the last slot", function(s)
    return s.activity ~= nil and s.activity.slot == 2
  end, 300)
  screen:applyEvents({ { type = "navigate", direction = "right" } })
  for _ = 1, 60 do
    screen:updateFixed({})
  end
  Assert.equal(screen:status().activity.slot, 2, "right at the last slot never wraps")
  screen:applyEvents({ { type = "confirm" } })
  tickUntil(screen, "the replacement to settle home", function(s)
    return s.phase == "home" and s.activity == nil
  end, 300)
  Assert.deepEqual(
    session:view().active.items,
    { "POTION", "ETHER", offeredKey },
    "confirming replaces the last carried slot with the saved item"
  )
  Assert.isNil(session:view().active.pendingReward, "the replacement clears the pending result")
  screen:dispose()
  session:close()
end

function T.pending_reward_keeps_the_status_offers_reachable()
  local world = Fixture.newWorld({ total = 0 })
  local session = departForActivity(world)
  earnSteps(world, session, 200)
  session:close()
  Fixture.stageRewards(world, { watts = 10, items = { "POTION", "ETHER", "SITRUS_BERRY" } })
  session = world:openOffline()
  stagePendingItem(world, session, 1)
  world.source.status = "denied"
  local requests = 0
  function world.source:requestPermission()
    requests = requests + 1
    return "denied"
  end
  local screen = openCatalogScreen(world, session, world.source)
  local status = screen:status()
  Assert.equal(status.lcd.page, "reward", "the pending result owns home")
  Assert.isTrue(status.lcd.alert == true, "the reward page shows the status alert")
  Assert.isTrue(offeredActions(screen).permission, "the session still offers the permission retry")
  local alertTarget = assert(status.targets.status, "the drawn alert is a touch target")
  local lcdRect = PokewalkerDevice.LCD_RECT
  Assert.isTrue(
    alertTarget.x >= lcdRect.x and alertTarget.x + alertTarget.width <= lcdRect.x + lcdRect.width,
    "the alert target lies on the LCD"
  )
  deviceUntil(screen, "right", "the status choice", function(lcd)
    return lcd.selected == "status"
  end)
  device(screen, "center")
  Assert.equal(requests, 1, "the device buttons reach the permission retry from the reward page")
  screen:updateFixed({})
  if screen:status().lcd.page == "message" then
    device(screen, "back")
  end
  tapAt(screen, screen:status().targets.status)
  Assert.equal(requests, 2, "tapping the alert reaches the permission retry")
  screen:updateFixed({})
  if screen:status().lcd.page == "message" then
    device(screen, "back")
  end
  local choiceTarget = assert(screen:status().targets.status_choice, "the drawn STAT choice is a touch target")
  tapAt(screen, choiceTarget)
  Assert.equal(requests, 3, "tapping the drawn STAT choice reaches the permission retry")
  screen:dispose()
  session:close()
end

function T.reward_page_names_the_reward_and_declines_through_a_confirm()
  local world = Fixture.newWorld({ total = 0 })
  local session = departForActivity(world)
  earnSteps(world, session, 200)
  session:close()
  Fixture.stageRewards(world, { watts = 10, items = { "POTION", "ETHER", "SITRUS_BERRY" } })
  session = world:openOffline()
  stagePendingItem(world, session, 1)
  local offeredKey = world.courses[0].items[1].item
  world.source.status = "denied"
  local results = {}
  local screen = openCatalogScreen(world, session, world.source, {
    nativeWalker = {
      canPinWalkerShortcut = function()
        return true
      end,
      requestPinWalkerShortcut = function()
        return { status = "ok" }
      end,
    },
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  local status = screen:status()
  Assert.equal(status.lcd.page, "reward", "the pending result owns home")
  Assert.equal(status.lcd.message, 66, "the cartridge Reward message titles the page")
  Assert.isTrue(lcdText(screen):find(offeredKey, 1, true) ~= nil, "the reward page names the reward")
  Assert.equal(status.lcd.selected, "resume_reward", "the cursor starts on GO")

  -- The status page opened over the reward steps back to the reward,
  -- and the next B closes the walker from there.
  deviceUntil(screen, "right", "the status choice", function(lcd)
    return lcd.selected == "status"
  end)
  device(screen, "center")
  Assert.equal(screen:status().lcd.page, "status", "two offers open the status page over the reward")
  device(screen, "back")
  Assert.equal(screen:status().lcd.page, "reward", "B from the status page returns to the reward")

  -- Left selects NO; the centre button asks before declining.
  deviceUntil(screen, "left", "the decline choice", function(lcd)
    return lcd.selected == "decline"
  end)
  status = device(screen, "center")
  Assert.equal(status.lcd.page, "decline", "NO asks before declining")
  Assert.deepEqual(status.lcd.choices, { "YES", "NO" }, "the decline question is a YES/NO page")
  Assert.notNil(session:view().active.pendingReward, "asking declines nothing")
  device(screen, "right")
  status = device(screen, "center")
  Assert.equal(status.lcd.page, "reward", "NO keeps the reward")
  tapAt(screen, assert(status.targets.decline, "the decline choice is a touch target"))
  Assert.equal(screen:status().lcd.page, "decline", "tapping NO asks too")
  device(screen, "back")
  Assert.equal(screen:status().lcd.page, "reward", "B from the question returns to the reward")
  Assert.equal(#results, 0, "stepping back never closed the walker")
  device(screen, "back")
  Assert.equal(#results, 1, "B on the reward page closes the walker")
  screen:dispose()

  screen = openCatalogScreen(world, session, world.source)
  deviceUntil(screen, "left", "the decline choice", function(lcd)
    return lcd.selected == "decline"
  end)
  device(screen, "center")
  device(screen, "center")
  screen:updateFixed({})
  Assert.isNil(session:view().active.pendingReward, "YES declines the reward")
  if screen:status().lcd.page == "message" then
    device(screen, "back")
  end
  Assert.equal(screen:status().lcd.page, "home", "home follows the resolved reward")
  screen:dispose()
  session:close()
end

-- The reward choices default by action and keep their slots: without
-- resume art the cursor starts on NO (never STAT), and GO arriving
-- later fills its reserved slot without moving the selected choice.
function T.reward_choices_keep_their_slots_when_art_arrives()
  local world = Fixture.newWorld({ total = 0 })
  local session = departForActivity(world)
  earnSteps(world, session, 200)
  session:close()
  Fixture.stageRewards(world, { watts = 10, items = { "POTION", "ETHER", "SITRUS_BERRY" } })
  session = world:openOffline()
  stagePendingItem(world, session, 1)
  world.source.status = "denied"
  local screen = openScreen(world, session, world.source)
  screen:updateFixed({})
  local status = screen:status()
  Assert.deepEqual(status.lcd.choices, { "NO", "", "STAT" }, "GO's slot is reserved while resume art is missing")
  Assert.equal(status.lcd.selected, "decline", "without GO the cursor starts on NO")
  local decline = status.targets.decline
  status = device(screen, "right")
  Assert.equal(status.lcd.selected, "status", "right skips the reserved slot to STAT")
  screen:setLcdCatalog(Fixture.lcdCatalog().lcd, Fixture.lcdScores())
  screen:updateFixed({})
  status = screen:status()
  Assert.deepEqual(status.lcd.choices, { "NO", "GO", "STAT" }, "GO fills its reserved slot")
  Assert.equal(status.lcd.selected, "status", "the cursor stays on STAT when GO arrives")
  Assert.deepEqual(status.targets.decline, decline, "the drawn NO target does not move")
  screen:dispose()
  session:close()
end

function T.without_lcd_art_the_walker_prepares_and_only_closes()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  departNow(world, session)
  local results = {}
  local screen = openScreen(world, session, world.source, {
    lcd = false,
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  screen:updateFixed({})
  local status = screen:status()
  Assert.equal(status.lcd.page, "preparing", "without LCD art the walker is preparing")
  Assert.isNil(next(status.targets), "nothing is touchable while preparing")
  Assert.deepEqual(status.actions, { "back" }, "only closing is offered while preparing")
  device(screen, "center")
  tapAt(screen, PokewalkerDevice.BUTTON_RECTS.left)
  tapAt(screen, PokewalkerDevice.BUTTON_RECTS.right)
  screen:activateAction("recall")
  screen:updateFixed({})
  Assert.equal(screen:status().phase, "home", "device input and semantic actions do nothing while preparing")
  Assert.equal(screen:status().lcd.page, "preparing", "the walker keeps preparing")
  Assert.notNil(session:view().active, "no recall started")
  Assert.equal(#results, 0, "the walker stays open")

  screen:setLcdCatalog(Fixture.lcdCatalog().lcd, Fixture.lcdScores())
  screen:updateFixed({})
  status = screen:status()
  Assert.equal(status.lcd.page, "home", "the landed catalog shows home")
  Assert.isTrue(next(status.targets) == nil, "home draws no touch target")
  device(screen, "back")
  Assert.equal(#results, 1, "B at home closes the walker")
  screen:dispose()

  local preparing = openScreen(world, session, world.source, {
    lcd = false,
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  device(preparing, "back")
  Assert.equal(#results, 2, "B closes the walker while it is preparing")
  preparing:dispose()
  session:close()
end

function T.pending_reward_declines_from_the_picker_and_without_scores()
  local world = Fixture.newWorld({ total = 0 })
  local session = departForActivity(world)
  earnSteps(world, session, 200)
  session:close()
  Fixture.stageRewards(world, { watts = 10, items = { "POTION", "ETHER", "SITRUS_BERRY" } })
  session = world:openOffline()
  stagePendingItem(world, session, 2)

  local screen = openCatalogScreen(world, session, world.source)
  Assert.isTrue(offeredActions(screen).resume_reward, "the pending result offers resume before the score-less decline")
  act(screen, "resume_reward")
  tickUntil(screen, "the resumed overflow", function(s)
    return s.activity ~= nil and s.activity.phase == "overflow"
  end)
  screen:applyEvents({ { type = "navigate", direction = "left" } })
  tickUntil(screen, "the picker to reach the first slot", function(s)
    return s.activity ~= nil and s.activity.slot == 0
  end, 300)
  screen:applyEvents({ { type = "navigate", direction = "left" } })
  tickUntil(screen, "the decline to settle home", function(s)
    return s.phase == "home" and s.activity == nil
  end, 300)
  Assert.deepEqual(
    session:view().active.items,
    { "POTION", "ETHER", "SITRUS_BERRY" },
    "declining from the first slot keeps the whole carry"
  )
  Assert.isNil(session:view().active.pendingReward, "declining clears only the incoming item")
  screen:dispose()

  stagePendingItem(world, session, 3)
  local plain = openScreen(world, session, world.source)
  plain:updateFixed({})
  local offered = offeredActions(plain)
  Assert.isTrue(offered.decline_reward, "without the score catalog the pending result can still be declined")
  Assert.isFalse(offered.resume_reward, "without the score catalog there is no LCD resume")
  act(plain, "decline_reward")
  tickUntil(plain, "the score-less decline", function(s)
    return s.phase == "home"
  end, 120)
  Assert.isNil(session:view().active.pendingReward, "the explicit decline clears the incoming item")
  Assert.deepEqual(
    session:view().active.items,
    { "POTION", "ETHER", "SITRUS_BERRY" },
    "the decline never touches the carry"
  )
  Assert.isTrue(offeredActions(plain).recall, "recall returns once the pending result is resolved")
  plain:dispose()
  session:close()
end

function T.cancelling_dowsing_asks_before_abandoning()
  local world = Fixture.newWorld({ total = 0 })
  local session = departForActivity(world)
  earnSteps(world, session, 100)
  local screen = openCatalogScreen(world, session, world.source)
  Assert.isTrue(offeredActions(screen).dowsing, "the away home offers Dowsing before the cancel route")
  act(screen, "dowsing")
  tickUntil(screen, "the attempt to open", function(s)
    return s.phase == "dowsing"
  end)
  local wattsAfterFee = session:view().active.watts

  screen:applyEvents({ { type = "cancel" } })
  local status = tickUntil(screen, "the abandon confirmation", function(s)
    return s.phase == "confirm_abandon"
  end, 120)
  Assert.isTrue(offeredActions(screen).confirm_abandon, "the abandon choice is explicit")
  Assert.notNil(status.activity, "backing out of the prompt returns to the live attempt")
  act(screen, "back")
  tickUntil(screen, "the attempt to resume", function(s)
    return s.phase == "dowsing"
  end, 120)
  Assert.notNil(session:view().active.activity, "the attempt survives a cancelled abandon")

  screen:applyEvents({ { type = "cancel" } })
  tickUntil(screen, "the second abandon confirmation", function(s)
    return s.phase == "confirm_abandon"
  end, 120)
  act(screen, "confirm_abandon")
  tickUntil(screen, "the abandonment to settle", function(s)
    return s.phase == "home" and s.activity == nil
  end, 300)
  Assert.isNil(session:view().active.activity, "confirming abandons the unfinished attempt")
  Assert.equal(session:view().active.watts, wattsAfterFee, "abandoning never refunds the fee")
  screen:dispose()
  session:close()
end

-- A refused replace under a sounding move cue (and, in the muted
-- half, under no cue at all): the frozen operation is attempted
-- once, then only on the host's bounded retry cadence -- never at
-- the accessory poll rate -- and the same operation lands exactly
-- once when the store recovers.
function T.failed_durable_retry_under_a_sounding_cue_is_bounded_by_the_host_cadence()
  for _, muted in ipairs({ false, true }) do
    local world = Fixture.newWorld({ total = 0 })
    local session = departForActivity(world)
    earnSteps(world, session, 200)
    session:close()
    Fixture.stageRewards(world, { watts = 10, items = { "POTION", "ETHER", "SITRUS_BERRY" } })
    session = world:openOffline()
    local descriptor = stagePendingItem(world, session, 1)
    local offeredKey = world.courses[0].items[1].item
    Assert.notNil(descriptor, "setup holds the paid attempt")
    local screen = openCatalogScreen(world, session, world.source, muted and { audioMuted = true } or nil)
    act(screen, "resume_reward")
    tickUntil(screen, "the resumed overflow", function(s)
      return s.activity ~= nil and s.activity.phase == "overflow"
    end)
    screen:applyEvents({ { type = "navigate", direction = "right" } })
    tickUntil(screen, "the picker to reach the last slot", function(s)
      return s.activity ~= nil and s.activity.slot == 2
    end, 300)
    if not muted then
      Assert.isTrue(screen._activityScore:active(), "the move cue is sounding at the commit")
    end
    world.wrappedStore.failSave = true
    local savesBefore = world.wrappedStore.saves
    screen:applyEvents({ { type = "confirm" } })
    local frozen = tickUntil(screen, "the refused replace to freeze", function(s)
      return s.activity ~= nil and s.activity.error ~= nil
    end, 300)
    Assert.equal(frozen.lcd.notice, "COULD NOT SAVE", "the refused save reads on the LCD")
    Assert.isTrue(screen._lcdImageFrame ~= frozen.activity.frame, "the notice is drawn over the attempt's frame")
    Assert.equal(
      world.wrappedStore.saves - savesBefore,
      1,
      "the refused replace attempts the durable save exactly once"
    )
    for _ = 1, 10 do
      screen:updateFixed({})
    end
    Assert.equal(
      world.wrappedStore.saves - savesBefore,
      1,
      "accessory polls inside the host retry interval perform no durable retry"
    )
    world.wrappedStore.failSave = false
    tickUntil(screen, "the recovered replace to settle home", function(s)
      return s.phase == "home" and s.activity == nil
    end, 600)
    Assert.isNil(session:view().active.pendingReward, "the recovered retry clears the pending result")
    Assert.deepEqual(
      session:view().active.items,
      { "POTION", "ETHER", offeredKey },
      "the original operation lands exactly once after recovery"
    )
    screen:dispose()
    session:close()
  end
end

-- In-activity geometry at the real PC size and the standalone size:
-- the LCD, accessory buttons, abandon question, save-error line,
-- diagnostics, and host action grid share one bounded region map,
-- so no presented line crosses into the host controls in the
-- normal, display-error, abandon-prompt, or failed-abandon states.
function T.activity_presents_on_the_device_lcd_and_its_abandon_page()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 100)
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "dowsing")
  local status = tickUntil(screen, "the Dowsing attempt to open", function(s)
    return s.phase == "dowsing"
  end)
  Assert.deepEqual(status.activity.rect, PokewalkerDevice.LCD_RECT, "the attempt presents on the device LCD")
  Assert.equal(status.lcd.page, "activity", "the attempt owns the LCD page")
  Assert.equal(screen._lcdImageFrame, status.activity.frame, "the presented image carries the attempt's frame")

  device(screen, "back")
  status = screen:status()
  Assert.equal(status.phase, "confirm_abandon", "B asks before abandoning")
  Assert.equal(status.lcd.page, "confirm", "the abandon question is an LCD page")
  Assert.isTrue(lcdText(screen):find("QUIT", 1, true) ~= nil, "the abandon question is presented")
  Assert.isTrue(lcdText(screen):find("NOT REFUNDED", 1, true) ~= nil, "the fee warning is presented")
  Assert.isTrue(screen._lcdImageFrame ~= status.activity.frame, "the question replaces the attempt's frame")
  -- A refused abandon keeps the question and its choices, with the
  -- diagnosis in place of the prompt.
  world.wrappedStore.failSave = true
  act(screen, "confirm_abandon")
  Assert.equal(screen:status().phase, "confirm_abandon", "a refused abandon keeps the question open")
  Assert.equal(#screen:status().lcd.choices, 2, "the refusal keeps both choices")
  Assert.isTrue(screen:status().error ~= nil, "the refusal is diagnosed")
  world.wrappedStore.failSave = false
  device(screen, "right")
  Assert.equal(screen:status().lcd.selected, "back", "right selects NO")
  device(screen, "center")
  screen:updateFixed({})
  status = screen:status()
  Assert.equal(status.phase, "dowsing", "NO returns to the live attempt")
  Assert.equal(screen._lcdImageFrame, status.activity.frame, "the attempt takes the LCD back")
  screen:dispose()
  session:close()
end

-- Small-host menu layouts: CARD pages reach every course, the result
-- pages keep their Level and New-course lines, and the box picker's
-- title plate switches boxes with Left/Right (retail box selector)
-- while Confirm does nothing.
function T.small_host_menus_keep_every_line_reachable_at_pc_size()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "depart")
  Assert.equal(screen:status().phase, "box", "setup enters the box phase")

  -- Title plate: Left/Right switch boxes; Confirm is a no-op.
  local PcStorageGrid = require("libs.hgss.src.ui.PcStorageGrid")
  local titleNode = nil
  for nodeIndex, node in ipairs(PcStorageGrid.layout("withdraw")) do
    if node.kind == "title" then
      titleNode = nodeIndex - 1
    end
  end
  Assert.notNil(titleNode, "the withdraw layout carries a title plate")
  screen._grid:setNode(assert(titleNode))
  screen:applyEvents({ { type = "confirm" } })
  Assert.equal(screen._selectedBox, 0, "confirming the title plate does not switch boxes")
  screen._grid:setNode(assert(titleNode))
  screen:applyEvents({ { type = "navigate", direction = "right" } })
  Assert.equal(screen._selectedBox, 1, "right on the title plate switches to the next box")
  screen._grid:setNode(assert(titleNode))
  screen:applyEvents({ { type = "navigate", direction = "left" } })
  Assert.equal(screen._selectedBox, 0, "left on the title plate switches back a box")
  act(screen, "back")

  local card = cardText(screen)
  Assert.isTrue(card:find("Course 19\n1800 WATTS", 1, true) ~= nil, "CARD pages reach the last course's unlock cost")
  Assert.isTrue(card:find("Course 0\nUNLOCKED", 1, true) ~= nil, "CARD marks unlocked courses")
  screen:dispose()
  session:close()

  -- Result phase at PC size: with a diagnostic line reserved, the
  -- Level and New-course lines still fit.
  local world2 = Fixture.newWorld({ total = 0 })
  local session2 = world2:openOffline()
  Assert.isTrue(
    session2:depart(0, 0, 0, session2:view().revision, { observation = world2.source:snapshot() }).ok,
    "setup departs"
  )
  session2:close()
  local seeded = world2:reload()
  seeded.pokewalker.lifetimeWatts = 115
  world2.store:save(seeded)
  session2 = world2:openOffline()
  earnSteps(world2, session2, 100)
  session2:close()
  world2.source.status = "unavailable"
  session2 = world2:openOffline()
  local screen2 = openCatalogScreen(world2, session2, world2.source)
  act(screen2, "recall")
  act(screen2, "recall_last_good")
  tickUntil(screen2, "the recovery recall result", function(s)
    return s.phase == "result"
  end)
  tickUntil(screen2, "the reunion feedback to settle", function(s)
    return s.feedbackActive == nil
  end, 30)
  Assert.equal(screen2:status().lcd.page, "result", "the result is an LCD page")
  local resultText = pagedText(screen2)
  Assert.isTrue(resultText:find("LEVEL", 1, true) ~= nil, "the result pages keep the level change")
  Assert.isTrue(resultText:find("NEW COURSE", 1, true) ~= nil, "the result pages keep the new course")
  screen2:dispose()
  session2:close()
end

-- A resumed pending reward whose attempt record is gone (no seed)
-- refuses after staging: no attempt opens, the LCD keeps presenting
-- its pages, and the image is released once with the screen.
function T.failed_resume_opens_nothing_and_the_lcd_image_lives_with_the_screen()
  local world = Fixture.newWorld({ total = 0 })
  local session = departForActivity(world)
  earnSteps(world, session, 200)
  session:close()
  Fixture.stageRewards(world, { watts = 10, items = { "POTION", "ETHER", "SITRUS_BERRY" } })
  session = world:openOffline()
  stagePendingItem(world, session, 1)

  local screen = openCatalogScreen(world, session, world.source)
  local modifiedView = Fixture.copy(session:view())
  modifiedView.active.activity = nil
  screen._view = function()
    return modifiedView
  end
  act(screen, "resume_reward")
  Assert.isTrue(
    tostring(screen._error):find("pending reward is unavailable", 1, true) ~= nil,
    "the seedless resume refuses with its diagnosis"
  )
  Assert.isNil(screen._activity, "the failed resume opens no attempt")
  Assert.notNil(screen._lcdImage, "the LCD image keeps presenting the walker's pages")
  screen:dispose()
  Assert.isNil(screen._lcdImage, "disposal releases the LCD image")
  Assert.isNil(screen._lcdImageData, "disposal releases the LCD buffer")
  session:close()
end

-- Send-mon-back, erase-records, and the CARD event log are home
-- flows: send-back confirms then settles home with gifts retained,
-- erase confirms then resets, and the log lists the recorded stroll
-- lifecycle.
function T.send_back_erase_and_event_log_phases()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  session:close()
  Fixture.stageRewards(world, { watts = 37, items = { "POTION" } })
  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  Assert.isTrue(cardText(screen):find("Stroll started", 1, true) ~= nil, "the CARD log shows the stroll start")

  act(screen, "send_mon_back")
  Assert.equal(screen:status().phase, "confirm_send_back", "send-back asks first")
  Assert.equal(screen:status().lcd.selected, "back", "send-back starts on NO")
  Assert.isTrue(lcdText(screen):find("SEND BACK?", 1, true) ~= nil, "the confirmation is on the LCD")
  act(screen, "confirm_send_back")
  Assert.equal(screen:status().phase, "home", "send-back settles home")
  Assert.equal(screen:status().lcd.page, "message", "the settlement reads as an LCD message")
  local view = session:view()
  Assert.isNil(view.active, "no stroll is away after send-back")
  Assert.notNil(view.retained, "the gifts stay in the walker")
  Assert.equal(view.retained.watts, 37, "the balance stays retained")

  Assert.isTrue(cardText(screen):find("Stroll ended", 1, true) ~= nil, "the CARD log shows the stroll end")

  act(screen, "erase_records")
  Assert.equal(screen:status().phase, "confirm_erase", "erase asks first")
  act(screen, "confirm_erase")
  Assert.equal(screen:status().phase, "home", "erase settles home")
  local erased = session:view()
  Assert.isNil(erased.retained, "erase drops the retained gifts")
  Assert.equal(erased.lifetimeWatts, 0, "erase resets the counters")
  Assert.deepEqual(erased.eventLog, {}, "erase clears the log")
  screen:dispose()
  session:close()
end

-- The published box-phase plan's control ids.
local function boxControlIds(screen)
  local ids = {}
  for _, target in ipairs(MenuSurface.targets(screen:status().menuPlan)) do
    ids[target.id] = target
  end
  return ids
end

local function tap(screen, rect)
  local x, y = rect.x + rect.width / 2, rect.y + rect.height / 2
  screen:updateFixed({ { type = "pointer_down", pointerId = "mouse:1", x = x, y = y } })
  screen:updateFixed({ { type = "pointer_up", pointerId = "mouse:1", x = x, y = y } })
  return screen:status()
end

-- WALK opens the retail PC box lower screen: the 30 slots of the
-- shown box, its title arrows and the RETURN plate are the controls.
function T.box_picker_draws_the_retail_workspace()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "depart")
  Assert.equal(screen:status().phase, "box", "setup enters the box phase")
  local ids = boxControlIds(screen)
  for slot = 0, 29 do
    Assert.notNil(ids["box:0:" .. slot], "the retail workspace declares box slot " .. slot)
  end
  Assert.notNil(ids.box_prev, "the title carries the previous-box arrow")
  Assert.notNil(ids.box_next, "the title carries the next-box arrow")
  Assert.notNil(ids["bottom:return"], "the RETURN plate is a control")
  tap(screen, PcStorageGeometry.BOX_ARROW_RECTS.right)
  Assert.equal(screen:status().selectedBox, 1, "the next-box arrow pages the box")
  Assert.notNil(boxControlIds(screen)["box:1:0"], "the paged box declares its own slots")
  tap(screen, PcStorageGeometry.BOX_ARROW_RECTS.left)
  Assert.equal(screen:status().selectedBox, 0, "the previous-box arrow pages back")
  tap(screen, { x = 192, y = 168, width = 64, height = 24 })
  Assert.equal(screen:status().phase, "home", "RETURN backs to the walker home")
  screen:dispose()
  session:close()
end

-- Empty and egg slots never select: a tap or the confirm key on them
-- keeps the picker open, the cursor still walks over them, and B
-- backs to the walker home.
function T.box_picker_ignores_ineligible_slots()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "depart")
  for _, slot in ipairs({ 2, 5 }) do
    local status = tap(screen, PcStorageGeometry.boxSlotRect(slot))
    Assert.equal(status.phase, "box", "tapping ineligible slot " .. slot .. " keeps the picker open")
  end
  Assert.equal(screen:status().cursorNode, 0, "the cursor starts on the first eligible slot")
  device(screen, "right")
  device(screen, "right")
  Assert.equal(screen:status().cursorNode, 2, "navigation walks onto the egg slot")
  local status = device(screen, "center")
  Assert.equal(status.phase, "box", "confirming the egg keeps the picker open")
  Assert.isNil(status.error, "an ineligible slot is ignored without a diagnosis")
  status = device(screen, "back")
  Assert.equal(status.phase, "home", "B backs to the walker home")
  screen:dispose()
  session:close()
end

-- Pages where nothing can depart (an all-egg box, an empty box, and a
-- party of eggs) open with the cursor on their first slot whether they
-- are paged to or reopened through WALK: a tap or the confirm key keeps
-- the picker open without a diagnosis, the cursor still walks, and B
-- backs to the walker home.
function T.box_picker_pages_with_nothing_eligible_stay_inert()
  local world = Fixture.newWorld({ total = 0 })
  local record = world:reload()
  local egg = Fixture.makeEgg(world.catalog, "CHIKORITA")
  record.mons.boxes.boxes[2].slots[1] = Fixture.copy(egg)
  record.mons.boxes.boxes[2].slots[2] = Fixture.copy(egg)
  record.mons.party.mons = { Fixture.copy(egg) }
  record.mons.party.aprijuiceBySlot = { { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 } }
  world.store:save(record)
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  local pages = {
    { box = 1, label = "the all-egg box", arrows = { "right" }, slot = PcStorageGeometry.boxSlotRect(0) },
    { box = 2, label = "the empty box", arrows = { "right", "right" }, slot = PcStorageGeometry.boxSlotRect(0) },
    {
      box = 18,
      label = "the egg-only party page",
      arrows = { "left" },
      slot = PcStorageGeometry.partySlotRect(0, "left"),
    },
  }
  local function inert(page, entry)
    local label = page.label .. " (" .. entry .. ")"
    local status = screen:status()
    Assert.equal(status.phase, "box", label .. ": the picker is open")
    Assert.equal(status.selectedBox, page.box, label .. ": the page is shown")
    status = tap(screen, page.slot)
    Assert.equal(status.phase, "box", label .. ": a tap keeps the picker open")
    Assert.isNil(status.error, label .. ": a tap is ignored without a diagnosis")
    status = device(screen, "center")
    Assert.equal(status.phase, "box", label .. ": confirm keeps the picker open")
    Assert.isNil(status.error, label .. ": confirm is ignored without a diagnosis")
    local before = status.cursorNode
    status = device(screen, "down")
    Assert.isTrue(status.cursorNode ~= before, label .. ": the cursor still walks")
    status = device(screen, "back")
    Assert.equal(status.phase, "home", label .. ": B backs to the walker home")
  end
  for _, page in ipairs(pages) do
    act(screen, "depart")
    Assert.equal(screen:status().selectedBox, 0, page.label .. ": WALK starts from the first box")
    for _, side in ipairs(page.arrows) do
      tap(screen, PcStorageGeometry.BOX_ARROW_RECTS[side])
    end
    Assert.equal(screen:status().cursorNode, 0, page.label .. ": paging lands on the first slot")
    inert(page, "paged")
    act(screen, "depart")
    inert(page, "reopened")
    -- Return the picker to the first box for the next page.
    act(screen, "depart")
    screen:_switchToBox(screen:_view(), 0)
    device(screen, "back")
  end
  screen:dispose()
  session:close()
end

-- A field child borrows the field's Storage renderer at preparation:
-- the picker prepares through it, and disposing the screen leaves the
-- field's renderer usable for its own Storage.
function T.box_picker_never_disposes_a_borrowed_renderer()
  local PcStorageRenderer = require("libs.hgss.src.ui.PcStorageRenderer")
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local renderer = PcStorageRenderer.new({
    graphics = {} --[[@as love.graphics]],
    cacheFs = Fixture.walkerCacheFs(),
    manifest = PcPresentationFixture.manifest(),
    text = {},
    imagePool = SharedImagePoolFake.new(),
  })
  local screen = openScreen(world, session, world.source)
  Assert.isTrue(screen:preparePresentation({ storageRenderer = renderer }), "the field child prepares")
  act(screen, "depart")
  Assert.isTrue(screen:preparePresentation({ storageRenderer = renderer }), "the picker prepares through it")
  local storageView = assert(screen:status().storageView, "the picker publishes its storage view")
  screen:dispose()
  local _, failure = renderer:prepare(storageView)
  Assert.isTrue(failure ~= "storage renderer is disposed", "the borrowed renderer still prepares")
  renderer:beginSession()
  renderer:dispose()
  session:close()
end

-- Paging past the last box opens the party page (retail page 18): the
-- party panel's slots select a party companion for the course picker,
-- and the title arrows page back out of it.
function T.party_page_selects_a_party_mon()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "depart")
  for _ = 1, 17 do
    tap(screen, PcStorageGeometry.BOX_ARROW_RECTS.right)
  end
  Assert.equal(screen:status().selectedBox, 17, "the arrows reach the last box")
  tap(screen, PcStorageGeometry.BOX_ARROW_RECTS.right)
  local status = screen:status()
  Assert.equal(status.selectedBox, 18, "paging past the last box opens the party page")
  local ids = boxControlIds(screen)
  Assert.notNil(ids["party:0"], "the party panel declares the party slots")
  Assert.notNil(ids.box_prev, "the party page keeps its title arrows")
  tap(screen, PcStorageGeometry.BOX_ARROW_RECTS.left)
  Assert.equal(screen:status().selectedBox, 17, "the previous arrow pages out of the party page")
  tap(screen, PcStorageGeometry.BOX_ARROW_RECTS.right)
  tap(screen, PcStorageGeometry.partySlotRect(0, "left"))
  status = screen:status()
  Assert.equal(status.phase, "course", "tapping the party companion selects it")
  Assert.equal(status.lcd.page, "course", "the LCD shows the course picker")
  Assert.equal(status.selectedBox, 18, "the selection keeps the party page address")
  Assert.equal(status.selectedSlot, 0, "the selection names the party slot")
  screen:dispose()
  session:close()
end

local function liveSessionFor(world)
  return Fixture.sessionModule().openLive({
    monService = Fixture.makeMonService(world.context, world.record.mons),
    pokewalkerState = Fixture.stateModule().restore(world.record.pokewalker),
    stepSource = world.source,
    courses = world.courses,
    saveId = world.saveId,
    versionId = "heartgold",
    storyEligible = function()
      return true
    end,
    nationalDex = function()
      return false
    end,
  })
end

local function pressOutside(screen)
  screen:updateFixed({ { type = "pointer_down", pointerId = "mouse:1", x = 2, y = 2 } })
end

function T.wide_field_host_fits_the_walker_bare_at_integer_scale()
  local world = Fixture.newWorld({ total = 0 })
  local session = liveSessionFor(world)
  local screen = openCatalogScreen(world, session, world.source, {
    origin = "pc",
    measureDisplay = measuring(1280, 720),
  })
  screen:updateFixed({})
  local plan = assert(screen:presentationPlan(), "the wide host publishes a presentation plan")
  local placement = plan.panes[1].placement
  Assert.equal(placement.logicalWidth, 256, "the pane is the fixed logical device width")
  Assert.equal(placement.logicalHeight, 192, "the pane is the fixed logical device height")
  Assert.isTrue(placement.scale >= 3 and placement.scale % 1 == 0, "the wide host scales the device by an integer")
  local frame = placement.frame
  Assert.equal(frame.x + frame.width / 2, 640, "the device is centred horizontally")
  Assert.equal(frame.y + frame.height / 2, 360, "the device is centred vertically")
  Assert.equal(#plan.frames, 0, "the wide field host draws no application frame around the device")
  Assert.equal(screen:status().width, 256, "the published logical width is the device width")
  Assert.equal(screen:status().height, 192, "the published logical height is the device height")
  act(screen, "depart")
  Assert.equal(screen:status().phase, "box", "CONNECT opens the box picker")
  local boxed = assert(screen:presentationPlan(), "the box picker publishes a presentation plan")
  Assert.isTrue(#boxed.frames > 0, "the field frames the box picker")
  Assert.equal(boxed.frames[1].contentBox.width, 256, "the frame surrounds the device-sized picker")
  Assert.equal(boxed.frames[1].contentBox.height, 192, "the frame surrounds the device-sized picker")
  device(screen, "back")
  Assert.equal(screen:status().phase, "home", "B returns to the bare device")
  Assert.equal(#assert(screen:presentationPlan()).frames, 0, "the device itself stays bare")
  screen:dispose()
end

-- The standalone route has no field behind it: the device sits on the
-- app backdrop with no dialogue frame, and a press beside the device is
-- B rather than leaving the route.
function T.standalone_host_publishes_no_frame_and_takes_an_outside_press_as_back()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local results = {}
  local screen = openCatalogScreen(world, session, world.source, {
    measureDisplay = measuring(1280, 720),
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  screen:updateFixed({})
  local plan = assert(screen:presentationPlan(), "the wide host publishes a presentation plan")
  local placement = plan.panes[1].placement
  Assert.isTrue(placement.scale >= 3 and placement.scale % 1 == 0, "the standalone device scales by an integer")
  Assert.equal(#plan.frames, 0, "the standalone device carries no dialogue frame")
  act(screen, "depart")
  Assert.equal(screen:status().phase, "box", "setup opens the box picker")
  Assert.equal(#assert(screen:presentationPlan()).frames, 0, "the standalone box picker stays unframed")
  pressOutside(screen)
  Assert.equal(screen:status().phase, "home", "an outside press backs out of the box picker")
  Assert.equal(#results, 0, "an outside press past home does not leave the route")
  pressOutside(screen)
  Assert.equal(#results, 1, "an outside press at home closes like B")
  screen:dispose()
  session:close()
end

function T.tiny_standalone_window_keeps_the_whole_device_visible()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source, { measureDisplay = measuring(200, 300) })
  screen:updateFixed({})
  local plan = assert(screen:presentationPlan(), "the tiny host publishes a presentation plan")
  local placement = plan.panes[1].placement
  Assert.equal(placement.logicalWidth, 256, "the tiny host keeps the logical device width")
  Assert.equal(placement.logicalHeight, 192, "the tiny host keeps the logical device height")
  local frame = placement.frame
  Assert.isTrue(frame.x >= 0 and frame.y >= 0, "the device starts inside the drawable")
  Assert.isTrue(frame.x + frame.width <= 200 and frame.y + frame.height <= 300, "the device ends inside the drawable")
  local crop = placement.crop or { left = 0, right = 0, top = 0, bottom = 0 }
  Assert.equal(crop.left + crop.right + crop.top + crop.bottom, 0, "no device pixel is cropped")
  screen:dispose()
  session:close()
end

function T.outside_press_closes_from_home_but_asks_during_activity()
  -- Offline home: an outside press is the terminal dismissal.
  do
    local world = Fixture.newWorld({ total = 0 })
    local session = world:openOffline()
    local results = {}
    local screen = openCatalogScreen(world, session, world.source, {
      measureDisplay = measuring(1280, 720),
      onResult = function(result)
        results[#results + 1] = result
      end,
    })
    pressOutside(screen)
    Assert.equal(#results, 1, "the outside press hands exactly one result to the route")
    Assert.equal(results[1].kind, "main_menu", "the outside press leaves the standalone route")
    screen:dispose()
    session:close()
  end
  -- Live home, and a nested live phase: the dismissal is terminal and
  -- bypasses the ordinary back walk.
  for _, nested in ipairs({ false, true }) do
    local world = Fixture.newWorld({ total = 0 })
    local session = liveSessionFor(world)
    local screen = openCatalogScreen(world, session, world.source, {
      origin = "pc",
      measureDisplay = measuring(1280, 720),
    })
    if nested then
      act(screen, "depart")
      Assert.equal(screen:status().phase, "box", "setup opens the box picker")
    end
    pressOutside(screen)
    Assert.isNil(screen:presentationPlan(), "the closed companion publishes no plan")
    local result = screen:takeResult()
    Assert.equal(result ~= nil and result.kind or nil, "closed", "the live child reports its close to the field")
    screen:dispose()
  end
  -- An open Dowsing attempt asks before abandoning.
  do
    local world = Fixture.newWorld({ total = 0 })
    local session = world:openOffline()
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
      "setup departs"
    )
    earnSteps(world, session, 100)
    local results = {}
    local screen = openCatalogScreen(world, session, world.source, {
      measureDisplay = measuring(1280, 720),
      onResult = function(result)
        results[#results + 1] = result
      end,
    })
    act(screen, "dowsing")
    tickUntil(screen, "the Dowsing attempt to open", function(s)
      return s.phase == "dowsing"
    end)
    pressOutside(screen)
    Assert.equal(screen:status().phase, "confirm_abandon", "an outside press during an attempt asks first")
    Assert.equal(#results, 0, "the open attempt is never dismissed outright")
    screen:dispose()
    session:close()
  end
  -- A held source commit takes the outside press as Back: it cancels
  -- the boundary instead of closing the walker.
  do
    local world = Fixture.newWorld({ total = 100 })
    local source = pendingSource(100)
    world.source = source
    local session = world:openOffline({ stepSource = source })
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = source:snapshot() }).ok,
      "setup departs the companion"
    )
    local screen = openScreen(world, session, source, { measureDisplay = measuring(1280, 720) })
    act(screen, "recall")
    act(screen, "confirm_recall")
    Assert.isTrue(screen:status().pendingCommit == true, "setup holds the fresh boundary")
    local cancellations = source.boundaryCancellations
    pressOutside(screen)
    Assert.isTrue(source.boundaryCancellations > cancellations, "the outside press cancels the held boundary")
    Assert.isNil(screen:status().pendingCommit, "no boundary stays held")
    Assert.equal(screen:status().phase, "home", "the outside press backs out of the confirmation")
    Assert.notNil(screen:presentationPlan(), "the walker stays open")
    Assert.notNil(session:view().active, "the stroll stays away")
    screen:dispose()
    session:close()
  end
  -- A feedback lock ignores the outside press.
  do
    local world = Fixture.newWorld({ total = 0 })
    local session = world:openOffline()
    local results = {}
    local screen = openCatalogScreen(world, session, world.source, {
      measureDisplay = measuring(1280, 720),
      onResult = function(result)
        results[#results + 1] = result
      end,
    })
    act(screen, "depart")
    act(screen, "select_mon", { box = 0, slot = 0 })
    act(screen, "select_course", { courseId = 0 })
    act(screen, "confirm_depart")
    tickUntil(screen, "the departure feedback lock", function(s)
      return s.feedbackActive == true
    end, 4)
    local phase = screen:status().phase
    pressOutside(screen)
    Assert.equal(#results, 0, "the feedback lock ignores the outside press")
    Assert.notNil(screen:presentationPlan(), "the locked companion stays open")
    Assert.equal(screen:status().phase, phase, "the locked companion keeps its phase")
    screen:dispose()
    session:close()
  end
end

-- The reward cursor latches at its first computation: when the LCD
-- catalog lands late and GO fills its reserved slot, the cursor does
-- not jump from NO to GO without any input.
function T.reward_cursor_stays_put_when_go_arrives_late()
  local world = Fixture.newWorld({ total = 0 })
  local session = departForActivity(world)
  earnSteps(world, session, 200)
  session:close()
  Fixture.stageRewards(world, { watts = 10, items = { "POTION" } })
  session = world:openOffline()
  stagePendingItem(world, session, 1)
  world.source.status = "denied"
  local screen = openScreen(world, session, world.source)
  screen:updateFixed({})
  Assert.equal(screen:status().lcd.selected, "decline", "without GO the cursor starts on NO")
  screen:setLcdCatalog(Fixture.lcdCatalog().lcd, Fixture.lcdScores())
  screen:updateFixed({})
  local status = screen:status()
  Assert.deepEqual(status.lcd.choices, { "NO", "GO", "STAT" }, "GO fills its reserved slot")
  Assert.equal(status.lcd.selected, "decline", "the cursor does not jump to GO without input")
  screen:dispose()
  session:close()
end

-- B from the STATUS page returns to the page that opened it, even
-- when that page is an ITEMS page past the first entry.
function T.status_page_back_returns_to_the_items_page_it_opened_from()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  earnSteps(world, session, 100)
  session:close()
  Fixture.stageRewards(world, { items = { "POTION", "ETHER" } })
  session = world:openOffline()
  world.source.status = "denied"
  local screen = openCatalogScreen(world, session, world.source, {
    nativeWalker = {
      canPinWalkerShortcut = function()
        return true
      end,
      requestPinWalkerShortcut = function()
        return { status = "ok" }
      end,
    },
  })
  device(screen, "center")
  deviceUntil(screen, "right", "the ITEMS item", function(lcd)
    return lcd.item == "items"
  end)
  device(screen, "center")
  device(screen, "right")
  local itemsStatus = screen:status()
  Assert.equal(itemsStatus.lcd.page, "items", "setup reaches a later ITEMS entry")
  Assert.isTrue(itemsStatus.lcd.index > 1, "setup sits past the first ITEMS entry")
  tapAt(screen, assert(itemsStatus.targets.status, "the ITEMS alert is a touch target"))
  Assert.equal(screen:status().lcd.page, "status", "the alert opens STATUS")
  device(screen, "back")
  local status = screen:status()
  Assert.equal(status.lcd.page, "items", "B from STATUS returns to ITEMS")
  Assert.equal(status.lcd.index, itemsStatus.lcd.index, "B restores the ITEMS entry it opened from")
  screen:dispose()
  session:close()
end

-- A tap on the LCD advances a multi-page message one page, exactly
-- like a device button, instead of dismissing every page at once.
function T.lcd_tap_advances_a_message_page_by_page()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "setup departs against the opening sample")
  local screen = openCatalogScreen(world, session, world.source)
  world.source.total = 130
  world.wrappedStore.failSave = true
  screen:updateFixed({})
  local status = screen:status()
  Assert.equal(status.lcd.page, "message", "the failed save surfaces as a message page")
  Assert.isTrue((status.lcd.count or 1) > 1, "setup wraps the error over several pages")
  tapAt(screen, PokewalkerDevice.LCD_RECT)
  status = screen:status()
  Assert.equal(status.lcd.page, "message", "one tap leaves the later pages to read")
  Assert.equal(status.lcd.index, 2, "one tap advances exactly one page")
  screen:dispose()
  session:close()
end

-- Re-entering course selection from the box picker starts the
-- cursor on the first unlocked course again.
function T.course_cursor_resets_when_course_selection_reopens()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  device(screen, "center")
  device(screen, "center")
  act(screen, "select_mon", { box = 0, slot = 0 })
  Assert.equal(screen:status().lcd.page, "course", "setup opens course selection")
  device(screen, "right")
  local moved = screen:status()
  Assert.isTrue(moved.lcd.index > 1, "setup moves the course cursor")
  device(screen, "center")
  device(screen, "back")
  device(screen, "back")
  act(screen, "select_mon", { box = 0, slot = 0 })
  Assert.equal(screen:status().lcd.index, 1, "reopened course selection starts on the first course")
  screen:dispose()
  session:close()
end

-- With a companion away and nothing carried, ITEMS still opens on
-- the held companion entry instead of reporting an empty pack.
function T.items_opens_on_the_held_companion_when_nothing_is_carried()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  local screen = openCatalogScreen(world, session, world.source)
  device(screen, "center")
  deviceUntil(screen, "right", "the ITEMS item", function(lcd)
    return lcd.item == "items"
  end)
  local status = device(screen, "center")
  Assert.equal(status.lcd.page, "items", "ITEMS opens on the held companion alone")
  Assert.equal(status.lcd.count, 1, "the held companion is the only entry")
  Assert.isTrue(lcdText(screen):find("LEAF", 1, true) ~= nil, "the held companion is named")
  screen:dispose()
  session:close()
end

-- Gifts left on the device by a send-mon-back are inspectable in
-- ITEMS while no companion is away.
function T.items_shows_retained_gifts_with_no_companion_away()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  Fixture.stageRewards(world, { items = { "POTION" } })
  session = world:openOffline()
  Assert.isTrue(
    session:sendMonBack(session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup sends the companion back alone"
  )
  session:close()
  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  device(screen, "center")
  deviceUntil(screen, "right", "the ITEMS item", function(lcd)
    return lcd.item == "items"
  end)
  local status = device(screen, "center")
  Assert.equal(status.lcd.page, "items", "ITEMS opens on the retained gifts")
  Assert.equal(status.lcd.count, 1, "the retained item is the only entry")
  Assert.isTrue(lcdText(screen):find("POTION", 1, true) ~= nil, "the retained item is named")
  screen:dispose()
  session:close()
end

-- Send-mon-back settles through the same fresh commit boundary as
-- every other transfer: a pending source holds the confirmation
-- instead of settling against whatever snapshot is current.
function T.send_back_waits_for_the_fresh_boundary_like_other_transfers()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  session:close()
  Fixture.stageRewards(world, { watts = 37, items = { "POTION" } })
  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "send_mon_back")
  Assert.equal(screen:status().phase, "confirm_send_back", "send-back asks first")
  world.source.pending = true
  act(screen, "confirm_send_back")
  Assert.equal(screen:status().phase, "confirm_send_back", "a pending source holds the confirmation")
  Assert.notNil(session:view().active, "no send-back settles against a pending sample")
  world.source.pending = false
  world.source.generation = world.source.generation + 1
  tickUntil(screen, "the send-back to settle", function(s)
    return s.phase == "home"
  end, 120)
  Assert.isNil(session:view().active, "the covered boundary settles the send-back")
  Assert.notNil(session:view().retained, "the gifts stay in the walker")
  screen:dispose()
  session:close()
end

-- A social offer pending at home shows its feeling bubble, any
-- device button accepts it, and the reward sequence pages to home.
function T.social_offer_at_home_accepts_and_pages_the_reward()
  local State = require("game.hgss.src.pokewalker.PokewalkerState")
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  earnSteps(world, session, 100)
  session:close()
  local sampledAt = 1704067200
  while State.mixU32(sampledAt, 100) % 100 >= 40 do
    sampledAt = sampledAt + 1
  end
  world.source.sampledAt = sampledAt
  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  screen:updateFixed({})
  local status = screen:status()
  Assert.equal(status.lcd.feeling, 3, "100 hourly steps offer the ten-Watt feeling at home")
  local before = session:view().active.watts
  device(screen, "center")
  status = screen:status()
  Assert.equal(status.lcd.page, "social", "accepting opens the reward sequence")
  Assert.isTrue(
    status.lcd.message >= 57 and status.lcd.message <= 59,
    "the ten-Watt reveal draws its variant cartridge message"
  )
  Assert.equal(session:view().active.watts, before + 10, "the award credits on accept")
  device(screen, "center")
  Assert.equal(screen:status().lcd.page, "social", "the center button pages the sequence")
  Assert.equal(screen:status().lcd.message, 63, "the reveal record reads the shared reward-reveal message")
  device(screen, "center")
  Assert.equal(screen:status().lcd.page, "social", "the terminal frame still reads")
  Assert.equal(screen:status().lcd.message, 24, "the terminal record reads the cartridge found message")
  device(screen, "center")
  Assert.equal(screen:status().lcd.page, "home", "the terminal page returns home")
  Assert.isNil(screen:status().lcd.feeling, "the consumed offer does not reappear")
  screen:dispose()
  session:close()
end

-- An offer nobody accepts lapses with its countdown.
function T.social_offer_expires_without_a_press()
  local State = require("game.hgss.src.pokewalker.PokewalkerState")
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  earnSteps(world, session, 100)
  session:close()
  local sampledAt = 1704067200
  while State.mixU32(sampledAt, 100) % 100 >= 40 do
    sampledAt = sampledAt + 1
  end
  world.source.sampledAt = sampledAt
  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  screen:updateFixed({})
  Assert.notNil(screen:status().lcd.feeling, "setup shows the pending offer")
  local before = session:view().active.watts
  for _ = 1, 170 do
    screen:updateFixed({})
  end
  Assert.notNil(screen:status().lcd.feeling, "the offer remains inside its 48-update countdown")
  for _ = 1, 20 do
    screen:updateFixed({})
  end
  Assert.isNil(screen:status().lcd.feeling, "the offer lapses after its countdown")
  Assert.equal(session:view().active.watts, before, "a lapsed offer credits nothing")
  screen:dispose()
  session:close()
end

-- An offer spanning a sample arrival while a home sub-page is open waits
-- until the home page is actually presented; it is not created invisible.
function T.social_offer_waits_for_the_presented_home_page()
  local State = require("game.hgss.src.pokewalker.PokewalkerState")
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  session:close()
  local sampledAt = 1704067200
  while State.mixU32(sampledAt, 100) % 100 >= 40 do
    sampledAt = sampledAt + 1
  end
  world.source.complete = false
  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  device(screen, "center")
  Assert.equal(screen:status().lcd.page, "menu", "setup opens the pictogram menu")
  world.source.total = 100
  world.source.daySteps = 100
  world.source.sampledAt = sampledAt
  world.source.complete = true
  screen:updateFixed({})
  Assert.isNil(screen:status().lcd.feeling, "no social offer is created on a menu page")
  local before = session:view().active.watts
  device(screen, "back")
  Assert.equal(screen:status().lcd.page, "home", "back returns to home")
  screen:updateFixed({})
  Assert.notNil(screen:status().lcd.feeling, "the offer appears once the home page is presented")
  device(screen, "left")
  Assert.equal(session:view().active.watts, before + 10, "the next device press accepts the visible offer")
  screen:dispose()
  session:close()
end

-- Backing out of the departure confirmation returns to course
-- selection at its first unlocked course, and a course page with no
-- selectable course offers only Back.
function T.course_back_and_empty_course_actions_match_offered_courses()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "depart")
  act(screen, "select_mon", { box = 0, slot = 0 })
  Assert.equal(screen:status().phase, "course", "setup opens course selection")
  device(screen, "right")
  Assert.isTrue(screen:status().lcd.index > 1, "setup moves the course cursor")
  device(screen, "center")
  Assert.equal(screen:status().phase, "confirm_depart", "centre selects the shown course")
  Assert.notNil(screen:status().selectedCourseId, "the confirm page carries the chosen course")
  device(screen, "back")
  local backed = screen:status()
  Assert.equal(backed.phase, "course", "NO returns to the course list")
  Assert.equal(backed.lcd.index, 1, "the course cursor resets to the first course")
  Assert.isNil(backed.selectedCourseId, "leaving the confirmation clears the chosen course")
  screen:dispose()
  session:close()

  local emptySession = world:openOffline({ courses = {}, coursesReady = false })
  local emptyScreen = openCatalogScreen(world, emptySession, world.source)
  act(emptyScreen, "depart")
  act(emptyScreen, "select_mon", { box = 0, slot = 0 })
  local status = emptyScreen:status()
  Assert.equal(status.phase, "course", "a catalog-less session still opens the course phase")
  Assert.isTrue(pagedText(emptyScreen):find("NO COURSES", 1, true) ~= nil, "the page says no courses")
  Assert.isNil(offeredActions(emptyScreen).select_course, "no course action is offered with no course")
  Assert.isTrue(offeredActions(emptyScreen).back, "Back alone is offered")
  emptyScreen:dispose()
  emptySession:close()
end

-- Gifts retained by an earlier send-back stay inspectable while no
-- companion is away; the next departure collects them and clears the
-- retained carry before the new stroll starts.
function T.items_and_home_show_retained_gifts_before_the_next_departure()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  session:close()
  Fixture.stageRewards(world, { items = { "POTION" } })
  session = world:openOffline()
  local sent = session:sendMonBack(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(sent.ok, "setup sends the companion back with a retained item")
  session:close()

  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  local view = session:view()
  Assert.isNil(view.active, "no companion is away")
  Assert.notNil(view.retained, "the earlier gift stays retained until departure")
  Assert.equal(screen:status().lcd.carried, 1, "home counts the retained item")
  device(screen, "center")
  deviceUntil(screen, "right", "the ITEMS item", function(lcd)
    return lcd.item == "items"
  end)
  local items = device(screen, "center")
  Assert.equal(items.lcd.page, "items", "ITEMS opens with the retained carry")
  Assert.equal(items.lcd.count, 1, "the retained item is listed")
  local text = lcdText(screen)
  Assert.isTrue(text:find("POTION", 1, true) ~= nil, "the retained item is listed")
  screen:dispose()
  session:close()

  session = world:openOffline()
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "the next departure collects the retained gift")
  session:close()
  local after = world:reload()
  Assert.isNil(after.pokewalker.retained, "departure clears the retained carry")
  Assert.equal(Fixture.bagQuantity(world.context, after, "POTION"), 1, "the retained item reaches the Bag")
end

-- Follower social events reach the CARD log instead of being dropped,
-- and a retained-only gift confirmation does not claim a companion is away.
function T.card_log_shows_social_events_and_retained_gift_words_truthfully()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  session:close()
  local record = world:reload()
  local log = record.pokewalker.eventLog
  log[#log + 1] = { kind = "social_item", courseId = 0, itemKey = "POTION" }
  log[#log + 1] = { kind = "social_watts", courseId = 0, watts = 10 }
  log[#log + 1] = { kind = "social_bored", courseId = 0 }
  log[#log + 1] = { kind = "social_new_pokemon", courseId = 0, species = "PICHU", form = 0 }
  world.store:save(record)
  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  local text = cardText(screen)
  local flat = text:gsub("\n", " ")
  Assert.isTrue(flat:find("Follower found: POTION", 1, true) ~= nil, "the social item reaches CARD")
  Assert.isTrue(flat:find("Follower joy: +10 W", 1, true) ~= nil, "the social Watts award reaches CARD")
  Assert.isTrue(flat:find("Follower was bored", 1, true) ~= nil, "boredom reaches CARD")
  Assert.isTrue(flat:find("Follower joined: PICHU", 1, true) ~= nil, "the generated companion reaches CARD")
  Assert.isNil(text:find("social_", 1, true), "raw event kinds are not shown")
  screen:dispose()
  session:close()

  session = world:openOffline()
  Fixture.stageRewards(world, { watts = 5 })
  session:close()
  session = world:openOffline()
  local sent = session:sendMonBack(session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(sent.ok, "setup retains a gift with no companion away")
  session:close()
  session = world:openOffline()
  screen = openCatalogScreen(world, session, world.source)
  act(screen, "receive_gifts")
  local confirm = screen:status()
  Assert.equal(confirm.phase, "confirm_receive_gifts", "the retained gift asks before transfer")
  Assert.isNil(lcdText(screen):find("STAYS AWAY", 1, true), "no companion away is not claimed to stay away")
  screen:dispose()
  session:close()
end

-- The recall result pages list the received items and caught mon
-- along with the companion's settlement and unlocked course.
function T.recall_result_pages_name_received_items_and_catches()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  departNow(world, session)
  session:close()
  local catchRecord = Fixture.copy(Fixture.courses()[0].encounters[1])
  catchRecord.receiptSeed = 42
  Fixture.stageRewards(world, { items = { "POTION" }, catches = { catchRecord } })
  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "recall")
  act(screen, "confirm_recall")
  tickUntil(screen, "the recall result", function(s)
    return s.phase == "result" and s.lcd.page == "result"
  end, 300)
  local flat = pagedText(screen):gsub("\n", " ")
  Assert.isTrue(flat:find("ITEMS POTION", 1, true) ~= nil, "the result names the received item")
  Assert.isTrue(
    flat:find("POKEMON " .. Fixture.courses()[0].encounters[1].species, 1, true) ~= nil,
    "the result names the caught mon"
  )
  screen:dispose()
  session:close()
end

return { tests = T }