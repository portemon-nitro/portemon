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
local MonCache = require("libs.assets.src.MonCache")
local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
local PokewalkerComposition = require("game.hgss.src.pokewalker.PokewalkerComposition")
local Screen = require("game.hgss.src.pokewalker.PokewalkerScreen")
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

local function openScreen(world, session, source, extra)
  local opts = {
    session = session,
    stepSource = source,
    origin = "title",
    measureDisplay = measuring(256, 192),
  }
  for key, value in pairs(extra or {}) do
    opts[key] = value
  end
  local okScreen, screen = pcall(screenModule().new, opts)
  Assert.isTrue(okScreen, "the companion screen composes: " .. tostring(screen))
  return screen
end

local function offersNow(screen, actionId)
  for _, id in ipairs(screen:status().actions or {}) do
    if id == actionId then
      return true
    end
  end
  return false
end

-- The fixed device pages its home actions behind MORE: a semantic
-- caller turns pages until the action is on the current one.
local function turnHomeTo(screen, actionId)
  for _ = 1, 8 do
    if offersNow(screen, actionId) or screen:status().phase ~= "home" or not offersNow(screen, "more") then
      return
    end
    screen:activateAction("more")
    screen:updateFixed({})
  end
end

local function act(screen, actionId, payload)
  turnHomeTo(screen, actionId)
  screen:activateAction(actionId, payload)
  screen:updateFixed({})
end

-- Every action the current phase offers, across all home pages.
local function offeredActions(screen)
  local offered = {}
  local first = table.concat(screen:status().actions or {}, ",")
  for _ = 1, 8 do
    for _, id in ipairs(screen:status().actions or {}) do
      offered[id] = true
    end
    if screen:status().phase ~= "home" or not offersNow(screen, "more") then
      break
    end
    act(screen, "more")
    if table.concat(screen:status().actions or {}, ",") == first then
      break
    end
  end
  return offered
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

function T.effective_icon_fingerprint_decides_retail_vs_converted()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "setup puts a companion away")

  local mon = session:view().active.mon
  local selector = MonCache.iconSelector(mon.species, mon.form or 0, mon.isEgg == true)
  local retailPixels = string.rep(string.char(200, 30, 30, 255), 4)
  local moddedPixels = string.rep(string.char(30, 30, 200, 255), 4)
  local function iconHashFor(pixels)
    return djb2(djb2(pixels))
  end

  local function composedSourceKind(fingerprint, effectivePixels)
    local provider = {}
    function provider:decodedFrames()
      return {
        frames = {
          { width = 2, height = 2, durationTicks = 3, pixels = effectivePixels },
        },
      }
    end
    function provider:prepareKeys()
      return true
    end
    local screen = openScreen(world, session, world.source, {
      imagePool = SharedImagePoolFake.new(),
      graphics = {
        newImageData = function(_, _, _, pixels)
          return { pixels = pixels }
        end,
        newImage = function(data)
          return data
        end,
      },
      iconProvider = provider,
      walkerIcons = {
        {
          selector = selector,
          iconFingerprint = fingerprint,
          frames = {
            { image = "assets/generated/pokewalker/retail-fixture.g4im", width = 2, height = 2, durationTicks = 3 },
          },
        },
      },
    })
    screen:updateFixed({})
    local visual = screen._visuals ~= nil and screen._visuals:visual() or nil
    local kind = visual ~= nil and visual.sourceKind or nil
    screen:dispose()
    return kind
  end

  Assert.equal(
    composedSourceKind(iconHashFor(retailPixels), retailPixels),
    "retail",
    "an unchanged effective icon keeps its retail walker sprite"
  )
  Assert.equal(
    composedSourceKind(iconHashFor(retailPixels), moddedPixels),
    "converted",
    "a modified effective icon converts instead of taking the retail sprite"
  )
end

function T.authored_override_takes_precedence_over_a_changed_icon()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "setup puts a companion away")
  local mon = session:view().active.mon
  local selector = MonCache.iconSelector(mon.species, mon.form or 0, mon.isEgg == true)
  local retailPixels = string.rep(string.char(200, 30, 30, 255), 4)
  local moddedPixels = string.rep(string.char(30, 30, 200, 255), 4)
  local provider = {}
  function provider:decodedFrames()
    return { frames = { { width = 2, height = 2, durationTicks = 3, pixels = moddedPixels } } }
  end
  function provider:prepareKeys()
    return true
  end
  local screen = openScreen(world, session, world.source, {
    imagePool = SharedImagePoolFake.new(),
    graphics = {
      newImageData = function(_, _, _, pixels)
        return { pixels = pixels }
      end,
      newImage = function(data)
        return data
      end,
    },
    iconProvider = provider,
    walkerIcons = {
      {
        selector = selector,
        iconFingerprint = djb2(djb2(retailPixels)),
        override = true,
        frames = {
          { image = "assets/generated/pokewalker/authored-fixture.g4im", width = 2, height = 2, durationTicks = 3 },
        },
      },
    },
  })
  screen:updateFixed({})
  local visual = screen._visuals ~= nil and screen._visuals:visual() or nil
  Assert.equal(
    visual ~= nil and visual.sourceKind or nil,
    "override",
    "an authored override paints even though the ordinary icon changed"
  )
  screen:dispose()
end

-- The override declaration travels the production boundary: a catalog
-- record loaded from the effective cache view (as a mounted mod
-- package would replace it) reaches the screen through the
-- composition owner, with no fixture injecting appearance fields.
function T.catalog_override_record_reaches_the_screen_through_composition()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "setup puts a companion away")
  local mon = session:view().active.mon
  local selector = MonCache.iconSelector(mon.species, mon.form or 0, mon.isEgg == true)
  local manifest = {
    schema = PokewalkerCache.SCHEMA,
    courses = {},
    walkerIcons = {
      {
        selector = selector,
        override = true,
        frames = {
          { image = "assets/generated/pokewalker/authored-catalog.g4im", width = 2, height = 2, durationTicks = 3 },
        },
      },
    },
  }
  local cacheFs = { versionId = "heartgold" }
  function cacheFs:loadLua()
    return manifest
  end
  local screen = PokewalkerComposition.open({
    session = session,
    stepSource = world.source,
    cacheFs = cacheFs,
    imagePool = SharedImagePoolFake.new(),
    graphics = {
      newImageData = function(_, _, _, pixels)
        return { pixels = pixels }
      end,
      newImage = function(data)
        return data
      end,
    },
    origin = "title",
    measureDisplay = measuring(256, 192),
  })
  screen:updateFixed({})
  local visual = screen._visuals ~= nil and screen._visuals:visual() or nil
  Assert.equal(
    visual ~= nil and visual.sourceKind or nil,
    "override",
    "an authored catalog override paints through the composition"
  )
  screen:dispose()
end

function T.failed_art_fallback_is_adopted_once_art_arrives()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  local departed = session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() })
  Assert.isTrue(departed.ok, "setup puts a companion away")
  local mon = session:view().active.mon
  local selector = MonCache.iconSelector(mon.species, mon.form or 0, mon.isEgg == true)
  local retailPixels = string.rep(string.char(200, 30, 30, 255), 4)
  local provider = {}
  function provider:decodedFrames()
    return { frames = { { width = 2, height = 2, durationTicks = 3, pixels = retailPixels } } }
  end
  function provider:prepareKeys()
    return true
  end
  local pool = SharedImagePoolFake.new()
  pool:failAfterUploads(0)
  local screen = openScreen(world, session, world.source, {
    imagePool = pool,
    graphics = {
      newImageData = function(_, _, _, pixels)
        return { pixels = pixels }
      end,
      newImage = function(data)
        return data
      end,
    },
    iconProvider = provider,
    walkerIcons = {
      {
        selector = selector,
        iconFingerprint = djb2(djb2(retailPixels)),
        frames = {
          { image = "assets/generated/pokewalker/retail-fixture.g4im", width = 2, height = 2, durationTicks = 3 },
        },
      },
    },
  })
  screen:updateFixed({})
  local visual = screen._visuals ~= nil and screen._visuals:visual() or nil
  -- The pool rejects every path-backed upload, scene included: the
  -- path-backed retail sprite cannot serve, but the CPU-converted
  -- icon needs no pool upload, so it adopts scene-free (marked for
  -- the fallback cadence) instead of stranding the companion.
  Assert.equal(
    visual ~= nil and visual.sourceKind or nil,
    "converted",
    "failed path art falls through to the scene-free converted icon"
  )
  Assert.isTrue(visual.degradedRetry == true, "the scene-free adoption retries on the fallback cadence")
  Assert.notNil(session:view().active, "the fallback never strands the away companion")
  pool:clearFailure()
  for _ = 1, 130 do
    screen:updateFixed({})
  end
  visual = screen._visuals:visual()
  Assert.equal(
    visual ~= nil and visual.sourceKind or nil,
    "retail",
    "the same open screen adopts the requested art once it can prepare"
  )
  screen:dispose()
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

function T.change_save_is_offered_only_on_the_standalone_home()
  local world = Fixture.newWorld({ total = 0 })
  local liveService = Fixture.makeMonService(world.context, world.record.mons)
  local liveState = Fixture.stateModule().restore(world.record.pokewalker)
  local liveSession = Fixture.sessionModule().openLive({
    monService = liveService,
    pokewalkerState = liveState,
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
  local liveScreen = openScreen(world, liveSession, world.source, { origin = "pc" })
  Assert.isNil(offeredActions(liveScreen).change_save, "the live PC home never offers save switching")
  liveScreen:dispose()

  local results = {}
  local offlineSession = world:openOffline()
  local screen = openScreen(world, offlineSession, world.source, {
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  Assert.isTrue(offeredActions(screen).change_save, "the standalone home offers CHANGE SAVE")
  act(screen, "change_save")
  Assert.equal(#results, 1, "change save hands exactly one result to the route")
  Assert.equal(results[1].kind, "picker", "change save returns to the picker, not the title")
  screen:dispose()
end

function T.box_icon_pages_adopt_after_the_walker_visual_commits()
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
  local visual = screen._visuals ~= nil and screen._visuals:visual() or nil
  Assert.notNil(visual, "the walker visual commits while icon pages are still pending")
  local gridSelector = MonCache.iconSelector("EEVEE", 0, false)
  Assert.isFalse(provider:isPrepared(gridSelector), "the pending grid page is not adopted yet")

  -- The token becomes ready with the selection unchanged: the next
  -- pass adopts the page even though the walker demand key already hit.
  provider.ready = true
  screen:updateFixed({})
  Assert.isTrue(provider:isPrepared(gridSelector), "the pending grid page adopts on the next pass")
  Assert.isTrue(provider:isPrepared(MonCache.iconSelector("CHIKORITA", 0, false)), "the selected page adopts too")
  Assert.isTrue(provider.quadCalls > 0, "quads realize in preparation, before any paint")

  provider.ready = false
  act(screen, "select_mon", { box = 1, navigate = true })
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

  -- Keyboard: the same dying-source transition through navigation
  -- and a confirm event, which republishes before it activates the
  -- focused control.
  do
    local world, session, screen = departedScreen()
    world.source.status = "denied"
    screen:applyEvents({ { type = "navigate", direction = "down" } })
    Assert.equal(
      screen:status().focusId,
      "action:confirm_recall",
      "focus lands on the drawn fresh recall, never the last-known choice"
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
  failHeldBoundary(source)
  screen:updateFixed({})
  Assert.isTrue(screen:status().recallRecoveryOffered == true, "the failed fresh read offers recovery")
  local offeredBack = screen:status().targets.back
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

function T.late_walker_catalog_adopts_override_and_next_fallback()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup puts a companion away"
  )
  local mon = session:view().active.mon
  local selector = MonCache.iconSelector(mon.species, mon.form or 0, mon.isEgg == true)
  local retailPixels = string.rep(string.char(200, 30, 30, 255), 4)
  local provider = {}
  function provider:decodedFrames()
    return { frames = { { width = 2, height = 2, durationTicks = 3, pixels = retailPixels } } }
  end
  function provider:prepareKeys()
    return true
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
  screen:updateFixed({})
  local visual = screen._visuals ~= nil and screen._visuals:visual() or nil
  Assert.equal(
    visual ~= nil and visual.sourceKind or nil,
    "converted",
    "the opening without a catalog converts the icon"
  )

  screen:setWalkerIcons({
    {
      selector = selector,
      iconFingerprint = djb2(djb2(retailPixels)),
      frames = { { image = "assets/generated/pokewalker/late-retail.g4im", width = 2, height = 2, durationTicks = 3 } },
    },
  })
  screen:updateFixed({})
  visual = screen._visuals:visual()
  Assert.equal(visual.sourceKind, "retail", "the late compatible retail record replaces the conversion")

  screen:setWalkerIcons({
    {
      selector = selector,
      override = true,
      frames = {
        { image = "assets/generated/pokewalker/late-override.g4im", width = 2, height = 2, durationTicks = 3 },
      },
    },
  })
  screen:updateFixed({})
  visual = screen._visuals:visual()
  Assert.equal(visual.sourceKind, "override", "a late authored override takes precedence")
  Assert.notNil(session:view().active, "late catalog adoption never strands the companion")
  screen:dispose()
end

function T.unusable_override_falls_through_to_the_converted_icon()
  local world = Fixture.newWorld({ total = 100 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup puts a companion away"
  )
  local mon = session:view().active.mon
  local selector = MonCache.iconSelector(mon.species, mon.form or 0, mon.isEgg == true)
  local moddedPixels = string.rep(string.char(30, 30, 200, 255), 4)
  local provider = {}
  function provider:decodedFrames()
    return { frames = { { width = 2, height = 2, durationTicks = 3, pixels = moddedPixels } } }
  end
  function provider:prepareKeys()
    return true
  end
  local function openWithIcons(icons, pool)
    return openScreen(world, session, world.source, {
      imagePool = pool or SharedImagePoolFake.new(),
      graphics = {
        newImageData = function(_, _, _, framePixels)
          return { pixels = framePixels }
        end,
        newImage = function(data)
          return data
        end,
      },
      iconProvider = provider,
      walkerIcons = icons,
    })
  end

  local malformed = openWithIcons({
    {
      selector = selector,
      override = true,
      frames = { { width = 2, height = 2, durationTicks = 3 } },
    },
  })
  malformed:updateFixed({})
  local visual = malformed._visuals ~= nil and malformed._visuals:visual() or nil
  Assert.equal(
    visual ~= nil and visual.sourceKind or nil,
    "converted",
    "a malformed override converts the effective icon"
  )
  Assert.notNil(session:view().active, "the malformed override never strands the companion")
  malformed:dispose()

  local sceneless = Fixture.courses()
  for courseId = 0, 19 do
    sceneless[courseId].scene = ""
  end
  local missingSession = world:openOffline({ courses = sceneless })
  local failingPool = SharedImagePoolFake.new()
  failingPool:failAfterUploads(0)
  local missing = openScreen(world, missingSession, world.source, {
    imagePool = failingPool,
    graphics = {
      newImageData = function(_, _, _, framePixels)
        return { pixels = framePixels }
      end,
      newImage = function(data)
        return data
      end,
    },
    iconProvider = provider,
    walkerIcons = {
      {
        selector = selector,
        override = true,
        frames = {
          { image = "assets/generated/pokewalker/missing-override.g4im", width = 2, height = 2, durationTicks = 3 },
        },
      },
    },
  })
  missing:updateFixed({})
  visual = missing._visuals ~= nil and missing._visuals:visual() or nil
  Assert.equal(
    visual ~= nil and visual.sourceKind or nil,
    "converted",
    "a missing override image converts the effective icon"
  )
  Assert.notNil(missingSession:view().active, "the missing override never strands the companion")
  missing:dispose()
  missingSession:close()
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

function T.dowsing_entry_waits_for_confirmation_and_publishes_the_lcd_frame()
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

  act(screen, "dowsing")
  Assert.equal(screen:status().phase, "confirm_dowsing", "Dowsing asks before it charges")
  Assert.equal(session:view().active.watts, 5, "no fee lands before confirmation")
  act(screen, "confirm_dowsing")
  local status = tickUntil(screen, "the Dowsing attempt to open", function(s)
    return s.phase == "dowsing"
  end)
  Assert.equal(session:view().active.watts, 2, "confirmation debits the three-Watt fee exactly once")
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

function T.small_pc_layout_keeps_targets_label_sized_and_carry_inspectable()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  Assert.isTrue(
    session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
    "setup departs"
  )
  earnSteps(world, session, 100)
  session:close()
  local catchRecord = Fixture.copy(Fixture.courses()[0].encounters[1])
  catchRecord.receiptSeed = 42
  Fixture.stageRewards(world, {
    items = { "POTION", "ETHER" },
    catches = { catchRecord },
  })
  local record = world:reload()
  record.pokewalker.active.dayStart = false
  world.store:save(record)
  -- A snapshot without a trusted day never adopts one over the
  -- recorded last-known identity.
  world.source.dayStart = nil
  session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  screen:updateFixed({})
  local status = screen:status()
  -- At the real PC size the home actions form a bounded grid whose
  -- rectangles never overlap and stay label-sized.
  local rects = {}
  for _, id in ipairs(status.actions) do
    local rect = assert(status.targets[id], "every offered action publishes a target")
    Assert.isTrue(rect.width >= 110, "action " .. id .. " keeps a label-sized hit width")
    Assert.isTrue(rect.x >= 0 and rect.y >= 0 and rect.x + rect.width <= 256 and rect.y + rect.height <= 192, "action " .. id .. " stays on screen")
    rects[#rects + 1] = rect
  end
  for i = 1, #rects do
    for j = i + 1, #rects do
      local a, b = rects[i], rects[j]
      local overlap = a.x < b.x + b.width and b.x < a.x + a.width and a.y < b.y + b.height and b.y < a.y + a.height
      Assert.isFalse(overlap, "action hit rectangles never overlap")
    end
  end
  local function drawnRecords()
    local records = {}
    local textRenderer = {}
    function textRenderer:drawText(value, x, y)
      records[#records + 1] = { value = value, x = x, y = y }
    end
    local graphics = { rectangle = function() end, setColor = function() end, draw = function() end }
    screen:draw({ graphics = graphics, textRenderer = textRenderer })
    return records
  end
  local function drawnTexts()
    local values = {}
    for _, record in ipairs(drawnRecords()) do
      values[#values + 1] = record.value
    end
    return table.concat(values, "\n")
  end
  -- The bounded layout at the true PC size: every presented text
  -- line sits inside the screen and above the action grid, the
  -- essentials (Watts, daily freshness) survive, and the full
  -- action list pages behind MORE instead of squeezing content.
  local homeRecords = drawnRecords()
  local actionsTop = 192
  for _, id in ipairs(status.actions) do
    actionsTop = math.min(actionsTop, status.targets[id].y)
  end
  Assert.equal(#status.actions, 5, "the small-host home pages its actions beside MORE and BACK")
  Assert.isTrue(offeredActions(screen).more, "the first small-host page offers the page turn")
  for _, record in ipairs(homeRecords) do
    Assert.isTrue(record.y >= 0, "presented text never draws above the screen: " .. record.value)
    if record.y < actionsTop then
      Assert.isTrue(record.y + 16 <= actionsTop, "content and diagnostic text never crosses into the action grid: " .. record.value)
    end
  end
  local homeText = drawnTexts()
  Assert.isTrue(homeText:find("LAST KNOWN", 1, true) ~= nil, "a last-known sample is labeled as such at PC size")
  Assert.isTrue(homeText:find("WATTS", 1, true) ~= nil, "the wallet fact stays readable at PC size")
  act(screen, "more")
  Assert.isTrue(offeredActions(screen).carry, "the second small-host page offers CARRY")
  act(screen, "carry")
  Assert.equal(screen:status().phase, "carry", "the CARRY action opens the inspection view")
  local carryRecords = drawnRecords()
  local backTop = screen:status().targets.back.y
  local carryText = drawnTexts()
  Assert.isTrue(carryText:find("ITEM 1:", 1, true) ~= nil, "the first carried item slot is listed")
  Assert.isTrue(carryText:find("POTION", 1, true) ~= nil, "the carried item is named")
  Assert.isTrue(carryText:find("CATCH 1:", 1, true) ~= nil, "the carried catch slot is listed")
  Assert.isTrue(carryText:find("CATCH 3:", 1, true) ~= nil, "every carried slot fits the inspection view")
  for _, record in ipairs(carryRecords) do
    Assert.isTrue(record.y >= 0, "carry text never draws above the screen: " .. record.value)
    if record.y < backTop then
      Assert.isTrue(record.y + 16 <= backTop, "carry text never slides under the Back row: " .. record.value)
    end
  end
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
  act(screen, "confirm_dowsing")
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
  local screen = openCatalogScreen(
    world,
    session,
    world.source,
    { graphics = graphics, audioHost = audioHost, scores = scores }
  )
  act(screen, "dowsing")
  act(screen, "confirm_dowsing")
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
  act(screen, "confirm_radar")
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
  act(screen, "confirm_radar")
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
  act(screen, "confirm_dowsing")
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
  act(mutedScreen, "confirm_dowsing")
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
  act(screen, "confirm_dowsing")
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
    act(screen, "confirm_dowsing")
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
  local function drawnText()
    local values = {}
    local textRenderer = {}
    function textRenderer:drawText(value)
      values[#values + 1] = value
    end
    local graphics = { rectangle = function() end, setColor = function() end, draw = function() end }
    screen:draw({ graphics = graphics, textRenderer = textRenderer })
    return table.concat(values, "\n")
  end
  Assert.isFalse(session:view().active.dailyFresh, "yesterday's count under a denied source is not fresh")
  Assert.isTrue(
    drawnText():find("LAST KNOWN 777", 1, true) ~= nil,
    "a known historical day is labeled last known, never today"
  )
  world.source.status = "ready"
  world.source.dayStart = todayStart
  world.source.sampledAt = os.time()
  screen:updateFixed({})
  Assert.isTrue(session:view().active.dailyFresh, "today's trusted complete sample restores freshness")
  Assert.isTrue(drawnText():find("TODAY 777", 1, true) ~= nil, "the fresh current day is labeled today")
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
  act(screen, "confirm_dowsing")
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
  act(screen, "confirm_dowsing")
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
  Assert.isFalse(offeredActions(plain).dowsing, "without the walker catalog Dowsing is not offered")
  Assert.isFalse(offeredActions(plain).receive_gifts, "without the walker catalog receive-only is not offered")
  Assert.equal(session:view().active.watts, 2, "the catalog-less home charges nothing")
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

function T.pending_reward_declines_from_the_picker_and_without_catalog()
  local world = Fixture.newWorld({ total = 0 })
  local session = departForActivity(world)
  earnSteps(world, session, 200)
  session:close()
  Fixture.stageRewards(world, { watts = 10, items = { "POTION", "ETHER", "SITRUS_BERRY" } })
  session = world:openOffline()
  stagePendingItem(world, session, 2)

  local screen = openCatalogScreen(world, session, world.source)
  Assert.isTrue(
    offeredActions(screen).resume_reward,
    "the pending result offers resume before the catalog-less decline"
  )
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
  Assert.isTrue(offered.decline_reward, "without catalog art the pending result can still be declined")
  Assert.isFalse(offered.resume_reward, "without catalog art there is no LCD resume")
  act(plain, "decline_reward")
  tickUntil(plain, "the catalog-less decline", function(s)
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
  act(screen, "confirm_dowsing")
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
    tickUntil(screen, "the refused replace to freeze", function(s)
      return s.activity ~= nil and s.activity.error ~= nil
    end, 300)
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
function T.activity_layout_bounds_hold_at_pc_and_standalone_sizes()
  for _, size in ipairs({ { 256, 192 }, { 640, 480 } }) do
    local width, height = size[1], size[2]
    local world = Fixture.newWorld({ total = 0 })
    local session = world:openOffline()
    Assert.isTrue(
      session:depart(0, 0, 0, session:view().revision, { observation = world.source:snapshot() }).ok,
      "setup departs"
    )
    earnSteps(world, session, 100)
    local screen = openCatalogScreen(world, session, world.source, { width = width, height = height })
    act(screen, "dowsing")
    act(screen, "confirm_dowsing")
    tickUntil(screen, "the Dowsing attempt to open", function(s)
      return s.phase == "dowsing"
    end)
    local function drawnRecords()
      local records = {}
      local textRenderer = {}
      function textRenderer:drawText(value, x, y)
        records[#records + 1] = { value = value, x = x, y = y }
      end
      local graphics = { rectangle = function() end, setColor = function() end, draw = function() end }
      screen:draw({ graphics = graphics, textRenderer = textRenderer })
      return records
    end
    local function assertClean(label)
      screen:updateFixed({})
      local status = screen:status()
      local layout = screen:_activityLayout()
      local actionsTop = height
      for _, id in ipairs(status.actions) do
        actionsTop = math.min(actionsTop, status.targets[id].y)
      end
      Assert.equal(layout.actionsTop, actionsTop, label .. ": the activity layout shares the published action grid top")
      local rect = layout.rect
      Assert.isTrue(rect.x >= 0 and rect.y >= 0 and rect.x + rect.width <= width, label .. ": the LCD stays on screen")
      Assert.isTrue(
        rect.y + rect.height <= layout.buttons[1].y,
        label .. ": the LCD never reaches the accessory buttons"
      )
      for _, button in ipairs(layout.buttons) do
        Assert.isTrue(
          button.x >= 0 and button.x + button.width <= width and button.y + button.height <= layout.modalTop,
          label .. ": accessory buttons stay clear of the modal and diagnostic bands"
        )
        Assert.isTrue(
          button.y + button.height <= actionsTop,
          label .. ": accessory buttons never enter the host action grid"
        )
      end
      for _, record in ipairs(drawnRecords()) do
        if record.y < actionsTop then
          Assert.isTrue(
            record.y + 16 <= actionsTop,
            label .. ": presented text never crosses into the action grid: " .. record.value
          )
        end
      end
    end
    local function drawnText()
      local values = {}
      for _, record in ipairs(drawnRecords()) do
        values[#values + 1] = record.value
      end
      return table.concat(values, "\n")
    end
    assertClean("normal activity")
    -- A display diagnosis owns its reserved line above the action
    -- grid; the whole activity stack must shrink clear of it.
    screen._error = "The walker display is unavailable"
    assertClean("display error")
    Assert.isTrue(
      drawnText():find("The walker display is unavailable", 1, true) ~= nil,
      "the display diagnosis is presented"
    )
    screen._error = nil
    act(screen, "back")
    Assert.equal(screen:status().phase, "confirm_abandon", "setup reaches the abandon question")
    assertClean("abandon prompt")
    local promptText = drawnText()
    Assert.isTrue(promptText:find("ABANDON THIS ATTEMPT?", 1, true) ~= nil, "the abandon question is presented")
    Assert.isTrue(promptText:find("The entry fee is not refunded.", 1, true) ~= nil, "the fee warning is presented")
    -- A refused abandon adds the diagnostic line on top of the
    -- prompt; both must still fit clear of the host controls.
    world.wrappedStore.failSave = true
    act(screen, "confirm_abandon")
    Assert.equal(screen:status().phase, "confirm_abandon", "a refused abandon keeps the question open")
    assertClean("failed abandon")
    local failedText = drawnText()
    Assert.isTrue(failedText:find("ABANDON THIS ATTEMPT?", 1, true) ~= nil, "the abandon question survives the refusal")
    Assert.isTrue(
      failedText:find("The entry fee is not refunded.", 1, true) ~= nil,
      "the fee warning survives the refusal"
    )
    world.wrappedStore.failSave = false
    screen:dispose()
    session:close()
  end
end

-- Small-host menu layouts: the box-phase detail sits in the right
-- panel clear of the slot grid, the records list scrolls so every
-- course stays reachable, the result phase keeps its Level and
-- New-course lines, and the title plate switches boxes with
-- Left/Right (retail box selector) while Confirm does nothing.
function T.small_host_menus_keep_every_line_reachable_at_pc_size()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  local function drawnRecords()
    local records = {}
    local textRenderer = {}
    function textRenderer:drawText(value, x, y)
      records[#records + 1] = { value = value, x = x, y = y }
    end
    local graphics = { rectangle = function() end, setColor = function() end, draw = function() end }
    screen:updateFixed({})
    screen:draw({ graphics = graphics, textRenderer = textRenderer })
    return records
  end
  local function drawnText()
    local values = {}
    for _, record in ipairs(drawnRecords()) do
      values[#values + 1] = record.value
    end
    return table.concat(values, "\n")
  end

  act(screen, "depart")
  Assert.equal(screen:status().phase, "box", "setup enters the box phase")
  local detailRecord = nil
  for _, record in ipairs(drawnRecords()) do
    if record.value:sub(1, 9) == "Selected:" then
      detailRecord = record
    end
  end
  Assert.notNil(detailRecord, "the box phase draws the selected-companion detail")
  assert(detailRecord ~= nil)
  Assert.isTrue(detailRecord.x >= 168, "the detail line sits in the right panel, clear of the slot grid")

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

  act(screen, "records")
  Assert.equal(screen:status().phase, "records", "setup enters the records phase")
  local topText = drawnText()
  Assert.isFalse(topText:find("Course 19", 1, true) ~= nil, "the last course starts below the records window")
  for _ = 1, 30 do
    screen:applyEvents({ { type = "navigate", direction = "down" } })
  end
  Assert.isTrue(
    drawnText():find("Course 19 - 1800 Watts", 1, true) ~= nil,
    "scrolling records reaches the last course at PC size"
  )
  act(screen, "back")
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
  act(screen2, "more")
  act(screen2, "recall")
  act(screen2, "recall_last_good")
  tickUntil(screen2, "the recovery recall result", function(s)
    return s.phase == "result"
  end)
  local records2 = {}
  local textRenderer2 = {}
  function textRenderer2:drawText(value, x, y)
    records2[#records2 + 1] = { value = value, x = x, y = y }
  end
  local graphics2 = { rectangle = function() end, setColor = function() end, draw = function() end }
  screen2:draw({ graphics = graphics2, textRenderer = textRenderer2 })
  local resultText = table.concat((function()
    local values = {}
    for _, record in ipairs(records2) do
      values[#values + 1] = record.value
    end
    return values
  end)(), "\n")
  Assert.isTrue(resultText:find("Level", 1, true) ~= nil, "the result phase keeps the Level line at PC size")
  Assert.isTrue(resultText:find("New course", 1, true) ~= nil, "the result phase keeps the New-course line at PC size")
  screen2:dispose()
  session2:close()
end

-- A resumed pending reward whose attempt record is gone (no seed)
-- refuses after staging: the staged LCD image is released on that
-- path exactly like the other entry refusals.
function T.failed_resume_releases_the_staged_lcd_image()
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
  Assert.isNil(screen._lcdImage, "the failed resume releases the staged LCD image")
  Assert.isNil(screen._lcdImageData, "the failed resume releases the staged LCD buffer")
  screen:dispose()
  session:close()
end

-- Send-mon-back, erase-records, and the event log are first-class
-- home flows: send-back confirms then settles home with gifts
-- retained, erase confirms then resets, and the log lists the
-- recorded stroll lifecycle.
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
  local function drawnText()
    local values = {}
    local textRenderer = {}
    function textRenderer:drawText(value)
      values[#values + 1] = value
    end
    local graphics = { rectangle = function() end, setColor = function() end, draw = function() end }
    screen:updateFixed({})
    screen:draw({ graphics = graphics, textRenderer = textRenderer })
    return table.concat(values, "\n")
  end

  act(screen, "event_log")
  Assert.equal(screen:status().phase, "event_log", "the event log opens")
  local logText = drawnText()
  Assert.isTrue(logText:find("Stroll started", 1, true) ~= nil, "the log shows the stroll start")
  act(screen, "back")

  act(screen, "send_mon_back")
  Assert.equal(screen:status().phase, "confirm_send_back", "send-back asks first")
  Assert.isTrue(drawnText():find("SEND YOUR COMPANION BACK?", 1, true) ~= nil, "the confirmation is drawn")
  act(screen, "confirm_send_back")
  Assert.equal(screen:status().phase, "home", "send-back settles home")
  local view = session:view()
  Assert.isNil(view.active, "no stroll is away after send-back")
  Assert.notNil(view.retained, "the gifts stay in the walker")
  Assert.equal(view.retained.watts, 37, "the balance stays retained")

  act(screen, "event_log")
  Assert.isTrue(drawnText():find("Stroll ended", 1, true) ~= nil, "the log shows the stroll end")
  act(screen, "back")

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

-- The box picker's party page (retail page 18) shows the party
-- roster under the PARTY title with its occupant detail.
function T.box_picker_party_page_shows_the_party()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source)
  act(screen, "depart")
  Assert.equal(screen:status().phase, "box", "setup enters the box phase")
  screen:_switchToBox(screen:_view(), 18)
  local values = {}
  local textRenderer = {}
  function textRenderer:drawText(value)
    values[#values + 1] = value
  end
  local graphics = { rectangle = function() end, setColor = function() end, draw = function() end }
  screen:updateFixed({})
  screen:draw({ graphics = graphics, textRenderer = textRenderer })
  local drawn = table.concat(values, "\n")
  Assert.isTrue(drawn:find("PARTY", 1, true) ~= nil, "the party page titles itself PARTY")
  Assert.isTrue(drawn:find("SPLASH", 1, true) ~= nil, "the party occupant detail is drawn")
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

function T.wide_field_host_frames_the_walker_at_integer_scale()
  local world = Fixture.newWorld({ total = 0 })
  local session = world:openOffline()
  local screen = openCatalogScreen(world, session, world.source, { measureDisplay = measuring(1280, 720) })
  screen:updateFixed({})
  local plan = assert(screen:presentationPlan(), "the wide host publishes a presentation plan")
  local placement = plan.panes[1].placement
  Assert.equal(placement.logicalWidth, 256, "the pane is the fixed logical device width")
  Assert.equal(placement.logicalHeight, 192, "the pane is the fixed logical device height")
  Assert.isTrue(placement.scale >= 3 and placement.scale % 1 == 0, "the wide host scales the device by an integer")
  local frame = placement.frame
  Assert.equal(frame.x + frame.width / 2, 640, "the device is centred horizontally")
  Assert.equal(frame.y + frame.height / 2, 360, "the device is centred vertically")
  Assert.isTrue(#plan.frames > 0, "the wide field host decorates the device with its frame")
  Assert.equal(screen:status().width, 256, "the published logical width is the device width")
  Assert.equal(screen:status().height, 192, "the published logical height is the device height")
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
    act(screen, "confirm_dowsing")
    tickUntil(screen, "the Dowsing attempt to open", function(s)
      return s.phase == "dowsing"
    end)
    pressOutside(screen)
    Assert.equal(screen:status().phase, "confirm_abandon", "an outside press during an attempt asks first")
    Assert.equal(#results, 0, "the open attempt is never dismissed outright")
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

return { tests = T }
