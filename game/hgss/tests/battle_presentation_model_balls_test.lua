-- Committed party ball statuses behind the battle gauge: the model packs
-- the retail six-ball statuses (0 absent, 1 healthy, 2 fainted,
-- 3 statused) per side in party order without ever naming foe species.

local Assert = require("tests.support.Assert")
local Model = require("game.hgss.src.battle.BattlePresentationModel")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {}

---@param species string? species key under test driving
---@param hp number? live hit points under test driving
---@param conditionKey string? major status key under test driving
---@param isEgg boolean? egg marker under test driving
---@return table<string, unknown> battle-local mon record under test driving
local function mon(species, hp, conditionKey, isEgg)
  local record = {
    species = species,
    form = 0,
    level = 20,
    personality = 1,
    origin = { trainerId = 99 },
    condition = { currentHp = hp, effects = {} },
  }
  if conditionKey ~= nil then
    record.condition.effects[1] = { key = conditionKey }
  end
  if isEgg == true then
    record.isEgg = true
  end
  return record
end

---@param id integer combatant identity under test driving
---@param participant integer owning participant under test driving
---@param hp number? live hit points under test driving
---@param monRecord table<string, unknown>? battle-local mon record under test driving
---@return table<string, unknown> battle-local combatant under test driving
local function combatant(id, participant, hp, monRecord)
  return {
    id = id,
    participant = participant,
    mon = monRecord,
    hp = hp,
    maxHp = 52,
    active = nil,
    source = { kind = "party", owner = "player", key = "party", slot = id },
  }
end

---@param combatants table<integer, table<string, unknown>> combatants under test driving
---@param order integer[] global combatant order under test driving
---@param participants table<integer, table<string, unknown>> participants under test driving
---@param participantOrder integer[] participant order under test driving
---@return table<string, unknown> detached battle snapshot under test driving
local function snapshot(combatants, order, participants, participantOrder)
  return {
    round = 1,
    status = "waiting",
    combatants = combatants,
    combatantOrder = order,
    participants = participants,
    participantOrder = participantOrder,
  }
end

function T.balls_pack_party_statuses_without_naming_foes()
  local view = Model.view(
    snapshot(
      {
        [1] = combatant(1, 1, 30, mon("EEVEE", 30, nil)),
        [2] = combatant(2, 1, 0, mon("EEVEE", 0, nil)),
        [3] = combatant(3, 1, 12, mon("EEVEE", 12, "burn")),
        [4] = combatant(4, 2, 40, mon("RATTATA", 40, nil)),
        [5] = combatant(5, 2, 0, mon("RATTATA", 0, nil)),
        [6] = combatant(6, 2, 20, mon("RATTATA", 20, "poison")),
      },
      { 1, 2, 3, 4, 5, 6 },
      {
        [1] = { id = 1, side = 1, controller = "player", roster = { 1, 2, 3 } },
        [2] = { id = 2, side = 2, controller = "trainer:YOUNGSTER", roster = { 4, 5, 6 } },
      },
      { 1, 2 }
    ),
    nil,
    nil
  )
  Assert.deepEqual(view.ownBalls, { 1, 2, 3, 0, 0, 0 }, "the own gauge packs healthy, fainted, and statused")
  Assert.deepEqual(view.foeBalls, { 1, 2, 3, 0, 0, 0 }, "the foe gauge mirrors the opposing party")
  Assert.equal(#view.foes, 0, "foe reserves still never enter the display records")
end

function T.balls_skip_eggs_and_empty_slots_without_consuming_balls()
  local view = Model.view(
    snapshot(
      {
        [1] = combatant(1, 1, 30, mon("EEVEE", 30, nil)),
        [2] = combatant(2, 1, 10, mon("EEVEE", 10, nil, true)),
        [3] = combatant(3, 1, 21, mon("PIKACHU", 21, nil)),
        [4] = combatant(4, 2, 40, mon("RATTATA", 40, nil)),
        [5] = combatant(5, 2, 40, mon("EGG", 40, nil)),
      },
      { 1, 2, 3, 4, 5 },
      {
        [1] = { id = 1, side = 1, controller = "player", roster = { 1, 2, 3 } },
        [2] = { id = 2, side = 2, controller = "wild", roster = { 4, 5 } },
      },
      { 1, 2 }
    ),
    nil,
    nil
  )
  Assert.deepEqual(
    view.ownBalls,
    { 1, 1, 0, 0, 0, 0 },
    "eggs never consume an own ball"
  )
  Assert.deepEqual(view.foeBalls, { 1, 0, 0, 0, 0, 0 }, "empty species never consume a foe ball")
end

function T.balls_restart_the_second_paired_party_at_the_fourth_ball()
  local view = Model.view(
    snapshot(
      {
        [1] = combatant(1, 1, 30, mon("EEVEE", 30, nil)),
        [2] = combatant(2, 1, 0, mon("EEVEE", 0, nil)),
        [4] = combatant(4, 2, 40, mon("RATTATA", 40, nil)),
        [5] = combatant(5, 2, 20, mon("RATTATA", 20, "paralysis")),
        [6] = combatant(6, 3, 40, mon("PIDGEY", 40, nil)),
        [7] = combatant(7, 3, 0, mon("PIDGEY", 0, nil)),
      },
      { 1, 2, 4, 5, 6, 7 },
      {
        [1] = { id = 1, side = 1, controller = "player", roster = { 1, 2 } },
        [2] = { id = 2, side = 2, controller = "trainer:FIRST", roster = { 4, 5 } },
        [3] = { id = 3, side = 2, controller = "trainer:SECOND", roster = { 6, 7 } },
      },
      { 1, 2, 3 }
    ),
    nil,
    nil
  )
  Assert.deepEqual(view.ownBalls, { 1, 2, 0, 0, 0, 0 }, "the lone own roster fills from the first ball")
  Assert.deepEqual(
    view.foeBalls,
    { 1, 3, 0, 1, 2, 0 },
    "the second paired party restarts at the fourth ball"
  )
end

---@param specs table[] lead/reserve descriptions under test preparation
---@return table live party owner holding the described members
local function makeParty(specs)
  local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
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
    local record =
      factory:createNormal(CatalogFixture.normalRequest({ species = spec.species, level = spec.level }))
    record.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    Assert.isTrue(owner:addMon(record), "the live battle needs its party member")
  end
  return owner
end

---@param species string catalog species key under test preparation
---@param level integer battle level under test preparation
---@param seed integer fixed generator state under test preparation
---@return table full mon-domain record
local function foeRecord(species, level, seed)
  local catalog = CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(seed, catalog)
  local record = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = level }))
  record.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  return record
end

function T.live_trainer_battles_commit_foe_party_statuses()
  local party = makeParty({
    { species = "EEVEE", level = 30, seed = 0x11111111 },
    { species = "EEVEE", level = 30, seed = 0x22222222 },
  })
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  local ScenarioFactory = require("libs.hgss.src.battle.HgssBattleScenarioFactory")
  local scenario = ScenarioFactory.fromTrainer({
    id = "balls-live-trainer",
    trainers = {
      {
        id = "balls-live-rival",
        class = 2,
        party = { foeRecord("TOTODILE", 4, 0x5EED0011), foeRecord("CHIKORITA", 4, 0x5EED0012) },
        partyLevels = { 4, 4 },
        prizeMoney = { trainerClass = 2, classRate = 4 },
        aiPasses = {},
      },
    },
  }, {
    party = party,
    player = { trainerId = 99, trainerName = "MINT", language = "french", trainerClassKey = "PKMN_TRAINER_ETHAN" },
  })
  local record = { packets = {} }
  local port = {
    enter = function(_)
      return true
    end,
    present = function(packet)
      record.packets[#record.packets + 1] = packet
    end,
    ready = function()
      return true
    end,
    leave = function(_)
      return true
    end,
    dispose = function() end,
  }
  local BattleRuntime = require("game.hgss.src.battle.BattleRuntime")
  local battle = BattleRuntime.new({
    request = { id = "launch-balls-live", kind = "trainer", payload = { trainer = "balls-live-rival" } },
    scenario = scenario,
    party = party,
    bag = bag,
    presentation = port,
    seed = 0x1234ABCD,
  })
  local opening = nil
  for _ = 1, 400 do
    battle:update()
    local current = battle:status()
    if current.phase == "running" and current.request ~= nil then
      opening = current
      break
    end
    Assert.isTrue(current.phase ~= "failed", "the live trainer battle opens its decision")
  end
  local request = assert(opening ~= nil and opening.request, "the live trainer battle asks for its decision")
  local latest = assert(record.packets[#record.packets], "the opening decision delivers its packet")
  Assert.deepEqual(
    latest.after.ownBalls,
    { 1, 1, 0, 0, 0, 0 },
    "the live own gauge packs the committed player party"
  )
  Assert.deepEqual(
    latest.after.foeBalls,
    { 1, 1, 0, 0, 0, 0 },
    "the live foe gauge packs the committed trainer party"
  )
  local actor = assert(request.actors[1], "the opening decision addresses its lead")
  Assert.isTrue(
    battle:submit(SessionFixture.replyFor(request, {
      SessionFixture.attackChoice(actor, 0, SessionFixture.positionTarget(2)),
    })),
    "the opening strike is accepted"
  )
  local fainted = nil
  for _ = 1, 600 do
    battle:update()
    for _, packet in ipairs(record.packets) do
      local foeBalls = type(packet.after) == "table" and packet.after.foeBalls or nil
      if type(foeBalls) == "table" and foeBalls[1] == 2 then
        fainted = foeBalls
      end
    end
    if fainted ~= nil then
      break
    end
    if battle:status().phase ~= "running" then
      break
    end
  end
  Assert.notNil(fainted, "the knockout commits the foe faint ball")
  Assert.deepEqual(
    fainted,
    { 2, 1, 0, 0, 0, 0 },
    "only the fainted foe flips while its partner stays healthy"
  )
end

return { tests = T }
