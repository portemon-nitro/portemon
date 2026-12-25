-- Field composition for the pocket gear: the concrete bundle wires
-- real state, catalog, clock, and audio into its screen factory, script
-- host, incoming owner, and radio reader; source opcodes execute through
-- injected services; and the save gate refuses live controllers. Every
-- journey here uses real providers with synthetic catalogs; only host
-- time, input, audio output, and the save root are faked.

local Assert = require("tests.support.Assert")
local MapHeaderWorld = require("tests.support.MapHeaderWorld")
local FieldApplicationIds = require("libs.hgss.src.field.FieldApplicationIds")
local PokegearState = require("libs.hgss.src.save.PokegearState")
local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
local PokegearCalendar = require("game.hgss.src.pokegear.PokegearCalendar")
local PokegearSources = require("romdump.src.config.PokegearSources")
local PokegearComposition = require("game.hgss.src.pokegear.PokegearComposition")
local FieldMenuCompositionCoordinator = require("game.hgss.src.field.FieldMenuCompositionCoordinator")
local FieldSaveCoordinator = require("game.hgss.src.field.FieldSaveCoordinator")
local FieldScriptComposition = require("game.hgss.src.field.FieldScriptComposition")
local Runtime = require("libs.script.src.Runtime")
local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local S = require("gen4.script")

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
    map = require("tests.support.PokegearMapFixture").manifest().map,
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
        messageBank = 664,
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
        messageBank = 675,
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
        messageBank = 700,
      },
    },
    contactOrder = { MOM_KEY, NEIGHBOR_KEY, TRAINER_KEY },
    callTriggers = {},
    -- The source rematch set of the plain trainer behind contact 30.
    rematches = { [259] = { 259, 259, 260, 261, 262, 0 } },
    momPurchases = {
      { kind = "berry", nativeItemId = 184 },
      { kind = "berry", nativeItemId = 185 },
      { kind = "berry", nativeItemId = 186 },
      { kind = "berry", nativeItemId = 187 },
      { kind = "berry", nativeItemId = 188 },
      { kind = "berry", nativeItemId = 189 },
      { kind = "berry", nativeItemId = 190 },
      { kind = "berry", nativeItemId = 191 },
      { kind = "berry", nativeItemId = 192 },
      { kind = "berry", nativeItemId = 193 },
      { kind = "berry", nativeItemId = 194 },
      { kind = "berry", nativeItemId = 195 },
      { kind = "berry", nativeItemId = 196 },
      { kind = "berry", nativeItemId = 197 },
      { kind = "berry", nativeItemId = 198 },
      { kind = "berry", nativeItemId = 199 },
      { kind = "berry", nativeItemId = 200 },
    },
    locations = PokegearSources.mapLocationRecords("heartgold"),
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
---@param latch string? the latched radio sequence behind queries
---@return table bundle, table runtime the composed bundle and its fake owner
local function composeGear(friends, latch)
  local runtime = {
    mapLoader = MapHeaderWorld.loader({ 10, 60 }),
    pokegearState = friends.state,
    pokegearRandom = friends.random,
    pokegearCalendar = friends.calendar,
    pokegearCatalog = friends.catalog,
    session = {
      currentMap = {
        mapSymbol = "MAP_NEW_BARK",
        mapId = 60,
        mapSectionNativeId = 60,
        fieldData = { transitionEnvironment = "outdoors", worldMap = { mainMatrix = true, x = 0, y = 0 } },
      },
    },
    eventState = {
      isFlagSet = function()
        return false
      end,
    },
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
      signature = "pokegear-composition-test",
    },
    localClock = {
      nowLocal = function()
        return { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
      end,
    },
    radioMusicIs = function(_, effect)
      return latch == effect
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
    itemCatalog = {
      itemKeyByNativeId = function(_, nativeId)
        return "custom.item-" .. tostring(nativeId)
      end,
      item = function(_, itemKey)
        local nativeId = tonumber(itemKey:match("custom.item%-(%d+)"))
        if itemKey == "POTION" then
          nativeId = 34
        elseif itemKey == "CHERI_BERRY" then
          nativeId = 149
        end
        return { nativeId = nativeId }
      end,
    },
  }
  local bundle = PokegearComposition.compose(runtime, {
    state = friends.state,
    catalog = friends.catalog,
    assets = assetFamily(friends.catalog),
    clock = runtime.localClock,
    -- The field audio boundary with instant effects: calls dial and settle
    -- at once.
    audio = {
      play = function() end,
      stop = function() end,
      isEffectPlaying = function()
        return false
      end,
      isEffectWaitComplete = function()
        return true
      end,
    },
    -- The composed call resolves static lines, dynamic contact
    -- entries, and greetings through these readers, so the stub
    -- formats every bank entry like the production provider.
    messages = {
      greeting = "test.greeting.ref",
      resolveLine = function(_, _, scriptId)
        return { tokens = { { kind = "glyph", text = "line" .. scriptId } } }
      end,
      resolveContactEntry = function(_, _, entry)
        return { tokens = { { kind = "glyph", text = "entry" .. entry } } }
      end,
      resolveCallGreeting = function()
        return { tokens = { { kind = "glyph", text = "composed-greeting" } } }
      end,
      resolvePhoneUiMessage = function(_, entryId)
        assert(type(entryId) == "number" and entryId % 1 == 0, "phone UI text resolves through its bank entry")
        local text = "composed-ui-271-" .. entryId
        return { text = text, tokens = { { kind = "glyph", text = text } } }
      end,
    },
  })
  runtime.pokegear = bundle
  return bundle, runtime
end

---@return table item catalog double translating native ids by prefix
local function stubItemCatalog()
  return {
    itemKeyByNativeId = function(_, nativeId)
      return "custom.item-" .. tostring(nativeId)
    end,
    item = function(_, itemKey)
      local nativeId = tonumber(itemKey:match("custom.item%-(%d+)"))
      if itemKey == "POTION" then
        nativeId = 34
      elseif itemKey == "CHERI_BERRY" then
        nativeId = 149
      end
      return { nativeId = nativeId }
    end,
  }
end

---@param bundle table
---@param friends table
---@return table services behind the new script operations
local function scriptServices(bundle, friends)
  return {
    pokegearApplications = bundle.scriptHost,
    phoneCalls = bundle.incoming,
    phoneContactIndex = assert(
      FieldScriptComposition.phoneContactIndex(friends.catalog),
      "contact index builds over the synthetic catalog"
    ),
    pokegearState = friends.state,
    phoneContacts = assert(
      FieldScriptComposition.phoneContactQueries(friends.state, friends.catalog, friends.random, stubItemCatalog()),
      "contact queries build over the synthetic owners"
    ),
    radioMusic = bundle.radioEffects,
  }
end

---@param services table
---@return table run, table variables scheduler-shaped run context behind handler execution
local function handlerRun(services)
  local variables = {}
  local run = {
    instance = { scriptId = "test.gear", mode = "foreground", instanceId = "gear-1" },
    services = services,
    semantics = RuntimeValues,
    scheduler = {
      createTask = function()
        error("unit handlers never block", 0)
      end,
    },
    tick = 7,
  }
  run.services.world = {
    getVar = function(_, id)
      return variables[id] or 0
    end,
    setVar = function(_, id, value)
      variables[id] = value
    end,
  }
  return run, variables
end

function T.tests.composition_exposes_its_closed_bundle()
  local friends = companion()
  local bundle = composeGear(friends)
  Assert.notNil(bundle.screenFactory, "the bundle carries its screen factory")
  Assert.notNil(bundle.scriptHost, "the bundle carries its script host")
  Assert.notNil(bundle.incoming, "the bundle carries its incoming owner")
  Assert.notNil(bundle.radioEffects, "the bundle carries its radio reader")
  Assert.notNil(bundle.dispose, "the bundle carries its disposal")
  Assert.isTrue(type(bundle.mapContext) == "function", "the bundle carries its read-only live map context")
end

function T.tests.screen_factory_builds_a_usable_phone_screen()
  local friends = companion()
  local bundle = composeGear(friends)
  local screen = bundle.screenFactory({ kind = "browse" })
  Assert.notNil(screen, "the factory returns a usable screen")
  local status = screen:status()
  Assert.equal(status.tab, "phone", "a fresh shell opens its remembered phone tab")
  for _ = 1, 30 do
    screen:updateFixed({})
  end
  Assert.equal(screen:status().tab, "phone", "the idle shell keeps its single owner across ticks")
  Assert.isNil(screen:takeResult(), "idling reports no terminal result")
  screen:dispose()
end

-- The composed map tab samples the live roamer owner once at open: the
-- roaming record projects, other lifecycles stay out, and sampling moves
-- nothing. Production never substitutes an empty snapshot.
function T.tests.composed_map_tab_samples_live_roamers_without_moving_them()
  local friends = companion()
  -- The region map carries New Bark's source map so the live roamer sits on a visible location.
  local regionMap = require("tests.support.PokegearRegionMapFixture").build()
  regionMap.locations[1].mapId = 60
  regionMap.locations[1].mapSymbol = "MAP_NEW_BARK"
  regionMap.locations[1].x, regionMap.locations[1].y = 21, 14
  friends.catalog.regionMap = regionMap
  friends.state:registerCard("map")
  friends.state:setPreference("lastApp", "map")
  local HgssRoamerState = require("libs.hgss.src.encounters.HgssRoamerState")
  local EncounterSave = require("libs.hgss.src.save.EncounterSave")
  local function record(key, species, location, lifecycle)
    return {
      key = key,
      stateVersion = EncounterSave.STATE_VERSION,
      mon = { species = species },
      location = location,
      lifecycle = lifecycle,
      revision = 0,
    }
  end
  local roamers = HgssRoamerState.new({
    records = {
      record("test.roamer.raikou", "RAIKOU", 60, "roaming"),
      record("test.roamer.entei", "ENTEI", 61, "caught"),
    },
    species = { RAIKOU = true, ENTEI = true },
    maps = { [60] = true, [61] = true },
  })
  local bundle, runtime = composeGear(friends)
  runtime.session = {
    currentMap = {
      mapSymbol = "MAP_NEW_BARK",
      mapId = 60,
      mapSectionNativeId = 60,
      fieldData = { transitionEnvironment = "outdoors", worldMap = { mainMatrix = true, x = 0, y = 0 } },
    },
  }
  runtime.player = { fieldX = 695, fieldZ = 397 }
  runtime.playerData = { profile = { gender = 0 } }
  runtime.roamerState = roamers
  runtime.messageProvider = {
    acquireBank = function()
      return {}
    end,
    releaseBank = function() end,
    get = function(_, bank, entry)
      return { text = "text " .. bank .. ":" .. entry }
    end,
  }
  runtime.scripts = {
    worldState = {
      isFlagSet = function()
        return false
      end,
    },
  }
  local screen = bundle.screenFactory({ kind = "browse" })
  Assert.equal(screen:status().tab, "map", "the remembered map tab opens through the factory")
  local child = (screen:status().child --[[@as table]]).view --[[@as table]]
  Assert.notNil(child, "the composed map publishes its view")
  local drawn = (child.sprites --[[@as table]]).roamers --[[@as table]]
  Assert.equal(#drawn, 1, "only the roaming record projects from live owners")
  Assert.equal((drawn[1] --[[@as table]]).frame, 1, "the roaming record is Raikou")
  Assert.equal(
    (roamers:capture().roamers --[[@as table]])["test.roamer.raikou"].location,
    60,
    "sampling moves no roamer"
  )
  screen:dispose()
end

function T.tests.screen_factory_refuses_while_the_script_lease_is_held()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(NEIGHBOR_KEY)
  local host = bundle.scriptHost
  local handle = host:open({
    mode = "call",
    request = { id = "lease-1", contact = NEIGHBOR_KEY, direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:lease",
  })
  local ok, err = pcall(bundle.screenFactory, { kind = "browse" })
  Assert.isFalse(ok, "the normal entry never double-steps a scripted screen")
  Assert.notNil(tostring(err):find("lease", 1, true), "the refusal names the held lease")
  host:close(handle)
  local screen = bundle.screenFactory({ kind = "browse" })
  Assert.notNil(screen, "closing the scripted application resumes normal entry")
  screen:dispose()
end

function T.tests.disposal_releases_exactly_once_and_keeps_durable_facts()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(MOM_KEY)
  friends.state:setTrigger("gear.trigger.5", true)
  bundle:dispose()
  bundle:dispose()
  Assert.deepEqual(friends.state:readPhone().contactOrder, { MOM_KEY }, "disposal preserves committed contacts")
  Assert.deepEqual(
    friends.state:readPhone().triggers,
    { ["gear.trigger.5"] = true },
    "disposal preserves pending triggers"
  )
end

function T.tests.incoming_owner_enters_through_the_real_host()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(NEIGHBOR_KEY)
  Assert.isFalse(bundle.incoming:notification(), "no call rings before its trigger")
  friends.state:setTrigger("gear.trigger.5", true)
  Assert.isFalse(bundle.incoming:notification(), "unknown trigger slots ring nothing")
  friends.state:setTrigger("gear.trigger.5", false)
  Assert.deepEqual(friends.state:readPhone().triggers, {}, "clearing leaves no residue")
end

function T.tests.disposal_factory_after_teardown_fails()
  local friends = companion()
  local bundle = composeGear(friends)
  bundle:dispose()
  local ok, err = pcall(bundle.screenFactory, { kind = "browse" })
  Assert.isFalse(ok, "a disposed composition opens nothing")
  Assert.notNil(tostring(err):find("disposed", 1, true), "the refusal names its teardown")
end

function T.tests.menu_catalogue_registers_the_gear_destination()
  local friends = companion()
  local bundle = composeGear(friends)
  local coordinator = FieldMenuCompositionCoordinator.new({ pokegear = bundle })
  local found = false
  for _, descriptor in ipairs(coordinator:applicationDescriptors()) do
    if descriptor.id == FieldApplicationIds.POKEGEAR then
      found = true
      Assert.isTrue(type(descriptor.factory) == "function", "the gear destination carries a factory")
      local screen = descriptor.factory()
      Assert.notNil(screen, "the registered factory returns a usable screen")
      screen:dispose()
    end
  end
  Assert.isTrue(found, "the field catalogue registers the gear destination")
end

function T.tests.card_registration_follows_source_bit_semantics()
  local friends = companion()
  local bundle = composeGear(friends)
  local run = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_register_card", card = "map" }, run),
    Runtime.OUTCOME_CONTINUE,
    "map registration commits same-tick"
  )
  Assert.isTrue(friends.state:capture().registeredCards.map == true, "the map bit sets")
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_register_card", card = "radio" }, run),
    Runtime.OUTCOME_CONTINUE,
    "radio registration commits same-tick"
  )
  Assert.isTrue(friends.state:capture().registeredCards.radio == true, "the radio bit sets")
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_register_card", card = "phone" }, run),
    Runtime.OUTCOME_CONTINUE,
    "re-registering the base card commits same-tick"
  )
  Assert.deepEqual(friends.state:capture().registeredCards, { phone = true }, "the base card clears both optional bits")
end

function T.tests.map_unlock_level_commits_and_ignores_source_invalid_tiers()
  local friends = companion()
  local bundle = composeGear(friends)
  local run = handlerRun(scriptServices(bundle, friends))
  Assert.equal(friends.state:readPreferences().mapUnlockLevel, 0, "the unlock tier starts at the source default")
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_set_map_unlock_level", level = 2 }, run),
    Runtime.OUTCOME_CONTINUE,
    "a valid tier commits same-tick"
  )
  Assert.equal(friends.state:readPreferences().mapUnlockLevel, 2, "the Kanto tier persists")
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_set_map_unlock_level", level = 5 }, run),
    Runtime.OUTCOME_CONTINUE,
    "the source setter ignores tiers at or above three"
  )
  Assert.equal(friends.state:readPreferences().mapUnlockLevel, 2, "an ignored tier never reaches the saved state")
end

function T.tests.repeated_registration_never_duplicates_or_resorts()
  local friends = companion()
  local bundle = composeGear(friends)
  local run = handlerRun(scriptServices(bundle, friends))
  local update = { op = "pokegear_update", kind = "register_contact", contact = 1 }
  Assert.equal(Runtime.executeNode(update, run), Runtime.OUTCOME_CONTINUE, "first registration commits")
  Assert.equal(Runtime.executeNode(update, run), Runtime.OUTCOME_CONTINUE, "repeats stay silent successes")
  Assert.deepEqual(friends.state:readPhone().contactOrder, { MOM_KEY }, "repeats never duplicate")
  local run2, vars2 = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({
      op = "pokegear_query",
      kind = "contact_registered",
      contact = 1,
      result = { value = "var", id = "seen" },
    }, run2),
    Runtime.OUTCOME_CONTINUE,
    "queries resolve same-tick"
  )
  Assert.equal(vars2.seen, 1, "the registered contact reads back registered")
end

function T.tests.unknown_contacts_and_selectors_fail_loudly()
  local friends = companion()
  local bundle = composeGear(friends)
  local run = handlerRun(scriptServices(bundle, friends))
  local okContact, errContact =
    pcall(Runtime.executeNode, { op = "pokegear_update", kind = "register_contact", contact = 999 }, run)
  Assert.isFalse(okContact, "unknown contact numbers never register")
  Assert.notNil(tostring(errContact):find("999", 1, true), "the failure names its number")
  local okScripted, errScripted = pcall(Runtime.executeNode, {
    op = "phone_set_call",
    contact = NEIGHBOR_KEY,
    scriptedCall = 256,
    callScriptID = 0,
  }, run)
  Assert.isFalse(okScripted, "out-of-width scripted markers never stage")
  Assert.equal(errScripted.code, "SCRIPT_INVALID_REFERENCE", "the failure carries its vocabulary")
  local okScript, errScript = pcall(Runtime.executeNode, {
    op = "phone_set_call",
    contact = NEIGHBOR_KEY,
    scriptedCall = 2,
    callScriptID = 70000,
  }, run)
  Assert.isFalse(okScript, "out-of-width script identities never stage")
  Assert.equal(errScript.code, "SCRIPT_INVALID_REFERENCE", "the failure carries its vocabulary")
  local okTrigger, errTrigger =
    pcall(Runtime.executeNode, { op = "pokegear_set_trigger", trigger = 300, active = true }, run)
  Assert.isFalse(okTrigger, "out-of-range slots never switch")
  Assert.notNil(tostring(errTrigger):find("300", 1, true), "the failure names its slot")
end

function T.tests.setup_and_run_keep_their_native_sequencing()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(NEIGHBOR_KEY)
  local services = scriptServices(bundle, friends)
  local staged = {}
  local run = handlerRun(services)
  run.scheduler = {
    createTask = function(_, taskType, spec)
      staged[#staged + 1] = { type = taskType, spec = spec }
      return "task-staged"
    end,
  }
  Assert.equal(
    Runtime.executeNode({ op = "phone_set_call", contact = 10, scriptedCall = 2, callScriptID = 0 }, run),
    Runtime.OUTCOME_CONTINUE,
    "numeric setup stages without blocking"
  )
  Assert.equal(Runtime.executeNode({ op = "phone_run_call" }, run), Runtime.OUTCOME_BLOCK, "run consumes and blocks")
  Assert.equal(#staged, 1, "run blocks on exactly one application task")
  Assert.equal(staged[1].type, "pokegear_application", "the task is the companion application")
  Assert.equal(staged[1].spec.kind, "call", "the staged call opens its child")
  Assert.equal(staged[1].spec.request.contact, NEIGHBOR_KEY, "numbers translate at the boundary")
  Assert.equal(staged[1].spec.request.direction, "incoming", "a scripted setup always stages incoming")
  Assert.equal(staged[1].spec.request.isScriptedCall, 2, "the source scripted marker rides the request")
  Assert.equal(staged[1].spec.request.callScriptID, 0, "the source script identity rides the request")
  local lonelyRun = handlerRun(services)
  local ok, err = pcall(Runtime.executeNode, { op = "phone_run_call" }, lonelyRun)
  Assert.isFalse(ok, "running without a staged request faults")
  Assert.notNil(
    tostring(err):find("staged", 1, true) or tostring(err):find("phone_run_call", 1, true),
    "the failure names its operation"
  )
end

function T.tests.staged_calls_complete_through_the_real_task_and_host()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(NEIGHBOR_KEY)
  local host = bundle.scriptHost
  local PokegearApplicationTask = require("libs.hgss.src.script.tasks.PokegearApplicationTask")
  local taskCtx = { services = { pokegearApplications = host }, input = { uiEvents = {} } }
  local taskState = PokegearApplicationTask.create({
    kind = "call",
    request = { id = "task-1", contact = NEIGHBOR_KEY, direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:task",
  }, taskCtx)
  taskCtx.input = { uiEvents = { { type = "advance" } } }
  local done = false
  for _ = 1, 60 do
    local polled = PokegearApplicationTask.poll(taskState, taskCtx)
    if polled.complete then
      done = true
      break
    end
  end
  Assert.isTrue(done, "the staged call completes through its task and host")
  Assert.isFalse(host:isActive(), "completion releases the feature lease")
  Assert.isTrue(host:isStableForSave(), "completion resumes save capture")
end

function T.tests.trigger_switches_roundtrip_through_save_state()
  local friends = companion()
  local bundle = composeGear(friends)
  local run = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_set_trigger", trigger = 5, active = true }, run),
    Runtime.OUTCOME_CONTINUE,
    "setting commits same-tick"
  )
  Assert.deepEqual(friends.state:readPhone().triggers, { ["gear.trigger.5"] = true }, "numbers fold to the canon")
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_set_trigger", trigger = "gear.trigger.5", active = false }, run),
    Runtime.OUTCOME_CONTINUE,
    "clearing commits same-tick"
  )
  Assert.deepEqual(friends.state:readPhone().triggers, {}, "clearing leaves no residue")
end

-- Opcode 148 always sets its flag: the lowered ringSoon only hurries the
-- transient line, mirroring ScrCmd_SetPhoneCallTrigger (scr_seq_0003 sets
-- the Elm pokerus call with a zero hurry). A set without hurry stages the
-- durable flag alone; a hurried set hurries exactly once.
function T.tests.trigger_hurry_rides_beside_the_durable_set()
  local friends = companion()
  local bundle = composeGear(friends)
  local hurried = {}
  local services = scriptServices(bundle, friends)
  services.phoneTriggerSoon = function(triggerKey)
    hurried[#hurried + 1] = triggerKey
  end
  local run = handlerRun(services)
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_set_trigger", trigger = 1, active = true, ringSoon = false }, run),
    Runtime.OUTCOME_CONTINUE,
    "a set without hurry commits same-tick"
  )
  Assert.deepEqual(friends.state:readPhone().triggers, { ["gear.trigger.1"] = true }, "the flag stages")
  Assert.deepEqual(hurried, {}, "an unhurried set never touches the phone line")
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_set_trigger", trigger = 5, active = true, ringSoon = true }, run),
    Runtime.OUTCOME_CONTINUE,
    "a hurried set commits same-tick"
  )
  Assert.isTrue(friends.state:readPhone().triggers["gear.trigger.5"] == true, "the hurried flag stages")
  Assert.deepEqual(hurried, { "gear.trigger.5" }, "a hurried set hurries its own trigger once")
  local bareRun = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_set_trigger", trigger = 1, active = true }, bareRun),
    Runtime.OUTCOME_CONTINUE,
    "a set without a hurry field commits same-tick"
  )
end

function T.tests.phonebook_resolution_uses_the_source_none_sentinel()
  local friends = companion()
  local bundle = composeGear(friends)
  local run2, vars2 = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({
      op = "phone_resolve_contact",
      trainer = 8,
      result = { value = "var", id = "entry" },
    }, run2),
    Runtime.OUTCOME_CONTINUE,
    "trainer numbers resolve same-tick"
  )
  Assert.equal(vars2.entry, 10, "trainer 8 answers phonebook entry 10")
  local run3, vars3 = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({
      op = "phone_resolve_contact",
      trainer = 4242,
      result = { value = "var", id = "entry" },
    }, run3),
    Runtime.OUTCOME_CONTINUE,
    "unknown trainers answer same-tick"
  )
  Assert.equal(vars3.entry, 255, "unknown trainers answer the none sentinel")
end

function T.tests.contact_messages_read_the_callers_bank_and_kind()
  local friends = companion()
  local bundle = composeGear(friends)
  local run, vars = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({
      op = "phone_contact_message",
      contact = 10,
      kind = 4,
      bank = { value = "var", id = "bank" },
      entry = { value = "var", id = "entry" },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "contact message lookups resolve same-tick"
  )
  Assert.equal(vars.bank, 675, "the loaded caller answers its own message bank")
  Assert.equal(vars.entry, 5, "the source message kind selects its bank entry")
end

function T.tests.contact_gifts_read_the_loaded_entry_destructively()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(NEIGHBOR_KEY)
  friends.state:registerContact(TRAINER_KEY)
  friends.state:setContactReward(TRAINER_KEY, { item = "POTION", quantity = 1 })
  local run, vars = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({
      op = "phone_contact_gift",
      contact = 10,
      kind = "berry",
      result = { value = "var", id = "berry" },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "berry queries resolve same-tick"
  )
  Assert.equal(vars.berry, 45, "a contact without the source sentinel answers its fixed gift")
  Assert.equal(
    Runtime.executeNode({
      op = "phone_contact_gift",
      contact = 30,
      kind = "item",
      result = { value = "var", id = "gift" },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "pending gifts resolve same-tick"
  )
  Assert.equal(vars.gift, 34, "the pending gift reports its native item identity")
  Assert.isNil(
    friends.state:readPhone().contacts[TRAINER_KEY].reward,
    "the pending read clears the caller gift in the same operation"
  )
  Assert.equal(
    Runtime.executeNode({
      op = "phone_contact_gift",
      contact = 30,
      kind = "item",
      result = { value = "var", id = "again" },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "a cleared gift answers same-tick"
  )
  Assert.equal(vars.again, 0, "a collected contact gift never answers twice")
  Assert.equal(
    Runtime.executeNode({
      op = "phone_contact_gift",
      contact = 1,
      kind = "item",
      result = { value = "var", id = "unregistered" },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "unregistered callers answer same-tick"
  )
  Assert.equal(vars.unregistered, 0, "an unregistered caller holds no pending gift")
end

function T.tests.mom_gift_check_answers_whether_a_parent_gift_waits()
  local friends = companion()
  local bundle = composeGear(friends)
  local run, vars = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({ op = "mom_gift_check", result = { value = "var", id = "waiting" } }, run),
    Runtime.OUTCOME_CONTINUE,
    "mom gift checks resolve same-tick"
  )
  Assert.equal(vars.waiting, 0, "an empty gift queue answers zero")
  friends.state:setMom({ balance = 950, purchases = {}, gifts = { { item = "POTION", quantity = 1 } } })
  Assert.equal(
    Runtime.executeNode({ op = "mom_gift_check", result = { value = "var", id = "ready" } }, run),
    Runtime.OUTCOME_CONTINUE,
    "mom gift rechecks resolve same-tick"
  )
  Assert.equal(vars.ready, 1, "a waiting parent gift answers one, never its item identity")
end

function T.tests.contact_berry_sentinel_draws_once()
  local friends = companion()
  friends.catalog.contacts[2].gift = 149
  local bundle = composeGear(friends)
  local run, vars = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({
      op = "phone_contact_gift",
      contact = 10,
      kind = "berry",
      result = { value = "var", id = "berry" },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "sentinel berry queries resolve same-tick"
  )
  local expected = PokegearRandom.new(4177):lc("contact-gift-berry") % 10
  Assert.equal(vars.berry, 149 + expected, "the source sentinel consumes exactly one linear draw")
end

function T.tests.fixed_contact_gifts_never_draw()
  local friends = companion()
  local bundle = composeGear(friends)
  local run, vars = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({
      op = "phone_contact_gift",
      contact = 10,
      kind = "berry",
      result = { value = "var", id = "berry" },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "fixed gift queries resolve same-tick"
  )
  Assert.equal(vars.berry, 45, "the fixed gift answers its own native item")
  Assert.equal(
    friends.random:lc("probe"),
    PokegearRandom.new(4177):lc("probe"),
    "a fixed gift leaves the companion stream untouched"
  )
end

function T.tests.radio_queries_compare_the_audio_latch()
  local friends = companion()
  local bundle = composeGear(friends, "pokeflute")
  local run, vars = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({
      op = "radio_music_query",
      effect = "pokeflute",
      result = { value = "var", id = "flute" },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "latch queries resolve same-tick"
  )
  Assert.equal(vars.flute, 1, "the latched effect compares true")
  local run2, vars2 = handlerRun(scriptServices(bundle, friends))
  Assert.equal(
    Runtime.executeNode({
      op = "radio_music_query",
      effect = "march",
      result = { value = "var", id = "march" },
    }, run2),
    Runtime.OUTCOME_CONTINUE,
    "other effects resolve same-tick"
  )
  Assert.equal(vars2.march, 0, "unlatched effects compare false")
end

function T.tests.password_splitting_covers_its_boundaries()
  local friends = companion()
  local bundle = composeGear(friends)
  local cases = {
    { password = 0, first = 40, correct = 0 },
    { password = 1, first = 40, correct = 1 },
    { password = 2, first = 40, correct = 2 },
    { password = 3, first = 43, correct = 0 },
    { password = 28, first = 67, correct = 1 },
    { password = 29, first = 67, correct = 2 },
  }
  for _, example in ipairs(cases) do
    local run, vars = handlerRun(scriptServices(bundle, friends))
    vars.passwordVar = example.password
    Assert.equal(
      Runtime.executeNode({
        op = "buena_password",
        password = { value = "var", id = "passwordVar" },
        firstWord = { value = "var", id = "first" },
        correct = { value = "var", id = "answer" },
      }, run),
      Runtime.OUTCOME_CONTINUE,
      "password " .. example.password .. " splits same-tick"
    )
    Assert.equal(vars.first, example.first, "password " .. example.password .. " opens its triple")
    Assert.equal(vars.answer, example.correct, "password " .. example.password .. " names its winner")
    Assert.isTrue(vars.first + vars.answer == 40 + (example.password % 30), "the winner stays the announced entry")
  end
end

function T.tests.new_builders_validate_and_reject_their_shapes()
  Assert.isTrue(
    S.validate(S.script({
      api = 1,
      id = "test.gear_shapes",
      steps = {
        S.pokegearRegisterCard({ card = "map" }),
        S.pokegearSetTrigger({ trigger = 5, active = true }),
        S.phoneResolveContact({ trainer = S.var("t"), result = S.var("r") }),
        S.phoneContactMessage({ contact = "custom.mom", kind = 2, bank = S.var("b"), entry = S.var("e") }),
        S.phoneContactGift({ contact = "custom.mom", kind = "berry", result = S.var("r") }),
        S.radioMusicQuery({ effect = "pokeflute", result = S.var("r") }),
        S.momGiftCheck({ result = S.var("r") }),
        S.buenaPassword({ firstWord = S.var("f"), correct = S.var("c") }),
        S.stop(),
      },
    })),
    "the new operations validate"
  )
  Assert.isNil(
    S.validate(S.script({
      api = 1,
      id = "test.gear_bad_card",
      steps = { S.pokegearRegisterCard({ card = "signal" }), S.stop() },
    })),
    "open card vocabularies never validate"
  )
  Assert.isNil(
    S.validate(S.script({
      api = 1,
      id = "test.gear_bad_gift",
      steps = { S.phoneContactGift({ contact = "custom.mom", kind = "candy", result = S.var("r") }), S.stop() },
    })),
    "open gift kinds never validate"
  )
  Assert.isNil(
    S.validate(S.script({
      api = 1,
      id = "test.gear_bad_effect",
      steps = { S.radioMusicQuery({ effect = "static", result = S.var("r") }), S.stop() },
    })),
    "open music effects never validate"
  )
end

function T.tests.bare_fly_stays_gated_at_the_task()
  local PokegearApplicationTask = require("libs.hgss.src.script.tasks.PokegearApplicationTask")
  local friends = companion()
  local bundle = composeGear(friends)
  local taskCtx = { services = { pokegearApplications = bundle.scriptHost }, input = { uiEvents = {} } }
  local ok, err = pcall(PokegearApplicationTask.create, { kind = "fly", parentOwner = "script:fly" }, taskCtx)
  Assert.isFalse(ok, "a bare fly entry never opens a selector")
  Assert.notNil(tostring(err):find("fly", 1, true), "the refusal names its missing selection")
  local townMap = PokegearApplicationTask.create({ kind = "townMap", parentOwner = "script:map" }, taskCtx)
  Assert.equal(townMap.kind, "townMap", "the view-only map keeps its task vocabulary")
end

function T.tests.save_gate_denies_live_controllers_and_defers_to_later_gates()
  local friends = companion()
  local bundle = composeGear(friends)
  friends.state:registerContact(NEIGHBOR_KEY)
  local idleHost = {
    isActive = function()
      return false
    end,
  }
  local coordinator = FieldSaveCoordinator.new({
    pokegear = bundle,
    pcApplicationHost = idleHost,
    battleCoordinator = {
      activeBattle = function()
        return nil
      end,
      hasLaunch = function()
        return false
      end,
    },
  })
  local host = bundle.scriptHost
  local handle = host:open({
    mode = "call",
    request = { id = "save-1", contact = NEIGHBOR_KEY, direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:save",
  })
  local record, reason = coordinator:capture(false)
  Assert.isNil(record, "an active controller captures nothing")
  Assert.notNil(reason, "the denial names its busy owner")
  host:close(handle)
  local martBusy = {
    pokegear = bundle,
    pcApplicationHost = idleHost,
    partyMenu = nil,
    session = {
      player = { motion = "idle" },
      transition = { phase = "idle" },
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      dialogue = {
        isModal = function()
          return false
        end,
      },
      signpost = {
        isModal = function()
          return false
        end,
      },
      applicationHost = nil,
    },
    martHost = {
      isActive = function()
        return true
      end,
    },
    battleCoordinator = {
      activeBattle = function()
        return nil
      end,
      hasLaunch = function()
        return false
      end,
    },
  }
  local record2, reason2 = FieldSaveCoordinator.new(martBusy):capture(false)
  Assert.isNil(record2, "later gates still refuse after the companion gate passes")
  Assert.notNil(tostring(reason2):find("mart", 1, true), "the later gate keeps its own reason")
end

function T.tests.composition_requires_shared_message_references()
  local ScriptErrors = require("libs.script.src.errors")
  local friends = companion()
  local runtime = {
    pokegearRandom = friends.random,
    pokegearCalendar = friends.calendar,
    presentationDisplay = {
      width = 256,
      height = 192,
      pixelRatio = 1,
      signature = "pokegear-messages-test",
    },
    localClock = {
      nowLocal = function()
        return { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
      end,
    },
    radioMusicIs = function(_, _)
      return false
    end,
  }
  local ok, err = pcall(PokegearComposition.compose, runtime, {
    state = friends.state,
    catalog = friends.catalog,
    assets = assetFamily(friends.catalog),
    clock = runtime.localClock,
    audio = nil,
  })
  Assert.isFalse(ok, "a composition without message references never assembles silently")
  Assert.equal(err.code, ScriptErrors.SCRIPT_SERVICE_MISSING, "the refusal carries its attribution")
  Assert.notNil(tostring(err.message):find("message references", 1, true), "the refusal names its missing owner")
end

function T.tests.composition_rejects_the_unresolved_greeting_sentinel()
  local friends = companion()
  local runtime = {
    pokegearRandom = friends.random,
    pokegearCalendar = friends.calendar,
    presentationDisplay = {
      width = 256,
      height = 192,
      pixelRatio = 1,
      signature = "pokegear-sentinel-test",
    },
    localClock = {
      nowLocal = function()
        return { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
      end,
    },
    radioMusicIs = function(_, _)
      return false
    end,
  }
  local ok = pcall(PokegearComposition.compose, runtime, {
    state = friends.state,
    catalog = friends.catalog,
    assets = assetFamily(friends.catalog),
    clock = runtime.localClock,
    audio = nil,
    messages = { greeting = "phone.greeting.unresolved" },
  })
  Assert.isFalse(ok, "the unresolved sentinel is never installed silently")
end

-- The live owners channel selection reads: the current map with its
-- header region and the world event store answering the given flags.
---@param mapSymbol string
---@param region string the map header's native region
---@param setFlags integer[]
---@return table
local function radioRuntime(mapSymbol, region, setFlags, takeoverScene)
  local set = {}
  for _, id in ipairs(setFlags) do
    set[id] = true
  end
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local takeoverVariable = FieldScriptSymbols.variablesByName.VAR_SCENE_ROCKET_TAKEOVER
  return {
    session = { currentMap = { mapSymbol = mapSymbol, fieldData = { region = region } } },
    scripts = {
      worldState = {
        isFlagSet = function(_, id)
          return set[id] == true
        end,
        getVar = function(_, id)
          if id == takeoverVariable then
            return takeoverScene or 0
          end
          return 0
        end,
      },
    },
  }
end

---@return table catalog double with source-order reception sets
local function receptionCatalog()
  return {
    reception = {
      alph = { "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL" },
      mahogany = { "MAP_MAHOGANY" },
      forbidden = { "MAP_UNION" },
    },
  }
end

-- Source Radio_GetAvailableChannels reads the region from the current map
-- header (MapHeader_GetRegionNo), so every field map resolves its region,
-- not only the maps the region-map catalog names.
function T.tests.radio_facts_resolve_region_and_story_flags_from_the_map_header()
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local flagsByName = FieldScriptSymbols.flagsByName
  local runtime =
    radioRuntime("MAP_PALLET", "KANTO", { flagsByName.FLAG_RESTORED_POWER, flagsByName.FLAG_GOT_EXPN_CARD })
  local facts = PokegearComposition.radioFacts(runtime, receptionCatalog())
  Assert.equal(facts.map.key, "MAP_PALLET", "channel selection names its live map")
  Assert.equal(facts.map.region, "kanto", "the region resolves through the map header")
  Assert.isTrue(facts.flags.powerRestored, "restored power reads its field flag")
  Assert.isTrue(facts.flags.kantoExpansion, "the expansion card reads its field flag")
  Assert.isFalse(facts.flags.hideoutCleared, "an unset hideout flag reads clear")
  Assert.isFalse(facts.flags.rocketTakeover, "an unset takeover flag reads clear")
  local cleared = PokegearComposition.radioFacts(
    radioRuntime("MAP_VIOLET_POKECENTER_1F", "JOHTO", {
      flagsByName.FLAG_ROCKET_HIDEOUT_CLEARED,
    }, 3),
    receptionCatalog()
  )
  Assert.equal(cleared.map.region, "johto", "an interior resolves its own header region")
  Assert.isFalse(cleared.flags.powerRestored, "an unset power flag reads clear")
  Assert.isTrue(cleared.flags.hideoutCleared, "the cleared hideout reads its field flag")
  Assert.isTrue(cleared.flags.rocketTakeover, "the active takeover reads its scene variable")
  local route = PokegearComposition.radioFacts(radioRuntime("MAP_ROUTE_28", "KANTO", {}), receptionCatalog())
  Assert.equal(route.map.region, "kanto", "a Kanto route outside the region-map catalog still reads Kanto")
end

-- Source FieldSystem_InitPokegearArgs: main-matrix maps place the player by
-- live coordinates over thirty-two, other maps by their header world-map
-- cell, and maps whose header cell is zero by the special-spawn warp. No
-- compiled location record is needed for any map.
function T.tests.map_init_places_the_player_by_the_source_coordinate_roles()
  local PhoneWorldContext = require("game.hgss.src.pokegear.PhoneWorldContext")
  local friends = companion()
  local spawn = nil
  local world = PhoneWorldContext.new({
    state = friends.state,
    runtime = {
      fieldTravel = {
        specialSpawn = function()
          return spawn
        end,
      },
    },
  })
  local function cell(worldMap)
    local context = world:mapInit({
      mapSymbol = "MAP_ANY",
      playerX = 12 * 32 + 8,
      playerZ = 8 * 32 + 31,
      worldMap = worldMap,
      playerGender = "female",
    })
    Assert.equal(context.fieldMap, "MAP_ANY", "the context names the live field map")
    Assert.equal(context.unlockLevel, 0, "the context carries the saved progression tier")
    Assert.equal(context.playerGender, "female", "the context carries the live gender")
    return { context.cellX, context.cellY }
  end
  Assert.deepEqual(cell({ mainMatrix = true, x = 0, y = 0 }), { 12, 8 }, "main-matrix maps divide live coordinates")
  Assert.deepEqual(cell({ mainMatrix = false, x = 21, y = 12 }), { 21, 12 }, "interiors use their header cell")
  spawn = { map = "MAP_ROUTE_29", fieldX = 20 * 32 + 5, fieldZ = 12 * 32 + 1, warpId = -1, direction = "south" }
  Assert.deepEqual(cell({ mainMatrix = false, x = 0, y = 0 }), { 20, 12 }, "zero headers use the special spawn")
  spawn = nil
  local ok, err = pcall(cell, { mainMatrix = false, x = 0, y = 0 })
  Assert.isFalse(ok, "a zero header without a special spawn proves no cell")
  Assert.equal(err.code, "FEATURE_UNAVAILABLE", "the refusal carries its attribution")
end

function T.tests.radio_facts_resolve_reception_sets()
  local RadioReception = require("game.hgss.src.pokegear.RadioReception")
  local forbidden = PokegearComposition.radioFacts(radioRuntime("MAP_UNION", "JOHTO", {}), receptionCatalog())
  Assert.equal(forbidden.map.key, "MAP_UNION", "the forbidden map names itself")
  Assert.isFalse(forbidden.map.allowsRadio, "the forbidden set closes the radio permission")
  Assert.equal(RadioReception.forContext(forbidden.map, forbidden.flags), "none", "a forbidden map tunes nothing")
  local alph = PokegearComposition.radioFacts(radioRuntime("MAP_RUINS_OF_ALPH_UNDERGROUND_HALL", "JOHTO", {}),
    receptionCatalog())
  Assert.isTrue(alph.map.allowsRadio, "a special map keeps its permission")
  Assert.isTrue(alph.map.alph, "the Alph set marks its member")
  Assert.isFalse(alph.map.mahogany, "the Alph member is not a Mahogany member")
  Assert.equal(RadioReception.forContext(alph.map, alph.flags), "alph", "an Alph map tunes its own table")
  local mahogany = PokegearComposition.radioFacts(radioRuntime("MAP_MAHOGANY", "JOHTO", {}), receptionCatalog())
  Assert.isTrue(mahogany.map.mahogany, "the Mahogany set marks its member")
  Assert.isFalse(mahogany.map.alph, "the Mahogany member is not an Alph member")
  Assert.equal(
    RadioReception.forContext(mahogany.map, mahogany.flags),
    "mahogany",
    "a standing-hideout Mahogany map tunes its own table"
  )
end

-- The shared fly information pane over the composed bundle: the synthetic
-- region map stands the cursor on its first location so the selected map
-- matches the compiled phonebook entry, and the injected world keeps every
-- other real owner while answering marker queries with the case under test.
---@return table the synthetic compiled asset family with one mapped contact
local function flyMarkerFamily()
  local Fixture = require("tests.support.PokegearMapFixture")
  local family = Fixture.manifest()
  family.catalog.contacts = {
    { key = "test.caller.falkner", sortWeight = 10, mapId = 10 },
  }
  family.catalog.contactOrder = { "test.caller.falkner" }
  family.catalog.locations[1].flypoint = "test.fly.a"
  family.catalog.flypoints = { { key = "test.fly.a" } }
  return family
end

---@param markerImpl fun(self: table<string, unknown>, location: string, phone: table<string, unknown>, places: table<string, string>): table
---@return table bundle, table controller, table handle the composed bundle with its open fly selector
local function openComposedFly(markerImpl)
  local Fixture = require("tests.support.PokegearMapFixture")
  local family = flyMarkerFamily()
  local catalog = family.catalog
  local state = PokegearState.new({ seed = 4177 }, { catalog = catalog })
  local random = PokegearRandom.new(4177)
  local calendar = PokegearCalendar.new(state)
  local runtime = {
    pokegearState = state,
    pokegearRandom = random,
    pokegearCalendar = calendar,
    pokegearCatalog = catalog,
    mapLoader = MapHeaderWorld.loader({ 10 }),
    session = {
      currentMap = {
        mapSymbol = "MAP_A",
        mapId = 10,
        mapSectionNativeId = 10,
        fieldData = { transitionEnvironment = "outdoors", worldMap = { mainMatrix = true, x = 0, y = 0 } },
      },
    },
    eventState = {
      isFlagSet = function()
        return false
      end,
    },
    messageProvider = {
      acquireBank = function()
        return {}
      end,
      releaseBank = function() end,
      get = function(_, bank, entry)
        return { text = "text " .. bank .. ":" .. entry }
      end,
    },
    scripts = {
      worldState = {
        isFlagSet = function()
          return false
        end,
      },
    },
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
      signature = "pokegear-fly-marker-test",
    },
    localClock = {
      nowLocal = function()
        return { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
      end,
    },
    radioMusicIs = function(_, _)
      return false
    end,
  }
  local PhoneWorldContext = require("game.hgss.src.pokegear.PhoneWorldContext")
  local world = PhoneWorldContext.new({
    state = state,
    runtime = runtime,
    flags = runtime.eventState,
    catalog = catalog,
  })
  world.locationMarkers = markerImpl
  local bundle = PokegearComposition.compose(runtime, {
    state = state,
    catalog = catalog,
    assets = family,
    clock = runtime.localClock,
    audio = nil,
    messages = { greeting = "test.greeting.ref" },
    world = world,
  })
  runtime.pokegear = bundle
  local host = bundle.scriptHost --[[@as table<string, unknown>]]
  local open = host.open --[[@as fun(self: table<string, unknown>, args: table<string, unknown>): table<string, unknown>]]
  local handle = open(host, {
    mode = "fly",
    parentOwner = "script:test",
    selection = {
      slot = 0,
      mapContext = Fixture.context(),
      destinations = { "test.fly.a" },
    },
  })
  local active = (host --[[@as table<string, unknown>]])._active --[[@as table<string, unknown>]]
  local controller = (active --[[@as table<string, unknown>]]).controller --[[@as table<string, unknown>]]
  return bundle, controller, handle
end

-- A broken marker provider must stay visible through the composed fly
-- entry: the selected panel read raises the original fault instead of
-- settling on a successful-looking empty icon.
function T.tests.composed_fly_panel_propagates_marker_failures()
  local bundle, controller, handle = openComposedFly(function()
    error("marker fault", 0)
  end)
  local statusOf = controller.status --[[@as fun(self: table<string, unknown>): table<string, unknown>]]
  local ok, err = pcall(statusOf, controller)
  Assert.isFalse(ok, "a broken marker query never settles the fly panel")
  Assert.notNil(tostring(err):find("marker fault", 1, true), "the panel read raises the original fault")
  local host = bundle.scriptHost --[[@as table<string, unknown>]]
  local close = host.close --[[@as fun(self: table<string, unknown>, handle: table<string, unknown>)]]
  close(host, handle)
  bundle:dispose()
end

-- Valid marker answers keep their icon meaning through the same composed
-- entry: an empty list draws no icon while a ready rematch or a pending
-- gift each draw one.
function T.tests.composed_fly_panel_keeps_empty_and_ready_marker_meaning()
  local cases = {
    {
      markers = function()
        return {}
      end,
      icon = false,
      why = "an empty marker list draws no battle icon",
    },
    {
      markers = function()
        return { { contact = "test.caller.falkner", ready = true } }
      end,
      icon = true,
      why = "a ready rematch draws the battle icon",
    },
    {
      markers = function()
        return { { contact = "test.caller.falkner", gift = "custom.item-34" } }
      end,
      icon = true,
      why = "a pending gift draws the battle icon",
    },
  }
  for _, case in ipairs(cases) do
    local bundle, controller, handle = openComposedFly(case.markers)
    local statusOf = controller.status --[[@as fun(self: table<string, unknown>): table<string, unknown>]]
    local ok, view = pcall(statusOf, controller)
    Assert.isTrue(ok, "a valid marker query settles the fly panel: " .. case.why)
    assert(ok, "valid marker query settled above")
    local panel = (view --[[@as table<string, unknown>]]).view --[[@as table<string, unknown>]]
    local info = (panel --[[@as table<string, unknown>]]).panel --[[@as table<string, unknown>]]
    Assert.equal((info --[[@as table<string, unknown>]]).battleIcon, case.icon, case.why)
    local host = bundle.scriptHost --[[@as table<string, unknown>]]
    local close = host.close --[[@as fun(self: table<string, unknown>, handle: table<string, unknown>)]]
    close(host, handle)
    bundle:dispose()
  end
end

function T.tests.radio_facts_reach_every_reception_table_in_production_resolution()
  local RadioReception = require("game.hgss.src.pokegear.RadioReception")
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local flagsByName = FieldScriptSymbols.flagsByName
  local catalog = receptionCatalog()
  local regions = { MAP_PALLET = "KANTO" }
  local cases = {
    { map = "MAP_UNION", flags = {}, key = "none", why = "a forbidden map tunes nothing" },
    {
      map = "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL",
      flags = {},
      key = "alph",
      why = "an Alph map tunes its own table",
    },
    { map = "MAP_PALLET", flags = {}, key = "none", why = "Kanto stays silent before the restored power" },
    {
      map = "MAP_PALLET",
      flags = { flagsByName.FLAG_RESTORED_POWER },
      key = "kanto",
      why = "a powered Kanto map tunes its table",
    },
    {
      map = "MAP_PALLET",
      flags = { flagsByName.FLAG_RESTORED_POWER, flagsByName.FLAG_GOT_EXPN_CARD },
      key = "kanto-expn",
      why = "an expansion-card Kanto map tunes its table",
    },
    {
      map = "MAP_MAHOGANY",
      flags = {},
      key = "mahogany",
      why = "a standing-hideout Mahogany map tunes its table",
    },
    {
      map = "MAP_MAHOGANY",
      flags = { flagsByName.FLAG_ROCKET_HIDEOUT_CLEARED },
      takeoverScene = 3,
      key = "rocket",
      why = "a cleared-hideout takeover tunes its table",
    },
    { map = "MAP_VIOLET", flags = {}, key = "johto", why = "an ordinary Johto map tunes its table" },
  }
  local seen = {}
  for _, case in ipairs(cases) do
    local facts = PokegearComposition.radioFacts(
      radioRuntime(case.map, regions[case.map] or "JOHTO", case.flags, case.takeoverScene),
      catalog
    )
    Assert.equal(RadioReception.forContext(facts.map, facts.flags), case.key, case.why .. " (" .. case.map .. ")")
    seen[case.key] = true
  end
  for _, key in ipairs({ "none", "alph", "kanto", "kanto-expn", "mahogany", "rocket", "johto" }) do
    Assert.isTrue(seen[key] == true, "production resolution reaches the " .. key .. " table")
  end
end

-- Synthetic label bank behind the normal phone card: eight unique
-- non-English menu entries starting at entry 0 beside the eight
-- context labels starting at entry 20. Counters observe the composed
-- resource discipline directly.
---@return table<integer, unknown> texts by entry
---@return table counters
---@return table provider
local function menuLabelProvider()
  local texts = {}
  for entry = 0, 7 do
    texts[entry] = "denwa-menu-\u{03b1}-" .. entry
  end
  for entry = 20, 27 do
    texts[entry] = "sagashi-tip-\u{03b1}-" .. entry
  end
  local counters = { acquire = 0, release = 0, reads = 0, menuReads = 0 }
  local provider = {
    acquireBank = function(_, bank)
      counters.acquire = counters.acquire + 1
      assert(bank == 271, "the phone menu options read their own bank")
      return {}
    end,
    get = function(_, bank, entry)
      counters.reads = counters.reads + 1
      assert(bank == 271, "the phone menu options read their own bank")
      if entry >= 0 and entry <= 7 then
        counters.menuReads = counters.menuReads + 1
      end
      local text = texts[entry]
      if text == nil then
        return nil
      end
      return { text = text }
    end,
    releaseBank = function(_, bank)
      counters.release = counters.release + 1
      assert(bank == 271, "the phone menu options release their own bank")
    end,
  }
  return texts, counters, provider
end

-- The normal phone card resolves its action and sort menus from the
-- source bank: the detached menus publish the provider's entries 0-7,
-- and the bank is read once per label at open.
function T.tests.composed_phone_card_reads_menu_options_from_bank_271()
  local friends = companion()
  friends.state:registerContact(NEIGHBOR_KEY)
  local texts, counters, provider = menuLabelProvider()
  local bundle, runtime = composeGear(friends)
  runtime.messageProvider = provider
  local screen = bundle.screenFactory({ kind = "browse" })
  Assert.equal(counters.menuReads, 8, "opening the normal phone card reads its eight menu labels once")
  Assert.isFalse(screen:status().entered, "the composed gear opens with the strip focused")
  screen:updateFixed({ { type = "confirm" } })
  Assert.isTrue(screen:status().entered, "confirming the focused cell enters the card")
  screen:updateFixed({ { type = "confirm" } })
  local status = screen:status()
  local child = assert(status.child, "the composed screen publishes its phone child") --[[@as table]]
  local view = assert((child --[[@as table<string, unknown>]]).view, "the phone child publishes its view") --[[@as table]]
  local menu = assert((view --[[@as table<string, unknown>]]).contextMenu, "confirming a row opens its action menu") --[[@as table]]
  Assert.deepEqual(menu.options, { texts[0], texts[1], texts[2] }, "the action menu publishes bank entries 0-2")
  screen:updateFixed({ { type = "navigate", direction = "down" } })
  screen:updateFixed({ { type = "confirm" } })
  local submenu = assert(
    (assert(screen:status().child, "the composed screen publishes its phone child").view --[[@as table]]).contextMenu,
    "choosing Sort opens its submenu"
  ) --[[@as table]]
  Assert.deepEqual(
    submenu.options,
    { texts[3], texts[4], texts[5], texts[6], texts[7] },
    "the sort menu publishes bank entries 3-7"
  )
  screen:dispose()
end

-- Synthetic context-label bank behind the normal phone card: eight unique
-- non-English entries starting at entry 20, with acquisition counters so
-- the tests observe the composed resource discipline directly.
---@return table<integer, unknown> texts by entry
---@return table counters
---@return table provider
local function tooltipProvider()
  local texts = {}
  for entry = 0, 7 do
    texts[entry] = "denwa-menu-α-" .. entry
  end
  for entry = 20, 27 do
    texts[entry] = "sagashi-tip-α-" .. entry
  end
  local counters = { acquire = 0, release = 0, reads = 0 }
  local provider = {
    acquireBank = function(_, bank)
      counters.acquire = counters.acquire + 1
      assert(bank == 271, "the phone context labels read their own bank")
      return {}
    end,
    get = function(_, bank, entry)
      counters.reads = counters.reads + 1
      assert(bank == 271, "the phone context labels read their own bank")
      local text = texts[entry]
      if text == nil then
        return nil
      end
      return { text = text }
    end,
    releaseBank = function(_, bank)
      counters.release = counters.release + 1
      assert(bank == 271, "the phone context labels release their own bank")
    end,
  }
  return texts, counters, provider
end

---@param screen table the composed gear screen
---@return unknown the phone card tooltip, when one is published
local function composedTooltip(screen)
  local status = screen:status()
  local child = assert(status.child, "the composed screen publishes its phone child") --[[@as table]]
  local view = assert((child --[[@as table<string, unknown>]]).view, "the phone child publishes its view") --[[@as table]]
  return (view --[[@as table<string, unknown>]]).tooltip
end

-- The normal phone card shows the composed source labels and balances its
-- bank: one acquisition and one release per card construction, one read
-- per label, and no re-reads on later draws. The main menu names the
-- first label; each sort focus names its own label in turn. The action
-- and sort menus publish the composed option labels from the same bank.
function T.tests.composed_phone_card_shows_provider_tooltips_and_balances_its_bank()
  local friends = companion()
  friends.state:registerContact(NEIGHBOR_KEY)
  local texts, counters, provider = tooltipProvider()
  local bundle, runtime = composeGear(friends)
  runtime.messageProvider = provider
  local screen = bundle.screenFactory({ kind = "browse" })
  Assert.equal(counters.acquire, 1, "opening the normal phone card acquires its label bank once")
  Assert.equal(counters.release, 1, "opening the normal phone card releases its label bank once")
  Assert.equal(counters.reads, 16, "opening the normal phone card reads its sixteen labels once")
  Assert.isNil(composedTooltip(screen), "the contact list shows no context tooltip")
  local readsAfterOpen = counters.reads
  for _ = 1, 3 do
    screen:status()
  end
  Assert.equal(counters.reads, readsAfterOpen, "later draws never re-read the label bank")
  screen:updateFixed({ { type = "confirm" } })
  Assert.isTrue(screen:status().entered, "confirming the focused cell enters the card")
  screen:updateFixed({ { type = "confirm" } })
  Assert.equal(composedTooltip(screen), texts[20], "the main menu names its own source label")
  screen:updateFixed({ { type = "navigate", direction = "down" } })
  screen:updateFixed({ { type = "confirm" } })
  for cursor = 0, 4 do
    if cursor > 0 then
      screen:updateFixed({ { type = "navigate", direction = "down" } })
    end
    Assert.equal(composedTooltip(screen), texts[23 + cursor], "sort focus " .. cursor .. " names its own source label")
  end
  screen:dispose()
end

-- A broken label bank never opens the normal phone card silently: a
-- missing entry, an empty entry, a non-string entry, and a read that
-- throws after acquisition each fail while still releasing the acquired
-- bank exactly once. A failed acquisition itself releases nothing.
function T.tests.composed_phone_card_failure_releases_its_label_bank()
  local cases = {
    {
      name = "missing entry",
      mutate = function(texts)
        texts[24] = nil
      end,
    },
    {
      name = "empty entry",
      mutate = function(texts)
        texts[25] = ""
      end,
    },
    {
      name = "non-string entry",
      mutate = function(texts)
        texts[26] = 42
      end,
    },
  }
  for _, case in ipairs(cases) do
    local friends = companion()
    friends.state:registerContact(NEIGHBOR_KEY)
    local texts, counters, provider = tooltipProvider()
    case.mutate(texts)
    local bundle, runtime = composeGear(friends)
    runtime.messageProvider = provider
    local ok = pcall(bundle.screenFactory, { kind = "browse" })
    Assert.isFalse(ok, "a " .. case.name .. " never opens the normal phone card silently")
    Assert.equal(counters.acquire, 1, "a " .. case.name .. " still acquires its label bank once")
    Assert.equal(counters.release, 1, "a " .. case.name .. " still releases its label bank once")
    bundle:dispose()
  end
  do
    local friends = companion()
    friends.state:registerContact(NEIGHBOR_KEY)
    local _, counters, provider = tooltipProvider()
    provider.get = function()
      counters.reads = counters.reads + 1
      error("tooltip fault", 0)
    end
    local bundle, runtime = composeGear(friends)
    runtime.messageProvider = provider
    local ok, err = pcall(bundle.screenFactory, { kind = "browse" })
    Assert.isFalse(ok, "a throwing label read never opens the normal phone card silently")
    Assert.notNil(tostring(err):find("tooltip fault", 1, true), "the throwing read keeps its original fault")
    Assert.equal(counters.acquire, 1, "a throwing read still acquires its label bank once")
    Assert.equal(counters.release, 1, "a throwing read still releases its label bank once")
    bundle:dispose()
  end
  do
    local friends = companion()
    friends.state:registerContact(NEIGHBOR_KEY)
    local _, counters, provider = tooltipProvider()
    provider.acquireBank = function()
      counters.acquire = counters.acquire + 1
      return nil
    end
    local bundle, runtime = composeGear(friends)
    runtime.messageProvider = provider
    local ok = pcall(bundle.screenFactory, { kind = "browse" })
    Assert.isFalse(ok, "a failed label acquisition never opens the normal phone card silently")
    Assert.equal(counters.acquire, 1, "a failed acquisition attempts its label bank once")
    Assert.equal(counters.release, 0, "a failed acquisition releases no label bank it never held")
    bundle:dispose()
  end
end

return T
