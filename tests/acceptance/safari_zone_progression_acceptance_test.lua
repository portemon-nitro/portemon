-- Baoba progression through the production field composition: an
-- eligible aging scan publishes its changed-area list to the phone
-- owner (through the daily dispatcher and through the deferred flush
-- on visit exit), an unchanged eligible scan clears it, the live
-- arrangement read resolves the stored ids to localized names after
-- the trigger bit is consumed, and the challenge host reads caught
-- provenance from the live party. Boots stop before GPU rendering.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldState = require("game.hgss.src.field.FieldState")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local LocalClock = require("game.src.LocalClock")
local SafariZone = require("libs.hgss.src.field.SafariZone")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map:173",
      "map-data:173",
      "map:357",
      "map-data:357",
      "script-member:119",
      "script-member:120",
      "script-member:262",
      "message-bank:135",
      "message-bank:435",
      "message-bank:427",
      "message-bank:428",
      "message-bank:3",
    },
    tags = { "field", "safari", "acceptance" },
  },
  tests = {},
}

for index = 20, 91 do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "field-cell:212-" .. index
end
for _, index in ipairs({ 0, 1, 2, 3, 4, 5, 9, 10, 14, 15, 16, 17, 18, 19 }) do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "field-cell:212-" .. index
end

local INTERIOR = "MAP_SAFARI_ZONE_ENTRANCE_INTERIOR"
local EXTERIOR = "MAP_SAFARI_ZONE_ENTRANCE_EXTERIOR"
local TRIGGER_6 = "gear.trigger.6"
local METHODS = { "land", "surf", "oldRod", "goodRod", "superRod" }

---@param options table boot options: money, clockSample
---@param fn fun(game: table)
local function withGame(options, fn)
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = {
          mapSymbol = INTERIOR,
          fieldX = 4,
          fieldZ = 5,
          facing = "north",
        },
        profile = { money = options.money or 3000, trainerId = 0 },
        worldState = FieldEventState.new(),
      })
    end,
  })
  local fieldOptions = { recordingScriptHosts = true }
  if options.clockSample ~= nil then
    local sample = options.clockSample
    fieldOptions.localClock = LocalClock.new(function()
      return sample
    end)
  end
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = INTERIOR,
    save = "fresh",
    fieldOptions = fieldOptions,
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.isNil(game.runtime.errorText, "the production field must remain healthy: " .. tostring(game.runtime.errorText))
    Assert.equal(game:renderAttempts(), 0, "the safari progression journey must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function giveLead(game)
  if game.runtime.monService:partyCount() == 0 then
    Assert.isTrue(
      game.runtime.monService:giveMon({ species = "CHIKORITA", level = 5 }),
      "setup lead joins through the live mon owner"
    )
  end
end

local function pressActionKey(game)
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
end

local function pressDirectionKey(game, direction)
  game.runtime:press(direction)
  game:step()
  game.runtime:release(direction)
end

local function scriptFaults(game)
  local faults = {}
  for _, record in ipairs(game:recordsNamed("script.error")) do
    local payload = record.payload or {}
    faults[#faults + 1] = tostring(payload.scriptId) .. ": " .. tostring(payload.message)
  end
  return faults
end

local function driveUntil(game, label, desiredChoice, predicate)
  for _ = 1, 1200 do
    local snapshot = game:snapshot()
    local faults = scriptFaults(game)
    if #faults > 0 then
      error(label .. ": the retail script faulted: " .. faults[1], 0)
    end
    if game.runtime.errorText ~= nil then
      error(label .. ": the field faulted: " .. tostring(game.runtime.errorText), 0)
    end
    if predicate(snapshot) then
      return snapshot
    end
    local choice = game:contextChoiceStatus()
    if choice ~= nil and choice.state == "active" then
      if choice.selected ~= desiredChoice then
        pressDirectionKey(game, (choice.selected or 0) < desiredChoice and "south" or "north")
      else
        pressActionKey(game)
      end
    elseif snapshot.dialogue.modal then
      pressActionKey(game)
    else
      game:step()
    end
  end
  error(label .. ": timed out driving the retail script", 0)
end

local function fieldReady(game, snapshot)
  return not snapshot.fieldLocked
    and not snapshot.dialogue.modal
    and snapshot.transition.phase == "idle"
    and snapshot.mapEntryStage == nil
end

local function enterZone(game)
  giveLead(game)
  game:pressAction()
  return driveUntil(game, "paid reception admission", 0, function(snapshot)
    return snapshot.mapSymbol == EXTERIOR and game.runtime.safariZone:isActive() and fieldReady(game, snapshot)
  end)
end

local function menuHostPhase(game)
  return game.runtime.applicationHost:status().phase
end

local function openMenu(game)
  game.runtime:pressMenu()
  game:step()
  game.runtime:releaseMenu()
  game:advanceUntil("the field menu opens", function()
    return menuHostPhase(game) == FieldApplicationHost.PHASES.menu
  end, 120)
  return assert(game.runtime.applicationHost:status().menu, "the open field menu exposes its controller status")
end

local function menuAction(status, id)
  for _, action in ipairs(status.actions) do
    if action.id == id then
      return action
    end
  end
  return nil
end

local function cursorActionId(game)
  local status = assert(game.runtime.applicationHost:status().menu)
  for _, action in ipairs(status.actions) do
    if action.position == status.selectedPosition then
      return action.id
    end
  end
  error("the menu cursor resolves to no drawn action", 0)
end

local function focusAction(game, id)
  local state = setmetatable({
    runtime = {
      input = game.runtime.input,
      actionKeys = game.runtime.actionKeys,
      cancelKeys = game.runtime.cancelKeys,
      menuKeys = game.runtime.menuKeys,
    },
  }, FieldState)
  local status = assert(game.runtime.applicationHost:status().menu)
  for _ = 1, #status.actions + 1 do
    if cursorActionId(game) == id then
      return
    end
    state:keypressed("s")
    game:step()
    state:keyreleased("s")
  end
  error("the menu never focuses " .. id, 0)
end

local function confirmFocused(game)
  game.runtime.input:pressAction("key:return")
  game:step()
  game.runtime.input:releaseAction("key:return")
end

local function retireConfirmed(game)
  local status = openMenu(game)
  Assert.notNil(menuAction(status, "vanilla.retire"), "Retire is drawn in the visit menu")
  focusAction(game, "vanilla.retire")
  confirmFocused(game)
  game:advanceUntil("confirming Retire closes the menu into its script", function()
    return menuHostPhase(game) ~= FieldApplicationHost.PHASES.menu
  end, 240)
  local seenRetireScript = false
  return driveUntil(game, "the retire script settles", 0, function(snapshot)
    if snapshot.fieldLocked or snapshot.dialogue.modal or game:contextChoiceStatus() ~= nil then
      seenRetireScript = true
    end
    return seenRetireScript and fieldReady(game, snapshot)
  end)
end

-- The morning encounter records of every slot and method, serialized
-- for change detection over a cloned zone.
---@param zone table
---@return string
local function morningFingerprint(zone)
  local parts = {}
  for slot = 0, 5 do
    for _, method in ipairs(METHODS) do
      for _, entry in ipairs(zone:encounterSlots(slot, method, "morning")) do
        parts[#parts + 1] = entry.species .. ":" .. entry.minLevel .. ":" .. entry.maxLevel
      end
    end
  end
  return table.concat(parts, ",")
end

-- A detached clone of the live zone over the same compiled tables, so
-- setup probing never ages the live zone.
---@param game table
---@return table clone
local function cloneZone(game)
  local data = game.runtime._encounterCatalog:safariData()
  return SafariZone.new({
    saved = game.runtime.safariZone:capture(),
    encounterData = { areas = data.areas },
    objectData = data.objects,
    trainerId = game.runtime.playerData.profile.trainerId,
  })
end

-- Finds the first day from the clone's current ages whose morning
-- tables change, and the changed types that day reports.
---@param clone table
---@return integer days, integer[] changedAreas
local function findCrossing(clone)
  local before = morningFingerprint(clone)
  for day = 1, 160 do
    local result = clone:advanceDays(1)
    local now = morningFingerprint(clone)
    if now ~= before then
      Assert.isTrue(#result.changedAreas > 0, "setup: the crossing day reports its changed areas")
      return day, result.changedAreas
    end
    before = now
  end
  error("setup: no morning crossing within 160 days for the configured objects", 0)
end

-- Finds a positive run of days over which no morning table changes.
---@param clone table
---@return integer days
local function findQuietRun(clone)
  local before = morningFingerprint(clone)
  for day = 1, 60 do
    clone:advanceDays(1)
    if morningFingerprint(clone) ~= before then
      return day - 1
    end
  end
  return 60
end

-- Unlocks objects and fills every slot with thirty plains objects
-- through the zone owner's own commit path, so at least one morning
-- table crosses its bonus threshold as the areas age (the probe
-- finds the exact day over the compiled tables).
---@param game table
local function configureObjects(game)
  local zone = game.runtime.safariZone
  if zone:capture().unlockLevel == 0 then
    zone:addUnlockLevel(1)
  end
  local set = zone:personalSet()
  for slotIndex = 1, 6 do
    local objects = set.areas[slotIndex].objects
    for index = 1, 30 do
      objects[index] = { id = 0, x = index - 1, y = 0, z = 10 }
    end
  end
  zone:commitPersonalSet(set)
end

---@param game table
---@param age integer
local function setAllAges(game, age)
  local zone = game.runtime.safariZone
  local set = zone:personalSet()
  for areaType in pairs(set.ages) do
    set.ages[areaType] = age
  end
  zone:commitPersonalSet(set)
end

function T.tests.deferred_days_published_on_exit_reach_the_phone_owner()
  withGame({}, function(game)
    configureObjects(game)
    local days, expected = findCrossing(cloneZone(game))
    enterZone(game)
    local zone = game.runtime.safariZone
    zone:advanceDays(days)
    retireConfirmed(game)
    Assert.deepEqual(
      zone:capture().sets[1].ages[0],
      days,
      "exit applied the deferred days exactly once"
    )
    local phone = game.runtime.pokegearState:readPhone()
    Assert.deepEqual(phone.safariAreas, expected, "the exit flush published the changed area types")
    Assert.equal(phone.triggers[TRIGGER_6], true, "the exit flush raised the new-encounter trigger")
  end)
end

-- Advances the scripted civil sample by whole days, rolling months
-- and years (2024 is a leap year) so the local clock stays valid.
---@param sample table
---@param days integer
local function advanceSample(sample, days)
  local monthLengths = { 31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
  for _ = 1, days do
    sample.day = sample.day + 1
    if sample.day > monthLengths[sample.month] then
      sample.day = 1
      sample.month = sample.month + 1
      if sample.month > 12 then
        sample.month = 1
        sample.year = sample.year + 1
        monthLengths[2] = 28
      end
    end
  end
end

function T.tests.daily_scans_publish_then_clear_the_phone_payload()
  local sample = { year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 }
  withGame({ clockSample = sample }, function(game)
    configureObjects(game)
    local days, expected = findCrossing(cloneZone(game))
    setAllAges(game, days - 1)
    -- Settle the first clock sample as the calendar checkpoint, then
    -- step one civil day through the production daily dispatcher.
    game:step()
    game:step()
    advanceSample(sample, 1)
    game:advanceUntil("the daily scan ages the zone", function()
      return game.runtime.safariZone:capture().sets[1].ages[0] == days
    end, 600)
    local phone = game.runtime.pokegearState:readPhone()
    Assert.deepEqual(phone.safariAreas, expected, "the daily scan published the changed area types")
    Assert.equal(phone.triggers[TRIGGER_6], true, "the daily scan raised the new-encounter trigger")

    local quiet = findQuietRun(cloneZone(game))
    Assert.isTrue(quiet >= 1, "setup: a quiet run follows the crossing")
    advanceSample(sample, quiet)
    game:advanceUntil("the quiet daily scan ages the zone", function()
      return game.runtime.safariZone:capture().sets[1].ages[0] == days + quiet
    end, 600)
    phone = game.runtime.pokegearState:readPhone()
    Assert.deepEqual(phone.safariAreas, {}, "an unchanged eligible scan clears the payload")
    Assert.isNil(phone.triggers[TRIGGER_6], "an unchanged eligible scan clears the trigger")
  end)
end

function T.tests.the_arrangement_reads_rom_names_after_trigger_consumption()
  withGame({}, function(game)
    local calls = assert(game.runtime.incomingCalls, "the production field owns its incoming-call coordinator")
    calls:publishSafariArrangement({ 6, 0 })
    local state = assert(game.runtime.pokegearState)
    Assert.equal(state:readPhone().triggers[TRIGGER_6], true, "publication raised the trigger")

    local provider = assert(game.runtime.messageProvider, "the production field owns its message provider")
    local bank, acquireError = provider:acquireBank(428)
    Assert.notNil(bank, "the prepared area-name bank is available: " .. tostring(acquireError))
    local function expectedName(areaId)
      local template, readError = provider:get(428, areaId)
      Assert.notNil(template, "the area-name bank publishes entry " .. areaId .. ": " .. tostring(readError))
      return provider:format(template, {}, {}).text
    end
    local expected = { count = 2, names = { expectedName(6), expectedName(0) } }
    provider:releaseBank(428)

    local world = calls._world
    Assert.isTrue(
      type(world) == "table" and type(world.read) == "function",
      "the production incoming calls carry the phone world context"
    )
    Assert.deepEqual(world:read("safari.arrangement"), expected, "stored ids resolve to their rom area names")
    state:setTrigger(TRIGGER_6, false)
    Assert.deepEqual(
      world:read("safari.arrangement"),
      expected,
      "the arrangement still reads after its trigger bit was consumed"
    )
  end)
end

function T.tests.the_challenge_host_reads_live_party_provenance()
  withGame({}, function(game)
    enterZone(game)
    local mons = game.runtime.monService
    Assert.isTrue(mons:giveMon({ species = "GEODUDE", level = 5 }), "the caught geodude joins through the mon owner")
    local mon = mons:partyMon(mons:partyCount() - 1)
    local host = assert(game.runtime.safariScriptHost, "the production field owns its safari script host")
    Assert.isTrue(
      host:challengeCompleted(0),
      "a self-caught geodude met in the zone completes the first challenge probe"
    )
    Assert.isFalse(host:challengeCompleted(1), "a geodude never completes the sandshrew stage")
    Assert.equal(mon.species, "GEODUDE", "the gifted probe mon is the first challenge species")
  end)
end

return T
