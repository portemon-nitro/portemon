-- Packet projection over captured event-time facts: sanitized
-- playback events keep explicit actor/target identities with visible
-- names and appearance, typed message arguments and branch parameters,
-- ordered checkpoints, detached semantic presentation facts, and the
-- projected donor appearance behind a Transform, while mistyped facts
-- fail loudly and hidden move sets never ride along. No
-- occurrence-derived seed ever enters the animation path. Delivery
-- integration replays a real production battle through the real cue
-- player: every packet plays once across packet identities, replays and
-- stale completions never queue again, and legacy emissions without
-- facts still play. Synthetic catalogs only; no ROM capability.

local Assert = require("tests.support.Assert")
local Model = require("game.hgss.src.battle.BattlePresentationModel")
local MonCache = require("libs.assets.src.MonCache")

local T = {}

---@return table synthetic catalog resolving only the portrait facts used by form changes
local function appearanceDeps()
  local catalog = {}
  function catalog:species(key)
    return { genderRatio = key == "MAGNEMITE" and 255 or 0 }
  end
  function catalog:form(key, form)
    return { portrait = key .. "/f" .. tostring(form) .. "/female/plain" }
  end
  return { catalog = catalog }
end

---@return table<string, unknown> detached dynamic view picturing one own lead and one foe
local function views()
  local function record(combatant, hp, maxHp, own)
    return {
      combatant = combatant,
      participant = combatant,
      side = own and 1 or 2,
      controller = own and "player" or "wild",
      active = true,
      position = combatant,
      activation = combatant,
      hp = hp,
      maxHp = maxHp,
      species = "EEVEE",
      form = 0,
      name = own and "LEAD" or "FOE",
      level = 20,
      selector = own and "back" or "front",
      portraitSelector = "eevee-portrait-" .. (own and "back" or "front"),
    }
  end
  return {
    before = { own = { record(1, 20, 25, true) }, foes = { record(3, 22, 22, false) } },
    after = { own = { record(1, 20, 25, true) }, foes = { record(3, 14, 22, false) } },
  }
end

---@return table<string, unknown> native-shaped strike event carrying full playback facts
local function struckEvent()
  return {
    sequence = 7,
    kind = "struck",
    cause = { kind = "move", key = "TACKLE" },
    audience = "public",
    payload = { target = 3, hitIndex = 1, damage = 8 },
    observation = { hp = { [1] = 20, [3] = 14 }, combatants = {} },
    actors = { { combatant = 1, activation = 1, position = 1, side = 1 } },
    targets = { { combatant = 3, activation = 3, position = 2, side = 2 } },
    move = { selected = "TACKLE", executed = "TACKLE", phase = "direct", hitOrdinal = 1, hitCount = 1 },
    flowKey = "strike",
    effectKey = "TACKLE",
    checkpoints = { { combatant = 3, hp = 14, maxHp = 22 } },
    visualSeed = 99,
  }
end

-- Full playback facts survive sanitizing with visible names and
-- appearance resolved from the sanitized views only.
function T.full_facts_keep_identities_names_and_checkpoints()
  local pair = views()
  local public = Model.sanitizeEvent(struckEvent(), pair)
  Assert.equal(#public.actors, 1, "the strike keeps its single user")
  Assert.equal(public.actors[1].combatant, 1, "the user keeps its combatant identity")
  Assert.equal(public.actors[1].activation, 1, "the user keeps its entry token")
  Assert.equal(public.actors[1].name, "LEAD", "the user resolves its visible name")
  Assert.equal(public.actors[1].appearance, "eevee-portrait-back", "the user resolves its appearance")
  Assert.equal(public.targets[1].name, "FOE", "the recipient resolves its visible name")
  Assert.equal(public.move.selected, "TACKLE", "the selected identity survives")
  Assert.equal(public.move.executed, "TACKLE", "the executed identity survives")
  Assert.equal(public.move.hitOrdinal, 1, "the hit ordinal survives")
  Assert.equal(public.flowKey, "strike", "the route survives")
  Assert.equal(public.effectKey, "TACKLE", "the route selection survives")
  Assert.isNil(public.visualSeed, "a carried seed never enters the animation path")
  Assert.equal(#public.checkpoints, 1, "the ordered checkpoints survive")
  Assert.equal(public.checkpoints[1].hp, 14, "checkpoints keep displayed health")
  Assert.equal(public.checkpoints[1].maxHp, 22, "checkpoints keep the health ceiling")
  Assert.equal(public.messageArgs.damage, 8, "message arguments carry the typed branch value")
  Assert.equal(public.messageArgs.targetName, "FOE", "message arguments carry the visible recipient")
  Assert.equal(public.messageArgs.reason, "TACKLE", "message arguments carry the semantic reason")
  Assert.equal(public.parameters.damage, 8, "branch parameters carry the typed value")
  Assert.isTrue(public.messageArgs.moves == nil, "message arguments never carry move sets")
  Assert.isTrue(public.parameters.moves == nil, "branch parameters never carry move sets")
end

-- Legacy emissions without facts still sanitize: identities stay
-- empty, the route defaults to the kind, and no seed is synthesized.

-- The Transform operation projects its detached donor inputs through
-- the sanitizer: the donor species, form, personality, and origin
-- survive beside the resolved shiny and the pictured gender, so the
-- selector freezes the donor picture instead of re-reading the views.
function T.transform_applied_projects_its_detached_donor_appearance()
  local pair = views()
  pair.before.foes[1].gender = "female"
  local event = struckEvent()
  event.kind = "transformed"
  event.payload = { target = 1, copiedFrom = 3 }
  event.presentation = {
    context = { battleFormat = "singles" },
    operation = {
      kind = "transform-applied",
      subject = { combatant = 1, activation = 1 },
      source = { kind = "move", key = "TRANSFORM", actor = { combatant = 1, activation = 1 } },
      donor = { combatant = 3, activation = 3 },
      donorAppearanceInput = {
        species = "EEVEE",
        form = 0,
        personality = 42,
        origin = { trainerId = 99 },
      },
    },
  }
  local public = Model.sanitizeEvent(event, pair)
  local projected = assert(public.transformedAppearance, "the transform projects its donor appearance")
  Assert.equal(projected.species, "EEVEE", "the projection keeps the donor species")
  Assert.equal(projected.form, 0, "the projection keeps the donor form")
  Assert.equal(projected.personality, 42, "the projection keeps the donor personality")
  Assert.equal(projected.origin.trainerId, 99, "the projection keeps the donor origin trainer")
  Assert.equal(projected.gender, "female", "the projection resolves the pictured donor gender")
  Assert.isTrue(type(projected.shiny) == "boolean", "the projection resolves the donor shininess")
  Assert.isNil(public.transformedAppearance.donor, "the projection carries no extra donor binding")
end
-- Every form operation freezes its own pictured identity and target form.
-- Neither a later transformation nor the holder's departure from the final
-- view can erase an intermediate portrait.
function T.form_changes_freeze_event_time_portraits_independent_of_the_final_view()
  local pair = views()
  local before = pair.before.foes[1]
  before.species = "CASTFORM"
  before.form = 0
  before.gender = "male"
  before.shiny = false
  before.portraitSelector = MonCache.portraitSelector("CASTFORM", 0, "male", false)
  pair.before.foes = {}
  pair.after.foes = {}
  local function formEvent(sequence, form, activation, appearance)
    local input = appearance
      or {
        activation = activation,
        species = "CASTFORM",
        personality = 42,
        origin = { trainerId = 99 },
        side = 2,
      }
    return {
      sequence = sequence,
      kind = "ability",
      cause = { kind = "system", key = "weather-form" },
      audience = "public",
      payload = { key = "WEATHER_FORM", combatant = 3, beforeForm = 0, form = form },
      actors = { { combatant = 3, activation = 3 } },
      targets = { { combatant = 3, activation = 3 } },
      observation = {
        hp = { [3] = 20 },
        combatants = {
          [3] = {
            participant = 3,
            position = 3,
            activation = 3,
            hp = 20,
            maxHp = 20,
            condition = nil,
            species = input.species,
            form = form,
            nickname = "TRANSIENT",
            personality = input.personality,
            origin = input.origin,
            level = 20,
            side = 2,
            controller = "wild",
          },
        },
      },
      presentation = {
        context = { battleFormat = "singles" },
        operation = {
          kind = "form-changed",
          subject = { combatant = 3, activation = activation },
          source = { kind = "system", key = "weather-form" },
          beforeForm = 0,
          form = form,
          substitute = false,
        },
      },
    }
  end
  local rainy = Model.sanitizeEvent(formEvent(10, 2, 3), pair, appearanceDeps())
  local sunny = Model.sanitizeEvent(formEvent(11, 1, 3), pair, appearanceDeps())
  Assert.notNil(rainy.formChangeAppearance, "the first form operation freezes an event-time appearance")
  Assert.notNil(sunny.formChangeAppearance, "the second form operation freezes an event-time appearance")
  Assert.equal(
    rainy.formChangeAppearance.portraitSelector,
    MonCache.portraitSelector("CASTFORM", 2, "male", false),
    "the first operation keeps its rainy portrait after the holder departs"
  )
  Assert.equal(
    sunny.formChangeAppearance.portraitSelector,
    MonCache.portraitSelector("CASTFORM", 1, "male", false),
    "the second operation keeps its sunny portrait after the holder departs"
  )
  Assert.equal(rainy.formChangeAppearance.activation, 3, "the portrait stays scoped to its subject activation")
  Assert.equal(rainy.actors[1].name, "TRANSIENT", "the transient actor keeps its event-time name")
  Assert.equal(
    rainy.actors[1].appearance,
    MonCache.portraitSelector("CASTFORM", 2, "male", false),
    "the transient actor keeps its event-time portrait"
  )
  Assert.equal(rainy.messageArgs.combatantName, "TRANSIENT", "narration keeps the transient event-time name")
  Assert.equal(
    rainy.eventTime.foes[1].portraitSelector,
    MonCache.portraitSelector("CASTFORM", 2, "male", false),
    "the event-time view carries the transient portrait for asset demand"
  )
  local stale = formEvent(12, 2, 99)
  Assert.throws(function()
    Model.sanitizeEvent(stale, pair, appearanceDeps())
  end, "a form operation without its event-time activation fails instead of borrowing another holder")

  local genderlessPair = views()
  local genderless = genderlessPair.before.foes[1]
  genderless.species = "MAGNEMITE"
  genderless.gender = "genderless"
  genderless.shiny = true
  genderless.portraitSelector = MonCache.portraitSelector("MAGNEMITE", 0, "female", true)
  genderlessPair.after.foes = {}
  local projected = Model.sanitizeEvent(
    formEvent(13, 1, 3, {
      activation = 3,
      species = "MAGNEMITE",
      personality = 99,
      origin = { trainerId = 99 },
      side = 2,
    }),
    genderlessPair,
    appearanceDeps()
  )
  Assert.equal(
    projected.formChangeAppearance.portraitSelector,
    MonCache.portraitSelector("MAGNEMITE", 1, "female", true),
    "a genderless form keeps its declared portrait variant and finish"
  )
end

-- Switch checkpoints describe the arrival, not a synthetic healthy mon.
-- Own-side roster facts still come from the complete party view.
function T.switch_checkpoint_projects_status_ball_and_own_roster_facts()
  local pair = views()
  local bench = {
    combatant = 2,
    participant = 1,
    side = 1,
    controller = "player",
    active = false,
    hp = 17,
    maxHp = 25,
    species = "EEVEE",
    form = 0,
    name = "BENCH",
    level = 20,
    slot = 1,
    moves = { { move = "TACKLE", name = "Tackle", pp = 30, maxPp = 35 } },
    experience = 8000,
    ballKey = "GREAT_BALL",
  }
  pair.before.own[#pair.before.own + 1] = bench
  pair.after.own[#pair.after.own + 1] = bench
  local input = {
    sequence = 8,
    kind = "switch",
    cause = { kind = "switch" },
    audience = "public",
    payload = { from = 1, to = 2, position = 1 },
    observation = {
      hp = { [1] = 20, [2] = 17 },
      combatants = {
        [2] = {
          participant = 1,
          position = 1,
          activation = 9,
          hp = 17,
          maxHp = 25,
          condition = "poison",
          species = "EEVEE",
          form = 0,
          nickname = "BENCH",
          personality = 42,
          origin = { trainerId = 99 },
          ball = "GREAT_BALL",
          level = 20,
          experience = 8000,
          side = 1,
          controller = "player",
        },
      },
    },
  }
  local public = Model.sanitizeEvent(input, pair, appearanceDeps())
  local arrival = assert(public.eventTime.own[1], "the incoming own battler has an event-time record")
  Assert.equal(arrival.condition, "poison", "the reveal keeps the checkpoint's major status")
  Assert.equal(arrival.ballKey, "GREAT_BALL", "the arrival keeps its semantic origin ball")
  Assert.equal(arrival.slot, 1, "the own arrival keeps its party slot")
  Assert.deepEqual(arrival.moves, bench.moves, "the own arrival keeps its complete displayed move set")
  Assert.equal(arrival.activation, 9, "the arrival stays scoped to its event-time activation")
end

function T.legacy_emissions_without_facts_still_sanitize()
  local event = {
    sequence = 3,
    kind = "healed",
    cause = { kind = "residual", key = "poison" },
    audience = "public",
    payload = { target = 1, restored = 5 },
    observation = { hp = { [1] = 20 } },
  }
  local public = Model.sanitizeEvent(event, views())
  Assert.deepEqual(public.actors, {}, "legacy events keep empty identities instead of guesses")
  Assert.deepEqual(public.targets, {}, "legacy events keep empty targets instead of guesses")
  Assert.equal(public.flowKey, "healed", "the route defaults to the honest kind")
  Assert.isNil(public.visualSeed, "legacy events gain no occurrence-derived seed")
  Assert.isTrue(type(public.messageArgs) == "table", "legacy events carry message arguments")
  Assert.isTrue(type(public.parameters) == "table", "legacy events carry branch parameters")
end

-- Mistyped playback facts fail loudly at the projection boundary:
-- an unresolved required fact is a producer failure, never a guess.
function T.mistyped_facts_fail_loudly_at_the_boundary()
  local pair = views()
  local actors = struckEvent()
  actors.actors = { { combatant = "one" } }
  Assert.throws(function()
    Model.sanitizeEvent(actors, pair)
  end, "a non-numeric combatant fails")
  local move = struckEvent()
  move.move = { selected = "TACKLE" }
  Assert.throws(function()
    Model.sanitizeEvent(move, pair)
  end, "a move without its execution fails")
  local checkpoints = struckEvent()
  checkpoints.checkpoints = { { combatant = 3, hp = 14 } }
  Assert.throws(function()
    Model.sanitizeEvent(checkpoints, pair)
  end, "a checkpoint without its ceiling fails")
end

-- Nested payload records never leak into message or branch facts, and
-- unknown combatants resolve no names: packets stay visible-only.
function T.hidden_records_never_ride_message_or_branch_facts()
  local event = struckEvent()
  event.payload = { target = 3, hitIndex = 1, damage = 8, moves = { "TACKLE", "GROWL" } }
  event.actors = { { combatant = 9, activation = 40 } }
  local public = Model.sanitizeEvent(event, views())
  Assert.isTrue(public.messageArgs.moves == nil, "message arguments skip nested move sets")
  Assert.isTrue(public.parameters.moves == nil, "branch parameters skip nested move sets")
  Assert.isTrue(public.actors[1].name == nil, "unknown battlers resolve no names")
  Assert.isTrue(public.actors[1].appearance == nil, "unknown battlers resolve no appearance")
  Assert.equal(public.actors[1].combatant, 9, "the identity itself still rides for later disclosure")
end

-- A resolved variable power survives sanitizing as a detached u16:
-- the playback move keeps the executed value, later kernel edits never
-- reach the packet, events without a resolved value omit the fact, and
-- malformed values fail loudly instead of publishing a guess.
function T.resolved_power_survives_sanitizing_detached()
  local event = struckEvent()
  event.cause = { kind = "move", key = "MAGNITUDE" }
  event.move = { selected = "MAGNITUDE", executed = "MAGNITUDE", phase = "direct", power = 90 }
  local public = Model.sanitizeEvent(event, views())
  Assert.equal(public.move.power, 90, "the sanitized move keeps the executed value")
  event.move.power = 10
  Assert.equal(public.move.power, 90, "later kernel edits never reach the packet")
  local plain = struckEvent()
  local sanitizedPlain = Model.sanitizeEvent(plain, views())
  Assert.isNil(sanitizedPlain.move.power, "events without a resolved value omit the fact")
  for _, bad in ipairs({ 1.5, -1, 65536, "90" }) do
    local broken = struckEvent()
    broken.move.power = bad
    Assert.throws(function()
      Model.sanitizeEvent(broken, views())
    end, "a malformed resolved value fails loudly: " .. tostring(bad))
  end
end

-- Packets resolve names across their before/after views and stay
-- detached from the kernel frame and the supplied views.
function T.packets_resolve_names_and_stay_detached()
  local pair = views()
  local frame = { events = { struckEvent() } }
  local packet = Model.packet(pair.before, frame, pair.after, { launchId = "launch-packets", packetId = 4 })
  Assert.equal(packet.launchId, "launch-packets", "the packet keeps its launch identity")
  Assert.equal(packet.packetId, 4, "the packet keeps its monotonic identity")
  Assert.equal(#packet.events, 1, "the packet carries its ordered events")
  Assert.equal(packet.events[1].targets[1].name, "FOE", "names resolve across the packet views")
  packet.events[1].payload.damage = 999
  packet.before.foes[1].hp = 1
  Assert.equal(frame.events[1].payload.damage, 8, "mutating the packet never reaches the kernel frame")
  Assert.equal(pair.after.foes[1].hp, 14, "mutating the packet never reaches the supplied views")
end

-- A safari view carries the detached snapshot ball counter at event
-- time, before and after views keep their own counts through packet
-- projection, ordinary views carry no counter, and a safari snapshot
-- without an integer counter fails loudly instead of inventing stock.
function T.safari_views_carry_the_ball_counter_and_ordinary_views_carry_none()
  local function viewFor(mode, balls)
    return Model.view({
      combatants = {},
      combatantOrder = {},
      participants = {},
      mode = mode,
      safariBalls = balls,
    }, {}, nil)
  end
  Assert.equal(viewFor("safari", 30).safariBalls, 30, "a safari opening view carries the snapshot counter")
  Assert.equal(viewFor("safari", 0).safariBalls, 0, "an exhausted safari counter stays visible as zero")
  Assert.isNil(viewFor(nil, 30).safariBalls, "an ordinary view carries no safari counter")
  local before = viewFor("safari", 30)
  local after = viewFor("safari", 29)
  local packet = Model.packet(before, { events = {} }, after, { launchId = "launch-desk", packetId = 3 })
  Assert.equal(packet.before.safariBalls, 30, "the before view keeps the pre-throw counter")
  Assert.equal(packet.after.safariBalls, 29, "the after view keeps the post-throw counter")
  Assert.throws(function()
    viewFor("safari", nil)
  end, "a safari view without its counter fails loudly")
  Assert.throws(function()
    viewFor("safari", 29.5)
  end, "a safari view with a fractional counter fails loudly")
end

-- A contest view carries the detached snapshot sport-ball counter at
-- event time, packets keep each side's count through projection,
-- ordinary and safari views carry no sport-ball counter, and a contest
-- snapshot without an integer counter fails loudly.
function T.contest_views_carry_the_sport_ball_counter_and_other_views_carry_none()
  local function viewFor(mode, balls)
    return Model.view({
      combatants = {},
      combatantOrder = {},
      participants = {},
      mode = mode,
      sportBalls = balls,
      safariBalls = mode == "safari" and 30 or nil,
    }, {}, nil)
  end
  Assert.equal(viewFor("contest", 20).sportBalls, 20, "a contest opening view carries the snapshot counter")
  Assert.equal(viewFor("contest", 0).sportBalls, 0, "an exhausted contest counter stays visible as zero")
  Assert.isNil(viewFor(nil, 20).sportBalls, "an ordinary view carries no sport-ball counter")
  Assert.isNil(viewFor("safari", 20).sportBalls, "a safari view carries no sport-ball counter")
  local before = viewFor("contest", 20)
  local after = viewFor("contest", 19)
  local packet = Model.packet(before, { events = {} }, after, { launchId = "launch-desk", packetId = 4 })
  Assert.equal(packet.before.sportBalls, 20, "the before view keeps the pre-throw counter")
  Assert.equal(packet.after.sportBalls, 19, "the after view keeps the post-throw counter")
  Assert.throws(function()
    viewFor("contest", nil)
  end, "a contest view without its counter fails loudly")
  Assert.throws(function()
    viewFor("contest", 19.5)
  end, "a contest view with a fractional counter fails loudly")
end

---@param specs table[] lead/reserve descriptions under test preparation
---@return table live party owner holding the described members
local function makeParty(specs)
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
  local Lcrng = require("libs.mons.src.gen4.Lcrng")
  local MonsSave = require("libs.mons.src.MonsSave")
  local Party = require("libs.mons.src.Party")
  local catalog = CatalogFixture.makeCatalog()
  local owner = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x22222222):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
    mapSection = 7,
    date = CatalogFixture.metDate(),
  })
  for _, spec in ipairs(specs) do
    local factory = CatalogFixture.makeFactory(spec.seed, catalog)
    local record = factory:createNormal(CatalogFixture.normalRequest({ species = spec.species, level = spec.level }))
    record.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    Assert.isTrue(owner:addMon(record), "the delivery path needs its live party member")
  end
  return owner
end

-- A real production battle replays exactly once through the cue
-- player: every delivery plays under its event identity, a replay
-- under new packet identities queues nothing more, a stale completion
-- never unblocks, and draining lands each checkpoint a single time.
function T.production_deliveries_replay_exactly_once_end_to_end()
  local ScenarioFactory = require("libs.hgss.src.battle.HgssBattleScenarioFactory")
  local SessionFixture = require("libs.battle.tests.session_fixture")
  local BattleRuntime = require("game.hgss.src.battle.BattleRuntime")
  local BattleTimeline = require("game.hgss.tests.support.BattleTimelineFixture")
  local HgssBagService = require("libs.hgss.src.items.HgssBagService")
  local ItemFixture = require("libs.items.tests.item_fixture")
  local CatalogFixture = require("libs.mons.tests.catalog_fixture")
  local party = makeParty({
    { species = "EEVEE", level = 20, seed = 0x55550001 },
    { species = "EEVEE", level = 5, seed = 0x55550002 },
  })
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(0x5EED0099, catalog)
  local foe = factory:createNormal(CatalogFixture.normalRequest({ species = "TOTODILE", level = 4 }))
  foe.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  local launch = {
    id = "launch-packets-once",
    kind = "wild",
    payload = {
      attemptId = "once-attempt",
      species = "TOTODILE",
      form = 0,
      level = 4,
      personality = 1,
      ability = "TORRENT",
    },
  }
  local scenario = ScenarioFactory.fromEncounter({ attemptId = launch.id .. "-attempt", mon = foe }, {
    party = party,
    bag = bag,
    player = { trainerId = 99, trainerName = "MINT", language = "french", trainerClassKey = "PKMN_TRAINER_ETHAN" },
  })
  local held = { ready = true, packets = {} }
  local port = {
    enter = function()
      return true
    end,
    present = function(packet)
      held.packets[#held.packets + 1] = packet
    end,
    ready = function()
      return held.ready
    end,
    leave = function()
      return true
    end,
    dispose = function() end,
  }
  local battle = BattleRuntime.new({
    request = launch,
    scenario = scenario,
    party = party,
    bag = bag,
    presentation = port,
    seed = 0x00D9A001,
  })
  local opening = nil
  for _ = 1, 400 do
    battle:update()
    local current = battle:status()
    if current.phase == "running" and current.request ~= nil then
      opening = current
      break
    end
  end
  opening = assert(opening, "the battle asks for its opening decision")
  local request = assert(opening.request, "the opening decision is exposed")
  local actor = assert(request.actors[1], "the opening decision addresses its lead")
  Assert.isTrue(
    battle:submit(SessionFixture.replyFor(request, {
      SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2)),
    })),
    "the opening strike is accepted"
  )
  for _ = 1, 200 do
    battle:update()
    local current = battle:status()
    if current.phase ~= "running" then
      break
    end
    if current.request ~= nil then
      break
    end
  end
  Assert.isTrue(#held.packets > 0, "the answered turn delivers its packets")
  -- The answered production packets carry selected native effects, so the
  -- cue player requires its animation collaborator. This exactly-once
  -- scenario owns delivery identity rather than native playback, so effects
  -- settle at once here; the live screen suite owns real completion.
  local settledEffects = {}
  function settledEffects.start(cue)
    assert(type(cue) == "table" and cue.effectKey ~= nil, "native cues carry their selected key")
    return { effectKey = cue.effectKey }
  end
  function settledEffects.status(_handle)
    return "complete"
  end
  function settledEffects.cancel(_handle) end
  local player = BattleTimeline.new({ effects = settledEffects })
  local function cueCount()
    local queue = player._queue --[[@as table<integer, unknown>]]
    local active = player._active
    return #queue + (active ~= nil and 1 or 0)
  end
  for _, packet in ipairs(held.packets) do
    Assert.isTrue(player:present(packet), "every production packet plays once")
  end
  local cues = cueCount()
  Assert.isTrue(cues > 0, "the deliveries queue their visible cues")
  -- Event identity drives exactly-once: only deliveries carrying
  -- events replay, while empty deliveries queue nothing either way.
  for _, packet in ipairs(held.packets) do
    if type(packet.events) == "table" and #packet.events > 0 then
      local replay = {}
      for key, value in pairs(packet) do
        replay[key] = value
      end
      replay.packetId = packet.packetId --[[@as integer]] + 5000
      Assert.isTrue(player:present(replay) == false, "a replay under a new packet identity queues nothing more")
    end
  end
  Assert.equal(cueCount(), cues, "replays queue no further visible cues")
  local stale = {
    launchId = launch.id,
    packetId = 9999,
    events = {
      {
        sequence = 9999,
        kind = "acknowledge",
        cause = { kind = "switch", combatant = actor.combatant },
        audience = "public",
        payload = { activation = 1 },
        after = { hp = {} },
      },
    },
    before = held.packets[1].before,
    after = held.packets[1].after,
  }
  Assert.isTrue(player:present(stale) == false, "a stale completion never unblocks a newer request")
  for _ = 1, 3600 do
    player:update(1 / 60, function(_)
      return true
    end)
    if player:settled() then
      break
    end
  end
  Assert.isTrue(player:settled(), "every delivery drains exactly once")
  battle:dispose()
end

-- Legacy emissions without playback facts fail loudly instead of
-- guessing roles: a strike with no actor names its missing role at
-- selection instead of visualizing another battler's action.
function T.legacy_emissions_without_facts_fail_naming_the_role()
  local BattleTimeline = require("game.hgss.tests.support.BattleTimelineFixture")
  local player = BattleTimeline.new({})
  local view = views().after
  player:reset(views().before)
  Assert.throws(function()
    player:present({
      launchId = "launch-packets-legacy",
      packetId = 1,
      events = {
        {
          sequence = 4242,
          kind = "struck",
          cause = { key = "TACKLE" },
          audience = "public",
          payload = { target = 3, damage = 8, hitIndex = 1 },
          after = { hp = { [1] = 20, [3] = 14 } },
        },
      },
      before = views().before,
      after = view,
    })
  end, "a strike without actors fails naming its missing role")
end

return { tests = T }
