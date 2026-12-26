-- Bounded resource and input ownership for the pocket gear: repeated
-- viewing leaves no durable trace, a refused normal entry unwinds without
-- holding resources, repeated scripted open/close cycles leave no pending
-- state behind, and repeated polling never advances durable facts. Every
-- scenario composes the real feature bundle over real state, calendar,
-- and draw streams with synthetic catalogs; only host time, input,
-- audio output, and the save root are faked. No machine-speed threshold
-- appears anywhere: bounds are counted lifecycles, not wall-clock gates.

local Assert = require("tests.support.Assert")
local ControllableImageOwner = require("tests.support.ControllableImageOwner")
local MapHeaderWorld = require("tests.support.MapHeaderWorld")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PokegearState = require("libs.hgss.src.save.PokegearState")
local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
local PokegearCalendar = require("game.hgss.src.pokegear.PokegearCalendar")
local PokegearComposition = require("game.hgss.src.pokegear.PokegearComposition")
local RadioShellFixture = require("tests.support.PokegearRadioShellFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {
  metadata = {
    tags = { "pokegear" },
  },
  tests = {},
}

local MOM_KEY = "custom.mom"
local NEIGHBOR_KEY = "custom.neighbor"
local TRAINER_KEY = "custom.trainer-plain"
local TRIGGER_PLACE = "custom.place"

---@param path string
---@return table a compiled visual reference
local function visualRef(path)
  return { image = path, width = 32, height = 32, anchorX = 0, anchorY = 0 }
end

---@return table the synthetic compiled asset family
local function assetFamily(catalog)
  return {
    catalog = catalog,
    skins = { 0, 1, 2, 3, 4, 5 },
    shell = { foreground = visualRef("assets/generated/pokegear/shell-foreground-skin-0.g4im") },
    configure = { panel = visualRef("assets/generated/pokegear/configure-panel.g4im") },
    phone = { panel = visualRef("assets/generated/pokegear/phone-panel.g4im") },
    map = { base = visualRef("assets/generated/pokegear/map-base.g4im") },
    fly = { base = visualRef("assets/generated/pokegear/fly-base.g4im") },
    radio = { dial = visualRef("assets/generated/pokegear/radio-dial.g4im") },
    text = {},
    sequences = {},
  }
end

---@return table the synthetic compiled contact catalog
local function contactCatalog()
  return {
    contacts = {
      {
        key = MOM_KEY,
        family = "mother",
        id = 1,
        trainerClass = 201,
        trainerId = 0,
        mapId = 61,
        gift = 0,
        phoneScriptIfLocal = 1,
        greetingMsgSet = 255,
        rematchWeekday = 7,
        rematchTimeOfDay = 3,
        randomCallGroup = 0,
        sortWeight = 10,
      },
      {
        key = NEIGHBOR_KEY,
        family = "friend",
        id = 10,
        trainerClass = 2,
        trainerId = 8,
        mapId = 34,
        gift = 45,
        phoneScriptIfLocal = 29,
        greetingMsgSet = 0,
        rematchWeekday = 1,
        rematchTimeOfDay = 1,
        randomCallGroup = 1,
        sortWeight = 20,
      },
      {
        key = TRAINER_KEY,
        family = "trainer",
        id = 30,
        trainerClass = 108,
        trainerId = 259,
        mapId = 398,
        gift = 0,
        phoneScriptIfLocal = 181,
        greetingMsgSet = 255,
        rematchWeekday = 0,
        rematchTimeOfDay = 1,
        randomCallGroup = 2,
        sortWeight = 30,
      },
    },
    contactOrder = { MOM_KEY, NEIGHBOR_KEY, TRAINER_KEY },
    callTriggers = {},
    momPurchases = {},
    locations = {
      { key = TRIGGER_PLACE, mapRef = 8 },
    },
  }
end

---@return table state, catalog, streams, and calendar
local function companion()
  local catalog = contactCatalog()
  local state = PokegearState.new({ seed = 4177 }, { catalog = catalog })
  local random = PokegearRandom.new(4177)
  local calendar = PokegearCalendar.new(state)
  return { state = state, catalog = catalog, random = random, calendar = calendar }
end

---@param friends table
---@return table bundle, table runtime the composed bundle and its fake owner
local function composeGear(friends)
  local runtime = {
    session = { currentMap = { mapId = 8, mapSectionNativeId = 8 } },
    mapLoader = MapHeaderWorld.loader({ 8 }),
    eventState = {
      isFlagSet = function()
        return false
      end,
    },
    pokegearState = friends.state,
    pokegearRandom = friends.random,
    pokegearCalendar = friends.calendar,
    pokegearCatalog = friends.catalog,
    presentationDisplay = {
      width = 256,
      height = 192,
      topology = ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 256, height = 192 },
        role = "world",
        touch = false,
      }),
      pixelRatio = 1,
      signature = "pokegear-lifetime-test",
    },
    localClock = {
      nowLocal = function()
        return { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
      end,
    },
    radioMusicIs = function(_, _)
      return false
    end,
    -- The normal phone card reads its context labels through the live
    -- message provider at open; the default bank serves every entry
    -- with a distinct string so composed browse entry stays usable.
    messageProvider = {
      acquireBank = function()
        return {}
      end,
      releaseBank = function() end,
      get = function(_, bank, entry)
        return { text = "text " .. bank .. ":" .. entry }
      end,
    },
  }
  local bundle = PokegearComposition.compose(runtime, {
    state = friends.state,
    catalog = friends.catalog,
    assets = assetFamily(friends.catalog),
    clock = runtime.localClock,
    audio = nil,
    messages = {
      greeting = "test.greeting.ref",
      resolvePhoneUiMessage = function(_, entryId)
        return { text = "ui" .. tostring(entryId), tokens = { { kind = "glyph", text = "u" } } }
      end,
    },
  })
  runtime.pokegear = bundle
  return bundle, runtime
end

---@param state table
---@return table phone snapshot copy
local function phoneSnapshot(state)
  local phone = state:readPhone()
  local copy = { contactOrder = {}, triggers = {}, history = {} }
  for index, key in ipairs(phone.contactOrder) do
    copy.contactOrder[index] = key
  end
  for key, value in pairs(phone.triggers) do
    copy.triggers[key] = value
  end
  copy.history = {}
  for chunk, list in pairs(phone.history) do
    copy.history[chunk] = {}
    for index, key in ipairs(list) do
      copy.history[chunk][index] = key
    end
  end
  return copy
end

-- Repeated viewing leaves no durable trace: twenty-five open, tick, and
-- dispose cycles over a registered contact keep the revision and the full
-- phone snapshot identical, so inspection draws never become writes.
function T.tests.repeated_viewing_leaves_no_durable_trace()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(MOM_KEY)
  local revisionBefore = friends.state:revision()
  local phoneBefore = phoneSnapshot(friends.state)
  for _ = 1, 25 do
    local screen = bundle.screenFactory({ kind = "browse" })
    for _ = 1, 30 do
      screen:updateFixed({})
    end
    Assert.isNil(screen:takeResult(), "idling reports no terminal result")
    screen:dispose()
  end
  Assert.equal(friends.state:revision(), revisionBefore, "repeated viewing must commit no durable fact")
  Assert.deepEqual(phoneSnapshot(friends.state), phoneBefore, "repeated viewing must not rearrange phone facts")
  bundle:dispose()
end

-- A refused normal entry unwinds without holding resources: while the
-- scripted application holds the feature lease the factory names the
-- lease and commits nothing, and closing the scripted application
-- resumes normal entry with identical durable facts.
function T.tests.refused_normal_entry_unwinds_without_holding_resources()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(NEIGHBOR_KEY)
  local revisionBefore = friends.state:revision()
  local phoneBefore = phoneSnapshot(friends.state)
  local host = bundle.scriptHost
  local handle = host:open({
    mode = "call",
    request = { id = "lease-lifetime", contact = NEIGHBOR_KEY, direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:lifetime",
  })
  local failure = Assert.throws(function()
    bundle.screenFactory({ kind = "browse" })
  end, "the normal entry never double-steps a scripted screen")
  Assert.notNil(tostring(failure):find("lease", 1, true), "the refusal names the held lease")
  Assert.equal(friends.state:revision(), revisionBefore, "a refused entry must commit no durable fact")
  Assert.deepEqual(phoneSnapshot(friends.state), phoneBefore, "a refused entry must not rearrange phone facts")
  host:close(handle)
  local screen = bundle.screenFactory({ kind = "browse" })
  Assert.notNil(screen, "closing the scripted application resumes normal entry")
  screen:dispose()
  Assert.equal(friends.state:revision(), revisionBefore, "the resumed entry must commit no durable fact")
  bundle:dispose()
end

-- Repeated scripted open and close cycles leave no pending state behind:
-- twenty ordinary call handles open and close with the contact list,
-- triggers, and history identical before and after, and the bundle stays
-- usable for normal entry afterwards.
function T.tests.repeated_scripted_cycles_leave_no_pending_state_behind()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(NEIGHBOR_KEY)
  local revisionBefore = friends.state:revision()
  local phoneBefore = phoneSnapshot(friends.state)
  local host = bundle.scriptHost
  for index = 1, 20 do
    local handle = host:open({
      mode = "call",
      request = { id = "cycle-" .. index, contact = NEIGHBOR_KEY, direction = "outgoing", kind = "ordinary" },
      parentOwner = "script:cycle",
    })
    host:close(handle)
  end
  Assert.equal(friends.state:revision(), revisionBefore, "cancelled scripted cycles must commit no durable fact")
  Assert.deepEqual(phoneSnapshot(friends.state), phoneBefore, "cancelled scripted cycles must raise no trigger")
  local screen = bundle.screenFactory({ kind = "browse" })
  Assert.notNil(screen, "the bundle stays usable for normal entry after the cycles")
  screen:dispose()
  bundle:dispose()
end

-- Repeated incoming polling never advances durable facts: with no
-- trigger staged, fifty notification reads keep the revision stable and
-- report no ring, so status reads stay pure.
function T.tests.repeated_incoming_polling_advances_no_durable_fact()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(MOM_KEY)
  local revisionBefore = friends.state:revision()
  local incoming = bundle.incoming
  for _ = 1, 50 do
    Assert.isFalse(incoming:notification(), "an untriggered scheduler must report no ring")
  end
  Assert.equal(friends.state:revision(), revisionBefore, "polling must commit no durable fact")
  Assert.deepEqual(phoneSnapshot(friends.state).triggers, {}, "polling must stage no trigger")
  bundle:dispose()
end

-- One tracked controllable image owner around the shared controllable
-- backend: every request, poll, acquire, cancel and release is attributed
-- to its logical path so a scenario can prove closure membership, one
-- enrollment, candidate cleanup, and retained shared leases.
---@return table pool
local function trackedPool()
  local inner = ControllableImageOwner.new({ held = true })
  local events = {
    requests = {},
    acquires = {},
    cancels = {},
    releases = {},
    polls = 0,
  }
  local tokenPath = {}
  local leasePath = {}
  local pool = { inner = inner, events = events }
  function pool:request(path, sampler, priority)
    local token = inner:request(path, sampler, priority)
    tokenPath[token] = path
    events.requests[#events.requests + 1] = { path = path, token = token }
    return token
  end
  function pool:poll(token)
    events.polls = events.polls + 1
    return inner:poll(token)
  end
  function pool:acquire(token)
    local path = tokenPath[token]
    local lease = inner:acquire(token)
    tokenPath[token] = nil
    leasePath[lease] = path
    events.acquires[#events.acquires + 1] = { path = path, lease = lease }
    return lease
  end
  function pool:cancel(token)
    local path = tokenPath[token]
    tokenPath[token] = nil
    events.cancels[#events.cancels + 1] = { path = path, token = token }
    return inner:cancel(token)
  end
  function pool:release(lease)
    local path = leasePath[lease]
    local released = inner:release(lease)
    events.releases[#events.releases + 1] = { path = path, lease = lease }
    return released
  end
  function pool:stats()
    return {
      outstandingTickets = inner:outstandingTickets(),
      outstandingLeases = inner:outstandingLeases(),
    }
  end
  function pool:seedPhysical(path, sampler, handle)
    return inner:seedPhysical(path, sampler, handle)
  end
  function pool:findPhysical(path, sampler)
    return inner:findPhysical(path, sampler)
  end
  function pool:prune()
    return inner:prune()
  end
  function pool:dispose()
    assert(pool:outstandingTickets() == 0, "disposing the tracked pool leaves no pending ticket")
    assert(pool:outstandingLeases() == 0, "disposing the tracked pool leaves no held lease")
    return true
  end
  function pool:publish(token)
    return inner:publish(token)
  end
  function pool:withhold(path)
    return inner:withhold(path)
  end
  function pool:failNow(message)
    return inner:failNow(message)
  end
  function pool:clearFailure()
    return inner:clearFailure()
  end
  function pool:setHeld(held)
    inner.held = held == true
  end
  function pool:outstandingTickets()
    return inner:outstandingTickets()
  end
  function pool:outstandingLeases()
    return inner:outstandingLeases()
  end
  function pool:requestPaths(since)
    local paths = {}
    for index = since + 1, #events.requests do
      paths[#paths + 1] = events.requests[index].path
    end
    return paths
  end
  function pool:releasedPaths(since)
    local paths = {}
    for index = since + 1, #events.releases do
      paths[#paths + 1] = events.releases[index].path
    end
    return paths
  end
  function pool:cancelledPaths(since)
    local paths = {}
    for index = since + 1, #events.cancels do
      paths[#paths + 1] = events.cancels[index].path
    end
    return paths
  end
  return pool
end

---@param status table
---@return MenuSurface.Plan?
local function findSurfacePlan(status)
  local seen = {}
  local found = nil
  local function walk(value, depth)
    if found ~= nil or type(value) ~= "table" or seen[value] or depth > 12 then
      return
    end
    seen[value] = true
    if MenuSurface.isPlan(value) then
      found = value
      return
    end
    for _, child in pairs(value) do
      walk(child, depth + 1)
    end
  end
  walk(status, 0)
  return found
end

---@param value unknown
---@param needle string
---@return boolean
local function statusContains(value, needle)
  local seen = {}
  local function walk(node, depth)
    if type(node) == "string" then
      return node:find(needle, 1, true) ~= nil
    end
    if type(node) ~= "table" or seen[node] or depth > 12 then
      return false
    end
    seen[node] = true
    for key, child in pairs(node) do
      if walk(key, depth + 1) or walk(child, depth + 1) then
        return true
      end
    end
    return false
  end
  return walk(value, 0)
end

---@param status table
---@param id string
---@return table pane
local function findPane(status, id)
  local plan = assert(status.presentation, "the shell publishes its presentation plan")
  for _, pane in ipairs(assert(plan.panes, "the plan carries its panes")) do
    if pane.id == id then
      return pane
    end
  end
  error("the shell plan must carry the " .. id .. " pane", 0)
end

---@param placement table
---@param sourceX number
---@param sourceY number
---@return number x
---@return number y
local function toHost(placement, sourceX, sourceY)
  local frame = assert(placement.frame, "the pane placement carries its frame")
  local scale = assert(placement.scale, "the pane placement carries its scale")
  local origin = placement.origin or frame
  return origin.x + sourceX * scale, origin.y + sourceY * scale
end

---@param shell table
---@param slotX number
---@param slotY number
local function tapSlot(shell, slotX, slotY)
  local status = shell:status()
  local controls = assert(findPane(status, "controls").placement, "the controls pane is published")
  local hostX, hostY = toHost(controls, slotX, slotY)
  shell:updateFixed({ { type = "pointer_down", pointerId = "strip:1", x = hostX, y = hostY } })
  shell:updateFixed({ { type = "pointer_up", pointerId = "strip:1", x = hostX, y = hostY } })
end

---@param shell table
---@param pool table
---@param since integer
---@param label string
---@return table status
local function advanceUntilRequests(shell, pool, since, label)
  for _ = 1, 60 do
    local status = shell:status()
    if #pool.events.requests > since then
      return status
    end
    shell:updateFixed({})
  end
  error(label .. ": opening or switching the shell never enrolled its image demand through the shared owner", 0)
end

---@param shell table
---@param pool table
---@param label string
---@return table status
local function advanceUntilCommitted(shell, pool, label)
  for _ = 1, 90 do
    local status = shell:status()
    if pool:outstandingTickets() == 0 and pool:outstandingLeases() > 0 and findSurfacePlan(status) ~= nil then
      return status
    end
    shell:updateFixed({})
  end
  error(label .. ": the shell neither committed its prepared image leases nor published an admitted surface plan", 0)
end

---@param manifest table
---@param skin integer
---@return table<string, boolean>
local function radioClosure(manifest, skin)
  local closure = {
    [assert(manifest.shell.foreground[skin].image)] = true,
    [assert(manifest.shell.information[skin].image)] = true,
    [assert(manifest.radio.main[skin].image)] = true,
    [assert(manifest.radio.second[skin].image)] = true,
    [assert(manifest.radio.upper[skin].image)] = true,
  }
  for sequence = 1, 5 do
    local clip = manifest.radio.sprites.radio[sequence]
    assert(type(clip) == "table", "the fixture radio closure carries its sprite sequences")
    for _, frame in ipairs(clip.frames) do
      closure[frame.image] = true
    end
  end
  return closure
end

function T.tests.radio_shell_prepares_only_its_active_closure_and_commits_after_ready()
  local manifest = RadioShellFixture.validatedManifest()
  local pool = trackedPool()
  local box = RadioShellFixture.compose({
    manifest = manifest,
    pool = pool,
    facts = RadioShellFixture.displayFacts(512, 192),
    skin = 0,
    lastApp = "radio",
  })
  local shell = box.bundle.screenFactory({ kind = "browse" })
  local status = advanceUntilRequests(shell, pool, 0, "initial radio open")
  Assert.equal(status.tab, "radio", "the remembered radio card opens")
  for _ = 1, 8 do
    shell:updateFixed({})
  end
  local requested = pool:requestPaths(0)
  local expected = radioClosure(manifest, 0)
  local seen = {}
  for _, path in ipairs(requested) do
    Assert.isNil(seen[path], "the active closure enrolls each path exactly once: " .. tostring(path))
    seen[path] = true
    Assert.isTrue(expected[path] == true, "only the active radio closure enrolls, got " .. tostring(path))
  end
  for path in pairs(expected) do
    Assert.isTrue(seen[path] == true, "the active radio closure enrolls " .. tostring(path))
  end
  local expectedCount = 0
  for _ in pairs(expected) do
    expectedCount = expectedCount + 1
  end
  Assert.equal(#pool.events.requests, expectedCount, "preparation enrolls one finite active closure")
  Assert.isTrue(pool:outstandingTickets() > 0, "withheld loads keep the candidate pending")
  Assert.equal(pool:outstandingLeases(), 0, "pending candidates hold no public borrows")

  local requestsWhilePending = #pool.events.requests
  for _ = 1, 10 do
    shell:updateFixed({ { type = "confirm" } })
  end
  Assert.equal(#pool.events.requests, requestsWhilePending, "pending ticks enroll no duplicate requests")
  Assert.isFalse(shell:status().entered, "pending preparation gates entry commands")

  pool:publish()
  status = advanceUntilCommitted(shell, pool, "initial radio open")
  Assert.equal(shell:status().tab, "radio", "the committed radio generation stays active")
  Assert.isTrue(pool:outstandingLeases() >= 5, "committed radio paths hold shared borrows")
  Assert.equal(pool:outstandingTickets(), 0, "committed generation leaves no outstanding ticket")
  Assert.notNil(findSurfacePlan(status), "the committed generation publishes its admitted surface")

  shell:updateFixed({ { type = "confirm" } })
  for _ = 1, 20 do
    if shell:status().entered then
      break
    end
    shell:updateFixed({})
  end
  Assert.isTrue(shell:status().entered, "a committed generation accepts semantic input")
  for _ = 1, 8 do
    shell:updateFixed({})
  end
  shell:updateFixed({ { type = "confirm" } })
  Assert.equal(shell:status().child.station, 0, "the entered radio card tunes from input")
  shell:dispose()
  Assert.equal(pool:outstandingLeases(), 0, "closing the shell returns every borrowed image")
  Assert.equal(pool:outstandingTickets(), 0, "closing the shell leaves no pending image ticket")
  pool:dispose()
end

function T.tests.radio_shell_switch_keeps_committed_generation_until_ready_then_retires_old_only()
  local manifest = RadioShellFixture.validatedManifest()
  local pool = trackedPool()
  local box = RadioShellFixture.compose({
    manifest = manifest,
    pool = pool,
    facts = RadioShellFixture.displayFacts(512, 192),
    skin = 0,
    lastApp = "radio",
    -- A stationless saved cursor keeps the committed child still, so
    -- plan identity measures generation preservation rather than live
    -- broadcast advancement.
    radioCursor = { x = 128, y = 92 },
  })
  local shell = box.bundle.screenFactory({ kind = "browse" })
  advanceUntilRequests(shell, pool, 0, "initial radio open")
  pool:publish()
  local radioStatus = advanceUntilCommitted(shell, pool, "initial radio open")
  local radioPlan = assert(radioStatus.presentation, "the committed radio publishes a plan")
  local radioView = radioStatus.child
  local leaseCount = pool:outstandingLeases()
  Assert.isTrue(leaseCount >= 5, "radio commit borrows its active closure")

  local requestIndex = #pool.events.requests
  local releaseIndex = #pool.events.releases
  local cancelIndex = #pool.events.cancels
  pool:setHeld(true)
  tapSlot(shell, 32, 176)
  for _ = 1, 30 do
    if #pool.events.requests > requestIndex then
      break
    end
    shell:updateFixed({})
  end
  Assert.isTrue(#pool.events.requests > requestIndex, "switching to setup enrolls its candidate paths")
  local switchRequests = pool:requestPaths(requestIndex)
  local configureRequested = false
  for _, path in ipairs(switchRequests) do
    for skin = 1, 5 do
      Assert.isNil(
        path:find("-skin-" .. tostring(skin), 1, true),
        "switch candidate never enrolls another skin: " .. path
      )
    end
    Assert.isTrue(path:find("configure-", 1, true) ~= nil, "switch candidate enrolls only setup roles: " .. path)
    configureRequested = configureRequested or path:find("configure-foreground", 1, true) ~= nil
  end
  Assert.isTrue(configureRequested, "switching to setup enrolls its foreground visual")
  Assert.isTrue(pool:outstandingTickets() > 0, "the setup candidate remains pending")
  Assert.equal(#pool.events.releases, releaseIndex, "pending switch retires no committed borrow")
  Assert.equal(radioStatus.tab, "radio", "the committed tab remains radio while pending")

  local pendingStatus = shell:status()
  Assert.equal(pendingStatus.tab, "radio", "the pending switch never publishes its candidate tab")
  Assert.equal(pendingStatus.presentation, radioPlan, "the pending switch keeps the committed host plan")
  Assert.equal(pendingStatus.child.station, radioView.station, "the pending switch keeps the committed child view")
  Assert.deepEqual(pendingStatus.child.cursor, radioView.cursor, "the pending switch keeps the committed tuner cursor")
  Assert.equal(pool:outstandingLeases(), leaseCount, "the pending switch keeps every committed borrow")

  -- Superseding the candidate returns its uncommitted interest without
  -- touching the committed radio generation.
  local supersedeRequestIndex = #pool.events.requests
  tapSlot(shell, 176, 176)
  for _ = 1, 30 do
    if #pool.events.requests > supersedeRequestIndex or #pool.events.cancels > cancelIndex then
      break
    end
    shell:updateFixed({})
  end
  local cancelled = pool:cancelledPaths(cancelIndex)
  Assert.isTrue(#cancelled > 0, "superseding a pending candidate cancels its unacquired interest")
  local cancelledConfigure = false
  for _, path in ipairs(cancelled) do
    if type(path) == "string" and path:find("configure-", 1, true) ~= nil then
      cancelledConfigure = true
    end
  end
  Assert.isTrue(cancelledConfigure, "supersession cancels the setup candidate's unacquired paths")
  Assert.equal(shell:status().presentation, radioPlan, "supersession leaves the committed radio plan published")
  Assert.equal(#pool.events.releases, releaseIndex, "supersession retires no committed borrow")
  shell:dispose()
  pool:dispose()
end

function T.tests.radio_shell_switch_commits_candidate_and_retires_only_old_roles()
  local manifest = RadioShellFixture.validatedManifest()
  local pool = trackedPool()
  local box = RadioShellFixture.compose({
    manifest = manifest,
    pool = pool,
    facts = RadioShellFixture.displayFacts(512, 192),
    skin = 0,
    lastApp = "radio",
  })
  local shell = box.bundle.screenFactory({ kind = "browse" })
  advanceUntilRequests(shell, pool, 0, "initial radio open")
  pool:publish()
  local radioStatus = advanceUntilCommitted(shell, pool, "initial radio open")
  local radioPlan = assert(radioStatus.presentation, "the committed radio publishes a plan")

  local requestIndex = #pool.events.requests
  local releaseIndex = #pool.events.releases
  tapSlot(shell, 32, 176)
  local configurePaths = {}
  for _ = 1, 60 do
    shell:updateFixed({})
    local status = shell:status()
    for index = requestIndex + 1, #pool.events.requests do
      configurePaths[pool.events.requests[index].path] = true
    end
    if status.tab == "configure" and pool:outstandingTickets() == 0 and findSurfacePlan(status) ~= nil then
      break
    end
  end
  local committed = shell:status()
  Assert.equal(committed.tab, "configure", "the completed candidate switches the committed tab")
  Assert.notNil(findSurfacePlan(committed), "the setup generation publishes its admitted surface")
  Assert.isTrue(committed.presentation ~= radioPlan, "the committed host plan is replaced by the candidate generation")
  local released = pool:releasedPaths(releaseIndex)
  local releasedRadio, releasedShared = {}, {}
  for _, path in ipairs(released) do
    if type(path) == "string" then
      if path:find("radio-", 1, true) ~= nil then
        releasedRadio[path] = true
      elseif path:find("shell-", 1, true) ~= nil then
        releasedShared[path] = true
      end
    end
  end
  Assert.isTrue(next(releasedRadio) ~= nil, "committing setup retires the old radio-only roles immediately")
  Assert.isNil(releasedShared[assert(manifest.shell.foreground[0].image)], "the shared shell foreground stays borrowed")
  Assert.isNil(
    releasedShared[assert(manifest.shell.information[0].image)],
    "the shared shell information stays borrowed"
  )
  local stillHeld = pool:outstandingLeases()
  Assert.isTrue(stillHeld > 0, "the new generation retains its active borrows")

  -- Returning to radio retires the setup-only roles and reborrows radio.
  tapSlot(shell, 80, 176)
  for _ = 1, 60 do
    shell:updateFixed({})
    if shell:status().tab == "radio" and pool:outstandingTickets() == 0 then
      break
    end
  end
  Assert.equal(shell:status().tab, "radio", "returning to radio commits the radio candidate")
  local finalReleased = pool:releasedPaths(releaseIndex)
  local setupReleased, sharedReleased = false, false
  for _, path in ipairs(finalReleased) do
    if type(path) == "string" and path:find("configure-", 1, true) ~= nil then
      setupReleased = true
    elseif type(path) == "string" and path:find("shell-", 1, true) ~= nil then
      sharedReleased = true
    end
  end
  Assert.isTrue(setupReleased, "returning to radio retires the setup-only role")
  Assert.isFalse(sharedReleased, "returning to radio never releases the shared shell roles")
  shell:dispose()
  Assert.equal(pool:outstandingLeases(), 0, "disposal returns every remaining borrow")
  pool:dispose()
end

function T.tests.radio_shell_candidate_failure_preserves_committed_generation_and_discards_candidate()
  local manifest = RadioShellFixture.validatedManifest()
  local pool = trackedPool()
  local box = RadioShellFixture.compose({
    manifest = manifest,
    pool = pool,
    facts = RadioShellFixture.displayFacts(512, 192),
    skin = 0,
    lastApp = "radio",
    -- A stationless saved cursor keeps the committed child still, so
    -- plan identity measures generation preservation rather than live
    -- broadcast advancement.
    radioCursor = { x = 128, y = 92 },
  })
  local shell = box.bundle.screenFactory({ kind = "browse" })
  advanceUntilRequests(shell, pool, 0, "initial radio open")
  pool:publish()
  local radioStatus = advanceUntilCommitted(shell, pool, "initial radio open")
  local radioPlan = assert(radioStatus.presentation, "the committed radio publishes a plan")
  local radioView = radioStatus.child
  local leaseCount = pool:outstandingLeases()

  local requestIndex = #pool.events.requests
  local cancelIndex = #pool.events.cancels
  local releaseIndex = #pool.events.releases
  pool:failNow("radio candidate image could not be prepared")
  tapSlot(shell, 32, 176)
  for _ = 1, 30 do
    local ok = pcall(function()
      shell:updateFixed({})
    end)
    if not ok or #pool.events.requests > requestIndex then
      break
    end
  end
  for _ = 1, 10 do
    pcall(function()
      shell:updateFixed({})
    end)
  end
  local failed = shell:status()
  Assert.equal(failed.tab, "radio", "a failed candidate never switches the committed tab")
  Assert.equal(failed.presentation, radioPlan, "a failed candidate keeps the committed plan")
  Assert.equal(failed.child.station, radioView.station, "a failed candidate keeps the committed child view")
  Assert.deepEqual(failed.child.cursor, radioView.cursor, "a failed candidate keeps the committed tuner cursor")
  Assert.equal(pool:outstandingLeases(), leaseCount, "a failed candidate keeps the committed borrows")
  Assert.equal(#pool.events.releases, releaseIndex, "a failed candidate releases no committed borrow")
  local cancelled = pool:cancelledPaths(cancelIndex)
  Assert.isTrue(#cancelled > 0, "a failed candidate discards its unacquired interest")

  pool:clearFailure()
  tapSlot(shell, 32, 176)
  for _ = 1, 60 do
    shell:updateFixed({})
    if shell:status().tab == "configure" and pool:outstandingTickets() == 0 then
      break
    end
  end
  Assert.equal(shell:status().tab, "configure", "a later retry commits the setup generation")
  shell:dispose()
  pool:dispose()
end

function T.tests.radio_shell_close_while_pending_releases_candidate_and_reopen_prepares_fresh()
  local manifest = RadioShellFixture.validatedManifest()
  local pool = trackedPool()
  local box = RadioShellFixture.compose({
    manifest = manifest,
    pool = pool,
    facts = RadioShellFixture.displayFacts(512, 192),
    skin = 0,
    lastApp = "radio",
  })
  local shell = box.bundle.screenFactory({ kind = "browse" })
  advanceUntilRequests(shell, pool, 0, "initial radio open")
  local requestIndex = #pool.events.requests
  local cancelIndex = #pool.events.cancels
  shell:dispose()
  Assert.equal(pool:outstandingLeases(), 0, "closing while pending returns every borrow")
  Assert.equal(pool:outstandingTickets(), 0, "closing while pending drops every candidate ticket")
  Assert.isTrue(#pool:cancelledPaths(cancelIndex) > 0, "closing while pending cancels its candidate interest")
  local requestsAfterClose = #pool.events.requests
  Assert.equal(#pool.events.requests, requestIndex, "closing while pending issues no late request")

  pool:setHeld(false)
  local reopened = box.bundle.screenFactory({ kind = "browse" })
  local status = advanceUntilCommitted(reopened, pool, "reopened radio shell")
  Assert.equal(status.tab, "radio", "reopening restores the remembered radio card")
  Assert.notNil(findSurfacePlan(status), "reopening publishes a fresh admitted surface")
  Assert.isTrue(#pool.events.requests > requestsAfterClose, "reopening prepares its own active closure")
  reopened:dispose()
  Assert.equal(pool:outstandingLeases(), 0, "disposing the reopened shell returns its borrows")
  pool:dispose()
end

function T.tests.radio_shell_missing_required_visual_role_fails_preparation_with_context()
  local manifest = RadioShellFixture.validatedManifest(function(record)
    record.radio.upper[0] = nil
  end)
  local pool = trackedPool()
  pool:setHeld(false)
  local box = RadioShellFixture.compose({
    manifest = manifest,
    pool = pool,
    facts = RadioShellFixture.displayFacts(512, 192),
    skin = 0,
    lastApp = "radio",
  })
  local ok, failure = pcall(function()
    local shell = box.bundle.screenFactory({ kind = "browse" })
    for _ = 1, 30 do
      shell:updateFixed({})
    end
    shell:dispose()
  end)
  Assert.isFalse(ok, "a missing radio role fails preparation instead of drawing a fallback")
  local text = tostring(failure)
  Assert.isTrue(
    text:find("radio", 1, true) ~= nil and (text:find("upper", 1, true) ~= nil or text:find("skin-0", 1, true) ~= nil),
    "the preparation failure names the missing radio role: " .. text
  )
  pool:dispose()
end

function T.tests.radio_shell_retirement_fault_keeps_new_generation_and_surfaces_cleanup_failure()
  local manifest = RadioShellFixture.validatedManifest()
  local pool = trackedPool()
  local box = RadioShellFixture.compose({
    manifest = manifest,
    pool = pool,
    facts = RadioShellFixture.displayFacts(512, 192),
    skin = 0,
    lastApp = "radio",
  })
  local shell = box.bundle.screenFactory({ kind = "browse" })
  advanceUntilRequests(shell, pool, 0, "initial radio open")
  pool:publish()
  advanceUntilCommitted(shell, pool, "initial radio open")
  local requestIndex = #pool.events.requests
  pool:setHeld(false)

  local releaseIndex = #pool.events.releases
  local innerRelease = pool.inner.release
  local injected = "simulated retirement cleanup failure"
  local failedOnce = false
  pool.inner.release = function(self, lease)
    local released = innerRelease(self, lease)
    if not failedOnce then
      failedOnce = true
      error(injected, 0)
    end
    return released
  end
  tapSlot(shell, 32, 176)
  local surfaced = nil
  for _ = 1, 60 do
    local ok, failure = pcall(function()
      shell:updateFixed({})
    end)
    if not ok then
      surfaced = failure
      break
    end
    local status = shell:status()
    if status.tab == "configure" and pool:outstandingTickets() == 0 and findSurfacePlan(status) ~= nil then
      break
    end
  end
  pool.inner.release = innerRelease
  local committed = shell:status()
  Assert.equal(committed.tab, "configure", "a retirement fault never rolls back the committed candidate generation")
  Assert.notNil(findSurfacePlan(committed), "the committed candidate keeps its admitted surface")
  local released = pool:releasedPaths(releaseIndex)
  local releasedRadio = false
  for _, path in ipairs(released) do
    if type(path) == "string" and path:find("radio-", 1, true) ~= nil then
      releasedRadio = true
    end
  end
  Assert.isTrue(releasedRadio, "the old-only radio role retires despite the cleanup fault")
  Assert.isTrue(failedOnce, "the cleanup fault was actually injected")
  if surfaced ~= nil then
    Assert.isTrue(tostring(surfaced):find(injected, 1, true) ~= nil, "the surfaced failure retains its cleanup cause")
  else
    Assert.isTrue(
      statusContains(shell:status(), injected),
      "the cleanup fault is surfaced in the committed status rather than swallowed"
    )
  end
  shell:dispose()
  pool:dispose()
end

return T
