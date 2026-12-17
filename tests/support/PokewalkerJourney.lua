-- Shared plumbing for the companion-mode acceptance journeys: one booted
-- field template record (story-eligible, one boxed mon), isolated save
-- stores, fake step/native boundaries, offline composition over the real
-- session, and the live Pokecenter PC route. Suites assert behavior at
-- these seams; implementation may adapt this plumbing but not the
-- scenarios' setups or expected results.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FakeCache = require("tests.support.FakeCache")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local GameSaveStore = require("libs.hgss.src.save.GameSaveStore")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local PokewalkerFixture = require("tests.support.PokewalkerFixture")
local SaveFs = require("libs.storage.src.SaveFs")

local Journey = {}

function Journey.copy(value)
  return PokewalkerFixture.copy(value)
end

local function depositPartyMonIntoBoxZeroSlotZero(mons)
  local mon = Journey.copy(assert(mons:partyMon(0), "the journey party mon exists"))
  local preparation = assert(
    mons:preparePcChanges(
      { partyRevision = mons:partyRevision(), boxRevision = mons:boxRevision() },
      { party = {}, partyAprijuice = {}, boxUpdates = { { box = 0, slot = 0, mon = mon } } }
    ),
    "the journey deposit stages"
  )
  preparation.publish()
  return mon
end
Journey.depositPartyMonIntoBoxZeroSlotZero = depositPartyMonIntoBoxZeroSlotZero

local function makeStoryEligibleRecord(record)
  local world = assert(record.world, "the captured record carries its world state")
  world.flags[FieldScriptSymbols.flagsByName.FLAG_GOT_POKEDEX] = true
  world.variables[FieldScriptSymbols.variablesByName.VAR_SCENE_ELMS_LAB] = 4
  return record
end
Journey.makeStoryEligibleRecord = makeStoryEligibleRecord

local templates = {}

function Journey.templateRecord(versionId)
  local cached = templates[versionId]
  if cached ~= nil then
    return Journey.copy(cached)
  end
  local game = AcceptanceHarness.new():boot({
    versionId = versionId,
    map = "MAP_BURNED_TOWER_1F",
    save = "fresh",
  })
  local ok, recordOrError = xpcall(function()
    game:waitForFieldEntry()
    local mons = assert(game.runtime.monService, "the field owns its mon service")
    Assert.isTrue(mons:giveMon({ species = "CHIKORITA", level = 5 }), "the template party mon is created")
    depositPartyMonIntoBoxZeroSlotZero(mons)
    local record = assert(game.runtime:captureGameSave(), "the template field captures")
    return makeStoryEligibleRecord(Journey.copy(record))
  end, debug.traceback)
  local closeOk, closeError = pcall(function()
    game:close()
  end)
  if not closeOk then
    error(closeError, 0)
  end
  if not ok then
    error(recordOrError, 0)
  end
  templates[versionId] = Journey.copy(recordOrError)
  return Journey.copy(recordOrError)
end

-- A counting store facade over the real GameSaveStore on an in-memory
-- backend: every publication the journey observes is the production one.
function Journey.isolatedStore()
  local backend = FakeCache.new()
  local real = GameSaveStore.new(SaveFs.global(backend))
  local store = { saves = 0, failSave = false, real = real, backend = backend }
  function store:reserve()
    return self.real:reserve()
  end
  function store:listMetadata()
    return self.real:listMetadata()
  end
  function store:load(saveId)
    return self.real:load(saveId)
  end
  function store:save(record)
    self.saves = self.saves + 1
    if self.failSave then
      error("injected save failure", 0)
    end
    return self.real:save(record)
  end
  function store:publishFirst(record)
    self.saves = self.saves + 1
    if self.failSave then
      error("injected save failure", 0)
    end
    return self.real:publishFirst(record)
  end
  return store
end

function Journey.seedSave(store, template, name)
  local saveId = store:reserve()
  local record = Journey.copy(template)
  record.saveId = saveId
  record.playerData.profile.name = name
  Assert.isTrue(store:publishFirst(record), "the seeded save publishes first")
  store.saves = 0
  return saveId, record
end

function Journey.contextFor(cacheFs)
  local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
  local ItemCache = require("libs.assets.src.ItemCache")
  local ItemCatalog = require("libs.items.src.ItemCatalog")
  local MonCache = require("libs.assets.src.MonCache")
  local MonCatalog = require("libs.mons.src.MonCatalog")
  local PokedexCache = require("libs.assets.src.PokedexCache")
  local monRoot = MonCache.loadCatalog(cacheFs)
  local itemCatalog = ItemCatalog.new(ItemCache.loadCatalog(cacheFs))
  local monCatalog = MonCatalog.new(monRoot, itemCatalog)
  local pokedexCatalog = PokedexCache.loadCatalog(cacheFs)
  local speciesRefs = {}
  for key in pairs(assert(monRoot.species, "the mon root carries its species")) do
    speciesRefs[key] = true
  end
  local dateProvider = function()
    return { year = 2024, month = 1, day = 1 }
  end
  return {
    versionId = type(cacheFs.versionId) == "string" and cacheFs.versionId or nil,
    language = monRoot.version.language,
    charmap = FieldFontLoader.load(cacheFs).charmap,
    monCatalog = monCatalog,
    itemCatalog = itemCatalog,
    dexRefs = {
      species = speciesRefs,
      monCatalog = monCatalog,
      pokedexCatalog = pokedexCatalog,
      nativeLanguage = monRoot.version.language,
    },
    dateProvider = dateProvider,
  }
end

function Journey.coursesFor(cacheFs)
  local PokewalkerCache = require("libs.assets.src.PokewalkerCache")
  return PokewalkerCache.loadCatalog(cacheFs).courses
end

function Journey.offlineSession(opts)
  local Session = PokewalkerFixture.sessionModule()
  return Session.openOffline({
    store = opts.store,
    saveId = opts.saveId,
    context = Journey.contextFor(opts.cacheFs),
    stepSource = opts.source,
    courses = Journey.coursesFor(opts.cacheFs),
  })
end

function Journey.fakeNative(opts)
  opts = opts or {}
  local native = {
    pending = opts.pending,
    pinSupported = opts.pinSupported == true,
    pinStatus = opts.pinStatus or "unsupported",
    launchesTaken = 0,
    pinRequests = 0,
  }
  function native:takeWalkerLaunch()
    local pending = self.pending
    self.pending = nil
    if pending ~= nil then
      self.launchesTaken = self.launchesTaken + 1
    end
    return pending
  end
  function native:canPinWalkerShortcut()
    return self.pinSupported
  end
  function native:requestPinWalkerShortcut()
    self.pinRequests = self.pinRequests + 1
    return { status = self.pinStatus }
  end
  return native
end

function Journey.countingSource(total, status)
  local source = PokewalkerFixture.fakeSource(total or 0)
  if status ~= nil then
    source.status = status
  end
  source.permissionRequests = 0
  local requestPermission = source.requestPermission
  function source:requestPermission()
    self.permissionRequests = self.permissionRequests + 1
    return requestPermission(self)
  end
  return source
end

local function moduleOrFail(path, behavior)
  local ok, module = pcall(require, path)
  Assert.isTrue(ok, behavior .. ": " .. tostring(module))
  return module
end

function Journey.compositionModule()
  return moduleOrFail(
    "game.hgss.src.pokewalker.PokewalkerComposition",
    "the standalone companion composition must exist over the shared session and visuals"
  )
end

function Journey.modeModule()
  return moduleOrFail(
    "app.src.pokewalker.PokewalkerMode",
    "the standalone companion route must exist beside the Main Menu entry"
  )
end

function Journey.assetRuntime(versionId)
  local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local runtime, release = SelectedAssetRuntimeFixture.new(cacheFs)
  return cacheFs, runtime, release
end

-- Frozen composition plumbing: PokewalkerComposition.open/new receives the
-- production offline session plus the borrowed epoch owners, exactly as a
-- MainMenuComposition-shaped App composition would hand them over.
function Journey.openScreen(opts)
  local Composition = Journey.compositionModule()
  local open = Composition.open or Composition.new
  Assert.isTrue(type(open) == "function", "the companion composition must open a screen over a session")
  -- Production compositions hand the screen a derived-assets host
  -- for icon-page demands; mirror that with the always-ready test
  -- host so opened screens prepare pages exactly as production does.
  local derivedAssets = opts.derivedAssets
  if derivedAssets == nil then
    local okPrepared, PreparedMonIcons = pcall(require, "tests.support.PreparedMonIcons")
    if okPrepared and type(PreparedMonIcons.readyDerivedAssets) == "function" then
      derivedAssets = PreparedMonIcons.readyDerivedAssets()
    end
  end
  return open({
    versionId = opts.versionId,
    cacheFs = opts.cacheFs,
    assetRuntime = opts.assetRuntime,
    derivedAssets = derivedAssets,
    session = opts.session,
    stepSource = opts.source,
    nativeWalker = opts.native,
    origin = opts.origin or "title",
    measureDisplay = opts.measureDisplay or PokewalkerFixture.measuring(256, 192),
    onResult = opts.onResult or function() end,
  })
end

function Journey.screenStatus(screen)
  Assert.isTrue(type(screen.status) == "function", "the companion screen must publish a semantic status")
  local status = screen:status()
  Assert.isTrue(type(status) == "table", "the companion screen status is a record")
  return status
end

local ALLOWED_ACTIONS = {
  depart = true,
  change_save = true,
  select_mon = true,
  select_course = true,
  confirm_depart = true,
  recall = true,
  confirm_recall = true,
  recall_last_good = true,
  records = true,
  permission = true,
  pin_shortcut = true,
  dowsing = true,
  confirm_dowsing = true,
  radar = true,
  confirm_radar = true,
  receive_gifts = true,
  confirm_receive_gifts = true,
  send_mon_back = true,
  confirm_send_back = true,
  erase_records = true,
  confirm_erase = true,
  event_log = true,
  resume_reward = true,
  accept_reward = true,
  decline_reward = true,
  confirm_abandon = true,
  more = true,
  carry = true,
  back = true,
}

function Journey.assertOnlyRealActions(status)
  for _, id in ipairs(assert(status.actions, "the screen publishes its semantic actions")) do
    Assert.isTrue(
      ALLOWED_ACTIONS[id] == true,
      "the screen offers only implemented companion actions, saw " .. tostring(id)
    )
  end
end

function Journey.tickScreen(screen, count)
  if type(screen.updateFixed) == "function" then
    for _ = 1, count or 1 do
      screen:updateFixed({})
    end
  end
end

-- Frozen semantic plumbing: one action event per activation, carrying the
-- selection payload fields directly (box/slot/courseId).
function Journey.activate(screen, actionId, payload)
  local status = Journey.screenStatus(screen)
  local function offers(candidate)
    for _, id in ipairs(candidate.actions or {}) do
      if id == actionId then
        return true
      end
    end
    return false
  end
  -- Small-host home paging: turn MORE pages (the same presses a
  -- player makes) until the named action is on the offered page.
  local turns = 0
  while not offers(status) and turns < 8 do
    local hasMore = false
    for _, id in ipairs(status.actions or {}) do
      if id == "more" then
        hasMore = true
      end
    end
    if not hasMore then
      break
    end
    if type(screen.activateAction) == "function" then
      screen:activateAction("more", {})
    else
      screen:updateFixed({ { type = "action", action = "more" } })
    end
    Journey.tickScreen(screen, 3)
    status = Journey.screenStatus(screen)
    turns = turns + 1
  end
  Assert.isTrue(offers(status), "the companion screen offers the " .. actionId .. " action before it is activated")
  payload = payload or {}
  -- Back walks the staged flow one phase per press; the journey helper
  -- presses until the screen settles home (or closes) so a cancel
  -- assertion reads the same settled state from any depth.
  local presses = actionId == "back" and 4 or 1
  for _ = 1, presses do
    if type(screen.activateAction) == "function" then
      screen:activateAction(actionId, payload)
    else
      Assert.isTrue(
        type(screen.updateFixed) == "function",
        "the companion screen must accept semantic actions through updateFixed or activateAction"
      )
      local event = { type = "action", action = actionId }
      for key, value in pairs(payload) do
        event[key] = value
      end
      screen:updateFixed({ event })
    end
    Journey.tickScreen(screen, 30)
    local settled = Journey.screenStatus(screen)
    if actionId ~= "back" or settled.phase == "home" or settled.closed == true then
      return settled
    end
  end
  return Journey.screenStatus(screen)
end

function Journey.closeScreen(screen)
  if type(screen.close) == "function" then
    screen:close()
  elseif type(screen.dispose) == "function" then
    screen:dispose()
  end
end

-- Live field plumbing -----------------------------------------------------

local POKECENTER = "MAP_CHERRYGROVE_POKECENTER_1F"
local PC_TILE_BEHAVIOR = 131

function Journey.bootPokecenter(extraFieldOptions, seedSave)
  local harness = AcceptanceHarness.new()
  local createGame = harness.gameFactory
  harness.gameFactory = function(versionId, map)
    if seedSave ~= nil then
      return Journey.copy(seedSave)
    end
    local game = createGame(versionId, map)
    game.location = { mapSymbol = POKECENTER, fieldX = 8, fieldZ = 13, facing = "north" }
    game.worldState:setFlag(FieldScriptSymbols.flagsByName.FLAG_HIDE_COMM_CLUB_CLOSED_LADIES)
    return game
  end
  local fieldOptions = {
    recordingScriptHosts = true,
    derivedAssets = FieldStatePresentationFixture.iconHost().derivedAssets,
  }
  for key, value in pairs(extraFieldOptions or {}) do
    fieldOptions[key] = value
  end
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = POKECENTER,
    save = seedSave ~= nil and "continue" or "fresh",
    fieldOptions = fieldOptions,
    seedSave = seedSave,
  })
  game:waitForFieldEntry()
  return game
end

function Journey.injectStepSource(game, source)
  game.runtime.stepSource = source
  game.runtime.stepSource = source
end

function Journey.makeLiveEligible(game)
  local mons = assert(game.runtime.monService, "the live field owns its mon service")
  Assert.isTrue(mons:giveMon({ species = "CHIKORITA", level = 5 }), "the live journey party mon is created")
  depositPartyMonIntoBoxZeroSlotZero(mons)
  game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_GOT_POKEDEX })
  game:setWorldState({
    value = 4,
    variable = FieldScriptSymbols.variablesByName.VAR_SCENE_ELMS_LAB,
  })
end

local function pressAction(game)
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
end

local function pressCancel(game)
  -- One settle tick first: a just-created menu task syncs its host on
  -- its first poll, and a cancel edge on that exact tick would land in
  -- the raw input lane before the menu lane exists.
  game:step()
  game.runtime:pressCancel()
  game:step()
  game.runtime:releaseCancel()
end
Journey.pressAction = pressAction
Journey.pressCancel = pressCancel

function Journey.pokecenterPcTile(game)
  local map = game.runtime.runtimeMap
  local origin = assert(map.coordinateOrigin, "the composed Center has a field coordinate origin")
  for localZ = 0, 31 do
    for localX = 0, 31 do
      if map.collision:containsLocal(localX, localZ) then
        local cell = map.collision:getLocal(localX, localZ)
        if cell.behavior == PC_TILE_BEHAVIOR then
          local standX, standZ = localX, localZ + 1
          local neighbor = map.collision:containsLocal(localX + 1, localZ)
              and map.collision:getLocal(localX + 1, localZ)
            or nil
          if
            map.collision:containsLocal(standX, standZ)
            and not map.collision:getLocal(standX, standZ).blocked
            and neighbor ~= nil
            and neighbor.behavior ~= PC_TILE_BEHAVIOR
            and map.collision:containsLocal(localX + 1, standZ)
            and not map.collision:getLocal(localX + 1, standZ).blocked
          then
            return {
              fieldX = origin.x + localX,
              fieldZ = origin.z + localZ,
              stand = { fieldX = origin.x + standX, fieldZ = origin.z + standZ },
            }
          end
        end
      end
    end
  end
  return nil
end

function Journey.activeMenuTask(game)
  for _, task in ipairs(game.runtime.scripts.scheduler:tasks()) do
    if task.taskType == "menu" then
      return task
    end
  end
  return nil
end

function Journey.menuItemValues(task)
  local values = {}
  for _, item in ipairs(task.state.menuDefinition.items) do
    values[#values + 1] = item.value
  end
  return values
end

function Journey.advanceUntil(game, label, predicate, ticks)
  for _ = 1, ticks or 480 do
    local snapshot = game:snapshot()
    if predicate(snapshot) then
      return snapshot
    end
    if snapshot.dialogue.modal then
      pressAction(game)
    else
      game:step()
    end
  end
  error("timed out waiting for " .. label, 2)
end

function Journey.openPcRoot(game)
  local pc = assert(Journey.pokecenterPcTile(game), "the generated Center has an accessible PC tile")
  game:moveTo(pc.stand)
  game:face("north")
  -- A just-published ordinary save leaves its confirmation dialogue
  -- closing over the field; settle it before the tile action so the
  -- press starts the PC shell instead of advancing that dialogue.
  Journey.advanceUntil(game, "the field settles before the PC tile", function(snapshot)
    return not (snapshot.dialogue and snapshot.dialogue.modal)
  end, 480)
  game:pressAction()
  Assert.equal(game:interaction().scriptId, "common.pokecenter_pc", "the PC metatile starts its canonical shell")
  Journey.advanceUntil(game, "the source PC root menu", function()
    return Journey.activeMenuTask(game) ~= nil
  end, 480)
  return assert(Journey.activeMenuTask(game))
end

function Journey.selectMenuValue(game, value)
  local task = assert(Journey.activeMenuTask(game), "the source PC menu is active")
  local targetIndex
  for index0, item in ipairs(task.state.menuDefinition.items) do
    if item.value == value then
      targetIndex = index0 - 1
      break
    end
  end
  Assert.notNil(targetIndex, "the current PC menu contains value " .. tostring(value))
  for _ = 1, #task.state.menuDefinition.items do
    local selectedIndex = task.state.selectedIndex
    if selectedIndex == targetIndex then
      break
    end
    game:step({ direction = selectedIndex < targetIndex and "south" or "north" })
    task = assert(Journey.activeMenuTask(game), "the source menu stays active while navigating")
  end
  pressAction(game)
end

function Journey.nextMenuTask(game, previous)
  Journey.advanceUntil(game, "the next PC menu", function()
    local task = Journey.activeMenuTask(game)
    return task ~= nil and task ~= previous
  end, 480)
  return assert(Journey.activeMenuTask(game))
end

function Journey.exitPcToField(game)
  local task = assert(Journey.activeMenuTask(game), "a PC menu is active before logoff")
  local logoffValue
  for _, item in ipairs(task.state.menuDefinition.items) do
    local message = item.message
    if message == "msg.hgss.0191.00066" or (type(message) == "table" and message.id == 66) then
      logoffValue = item.value
    end
  end
  if logoffValue == nil then
    error("the PC root exposes its logoff entry", 0)
  end
  Journey.selectMenuValue(game, logoffValue)
  game:advanceUntil("the PC shell releases field input", function(snapshot)
    return not snapshot.fieldLocked and not snapshot.menu.modal
  end, 480)
end

function Journey.hostStatus(game)
  local host = assert(game.runtime.pcApplicationHost, "the field owns its PC application host")
  return host:status()
end

-- Frozen live-child plumbing: semantic action events reach the child
-- through PcApplicationHost:step like every other PC child event.
-- The production PC child borrows the field presentation pool and
-- its mon icon provider through preparePresentation on the field
-- update; the harness drives the runtime fixed ticks directly, so
-- the journey pumps that same preparation seam once with an
-- equivalent borrowed pool/provider over the runtime cache view.
-- Icon pages are part of the suite's prepared requirements.
function Journey.prepareWalkerChild(game)
  local runtime = game.runtime
  local host = runtime.pcApplicationHost
  if host == nil or not host:isActive() then
    return
  end
  local child = host:activeChild()
  if child == nil or child._iconProvider ~= nil then
    return
  end
  local provider = runtime._journeyWalkerProvider
  if provider == nil then
    -- Only the provider's CPU decoded-frames path is borrowed here:
    -- the shared fake pool keeps page enrollment GPU-free so the
    -- PC acceptance still stops before rendering, exactly as the
    -- production preparation seam behaves headlessly.
    local MonIconAssetProvider = require("libs.hgss.src.presentation.MonIconAssetProvider")
    local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")
    local pool = SharedImagePoolFake.new()
    provider = MonIconAssetProvider.new(runtime.cacheFs, {
      imagePool = pool,
      derivedAssets = runtime.derivedAssets,
    })
    runtime._journeyWalkerPool = pool
    runtime._journeyWalkerProvider = provider
  end
  child:preparePresentation({ monIconProvider = provider })
end

function Journey.activateWalker(game, actionId, payload)
  Journey.prepareWalkerChild(game)
  local host = assert(game.runtime.pcApplicationHost)
  Assert.isTrue(host:isActive(), "a PC child is active before activating " .. actionId)
  local status = host:status()
  Assert.equal(status.app, "pokewalker", "the active PC child is the bound companion screen")
  local function offers(candidate)
    for _, id in ipairs(candidate.actions or {}) do
      if id == actionId then
        return true
      end
    end
    return false
  end
  -- The PC child is the small host: turn its MORE pages until the
  -- named action is offered, exactly as a player would.
  local turns = 0
  while not offers(status) and turns < 8 do
    local hasMore = false
    for _, id in ipairs(status.actions or {}) do
      if id == "more" then
        hasMore = true
      end
    end
    if not hasMore then
      break
    end
    local pageChild = host:activeChild()
    Assert.isTrue(
      pageChild ~= nil and type(pageChild.activateAction) == "function",
      "the bound companion child accepts semantic actions"
    )
    pageChild:activateAction("more", {})
    for _ = 1, 3 do
      game:step()
    end
    if not host:isActive() then
      break
    end
    status = host:status()
    turns = turns + 1
  end
  Assert.isTrue(offers(status), "the bound companion screen offers " .. actionId)
  local handle = assert(host:activeHandle())
  host:setPresentationReady(handle, true)
  payload = payload or {}
  local child = host:activeChild()
  if child ~= nil and type(child.activateAction) == "function" then
    child:activateAction(actionId, payload)
  else
    local event = { type = "action", action = actionId }
    for key, value in pairs(payload) do
      event[key] = value
    end
    host:step(handle, { event })
  end
  for _ = 1, 10 do
    if not host:isActive() then
      break
    end
    game:step()
  end
  return host:isActive() and host:status() or nil
end

function Journey.waitForWalkerChild(game)
  Journey.advanceUntil(game, "the bound companion child", function()
    local host = game.runtime.pcApplicationHost
    return host ~= nil and host:isActive() and host:status().app == "pokewalker"
  end, 480)
  local host = game.runtime.pcApplicationHost
  host:setPresentationReady(assert(host:activeHandle()), true)
  return host:status()
end

return Journey
