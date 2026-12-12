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
    width = 640,
    height = 480,
  }
  for key, value in pairs(extra or {}) do
    opts[key] = value
  end
  local okScreen, screen = pcall(screenModule().new, opts)
  Assert.isTrue(okScreen, "the companion screen composes: " .. tostring(screen))
  return screen
end

local function act(screen, actionId, payload)
  screen:activateAction(actionId, payload)
  screen:updateFixed({})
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
    width = 640,
    height = 480,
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
  Assert.isTrue(
    source.boundaryCancellations > cancellations,
    "backing out cancels the scheduled source cutoff"
  )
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
  for _, action in ipairs(liveScreen:status().actions) do
    Assert.isTrue(action ~= "change_save", "the live PC home never offers save switching")
  end
  liveScreen:dispose()

  local results = {}
  local offlineSession = world:openOffline()
  local screen = openScreen(world, offlineSession, world.source, {
    onResult = function(result)
      results[#results + 1] = result
    end,
  })
  local offered = false
  for _, action in ipairs(screen:status().actions) do
    if action == "change_save" then
      offered = true
    end
  end
  Assert.isTrue(offered, "the standalone home offers CHANGE SAVE")
  screen:activateAction("change_save")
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
    Assert.isTrue(
      screen:status().recallRecoveryOffered == true,
      "the failure offers the explicit recovery choice"
    )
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
  Assert.equal(visual ~= nil and visual.sourceKind or nil, "converted", "the opening without a catalog converts the icon")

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
      frames = { { image = "assets/generated/pokewalker/late-override.g4im", width = 2, height = 2, durationTicks = 3 } },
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
  Assert.equal(visual ~= nil and visual.sourceKind or nil, "converted", "a malformed override converts the effective icon")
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
        frames = { { image = "assets/generated/pokewalker/missing-override.g4im", width = 2, height = 2, durationTicks = 3 } },
      },
    },
  })
  missing:updateFixed({})
  visual = missing._visuals ~= nil and missing._visuals:visual() or nil
  Assert.equal(visual ~= nil and visual.sourceKind or nil, "converted", "a missing override image converts the effective icon")
  Assert.notNil(missingSession:view().active, "the missing override never strands the companion")
  missing:dispose()
  missingSession:close()
end

return { tests = T }
