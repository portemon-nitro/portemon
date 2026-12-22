-- Script-owned Summary readiness: the enclosing care lease owns admission, not
-- the Summary renderer's snapshot shape. Pending holds without cancelling or
-- advancing, ready enters and answers cancellation, and failure settles
-- instead of hanging.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local PokemonCareInterface = require("libs.hgss.src.ui.PokemonCareInterface")
local PokemonCareScriptHost = require("game.hgss.src.field.PokemonCareScriptHost")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local SummaryPresentationFixture = require("tests.support.SummaryPresentationFixture")

local T = {}

local function openService(catalog, seed)
  local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
  return HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(seed):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
end

local function gift(service, species)
  local added = service:giveMon({
    species = species,
    level = 5,
    heldItem = "NONE",
    form = 0,
    location = 7,
    date = CatalogFixture.metDate(),
  })
  Assert.isTrue(added, "setup gift must enter the party")
end

local function topology()
  return ScreenTopology.oneDisplay({
    id = "main",
    rect = { x = 0, y = 0, width = 512, height = 384 },
    touch = false,
    role = "world",
  })
end

local function summaryLease(family)
  local lease = {}
  function lease:prepare(demand)
    return { kind = "ready", key = demand.key, assets = { manifest = family } }
  end
  function lease:release() end
  return lease
end

---@param service table
---@param family table
local function runtimeWith(service, family, careLease)
  local box = { width = 512, height = 384, topologyObject = topology() }
  local SummaryCache = require("libs.assets.src.SummaryCache")
  local cacheFs = {}
  function cacheFs:loadLua(path)
    assert(path == SummaryCache.manifestPath(), "the script Summary test serves its summary family")
    return family
  end
  function cacheFs:loadManifest()
    return family
  end
  return {
    cacheFs = cacheFs,
    monService = service,
    playerData = { profile = CatalogFixture.profile() },
    localClock = {
      nowLocal = function()
        return { year = 2009, month = 9, day = 13 }
      end,
    },
    eventState = {
      isFlagSet = function()
        return false
      end,
    },
    dexKnowledge = {
      hasNationalDex = function()
        return false
      end,
    },
    itemCatalog = {
      hmMoveNativeIds = function()
        return {}
      end,
    },
    audio = {},
    input = {
      takePointerEvents = function()
        return {}
      end,
      lastUiNavigation = function()
        return nil
      end,
    },
    presentationDisplay = {
      width = box.width,
      height = box.height,
      topology = box.topologyObject,
      pixelRatio = 1,
      signature = "care-summary-host-test:512x384",
    },
    presentationOverrides = nil,
    acquirePokemonCarePresentation = function(_)
      return careLease
    end,
    acquireSummaryPreparation = function()
      return summaryLease(family)
    end,
  }
end

local function careLeaseScript(outcomes)
  local index = 0
  local lease = { released = false }
  function lease:prepare()
    index = index + 1
    return outcomes[math.min(index, #outcomes)]
  end
  function lease:presentation()
    return nil
  end
  function lease:release()
    lease.released = true
  end
  return lease
end

local function openSummary(host)
  return host:open({
    kind = PokemonCareInterface.KINDS.summary_application,
    mode = PokemonCareInterface.SUMMARY_MODES.summary,
    slot = 0,
    revision = 0,
  })
end

local function settleHost(host, handle, ticks)
  for _ = 1, ticks do
    host:step(handle, {})
  end
end

function T.pending_holds_without_cancelling_then_ready_enters_and_cancels()
  local catalog = CatalogFixture.makeCatalog()
  local service = openService(catalog, 0x11111111)
  gift(service, "CHIKORITA")
  local family = SummaryPresentationFixture.manifest()
  local lease = careLeaseScript({
    { kind = "pending" },
    { kind = "pending" },
    { kind = "ready", assets = { manifest = family }, presentation = nil },
  })
  local runtime = runtimeWith(service, family, lease)
  local host = PokemonCareScriptHost.new({ runtime = runtime })
  local handle = openSummary(host)
  -- Two pending ticks hold: no terminal result and no early cancellation,
  -- even with A/B edges that must not replay into the first frame.
  host:step(handle, { pressedAction = true })
  Assert.isNil(host:result(handle), "a pending lease never answers")
  host:step(handle, { pressedCancel = true })
  Assert.isNil(host:result(handle), "a pending cancel never answers early")
  -- The ready lease publishes the family bundle and the concrete Summary
  -- child advances through its own demand preparation and entry fade.
  for _ = 1, 30 do
    host:step(handle, {})
    if host:result(handle) ~= nil then
      break
    end
  end
  Assert.isNil(host:result(handle), "a ready Summary stays open until cancelled")
  -- Cancelling the presented child returns one terminal cancelled result.
  for _ = 1, 30 do
    host:step(handle, { pressedCancel = true })
    if host:result(handle) ~= nil then
      break
    end
    host:step(handle, {})
  end
  local result = assert(host:result(handle), "the presented Summary answers cancellation")
  Assert.equal(result.done, true, "the Summary result is done")
  Assert.equal(result.kind, PokemonCareInterface.KINDS.summary_application, "the Summary answers its application")
  host:close(handle)
end

-- A failed preparation (answered or raised) is the child's terminal
-- presentation failure: the host publishes its cause for the field runtime to
-- raise, never answers the script request as if the player cancelled, and
-- never prepares or advances the child again.
function T.a_failed_preparation_publishes_its_cause_instead_of_settling()
  local catalog = CatalogFixture.makeCatalog()
  local service = openService(catalog, 0x22222222)
  gift(service, "TOTODILE")
  local family = SummaryPresentationFixture.manifest()
  for _, failing in ipairs({
    function()
      return { kind = "failed", error = "boom" }
    end,
    function()
      error("raised boom", 0)
    end,
  }) do
    local lease = careLeaseScript({})
    local prepared = 0
    function lease:prepare()
      prepared = prepared + 1
      return failing()
    end
    local host = PokemonCareScriptHost.new({ runtime = runtimeWith(service, family, lease) })
    local handle = openSummary(host)
    host:step(handle, {})
    host:step(handle, {})
    local failure = host:presentationFailure()
    Assert.isTrue(failure ~= nil and failure:find("boom", 1, true) ~= nil, "the failure publishes its cause")
    Assert.equal(prepared, 1, "a failed preparation is never retried")
    Assert.isNil(host:result(handle), "a failed preparation never answers the script request")
    host:cancel(failure)
    Assert.isNil(host:presentationFailure(), "the released child retires its failure")
  end
end

-- F01: a reminder that opened its nested replacement Summary must present the
-- child, not the parent list, while the child owns the tick.
function T.nested_reminder_presents_the_child_summary_while_it_owns_input()
  local MoveRelearnerState = require("game.hgss.src.field.MoveRelearnerState")
  local catalog = CatalogFixture.makeCatalog()
  local childStatus = {
    kind = "summary_child",
    presentation = { panes = {} },
    preparationState = "ready",
  }
  local child = {
    updated = 0,
    updateFixed = function(self)
      self.updated = self.updated + 1
    end,
    takeResult = function()
      return nil
    end,
    dispose = function() end,
    status = function()
      return childStatus
    end,
  }
  local app = MoveRelearnerState.new({
    request = {
      kind = PokemonCareInterface.KINDS.move_relearner,
      mode = "relearn",
      slot = 0,
      revision = 0,
      nickname = "BULBASAUR",
      moves = { "TACKLE" },
      level = 10,
      known = {
        { move = "GROWL", pp = 40, ppUps = 0 },
        { move = "SCRATCH", pp = 35, ppUps = 0 },
        { move = "SAND_ATTACK", pp = 15, ppUps = 0 },
        { move = "QUICK_ATTACK", pp = 30, ppUps = 0 },
      },
      subject = { speciesKey = "BULBASAUR", speciesName = "BULBASAUR", form = 0, gender = "male", shiny = false },
    },
    catalog = catalog,
    audio = {},
    teach = function()
      return { kind = "changed" }
    end,
    openSummary = function()
      return child
    end,
  })
  for _ = 1, 10 do
    app:updateFixed({})
  end
  Assert.equal(app:snapshot().phase, "input", "the reminder accepts input after its entry fade")
  app:updateFixed({ pressedAction = true })
  for _ = 1, 30 do
    app:updateFixed({})
  end
  Assert.equal(app:snapshot().question.kind, "delete_move", "a full moveset asks the replacement question")
  app:updateFixed({ pressedAction = true })
  app:updateFixed({})
  Assert.isTrue(app:activeSummary() ~= nil, "answering the replacement question opens the nested Summary")
  local visible = app:snapshot()
  Assert.equal(visible, childStatus, "the visible snapshot is the nested child while it owns the tick")
  local cursorBefore = app:snapshot()
  app:handlePointer({ kind = "row", index = 0 })
  Assert.equal(app:snapshot(), childStatus, "a parent tap never replaces the visible child")
  Assert.equal(cursorBefore, childStatus, "the child snapshot stays identical through the parent tap")
end

-- F02: one physical edge behind the capture lane is one semantic event, even
-- when the scheduler retains the raw edge beside the normalized batch.
function T.routed_summary_batch_is_authoritative_over_raw_edges()
  local routed = {
    { type = "cancel" },
    { type = "pointer_down", pointerId = "mouse:1", x = 1, y = 2 },
  }
  local events = PokemonCareInterface.summaryInputEvents({
    pressedCancel = true,
    pressedAction = true,
    pressedDirection = "up",
    menuPressed = true,
    uiEvents = routed,
  })
  local cancels = 0
  local confirms = 0
  local navigates = 0
  local menus = 0
  local pointers = 0
  for _, event in ipairs(events) do
    if event.type == "cancel" then
      cancels = cancels + 1
    elseif event.type == "confirm" then
      confirms = confirms + 1
    elseif event.type == "navigate" then
      navigates = navigates + 1
    elseif event.type == "menu" then
      menus = menus + 1
    elseif event.type == "pointer_down" then
      pointers = pointers + 1
    end
  end
  Assert.equal(cancels, 1, "one B press behind the capture lane is one cancel")
  Assert.equal(confirms, 0, "a raw A edge never re-emits beside the routed batch")
  Assert.equal(navigates, 0, "a raw direction never re-emits beside the routed batch")
  Assert.equal(pointers, 1, "the routed pointer batch passes through")
  Assert.equal(menus, 1, "the raw menu edge survives when the routed batch carries none")
  local again = PokemonCareInterface.summaryInputEvents({
    menuPressed = true,
    uiEvents = { { type = "menu" } },
  })
  Assert.equal(#again, 1, "an already-routed menu never duplicates")
  local headless = PokemonCareInterface.summaryInputEvents({ pressedCancel = true })
  Assert.equal(#headless, 1, "the headless path still synthesizes its raw edge")
  Assert.equal(headless[1].type, "cancel", "the headless cancel keeps its meaning")
end

return { tests = T }
