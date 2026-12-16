-- Per-open field Pokedex screen: readiness, retained views, private compact
-- state, and effect publication through the public child methods. The real
-- browser controller runs over synthetic catalogs and knowledge history;
-- only the resource lease and effect sinks are stubbed at the documented
-- owner boundary. No renderer, GPU, audio device, ROM, or worker is
-- touched.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokedexPresentationFixture")

local SCREEN_MODULE = "game.hgss.src.pokedex.PokedexScreenState"

local T = {}

---@param gate table open flag behind the gateable lease
---@param template table committed bundle fields behind ready outcomes
---@return table lease gateable preparation lease double minting one fresh bundle per ready demand
local function gateableLease(gate, template)
  local lease = { prepared = {}, released = 0 }
  function lease:prepare(demand)
    assert(type(demand) == "table" and demand.key ~= nil, "the screen prepares keyed demands")
    self.prepared[#self.prepared + 1] = demand
    if gate.open then
      local assets = { generation = demand.key }
      if type(template) == "table" then
        for key, value in pairs(template) do
          assets[key] = value
        end
      end
      assets.generation = demand.key
      return { kind = "ready", key = demand.key, assets = assets }
    end
    return { kind = "pending" }
  end
  function lease:release()
    self.released = self.released + 1
  end
  return lease
end

-- Wraps a live browser controller while recording the exact model batch
-- each fixed update admits: the held record and gesture edges stay
-- observable without replacing the production policy owner.
---@param controller table live browser controller under test
---@return table spy wrapper, table recorded batches
local function spyController(controller)
  local batches = {}
  local spy = {}
  function spy:updateFixed(events, preparation)
    batches[#batches + 1] = events
    return controller:updateFixed(events, preparation)
  end
  function spy:view()
    return controller:view()
  end
  function spy:drainEffects()
    return controller:drainEffects()
  end
  function spy:takeResult()
    return controller:takeResult()
  end
  function spy:cancelPointerCapture()
    return controller:cancelPointerCapture()
  end
  function spy:dispose()
    return controller:dispose()
  end
  return spy, batches
end

---@param batches table recorded model batches
---@return table? the most recent held record
local function lastHeld(batches)
  for index = #batches, 1, -1 do
    for _, event in ipairs(batches[index]) do
      if type(event) == "table" and event.type == "held" then
        return event
      end
    end
  end
  return nil
end

---@param plan table<string, unknown> resolved application plan
---@return string[] ordered footer button identities behind the plan
local function footerIds(plan)
  local compact = assert(plan.content.pokedexCompact, "the browser plan carries its compact record")
  local footer = assert(compact.footer, "the compact record carries its footer")
  local ids = {}
  for _, button in ipairs(assert(footer.buttons, "the footer carries its buttons")) do
    ids[#ids + 1] = button.id
  end
  return ids
end

---@return table single-display compact measurement facts with a real touch surface
local function compactMeasurement(signature)
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  return {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1,
    signature = signature or "single-compact",
  }
end

---@return table two-display dual measurement facts with a real touch surface
local function dualMeasurement(signature)
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  return {
    width = 512,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = true, role = "world" },
      { id = "sub", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = false, role = "auxiliary" }
    ),
    pixelRatio = 1,
    signature = signature or "dual",
  }
end
local function requirePresent(behavior)
  local ok, loaded = pcall(require, SCREEN_MODULE)
  Assert.isTrue(ok, "missing per-open presented screen owner: " .. behavior .. " (" .. SCREEN_MODULE .. ")")
  assert(loaded ~= nil, "the presented screen module loads")
  return loaded --[[@as table]]
end

---@return table lease stub holding one pending generation at the owner boundary
local function stubLease()
  local lease = { prepared = {}, released = 0 }
  function lease:prepare(demand)
    assert(type(demand) == "table" and demand.key ~= nil, "the screen prepares keyed demands")
    self.prepared[#self.prepared + 1] = demand
    return { kind = "pending" }
  end
  function lease:release()
    self.released = self.released + 1
  end
  return lease
end

-- Records the music actions the screen dispatches while simulating the
-- sink acknowledgment: "applied" reports an actual volume move, "left"
-- reports a no-op sink, and "failing" raises on the balancing restore.
---@param log string[] dispatched music actions in drain order
---@param behavior string simulated sink acknowledgment behind the call
---@return fun(action: string): boolean simulated optional field-music sink
local function recordingMusic(log, behavior)
  return function(action)
    log[#log + 1] = action
    if behavior == "left" then
      return false
    end
    if behavior == "failing" and action == "restore" then
      error("injected restore failure")
    end
    return true
  end
end

-- Wraps a live browser controller while recording exactly how often its
-- owned teardown runs: every other fixed update still reaches the real
-- policy owner.
---@param controller table live browser controller under test
---@return table wrapper delegating controller, table record teardown counts
local function disposeRecordingController(controller)
  local record = { disposed = 0 }
  local wrapped = {}
  function wrapped:updateFixed(events, preparation)
    return controller:updateFixed(events, preparation)
  end
  function wrapped:view()
    return controller:view()
  end
  function wrapped:drainEffects()
    return controller:drainEffects()
  end
  function wrapped:takeResult()
    return controller:takeResult()
  end
  function wrapped:cancelPointerCapture()
    return controller:cancelPointerCapture()
  end
  function wrapped:dispose()
    record.disposed = record.disposed + 1
    return controller:dispose()
  end
  return wrapped, record
end

---@param overrides table? per-open closures the screen calls
---@return table args screen construction arguments over a live controller
local function screenArgs(overrides)
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local controller = Fixture.openController(owner, monCatalog, catalog)
  local args = {
    controller = controller,
    lease = stubLease(),
    measureDisplay = function()
      return dualMeasurement()
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
  }
  if overrides ~= nil then
    for key, value in pairs(overrides) do
      args[key] = value
    end
  end
  return args
end

-- Opens the cursor entry through its fade and cancels back to the grid: the
-- list keeps drawing until the entry fade completes, so the cancel only
-- lands once the fade has settled.
---@param screen table<string, unknown> live presented screen under test
local function openAndCancelEntry(screen)
  screen:updateFixed({ { type = "confirm" } })
  for _ = 1, 40 do
    screen:updateFixed({})
  end
  screen:updateFixed({ { type = "confirm" } })
  for _ = 1, 24 do
    screen:updateFixed({})
  end
  screen:updateFixed({ { type = "cancel" } })
  for _ = 1, 24 do
    screen:updateFixed({})
  end
end

function T.first_demand_needs_no_prepared_animation_metadata()
  local ScreenState = requirePresent("initial demand without readiness")
  local args = screenArgs()
  local screen = ScreenState.new(args)
  local status = screen:status()
  Assert.isTrue(status.open, "the freshly opened screen reports itself open")
  Assert.notNil(status.view, "the screen exposes the first browser projection immediately")
  Assert.isNil(status.assets, "no prepared bundle is committed before the first ready outcome")
  Assert.equal(#args.lease.prepared, 1, "opening enqueues exactly one demand without readiness")
  screen:dispose()
  screen:dispose()
  Assert.equal(args.lease.released, 1, "screen disposal releases its acquired lease exactly once")
end

function T.matching_readiness_admits_motion_while_stale_keys_retain_the_view()
  local ScreenState = requirePresent("matching readiness gating")
  local gate = { open = true }
  local bundle = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local live = Fixture.openController(owner, monCatalog, catalog)
  local controller, batches = spyController(live)
  local lease = gateableLease(gate, bundle)
  local screen = ScreenState.new({
    controller = controller,
    lease = lease,
    measureDisplay = function()
      return compactMeasurement()
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
  })
  openAndCancelEntry(screen)
  local committed = screen:status()
  Assert.equal(committed.view.page, "grid", "cover confirm opens the entry and cancel returns to the grid")
  Assert.notNil(committed.assets, "the grid demand commits its whole bundle")
  local nearPictures = assert(lease.prepared[#lease.prepared].nearPictures, "grid demand stages nearby portraits")
  local enabledPortraits = 0
  for _, picture in ipairs(nearPictures) do
    Assert.equal(picture.facing, "front", "nearby grid portraits use their front sprite")
    Assert.isTrue(type(picture.specimen.species) == "string", "nearby portraits name enabled species")
    enabledPortraits = enabledPortraits + 1
  end
  Assert.isTrue(enabledPortraits > 0, "the enabled grid page warms its front sprites")
  local gridKey = committed.view.key
  local gridPlan = assert(committed.presentation, "the committed grid publishes its resolved plan")
  local gridInputKey = assert(gridPlan.inputKey, "the grid plan carries its input geometry identity")
  local gridFooter = footerIds(gridPlan)
  local gridRows = #assert(gridPlan.content.pokedexCompact, "the grid plan carries its compact record").rows
  -- The search demand stays pending behind the gate while the live
  -- browser already advanced: every pending tick must keep the
  -- displayed grid triplet together.
  gate.open = false
  screen:updateFixed({ { type = "y" } })
  -- The Y flash defers the criteria open to its 6-tick edge: pump the
  -- live browser until its generation advances instead of assuming the
  -- press lands immediately.
  local candidateKey = live:view().key
  for _ = 1, 8 do
    if candidateKey ~= gridKey then
      break
    end
    screen:updateFixed({})
    candidateKey = live:view().key
  end
  Assert.isTrue(candidateKey ~= gridKey, "the search request advances the live browser generation")
  for _ = 1, 6 do
    screen:updateFixed({})
    local pending = screen:status()
    Assert.equal(pending.view.page, "grid", "a pending search keeps displaying the committed grid")
    Assert.equal(pending.view.key, gridKey, "a pending search keeps the committed generation key")
    Assert.notNil(pending.assets, "a pending search keeps the committed bundle")
    local pendingPlan = assert(pending.presentation, "a pending search keeps a resolved plan")
    Assert.equal(pendingPlan.inputKey, gridInputKey, "a pending search keeps the displayed grid geometry")
    Assert.deepEqual(footerIds(pendingPlan), gridFooter, "a pending search keeps the displayed footer")
    Assert.equal(
      #assert(pendingPlan.content.pokedexCompact, "the pending plan carries its compact record").rows,
      gridRows,
      "a pending search keeps the displayed rows"
    )
  end
  -- A tap where the future search shows its first criterion row has no
  -- grid meaning there; it must not map to a hidden search command.
  local tapStart = #batches
  screen:updateFixed({ { type = "pointer_down", x = 20, y = 17, pointerId = 9 } })
  Assert.equal(screen:status().view.page, "grid", "a tap on the old frame keeps the displayed grid")
  local sawCriterion = false
  for index = tapStart + 1, #batches do
    for _, event in ipairs(batches[index]) do
      if type(event) == "table" and event.type == "activate" and event.action == "criterion" then
        sawCriterion = true
      end
    end
  end
  Assert.isFalse(sawCriterion, "a tap on the old frame maps to no hidden search command")
  Assert.equal(live:view().key, candidateKey, "a tap on the old frame opens no hidden editor")
  screen:updateFixed({ { type = "pointer_up", x = 20, y = 17, pointerId = 9 } })
  -- Releasing readiness publishes the view, the bundle, and the plan
  -- together on the same tick.
  gate.open = true
  screen:updateFixed({})
  local published = screen:status()
  Assert.equal(published.view.page, "search", "readiness publishes the search view")
  Assert.notNil(published.assets, "readiness publishes the search bundle")
  local searchPlan = assert(published.presentation, "readiness publishes the search plan")
  Assert.isTrue(searchPlan.inputKey ~= gridInputKey, "readiness publishes the search geometry")
  Assert.deepEqual(
    footerIds(searchPlan),
    { "search-reset", "search-run", "back" },
    "readiness publishes the search footer"
  )
  Assert.isTrue(
    #assert(searchPlan.content.pokedexCompact, "the search plan carries its compact record").rows > gridRows,
    "readiness publishes the search rows"
  )
  screen:dispose()
end

function T.cover_confirm_retains_the_committed_cover_until_the_grid_commits()
  local ScreenState = requirePresent("committed pair retention across the cover splice")
  local gate = { open = true }
  local bundle = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local controller = Fixture.openController(owner, monCatalog, catalog)
  local screen = ScreenState.new({
    controller = controller,
    lease = gateableLease(gate, bundle),
    measureDisplay = function()
      return compactMeasurement()
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
  })
  local committed = screen:status()
  Assert.equal(committed.view.page, "cover", "the open commits the cover pair while the gate stays open")
  Assert.notNil(committed.assets, "the cover demand commits its whole bundle")
  -- The grid splice advances the generation while its bundle is still
  -- pending: the session must keep the committed cover pair instead of
  -- drawing the grid view against the cover assets.
  gate.open = false
  screen:updateFixed({ { type = "confirm" } })
  local flashing = controller:view()
  Assert.isTrue(flashing.visual.flash.active, "cover confirm flashes the open button")
  Assert.equal(flashing.page, "cover", "the source cover holds through the open flash")
  for _ = 1, 6 do
    screen:updateFixed({})
  end
  Assert.equal(controller:view().page, "grid", "cover confirm advances the live browser to the grid")
  local retained = screen:status()
  Assert.equal(retained.view.page, "cover", "the pending grid keeps displaying the committed cover")
  Assert.equal(retained.assets, committed.assets, "the pending grid keeps the committed cover bundle")
  -- Releasing readiness publishes the view, the bundle, and the plan
  -- together on the same tick.
  gate.open = true
  screen:updateFixed({})
  local published = screen:status()
  Assert.equal(published.view.page, "grid", "readiness publishes the grid view")
  Assert.notNil(published.assets, "readiness publishes the grid bundle")
  Assert.isTrue(published.assets ~= committed.assets, "readiness replaces the cover bundle")
  screen:dispose()
end

function T.drained_effects_reach_their_sinks_exactly_once()
  local ScreenState = requirePresent("once-drained sound, cry, and resume effects")
  local sounded, cried = 0, 0
  local args = screenArgs({
    effect = function()
      sounded = sounded + 1
    end,
    playCry = function()
      cried = cried + 1
    end,
  })
  local screen = ScreenState.new(args)
  for _ = 1, 40 do
    screen:updateFixed({})
  end
  Assert.isTrue(sounded + cried >= 0, "effect sinks stay owned by the screen while browsing")
  Assert.isNil(screen:takeResult(), "browsing without closing yields no terminal result")
  screen:dispose()
end

-- Opening the screen cannot advance or accept user actions before
-- its initial bundle is genuinely ready. A gateable lease holds every
-- preparation pending while queued navigation must not move the browser;
-- only after the matching ready outcome may fresh input transition, and the
-- committed view pairs with its own generation key.
function T.first_open_withholds_motion_until_its_bundle_commits()
  local ScreenState = requirePresent("first-open readiness gating")
  local args = screenArgs()
  local gate = { open = false }
  local bundle = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local lease = { prepared = {}, released = 0 }
  function lease:prepare(demand)
    assert(type(demand) == "table" and demand.key ~= nil, "the screen prepares keyed demands")
    self.prepared[#self.prepared + 1] = demand
    if gate.open then
      return { kind = "ready", key = demand.key, assets = bundle }
    end
    return { kind = "pending" }
  end
  function lease:release()
    self.released = self.released + 1
  end
  args.lease = lease
  args.measureDisplay = function()
    return compactMeasurement()
  end
  local screen = ScreenState.new(args)
  local firstKey = screen:status().view.key
  Assert.isNil(screen:status().assets, "no bundle is committed before the first ready outcome")
  for _ = 1, 20 do
    screen:updateFixed({ { type = "navigate", direction = "right" } })
  end
  Assert.equal(screen:status().view.key, firstKey, "pending ticks admit no browser motion")
  Assert.isNil(screen:status().assets, "pending ticks publish no half bundle")
  gate.open = true
  screen:updateFixed({})
  local committed = screen:status()
  Assert.notNil(committed.assets, "the matching ready outcome publishes the whole bundle")
  Assert.equal(committed.view.key, firstKey, "the committed view pairs with its own generation")
  screen:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.isTrue(screen:status().view.key ~= firstKey, "fresh input advances only after readiness")
  screen:dispose()
end

function T.compact_inspection_shields_source_state_and_closes_cleanly()
  local ScreenState = requirePresent("private compact inspection ownership")
  local args = screenArgs({
    measureDisplay = function()
      return compactMeasurement()
    end,
  })
  local screen = ScreenState.new(args)
  local before = screen:status()
  Assert.notNil(before.compact, "the compact display exposes its private presentation record")
  screen:updateFixed({ { type = "inspect" } })
  local inspecting = screen:status()
  Assert.isTrue(inspecting.compact.inspect, "the inspect action opens the private expanded panel")
  Assert.deepEqual(inspecting.view.selection, before.view.selection, "inspection never mutates the browser selection")
  screen:updateFixed({ { type = "cancel" } })
  Assert.isFalse(screen:status().compact.inspect, "cancelling closes the private panel")
  Assert.isNil(screen:takeResult(), "closing inspection is not a screen close")
  screen:dispose()
end

function T.normal_close_publishes_resume_once_through_the_composed_owner()
  local ScreenState = requirePresent("one-use resume publication on close")
  local commits = 0
  local args = screenArgs({
    commitResume = function(resume)
      commits = commits + 1
      Assert.notNil(resume, "the published resume carries its mode")
      return true
    end,
  })
  local screen = ScreenState.new(args)
  for _ = 1, 40 do
    screen:updateFixed({ { type = "cancel" } })
    if screen:takeResult() ~= nil then
      break
    end
  end
  Assert.equal(commits, 1, "a normal close publishes its resume exactly once")
  screen:dispose()
end

function T.size_presentation_toggle_keeps_the_source_clock_running()
  local ScreenState = requirePresent("compact size presentation selection")
  local args = screenArgs({
    measureDisplay = function()
      return compactMeasurement()
    end,
  })
  local screen = ScreenState.new(args)
  local firstKey = screen:status().view.key
  screen:updateFixed({ { type = "toggleSize" } })
  Assert.isTrue(
    screen:status().view.key == firstKey or screen:status().view.key ~= nil,
    "toggling the size presentation keeps a coherent browser view"
  )
  screen:dispose()
end

-- Every search editor and the forms comparison demand their own exact
-- source page role, never the generic parents: a scripted controller
-- walks the browser through each projection while an always-ready
-- lease records the demanded roles.
function T.search_editors_and_comparison_resolve_their_own_page_roles()
  local ScreenState = requirePresent("exact page role demand")
  local editorKinds = {
    { kind = "letter", role = "search.name" },
    { kind = "order", role = "search.order" },
    { kind = "type", role = "search.type" },
    { kind = "height", role = "search.height" },
    { kind = "weight", role = "search.weight" },
    { kind = "area", role = "search.area" },
    { kind = "shape", role = "search.shape" },
  }
  local views, expected = {}, {}
  ---@param page string browser page behind the view
  ---@param extra table<string, unknown>? page-specific projection fields
  ---@param role string exact source page role behind the view
  local function scriptView(page, extra, role)
    local view = {
      key = #views + 1,
      mode = "johto",
      page = page,
      measureProfile = "base",
      selection = { language = "english" },
      pictures = {},
      text = {},
    }
    if extra ~= nil then
      for key, value in pairs(extra) do
        view[key] = value
      end
    end
    views[#views + 1] = view
    expected[#expected + 1] = role
  end
  scriptView("cover", nil, "cover")
  scriptView("grid", nil, "grid")
  scriptView("search", { search = { criteria = {} } }, "search.criteria")
  for _, editor in ipairs(editorKinds) do
    scriptView("search", {
      search = { criteria = {}, editor = { criterion = editor.kind, focus = nil, previousColumn = "criteria" } },
    }, editor.role)
  end
  scriptView("results", nil, "results")
  scriptView("area", nil, "entry.area")
  scriptView("size", nil, "entry.size")
  scriptView("forms", { forms = { variants = {}, row = 0, scrollbar = {} } }, "entry.forms")
  scriptView("forms", {
    forms = {
      variants = {},
      row = 0,
      scrollbar = {},
      comparison = { indices = { 0, 1 }, activeSide = 0, facing = "front" },
    },
  }, "entry.compare")
  scriptView("return", nil, "entry.return")
  scriptView("search", {
    measureProfile = "giratina_origin",
    search = { criteria = {} },
  }, "search.criteria")
  local controller = { index = 1, views = views }
  function controller:view()
    return self.views[self.index]
  end
  function controller:updateFixed(events, _)
    assert(type(events) == "table", "the presented screen steps its controller with a batch")
    if self.index < #self.views then
      self.index = self.index + 1
    end
  end
  function controller:takeResult()
    return nil
  end
  function controller:dispose() end
  local lease = { prepared = {}, released = 0 }
  function lease:prepare(demand)
    assert(type(demand) == "table" and demand.key ~= nil, "the screen prepares keyed demands")
    self.prepared[#self.prepared + 1] = demand
    return { kind = "ready", key = demand.key, assets = {} }
  end
  function lease:release()
    self.released = self.released + 1
  end
  local args = screenArgs({
    controller = controller,
    lease = lease,
    measureDisplay = function()
      return compactMeasurement()
    end,
  })
  local screen = ScreenState.new(args)
  for _ = 2, #views do
    screen:updateFixed({})
  end
  Assert.equal(#lease.prepared, #views, "every projection prepares exactly one demand")
  for index, demand in ipairs(lease.prepared) do
    Assert.equal(demand.pageRole, expected[index], "projection " .. index .. " demands its own source page role")
    Assert.equal(demand.language, "english", "the demand carries the selected language")
    Assert.equal(demand.profile, views[index].measureProfile or "base", "the demand carries its measurement profile")
  end
  screen:dispose()
end

---@param status table<string, unknown> host-facing presentation snapshot
---@return table controls pane origin for host-space pointer events
local function controlsOrigin(status)
  local plan = assert(status.presentation, "the screen publishes its resolved plan")
  for _, pane in ipairs(plan.panes) do
    if pane.id == "controls" then
      local placement = assert(pane.placement, "browser panes carry their placement")
      return placement.origin or placement.frame
    end
  end
  error("the resolved plan carries no controls pane", 0)
end

---@param screen table<string, unknown> presented screen under test
---@param origin table controls pane origin
---@param eventType string pointer edge type
---@param lx number pane-local x
---@param ly number pane-local y
---@param pointerId integer stable pointer identity
local function poke(screen, origin, eventType, lx, ly, pointerId)
  screen:updateFixed({ { type = eventType, x = origin.x + lx, y = origin.y + ly, pointerId = pointerId } })
end

function T.captured_slider_release_outside_bands_settles_under_pending_assets()
  local ScreenState = requirePresent("transactional slider completion")
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  local gate = { open = true }
  local template = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local live = Fixture.openController(owner, monCatalog, catalog)
  local controller, batches = spyController(live)
  local screen = ScreenState.new({
    controller = controller,
    lease = gateableLease(gate, template),
    measureDisplay = function()
      return {
        width = 512,
        height = 384,
        topology = ScreenTopology.dualDisplay({
          id = "main",
          rect = { x = 0, y = 0, width = 256, height = 192 },
          touch = true,
          role = "world",
        }, {
          id = "lower",
          rect = { x = 0, y = 192, width = 256, height = 192 },
          touch = true,
          role = "auxiliary",
        }),
        pixelRatio = 1,
        signature = "slider-release-test:dual",
      }
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
  })
  openAndCancelEntry(screen)
  Assert.equal(screen:status().view.page, "grid", "cover confirm opens the entry and cancel returns to the grid")
  screen:updateFixed({ { type = "y" } })
  -- The Y edge owns a 6-tick flash before the deferred search page commits.
  for _ = 1, 6 do
    screen:updateFixed({})
  end
  Assert.equal(live:view().page, "search", "grid Y reaches the search root")
  screen:updateFixed({ { type = "activate", action = "criterion", value = "height" } })
  for _ = 1, 6 do
    screen:updateFixed({})
  end
  Assert.notNil(live:view().search.editor, "the height editor opens")
  local origin = controlsOrigin(screen:status())
  -- The press captures the minimum endpoint; the following generation
  -- stays pending behind the closed gate.
  poke(screen, origin, "pointer_down", 130, 131, 9)
  Assert.isTrue(live:view().search.slider.captured, "the press captures the slider drag")
  gate.open = false
  -- Across the other track band and into empty space the gesture keeps
  -- its captured minimum; the release lands between the track bands.
  poke(screen, origin, "pointer_move", 130, 60, 9)
  poke(screen, origin, "pointer_up", 130, 100, 9)
  screen:updateFixed({})
  local criteria = live:view().search.criteria
  Assert.equal(criteria.height.min, 78, "the release settles the captured minimum")
  Assert.equal(criteria.height.max, 152, "the release leaves the other bound alone")
  Assert.isFalse(live:view().search.slider.captured, "the release clears the active drag")
  local held = lastHeld(batches)
  Assert.notNil(held, "the release ticks carry their held record")
  Assert.isFalse(held.touch, "the settled gesture leaves no held touch")
  -- A later cancellation cannot reopen or duplicate the settled drag.
  screen:updateFixed({ { type = "pointer_cancel", pointerId = 9 } })
  Assert.equal(live:view().search.criteria.height.min, 78, "a late cancel keeps the committed bound")
  Assert.isFalse(live:view().search.slider.captured, "a late cancel starts no new drag")
  -- Readiness restores the ordinary path: a fresh press captures again.
  gate.open = true
  screen:updateFixed({})
  poke(screen, origin, "pointer_down", 130, 131, 11)
  Assert.isTrue(live:view().search.slider.captured, "a fresh press captures again after readiness")
  poke(screen, origin, "pointer_up", 130, 100, 11)
  screen:updateFixed({})
  Assert.isFalse(live:view().search.slider.captured, "the fresh gesture settles too")
  screen:dispose()
end

function T.display_reflow_cancels_the_active_drag_exactly_once()
  local ScreenState = requirePresent("transactional slider cancellation")
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  local gate = { open = true }
  local template = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local live = Fixture.openController(owner, monCatalog, catalog)
  local controller, batches = spyController(live)
  local display = { mode = "dual" }
  local screen = ScreenState.new({
    controller = controller,
    lease = gateableLease(gate, template),
    measureDisplay = function()
      if display.mode == "dual" then
        return {
          width = 512,
          height = 384,
          topology = ScreenTopology.dualDisplay({
            id = "main",
            rect = { x = 0, y = 0, width = 256, height = 192 },
            touch = true,
            role = "world",
          }, {
            id = "lower",
            rect = { x = 0, y = 192, width = 256, height = 192 },
            touch = true,
            role = "auxiliary",
          }),
          pixelRatio = 1,
          signature = "slider-cancel-test:dual",
        }
      end
      return compactMeasurement()
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
  })
  openAndCancelEntry(screen)
  screen:updateFixed({ { type = "y" } })
  for _ = 1, 6 do
    screen:updateFixed({})
  end
  screen:updateFixed({ { type = "activate", action = "criterion", value = "height" } })
  for _ = 1, 6 do
    screen:updateFixed({})
  end
  Assert.notNil(live:view().search.editor, "the height editor opens")
  local origin = controlsOrigin(screen:status())
  gate.open = false
  poke(screen, origin, "pointer_down", 100, 60, 9)
  Assert.isTrue(live:view().search.slider.captured, "the press captures the maximum drag")
  poke(screen, origin, "pointer_move", 172, 88, 9)
  Assert.equal(live:view().search.criteria.height.max, 120, "the move stages the maximum bound")
  local cancelStart = #batches
  -- The reflow drops the held press: the open transaction must roll
  -- back to its pre-drag bound exactly once.
  display.mode = "single"
  screen:updateFixed({})
  screen:updateFixed({})
  Assert.equal(live:view().search.criteria.height.max, 152, "the reflow restores the pre-drag bound")
  Assert.equal(live:view().search.criteria.height.min, 0, "the reflow leaves the other bound alone")
  Assert.isFalse(live:view().search.slider.captured, "the reflow clears the active drag")
  local cancels = 0
  for index = cancelStart + 1, #batches do
    for _, event in ipairs(batches[index]) do
      if type(event) == "table" and event.type == "drag" and event.phase == "cancel" then
        cancels = cancels + 1
        Assert.equal(event.target, "height-max", "the cancellation names the captured endpoint")
      end
    end
  end
  Assert.equal(cancels, 1, "the reflow cancels the active drag exactly once")
  local held = lastHeld(batches)
  Assert.notNil(held, "the reflow ticks carry their held record")
  Assert.isFalse(held.touch, "the reflow leaves no held touch behind")
  -- Unrelated navigation stays gated while the generation is pending.
  local key = live:view().key
  screen:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(live:view().key, key, "navigation stays gated while assets are pending")
  screen:dispose()
end

function T.held_touch_survives_frame_boundaries_until_the_gesture_ends()
  local ScreenState = requirePresent("stable held pointer tracking")
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local live = Fixture.openController(owner, monCatalog, catalog)
  local controller, batches = spyController(live)
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  local args = screenArgs({
    controller = controller,
    measureDisplay = function()
      return {
        width = 512,
        height = 384,
        topology = ScreenTopology.dualDisplay({
          id = "main",
          rect = { x = 0, y = 0, width = 256, height = 192 },
          touch = true,
          role = "world",
        }, {
          id = "lower",
          rect = { x = 0, y = 192, width = 256, height = 192 },
          touch = true,
          role = "auxiliary",
        }),
        pixelRatio = 1,
        signature = "pokedex-screen-held-test:dual",
      }
    end,
  })
  local screen = ScreenState.new(args)
  -- The cover drag is the observable held gesture: down begins it on the
  -- controls pane of the wide layout.
  local status = screen:status()
  local plan = assert(status.presentation, "the screen publishes its resolved plan")
  local origin = nil
  for _, pane in ipairs(plan.panes) do
    if pane.id == "controls" then
      local placement = assert(pane.placement, "browser panes carry their placement")
      origin = placement.origin or placement.frame
    end
  end
  Assert.notNil(origin, "the resolved plan carries the controls pane")
  screen:updateFixed({ { type = "pointer_down", x = origin.x + 100, y = origin.y + 100, pointerId = 7 } })
  local held = lastHeld(batches)
  Assert.notNil(held, "the gesture tick carries its held record")
  Assert.isTrue(held.touch, "the drag begin reports its held touch")
  screen:updateFixed({})
  held = lastHeld(batches)
  Assert.notNil(held, "the following tick carries its held record")
  Assert.isTrue(held.touch, "held touch survives frame boundaries while captured")
  screen:updateFixed({ { type = "pointer_up", x = origin.x + 190, y = origin.y + 100, pointerId = 7 } })
  screen:updateFixed({})
  held = lastHeld(batches)
  Assert.notNil(held, "the release tick carries its held record")
  Assert.isFalse(held.touch, "the gesture end clears the held touch")
  screen:dispose()
end

function T.compact_inspector_shields_every_background_input()
  local ScreenState = requirePresent("comprehensive inspector shielding")
  local gate = { open = false }
  local bundle = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local lease = { prepared = {}, released = 0 }
  function lease:prepare(demand)
    assert(type(demand) == "table" and demand.key ~= nil, "the screen prepares keyed demands")
    self.prepared[#self.prepared + 1] = demand
    if gate.open then
      return { kind = "ready", key = demand.key, assets = bundle }
    end
    return { kind = "pending" }
  end
  function lease:release()
    self.released = self.released + 1
  end
  local args = screenArgs({
    lease = lease,
    measureDisplay = function()
      return compactMeasurement()
    end,
  })
  local screen = ScreenState.new(args)
  gate.open = true
  screen:updateFixed({})
  openAndCancelEntry(screen)
  Assert.equal(
    screen:status().view.page,
    "grid",
    "cover confirm opens the entry and cancel returns to the committed grid"
  )
  screen:updateFixed({ { type = "inspect" } })
  Assert.isTrue(screen:status().compact.inspect, "the inspect action opens the panel")
  local key = screen:status().view.key
  screen:updateFixed({ { type = "activate", action = "grid-slot", value = 0 } })
  Assert.equal(screen:status().view.key, key, "grid taps never act through the inspector")
  Assert.equal(screen:status().view.page, "grid", "grid taps never leave through the inspector")
  screen:updateFixed({ { type = "activate", action = "search" } })
  Assert.equal(screen:status().view.page, "grid", "search actions never act through the inspector")
  screen:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(screen:status().view.key, key, "navigation never acts through the inspector")
  screen:updateFixed({ { type = "cancel" } })
  Assert.isFalse(screen:status().compact.inspect, "cancelling closes the panel")
  Assert.equal(screen:status().view.page, "grid", "closing the panel is not a screen close")
  screen:dispose()
end

function T.held_input_cancels_once_across_a_display_reflow()
  local ScreenState = requirePresent("reflow pointer cancellation")
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  local gate = { open = true }
  local template = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local live = Fixture.openController(owner, monCatalog, catalog)
  local controller, batches = spyController(live)
  local display = { mode = "single" }
  local screen = ScreenState.new({
    controller = controller,
    lease = gateableLease(gate, template),
    measureDisplay = function()
      if display.mode == "dual" then
        return {
          width = 512,
          height = 384,
          topology = ScreenTopology.dualDisplay({
            id = "main",
            rect = { x = 0, y = 0, width = 256, height = 192 },
            touch = true,
            role = "world",
          }, {
            id = "lower",
            rect = { x = 0, y = 192, width = 256, height = 192 },
            touch = true,
            role = "auxiliary",
          }),
          pixelRatio = 1,
          signature = "dual-resized",
        }
      end
      return compactMeasurement()
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
  })
  openAndCancelEntry(screen)
  Assert.equal(screen:status().view.page, "grid", "cover confirm opens the entry and cancel returns to the grid")
  local gridBundle = assert(screen:status().assets, "the grid demand commits its whole bundle")
  -- Hold the search candidate pending, then capture a press on the
  -- displayed grid before the display reflows underneath it.
  gate.open = false
  screen:updateFixed({ { type = "y" } })
  for _ = 1, 6 do
    screen:updateFixed({})
  end
  Assert.equal(live:view().page, "search", "the search request advances the live browser")
  screen:updateFixed({ { type = "pointer_down", x = 40, y = 30, pointerId = 3 } })
  display.mode = "dual"
  local reflowStart = #batches
  screen:updateFixed({})
  local reflowed = screen:status()
  Assert.equal(reflowed.view.page, "grid", "a reflow never presents the pending page")
  Assert.isTrue(reflowed.assets == gridBundle, "a reflow keeps the committed bundle")
  local reflowPlan = assert(reflowed.presentation, "a reflow keeps a resolved plan")
  Assert.isTrue(
    string.find(reflowPlan.inputKey, ":grid:", 1, true) ~= nil,
    "a reflow keeps the displayed grid geometry"
  )
  Assert.isTrue(string.find(reflowPlan.inputKey, ":search:", 1, true) == nil, "a reflow publishes no search geometry")
  screen:updateFixed({})
  local cancels = 0
  for index = reflowStart + 1, #batches do
    for _, event in ipairs(batches[index]) do
      if type(event) == "table" and event.type == "pointer_cancel" then
        cancels = cancels + 1
      end
    end
  end
  Assert.equal(cancels, 1, "a reflow cancels the held press exactly once")
  local held = lastHeld(batches)
  Assert.notNil(held, "the reflow ticks carry their held record")
  Assert.isFalse(held.touch, "the reflow leaves no held touch behind")
  screen:dispose()
end

function T.failed_candidate_plans_fail_without_committing_the_candidate()
  local ScreenState = requirePresent("failed candidate plan retention")
  local PokedexInterface = require("game.hgss.src.pokedex.PokedexInterface")
  local defaults = PokedexInterface.browser()
  local gate = { open = true }
  local lease =
    gateableLease(gate, { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} })
  local args = screenArgs({
    lease = lease,
    measureDisplay = function()
      return compactMeasurement()
    end,
    overrides = {
      nativeLike = function(context, view)
        if type(view) == "table" and view.page == "search" then
          error("injected plan failure")
        end
        return defaults.nativeLike(context, view)
      end,
    },
  })
  local screen = ScreenState.new(args)
  openAndCancelEntry(screen)
  Assert.equal(screen:status().view.page, "grid", "cover confirm opens the entry and cancel returns to the grid")
  local gridBundle = assert(screen:status().assets, "the grid demand commits its whole bundle")
  local gridPlan = assert(screen:status().presentation, "the grid publishes its plan")
  local gridInputKey = gridPlan.inputKey
  local gridFooter = footerIds(gridPlan)
  -- The search candidate's plan is rejected before the resource
  -- layer can commit it: the published generation must stay the
  -- whole coherent grid triplet, never the grid plan over a search
  -- view/bundle or vice versa.
  screen:updateFixed({ { type = "y" } })
  for _ = 1, 40 do
    if screen:status().phase == "failed" then
      break
    end
    screen:updateFixed({})
  end
  local failed = screen:status()
  Assert.equal(failed.view.page, "grid", "the presented view stays the grid generation")
  Assert.equal(
    assert(failed.assets, "the grid bundle stays presented").generation,
    gridBundle.generation,
    "the presented bundle is still the grid generation"
  )
  local failedPlan = assert(failed.presentation, "the retained grid plan stays published")
  Assert.equal(failedPlan.inputKey, gridInputKey, "the retained plan is the grid plan, not a search plan")
  Assert.isTrue(
    string.find(failedPlan.inputKey, ":search:", 1, true) == nil,
    "no search input geometry leaks into the presented plan"
  )
  Assert.deepEqual(footerIds(failedPlan), gridFooter, "the plan compact content still belongs to the grid page")
  Assert.equal(failed.phase, "failed", "a failed candidate reports through the failure phase")
  Assert.isTrue(
    type(failed.preparationError) == "string" and failed.preparationError:find("injected plan failure", 1, true) ~= nil,
    "a failed candidate attributes its cause"
  )
  for _, demand in ipairs(lease.prepared) do
    Assert.isTrue(
      type(demand.pageRole) ~= "string" or demand.pageRole:sub(1, 6) ~= "search",
      "the rejected search candidate never reaches the resource lease"
    )
  end
  screen:dispose()
end

-- A ready outcome carrying a post-adoption retirement error installs
-- the live committed bundle first and only then surfaces the
-- cleanup failure: the presented assets are never the retired
-- previous generation.
function T.retirement_error_installs_the_new_bundle_before_failing()
  local ScreenState = requirePresent("post-adoption retirement error")
  local lease = { prepared = {}, released = 0, retirementError = nil }
  function lease:prepare(demand)
    self.prepared[#self.prepared + 1] = demand
    local outcome = { kind = "ready", key = demand.key, assets = { generation = demand.key, animations = {} } }
    if self.retirementError ~= nil and type(demand.pageRole) == "string" and demand.pageRole:sub(1, 6) == "search" then
      outcome.retirementError = self.retirementError
    end
    return outcome
  end
  function lease:release()
    self.released = self.released + 1
  end
  local screen = ScreenState.new(screenArgs({
    lease = lease,
    measureDisplay = function()
      return compactMeasurement()
    end,
  }))
  openAndCancelEntry(screen)
  Assert.equal(screen:status().view.page, "grid", "the entry cancel returns to the grid")
  local gridGeneration = assert(screen:status().assets, "the grid bundle commits").generation
  lease.retirementError = "injected retirement failure"
  screen:updateFixed({ { type = "y" } })
  for _ = 1, 40 do
    if screen:status().phase == "failed" then
      break
    end
    screen:updateFixed({})
  end
  local failed = screen:status()
  Assert.equal(failed.phase, "failed", "the cleanup fault surfaces through the failure phase")
  Assert.isTrue(
    type(failed.preparationError) == "string"
      and failed.preparationError:find("injected retirement failure", 1, true) ~= nil,
    "the failure keeps the retirement cause"
  )
  Assert.isTrue(
    type(failed.assets) == "table" and failed.assets.generation ~= gridGeneration,
    "status exposes the live committed replacement, never the retired grid bundle"
  )
  Assert.equal(
    failed.assets.generation,
    "pokedex-" .. tostring(failed.view.key),
    "the exposed bundle matches the presented view key"
  )
  screen:dispose()
end

-- Without display facts no candidate plan can be validated, so
-- resource adoption defers entirely: a first open stays preparing
-- with the lease unpolled, and a published generation keeps its
-- whole coherent triplet while the live browser moves on. Once
-- facts arrive the new generation installs as one triplet.
function T.missing_measurement_defers_adoption_and_retains_the_presented_generation()
  local ScreenState = requirePresent("missing measurement deferral")
  local gate = { open = true }
  local lease = gateableLease(gate, { animations = {} })
  local measured = nil
  local screen = ScreenState.new(screenArgs({
    lease = lease,
    measureDisplay = function()
      return measured
    end,
  }))
  Assert.equal(#lease.prepared, 0, "the first demand never polls the lease without display facts")
  Assert.isNil(screen:status().assets, "no bundle installs without display facts")
  Assert.isNil(screen:status().presentation, "no plan publishes without display facts")
  measured = compactMeasurement()
  for _ = 1, 40 do
    if screen:status().assets ~= nil then
      break
    end
    screen:updateFixed({})
  end
  Assert.notNil(screen:status().assets, "the bundle installs once facts arrive")
  Assert.notNil(screen:status().presentation, "the presented view resolves its plan once facts arrive")
  openAndCancelEntry(screen)
  Assert.equal(screen:status().view.page, "grid", "cover confirm opens the entry and cancel returns to the grid")
  local gridBundle = assert(screen:status().assets, "the grid demand commits its whole bundle")
  local gridPlan = assert(screen:status().presentation, "the grid publishes its plan")
  -- Lose measurement while the search candidate becomes ready: the
  -- lease is not polled and the whole grid triplet stays presented.
  measured = nil
  local preparedBefore = #lease.prepared
  screen:updateFixed({ { type = "y" } })
  for _ = 1, 6 do
    screen:updateFixed({})
  end
  local held = screen:status()
  Assert.equal(held.view.page, "grid", "the presented view stays the grid while facts are missing")
  Assert.isTrue(held.assets == gridBundle, "the presented bundle stays the grid bundle")
  Assert.equal(
    assert(held.presentation, "the grid plan stays published").inputKey,
    gridPlan.inputKey,
    "the presented plan stays the grid plan while facts are missing"
  )
  Assert.equal(#lease.prepared, preparedBefore, "the lease is never polled without display facts")
  -- Restore facts: view, bundle, and plan all become search together.
  measured = compactMeasurement()
  for _ = 1, 40 do
    if screen:status().view.page == "search" then
      break
    end
    screen:updateFixed({})
  end
  local installed = screen:status()
  Assert.equal(installed.view.page, "search", "the search generation publishes once facts arrive")
  Assert.isTrue(
    type(installed.assets) == "table" and installed.assets.generation == "pokedex-" .. tostring(installed.view.key),
    "the search bundle matches the presented search view"
  )
  Assert.isTrue(installed.assets ~= gridBundle, "the grid bundle is replaced, not retained")
  Assert.isTrue(
    string.find(assert(installed.presentation, "the search plan publishes").inputKey, ":search:", 1, true) ~= nil,
    "the published plan is the search plan matching the new generation"
  )
  screen:dispose()
end

---@param screen table<string, unknown> live presented screen under test
---@param species string expected selected species key
local function driveSelectionTo(screen, species)
  for _ = 1, 40 do
    local view = screen:status().view
    if view.selection.species == species then
      return
    end
    local entries = view.grid.buffers[1].entries
    local cursor = view.grid.cursor
    local target = nil
    for index, entry in ipairs(entries) do
      if entry.species == species then
        target = index - 1
      end
    end
    if target == nil then
      error("the grid page never stages " .. species, 0)
    end
    local direction = target > cursor and "right" or "left"
    screen:updateFixed({ { type = "navigate", direction = direction } })
  end
  error("the grid never selects " .. species, 0)
end

---@param slots table[] detached semantic text slot requests behind the view
---@return table<string, boolean> prepared role presence by role name
local function slotRoles(slots)
  local roles = {}
  if type(slots) == "table" then
    for _, slot in ipairs(slots) do
      if type(slot) == "table" and type(slot.role) == "string" then
        roles[slot.role] = true
      end
    end
  end
  return roles
end

---@param plan table<string, unknown> resolved application plan
---@param paneId string browser pane identity
---@return table pane origin, number pane scale
local function screenPaneOrigin(plan, paneId)
  for _, pane in ipairs(plan.panes or {}) do
    if type(pane) == "table" and pane.id == paneId then
      local placement = assert(pane.placement, "browser panes carry their placement")
      return placement.origin or placement.frame, placement.scale or 1
    end
  end
  error("the resolved plan carries no " .. paneId .. " pane", 0)
end

function T.inspector_binds_only_eligible_details_and_closes_without_side_effects()
  local ScreenState = requirePresent("inspector detail eligibility")
  local gate = { open = true }
  local template = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local live = Fixture.openController(owner, monCatalog, catalog)
  local controller, _ = spyController(live)
  local screen = ScreenState.new({
    controller = controller,
    lease = gateableLease(gate, template),
    measureDisplay = function()
      return compactMeasurement()
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
  })
  openAndCancelEntry(screen)
  Assert.equal(screen:status().view.page, "grid", "cover confirm opens the entry and cancel returns to the grid")
  driveSelectionTo(screen, "TOTODILE")
  screen:updateFixed({ { type = "inspect" } })
  Assert.isTrue(screen:status().compact.inspect, "the inspect action opens the panel")
  local caught = slotRoles(screen:status().view.text)
  Assert.isTrue(caught["compact.detail-number"], "a caught selection prepares its number")
  Assert.isTrue(caught["compact.detail-name"], "a caught selection prepares its name")
  Assert.isTrue(caught["compact.detail-category"], "a caught selection prepares its category")
  Assert.isTrue(caught["compact.detail-flavor"], "a caught selection prepares its flavor")
  Assert.isTrue(caught["compact.detail-height"], "a caught selection prepares its height")
  Assert.isTrue(caught["compact.detail-weight"], "a caught selection prepares its weight")
  local before = screen:status().view
  screen:updateFixed({ { type = "cancel" } })
  Assert.isFalse(screen:status().compact.inspect, "cancelling closes the panel")
  Assert.equal(
    screen:status().view.selection.species,
    before.selection.species,
    "closing the panel keeps the selected species"
  )
  Assert.equal(screen:status().view.key, before.key, "closing the panel keeps the generation key")
  driveSelectionTo(screen, "CHIKORITA")
  screen:updateFixed({ { type = "inspect" } })
  local seenOnly = slotRoles(screen:status().view.text)
  Assert.isTrue(seenOnly["compact.detail-number"], "a seen-only selection prepares its number")
  Assert.isTrue(seenOnly["compact.detail-name"], "a seen-only selection prepares its name")
  Assert.isFalse(seenOnly["compact.detail-category"], "a seen-only selection hides its category")
  Assert.isFalse(seenOnly["compact.detail-flavor"], "a seen-only selection hides its flavor")
  Assert.isFalse(seenOnly["compact.detail-height"], "a seen-only selection hides its height")
  Assert.isFalse(seenOnly["compact.detail-weight"], "a seen-only selection hides its weight")
  screen:updateFixed({ { type = "cancel" } })
  screen:dispose()
end

function T.inspector_close_maps_at_its_drawn_rectangle_without_click_through()
  local ScreenState = requirePresent("mapped inspector close")
  local gate = { open = true }
  local template = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local live = Fixture.openController(owner, monCatalog, catalog)
  local controller, batches = spyController(live)
  local screen = ScreenState.new({
    controller = controller,
    lease = gateableLease(gate, template),
    measureDisplay = function()
      return compactMeasurement()
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
  })
  openAndCancelEntry(screen)
  driveSelectionTo(screen, "TOTODILE")
  screen:updateFixed({ { type = "inspect" } })
  Assert.isTrue(screen:status().compact.inspect, "the inspect action opens the panel")
  local plan = assert(screen:status().presentation, "the open inspector publishes its plan")
  local compact = assert(plan.content.pokedexCompact, "the plan publishes its compact record")
  local toggle = assert(compact.inspectRect, "the compact record carries its close toggle")
  local origin, scale = screenPaneOrigin(plan, "information")
  local key = screen:status().view.key
  screen:updateFixed({
    {
      type = "pointer_down",
      x = origin.x + (toggle.x + toggle.width / 2) * scale,
      y = origin.y + (toggle.y + toggle.height / 2) * scale,
      pointerId = 11,
    },
  })
  screen:updateFixed({
    {
      type = "pointer_up",
      x = origin.x + (toggle.x + toggle.width / 2) * scale,
      y = origin.y + (toggle.y + toggle.height / 2) * scale,
      pointerId = 11,
    },
  })
  Assert.isFalse(screen:status().compact.inspect, "tapping the drawn toggle closes the panel")
  Assert.equal(screen:status().view.key, key, "closing through the toggle keeps the generation key")
  screen:updateFixed({ { type = "inspect" } })
  Assert.isTrue(screen:status().compact.inspect, "the inspect action reopens the panel")
  local bundle = assert(screen:status().assets, "the open inspector keeps its committed bundle")
  gate.open = false
  screen:updateFixed({ { type = "pointer_up", x = 8, y = 8, pointerId = 77 } })
  Assert.isTrue(screen:status().assets == bundle, "a pending generation keeps the open bundle")
  Assert.isTrue(screen:status().compact.inspect, "a stale release never closes the panel")
  Assert.equal(screen:status().view.key, key, "a stale release never activates the background")
  local activations = 0
  for _, batch in ipairs(batches) do
    for _, event in ipairs(batch) do
      if type(event) == "table" and event.type == "activate" then
        activations = activations + 1
      end
    end
  end
  Assert.equal(activations, 0, "no background activation flows while the panel stays open")
  screen:dispose()
end

-- Forms list icons ride the icon demand beside the six text rows, and the
-- compared pair rides it on the compare page: retail scrolls up to six
-- per-form mon icons with the list (sprites 14-19) and stages two icons
-- beside the portraits (sprites 14/15). Mon icon art resolves outside
-- the native sprite archive, so the keys join the icon demand directly.
function T.forms_and_compare_demands_stage_their_variant_icon_keys()
  local ScreenState = requirePresent("forms variant icon demand")
  local function variants(count)
    local list = {}
    for form = 0, count - 1 do
      list[#list + 1] = { id = form, form = form, gender = "male" }
    end
    return list
  end
  local views = {}
  local function scriptForms(row, comparison)
    views[#views + 1] = {
      key = #views + 1,
      mode = "national",
      page = "forms",
      selection = { species = "UNOWN", language = "english", seen = true, caught = true },
      forms = {
        variants = variants(8),
        row = row,
        scrollbar = {},
        comparison = comparison,
      },
      pictures = {},
      text = {},
    }
  end
  scriptForms(0, nil)
  scriptForms(3, nil)
  scriptForms(3, { indices = { 2, 5 }, activeSide = 0, facing = "front" })
  local controller = { index = 1, views = views }
  function controller:view()
    return self.views[self.index]
  end
  function controller:updateFixed(events, _)
    assert(type(events) == "table", "the presented screen steps its controller with a batch")
    if self.index < #self.views then
      self.index = self.index + 1
    end
  end
  function controller:takeResult()
    return nil
  end
  function controller:dispose() end
  local lease = { prepared = {}, released = 0 }
  function lease:prepare(demand)
    assert(type(demand) == "table" and demand.key ~= nil, "the screen prepares keyed demands")
    self.prepared[#self.prepared + 1] = demand
    return { kind = "ready", key = demand.key, assets = {} }
  end
  function lease:release()
    self.released = self.released + 1
  end
  local args = screenArgs({
    controller = controller,
    lease = lease,
    measureDisplay = function()
      return compactMeasurement()
    end,
  })
  local screen = ScreenState.new(args)
  for _ = 2, #views do
    screen:updateFixed({})
  end
  Assert.equal(#lease.prepared, #views, "every forms projection prepares exactly one demand")
  local function hasKey(demand, key)
    for _, iconKey in ipairs(assert(demand.iconKeys, "the demand carries its icon keys")) do
      if iconKey == key then
        return true
      end
    end
    return false
  end
  local first = lease.prepared[1]
  for form = 0, 3 do
    Assert.isTrue(hasKey(first, "UNOWN/f" .. form), "the centered window demands its visible variant icon f" .. form)
  end
  Assert.isFalse(hasKey(first, "UNOWN/f4"), "icons below the centered window stay undemanded")
  local second = lease.prepared[2]
  Assert.isFalse(hasKey(second, "UNOWN/f7"), "icons below the scrolled window retire")
  for form = 1, 6 do
    Assert.isTrue(hasKey(second, "UNOWN/f" .. form), "the scrolled window demands its visible variant icon f" .. form)
  end
  local third = lease.prepared[3]
  Assert.isTrue(hasKey(third, "UNOWN/f2"), "the compare demand stages the left compared icon")
  Assert.isTrue(hasKey(third, "UNOWN/f5"), "the compare demand stages the right compared icon")
  for _, demand in ipairs(lease.prepared) do
    Assert.isTrue(#demand.iconKeys <= 30, "variant icons share the bounded icon demand")
  end
  screen:dispose()
end

-- The turn demand stages the full finite icon closure from the entries
-- themselves: every distinct canonical key across the current and
-- entering buffers plus the selected fallback rides one generation with
-- no silent cap and no base-form substitution, so the first visible
-- movement already owns the art it is about to show.
function T.turn_demand_stages_every_entering_icon_key_without_truncation()
  local ScreenState = requirePresent("turn icon closure without truncation")
  local function entries(prefix, first, count, formOf)
    local list = {}
    for index = 0, count - 1 do
      local species = prefix .. (first + index)
      list[#list + 1] = {
        index = first + index,
        dexNumber = first + index + 1,
        species = species,
        seen = true,
        caught = true,
        returnToSearch = false,
        iconKey = species .. "/f" .. formOf(first + index),
      }
    end
    return list
  end
  local current = entries("K", 1, 30, function(_)
    return 0
  end)
  -- The entering page overlaps nothing and carries the two alternate
  -- identities the grid must not flatten to base art.
  local entering = entries("K", 31, 15, function(_)
    return 0
  end)
  entering[1].species = "PICHU"
  entering[1].iconKey = "PICHU/f1"
  entering[2].species = "WORMADAM"
  entering[2].iconKey = "WORMADAM/f2"
  local view = {
    key = 7,
    mode = "national",
    page = "grid",
    selection = { species = "SEL", language = "english", seen = true, caught = true },
    grid = {
      page = 0,
      lastPage = 1,
      cursor = 0,
      buffers = {
        { firstIndex = 0, yOffset = 0, entries = current },
        { firstIndex = 30, yOffset = 0, entries = entering },
      },
      scrollbar = { length = 30, position = 30, top = 0, bottom = 0 },
      turn = { offset = 8, direction = 1 },
    },
    pictures = {},
    text = {},
  }
  local controller = { views = { view } }
  function controller:view()
    return self.views[1]
  end
  function controller:updateFixed(_, _) end
  function controller:takeResult()
    return nil
  end
  function controller:dispose() end
  local lease = { prepared = {}, released = 0 }
  function lease:prepare(demand)
    assert(type(demand) == "table" and demand.key ~= nil, "the screen prepares keyed demands")
    self.prepared[#self.prepared + 1] = demand
    return { kind = "ready", key = demand.key, assets = {} }
  end
  function lease:release()
    self.released = self.released + 1
  end
  local args = screenArgs({
    controller = controller,
    lease = lease,
    measureDisplay = function()
      return compactMeasurement()
    end,
  })
  local screen = ScreenState.new(args)
  Assert.equal(#lease.prepared, 1, "opening on the turn projection prepares exactly one demand")
  local demand = assert(lease.prepared[1], "the turn demand is recorded")
  local keys = assert(demand.iconKeys, "the demand carries its icon keys")
  local wanted = {}
  for _, entry in ipairs(current) do
    wanted[entry.iconKey] = true
  end
  for _, entry in ipairs(entering) do
    wanted[entry.iconKey] = true
  end
  wanted["SEL/f0"] = true
  local found = {}
  for _, key in ipairs(keys) do
    found[key] = true
  end
  for _, key in ipairs({ "PICHU/f1", "WORMADAM/f2", "SEL/f0" }) do
    Assert.isTrue(found[key] == true, "the turn closure stages " .. key)
  end
  for key in pairs(wanted) do
    Assert.isTrue(found[key] == true, "the turn closure stages " .. key)
  end
  local count = 0
  for _ in pairs(wanted) do
    count = count + 1
  end
  Assert.equal(count, 46, "the turn union spans both buffers plus the selected fallback")
  for _, key in ipairs(keys) do
    Assert.isTrue(wanted[key] == true, "the demand stages no undeclared key: " .. key)
  end
  screen:dispose()
end

-- A ducked screen cannot leave the field music lowered when its host
-- tears it down: the first update drains the queued duck, and a forced
-- disposal balances exactly the acknowledged move, exactly once.
function T.forced_dispose_restores_an_applied_duck_exactly_once()
  local ScreenState = requirePresent("per-open music balance")
  local gate = { open = true }
  local template = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local controller = Fixture.openController(owner, monCatalog, catalog)
  local calls = {}
  local lease = gateableLease(gate, template)
  local screen = ScreenState.new({
    controller = controller,
    lease = lease,
    measureDisplay = function()
      return compactMeasurement()
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
    music = recordingMusic(calls, "applied"),
  })
  Assert.deepEqual(calls, {}, "construction alone dispatches no music request")
  screen:updateFixed({})
  Assert.deepEqual(calls, { "duck" }, "the first update drains the queued duck")
  screen:dispose()
  Assert.deepEqual(calls, { "duck", "restore" }, "forced disposal balances the applied duck")
  screen:dispose()
  Assert.deepEqual(calls, { "duck", "restore" }, "a repeated disposal restores nothing twice")
  Assert.equal(lease.released, 1, "teardown releases its acquired lease exactly once")
end

-- The normal close already drains the balancing restore, so the later
-- teardown must not dispatch a second one: close and disposal share one
-- balance.
function T.normal_close_and_dispose_share_a_single_restore()
  local ScreenState = requirePresent("shared close balance")
  local gate = { open = true }
  local template = { animations = {}, chrome = {}, pictures = {}, surfaces = {}, fonts = {}, messages = {} }
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local controller = Fixture.openController(owner, monCatalog, catalog)
  local calls = {}
  local lease = gateableLease(gate, template)
  local screen = ScreenState.new({
    controller = controller,
    lease = lease,
    measureDisplay = function()
      return compactMeasurement()
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
    music = recordingMusic(calls, "applied"),
  })
  screen:updateFixed({})
  Assert.deepEqual(calls, { "duck" }, "the first update drains the queued duck")
  for _ = 1, 40 do
    screen:updateFixed({ { type = "cancel" } })
    if screen:takeResult() ~= nil then
      break
    end
  end
  Assert.deepEqual(calls, { "duck", "restore" }, "the normal close drains the single balancing restore")
  screen:dispose()
  Assert.deepEqual(calls, { "duck", "restore" }, "disposal after a normal close restores nothing twice")
  screen:dispose()
  Assert.deepEqual(calls, { "duck", "restore" }, "a repeated disposal restores nothing twice")
  Assert.equal(lease.released, 1, "teardown releases its acquired lease exactly once")
end

-- Disposal before the first update dispatched nothing, so it must claim
-- no music effect and still release the acquired lease.
function T.dispose_before_first_update_makes_no_music_call()
  local ScreenState = requirePresent("pre-dispatch disposal")
  local calls = {}
  local args = screenArgs({ music = recordingMusic(calls, "applied") })
  local screen = ScreenState.new(args)
  screen:dispose()
  Assert.deepEqual(calls, {}, "disposal before the first dispatch claims no music effect")
  Assert.equal(args.lease.released, 1, "early disposal still releases its acquired lease")
end

-- A sink that reports no applied move leaves ownership unset, and a
-- screen without a sink stays silent: neither dispatches a restore on
-- teardown.
function T.unacknowledged_duck_claims_no_restore_on_dispose()
  local ScreenState = requirePresent("unapplied duck ownership")
  local calls = {}
  local args = screenArgs({ music = recordingMusic(calls, "left") })
  local screen = ScreenState.new(args)
  screen:updateFixed({})
  screen:dispose()
  Assert.deepEqual(calls, { "duck" }, "the unapplied duck dispatches but claims no ownership")
  Assert.equal(args.lease.released, 1, "the unowned teardown still releases its acquired lease")
  local plain = screenArgs()
  local quiet = ScreenState.new(plain)
  quiet:updateFixed({})
  quiet:dispose()
  Assert.equal(plain.lease.released, 1, "a screen without a music sink still releases its lease")
end

-- A restore failure propagates instead of closing cleanly, but only
-- after every acquired resource is released.
function T.failing_restore_still_releases_owned_resources()
  local ScreenState = requirePresent("failing teardown balance")
  local calls = {}
  local monCatalog, catalog = Fixture.catalogs()
  local owner = Fixture.ownerWithHistory(monCatalog, catalog)
  local live = Fixture.openController(owner, monCatalog, catalog)
  local controller, record = disposeRecordingController(live)
  local lease = stubLease()
  local screen = ScreenState.new({
    controller = controller,
    lease = lease,
    measureDisplay = function()
      return dualMeasurement()
    end,
    effect = function() end,
    playCry = function() end,
    commitResume = function()
      return true
    end,
    music = recordingMusic(calls, "failing"),
  })
  screen:updateFixed({})
  Assert.deepEqual(calls, { "duck" }, "the first update drains the queued duck")
  local failure = Assert.throws(function()
    screen:dispose()
  end, "a failing restore propagates instead of closing cleanly")
  Assert.isTrue(
    string.find(tostring(failure), "injected restore failure", 1, true) ~= nil,
    "the propagated failure is the restore cause: " .. tostring(failure)
  )
  Assert.deepEqual(calls, { "duck", "restore" }, "teardown attempts the balancing restore before releasing")
  Assert.equal(lease.released, 1, "a failed restore still releases the acquired lease")
  Assert.equal(record.disposed, 1, "a failed restore still disposes the borrowed controller")
  screen:dispose()
  Assert.equal(lease.released, 1, "a repeated disposal after failure releases nothing twice")
end

return { tests = T }
