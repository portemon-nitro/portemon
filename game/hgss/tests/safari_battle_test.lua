-- Safari visit battles through the shared capture settlement: a caught
-- mon enters normal party or box storage under the safari mode, the ball
-- counter publishes exactly once per admitted receipt, the final ball
-- without a catch warps home, the final ball with a catch returns to the
-- field for the balls-out script, and stale or replayed receipts spend
-- nothing and grant nothing twice.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssBattleCommitter = require("libs.hgss.src.battle.HgssBattleCommitter")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")

local T = {}

local loadZoneOk, SafariZone = pcall(require, "libs.hgss.src.field.SafariZone")
local loadSaveOk, SafariZoneSave = pcall(require, "libs.hgss.src.save.SafariZoneSave")

local function zoneModule()
  Assert.isTrue(
    loadZoneOk and SafariZone ~= nil,
    "a safari zone owner exists at libs.hgss.src.field.SafariZone owning the visit counter and receipt admission"
  )
  return SafariZone
end

local function saveModule()
  Assert.isTrue(
    loadSaveOk and SafariZoneSave ~= nil,
    "a safari save owner exists at libs.hgss.src.save.SafariZoneSave seeding the persisted bucket"
  )
  return SafariZoneSave
end

local function slot(species, level)
  return { species = species, level = level, minLevel = level, maxLevel = level }
end

local function band(firstSpecies, firstLevel)
  local slots = {}
  local species = { firstSpecies, "TOTODILE", "EEVEE", "SHEDINJA" }
  for index = 1, 10 do
    slots[index] = slot(species[(index - 1) % 4 + 1], firstLevel + index - 1)
  end
  return slots
end

local function encounterData()
  local areas = {}
  for areaType = 0, 11 do
    local area = { base = {}, bonus = {} }
    area.base.land = { morning = band("CHIKORITA", 5), day = band("TOTODILE", 6), night = band("EEVEE", 7) }
    area.base.surf = { morning = band("CHIKORITA", 10), day = band("CHIKORITA", 10), night = band("CHIKORITA", 10) }
    area.base.oldRod = { morning = band("CHIKORITA", 3), day = band("CHIKORITA", 3), night = band("CHIKORITA", 3) }
    area.base.goodRod = { morning = band("TOTODILE", 8), day = band("TOTODILE", 8), night = band("TOTODILE", 8) }
    area.base.superRod = { morning = band("EEVEE", 13), day = band("EEVEE", 13), night = band("EEVEE", 13) }
    areas[areaType] = area
  end
  return { areas = areas }
end

---@return table zone on a fresh personal layout
local function newZone()
  local Zone = zoneModule()
  local bucket = saveModule().initial(0)
  bucket.unlockLevel = 1
  local args = { saved = bucket, encounterData = encounterData(), objectData = {}, trainerId = 0 }
  if type(Zone.new) == "function" then
    return Zone.new(args)
  end
  Assert.isTrue(type(Zone.restore) == "function", "the safari zone owner constructs from a saved bucket")
  return Zone.restore(bucket, args)
end

local function fieldOf(record, names)
  for _, name in ipairs(names) do
    if type(record) == "table" and record[name] ~= nil then
      return record[name]
    end
  end
  return nil
end

local function visitIdOf(beginResult)
  if type(beginResult) == "number" or type(beginResult) == "string" then
    return beginResult
  end
  Assert.isTrue(type(beginResult) == "table", "begin publishes a detached visit identity")
  local identity = fieldOf(beginResult, { "visitId", "sessionId", "id", "visit" })
  Assert.isTrue(identity ~= nil, "begin publishes a visit identity")
  return identity
end

local function isRefusal(first, second)
  if first == false or first == nil then
    return true
  end
  if type(first) == "table" and (first.ok == false or first.accepted == false or first.refused == true) then
    return true
  end
  if type(second) == "string" and type(first) ~= "table" then
    return true
  end
  return false
end

local function expectRefused(fn, message)
  local ok, first, second = pcall(fn)
  if ok and not isRefusal(first, second) then
    Assert.isTrue(false, message)
  end
end

local function callOk(fn, message)
  local ok, first, second = pcall(fn)
  Assert.isTrue(ok, message .. ": " .. tostring(first))
  if isRefusal(first, second) and type(first) ~= "table" then
    Assert.isTrue(false, message)
  end
  return first, second
end

---@param result table<string, unknown>
---@return string normalized continuation kind
local function decisionKind(result)
  Assert.isTrue(type(result) == "table", "receipt admission publishes a continuation decision")
  local raw = fieldOf(result, { "kind", "outcome", "state", "result", "action", "continuation" })
  Assert.isTrue(type(raw) == "string", "the continuation decision names its kind")
  local lowered = raw:lower()
  if lowered:find("warp", 1, true) then
    return "warp"
  end
  if lowered:find("storage", 1, true) then
    return "return"
  end
  return "return"
end

---@param result table<string, unknown>
---@return string? the queued field script identity, without its prefix
local function decisionScript(result)
  local raw = fieldOf(result, { "script", "scriptId", "scriptKey", "terminationScript" })
  if type(raw) ~= "string" then
    return nil
  end
  return (raw:gsub("^std_", ""))
end

local function ballsOf(zone, result)
  local fromResult = type(result) == "table" and fieldOf(result, { "safariBallsRemaining", "ballsRemaining", "balls" })
  if fromResult ~= nil then
    return fromResult
  end
  Assert.isTrue(type(zone.safariBalls) == "function", "the zone publishes its remaining safari balls")
  return zone:safariBalls()
end

---@return HgssMonService, table mon factory
local function makeService(partySize)
  local catalog = CatalogFixture.makeCatalog()
  local service = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x5A17B001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0x5A17B002, catalog)
  local species = { "CHIKORITA", "TOTODILE", "EEVEE", "PICHU", "SHEDINJA", "CHIKORITA" }
  for slot = 1, partySize or 1 do
    local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species[slot] }))
    Assert.isTrue(service:addMon(mon), "fixture mon joins the party")
  end
  return service, factory
end

-- Runs one real safari capture through the shared committer and returns
-- its receipt, annotated with the visit identity and the counter the
-- battle published, exactly as the field composition hands it over.
---@param service table party owner
---@param factory table mon factory
---@param launchId string
---@param visitId unknown
---@param ballsRemaining integer
---@return table receipt
local function caughtReceipt(service, factory, launchId, visitId, ballsRemaining)
  local caught = factory:createNormal(CatalogFixture.normalRequest({ species = "EEVEE", level = 7 }))
  local prepared = HgssBattleCommitter.prepare({
    outcome = { id = launchId, result = "capture", mode = "safari" },
    mode = "safari",
    partyOwner = service,
    partyUpdates = {},
    captures = { { captureId = launchId, success = true, mon = caught } },
  })
  local receipt = HgssBattleCommitter.commit(prepared)
  receipt.visitId = visitId
  receipt.mode = "safari"
  receipt.safariBallsRemaining = ballsRemaining
  return receipt, caught
end

local function forgedReceipt(visitId, launchId, ballsRemaining)
  return {
    outcomeId = launchId,
    visitId = visitId,
    mode = "safari",
    placements = {},
    safariBallsRemaining = ballsRemaining,
  }
end

-- A catch on the final ball commits to the party through the shared
-- settlement, publishes the spent counter once, and returns to the field
-- for the balls-out script; replaying the receipt grants nothing again.
function T.final_ball_catch_stores_the_mon_and_queues_balls_out()
  local service, factory = makeService(1)
  local zone = newZone()
  local visitId = visitIdOf(callOk(function()
    return zone:begin(0)
  end, "beginning a safari visit succeeds"))
  Assert.equal(zone:safariBalls(), 30, "a visit opens with thirty safari balls")
  expectRefused(function()
    return zone:begin(0)
  end, "a second visit cannot begin over the live one")
  Assert.equal(zone:safariBalls(), 30, "the refused begin spends no balls")

  local receipt = caughtReceipt(service, factory, "safari-launch-final", visitId, 0)
  Assert.equal(#receipt.placements, 1, "the safari capture receives a storage placement")
  Assert.equal(receipt.placements[1].destination, "party", "the catch enters the party first")
  Assert.isNil(receipt.candidates, "a safari catch is never a detached candidate")

  local decision = callOk(function()
    return zone:acceptBattleReceipt(receipt)
  end, "the final-ball catch receipt is admitted")
  Assert.equal(decisionKind(decision), "return", "a final-ball catch returns to the field")
  Assert.equal(decisionScript(decision), "safari_balls_out", "the balls-out script closes the visit")
  Assert.equal(ballsOf(zone, decision), 0, "the spent final ball publishes once")
  Assert.equal(service:partyCount(), 2, "the caught mon joins the party exactly once")
  Assert.equal(service:partyMon(1).species, "EEVEE", "the stored mon is the caught species")

  expectRefused(function()
    return zone:acceptBattleReceipt(receipt)
  end, "replaying the admitted receipt is refused")
  Assert.equal(zone:safariBalls(), 0, "the replay spends no further ball")
  Assert.equal(service:partyCount(), 2, "the replay grants no second mon")
end

-- Ordinary mid-visit outcomes return to the field with no closing script:
-- a catch stores its mon, a flee stores nothing, and the counter tracks
-- each admitted throw once.
function T.nonfinal_catch_and_flee_return_without_termination()
  local service, factory = makeService(1)
  local zone = newZone()
  local visitId = visitIdOf(callOk(function()
    return zone:begin(0)
  end, "beginning a safari visit succeeds"))

  local caught = caughtReceipt(service, factory, "safari-launch-mid", visitId, 29)
  local catchDecision = callOk(function()
    return zone:acceptBattleReceipt(caught)
  end, "a mid-visit catch receipt is admitted")
  Assert.equal(decisionKind(catchDecision), "return", "a mid-visit catch returns to the field")
  Assert.isNil(decisionScript(catchDecision), "a mid-visit catch queues no closing script")
  Assert.equal(ballsOf(zone, catchDecision), 29, "the thrown ball publishes once")
  Assert.equal(service:partyCount(), 2, "the mid-visit catch is stored")

  local fled = callOk(function()
    return zone:acceptBattleReceipt(forgedReceipt(visitId, "safari-launch-fled", 28))
  end, "a flee receipt is admitted")
  Assert.equal(decisionKind(fled), "return", "a flee returns to the field")
  Assert.isNil(decisionScript(fled), "a mid-visit flee queues no closing script")
  Assert.equal(ballsOf(zone, fled), 28, "the flee throw publishes its ball")
  Assert.equal(service:partyCount(), 2, "a flee stores nothing")
end

-- The final ball without a catch spends the visit: the continuation warps
-- out of the zone and queues the entry script that closes the visit from
-- the entrance side, and finishing then clears the counter.
function T.final_ball_without_catch_warps_home()
  local zone = newZone()
  local visitId = visitIdOf(callOk(function()
    return zone:begin(0)
  end, "beginning a safari visit succeeds"))
  local decision = callOk(function()
    return zone:acceptBattleReceipt(forgedReceipt(visitId, "safari-launch-last-miss", 0))
  end, "the final-ball miss receipt is admitted")
  Assert.equal(decisionKind(decision), "warp", "running out of balls without a catch warps out")
  Assert.equal(decisionScript(decision), "safari_enter", "the warp queues the entrance closing script")
  Assert.equal(ballsOf(zone, decision), 0, "the final ball publishes once")

  callOk(function()
    return zone:finish()
  end, "finishing after the warp succeeds")
  Assert.equal(zone:safariBalls(), 0, "finish leaves no balls behind")
  expectRefused(function()
    return zone:finish()
  end, "a visit finishes exactly once")
end

-- Receipts naming another visit, another mode, or an already spent launch
-- are refused without touching the counter, and a previous visit's
-- receipt cannot spend the new visit's balls.
function T.stale_and_foreign_receipts_spend_nothing()
  local service, factory = makeService(1)
  local zone = newZone()
  local visitId = visitIdOf(callOk(function()
    return zone:begin(0)
  end, "beginning a safari visit succeeds"))

  expectRefused(function()
    return zone:acceptBattleReceipt(forgedReceipt("another-visit", "safari-launch-x", 29))
  end, "a receipt from another visit is refused")
  Assert.equal(zone:safariBalls(), 30, "the foreign receipt spends no ball")

  local contestReceipt = forgedReceipt(visitId, "safari-launch-y", 29)
  contestReceipt.mode = "contest"
  expectRefused(function()
    return zone:acceptBattleReceipt(contestReceipt)
  end, "a receipt from another capture mode is refused")
  Assert.equal(zone:safariBalls(), 30, "the foreign-mode receipt spends no ball")

  local caught = caughtReceipt(service, factory, "safari-launch-z", visitId, 29)
  callOk(function()
    return zone:acceptBattleReceipt(caught)
  end, "the genuine receipt is admitted")
  expectRefused(function()
    return zone:acceptBattleReceipt(caught)
  end, "the same launch cannot be admitted twice")
  Assert.equal(zone:safariBalls(), 29, "the replay spends no second ball")
  Assert.equal(service:partyCount(), 2, "the replay grants nothing")

  callOk(function()
    return zone:finish()
  end, "finishing the visit succeeds")
  local nextVisit = visitIdOf(callOk(function()
    return zone:begin(0)
  end, "a new visit begins after finish"))
  expectRefused(function()
    return zone:acceptBattleReceipt(caught)
  end, "the previous visit's receipt is stale in the new visit")
  Assert.equal(zone:safariBalls(), 30, "the stale receipt spends none of the new visit's balls")
  Assert.isTrue(nextVisit ~= nil, "the new visit carries its own identity")
end

-- With a full party the safari catch still settles through normal storage:
-- the shared committer places it in the first free box slot and the visit
-- continues.
function T.full_party_catch_spills_to_the_box()
  local service, factory = makeService(6)
  local zone = newZone()
  local visitId = visitIdOf(callOk(function()
    return zone:begin(0)
  end, "beginning a safari visit succeeds"))
  local receipt = caughtReceipt(service, factory, "safari-launch-box", visitId, 29)
  Assert.equal(#receipt.placements, 1, "the full-party catch receives a placement")
  Assert.equal(receipt.placements[1].destination, "box", "the full-party catch spills to box storage")
  local decision = callOk(function()
    return zone:acceptBattleReceipt(receipt)
  end, "the box-spilled catch receipt is admitted")
  Assert.equal(decisionKind(decision), "return", "a stored catch returns to the field")
  Assert.isNil(decisionScript(decision), "a stored catch queues no closing script while balls remain")
  Assert.notNil(service:boxMon(0, 0), "the caught mon occupies the first box slot")
  Assert.equal(service:boxMon(0, 0).species, "EEVEE", "the boxed mon is the caught species")
end

return { tests = T }
