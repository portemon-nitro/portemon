-- Daily outbreak broadcast and field coherence through the real field
-- runtime and normalized catalogs: the talk bulletin names an actual
-- selected map/species from the authoritative eligible set rather than a
-- seed-derived arbitrary pair, the projection is stable across save/reload
-- and day boundaries, inactive state projects no event, and the encounter
-- catalog exposes the actual applicable method replacements for the selected
-- member. Only host audio, the save root and the render boundary are fakes.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local Fixture = require("tests.support.PokegearJourneyFixture")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local HgssEncounterCatalog = require("libs.hgss.src.encounters.HgssEncounterCatalog")
local LocalClock = require("game.src.LocalClock")
local PokegearBroadcastFixture = require("tests.support.PokegearBroadcastFixture")
local PokegearComposition = require("game.hgss.src.pokegear.PokegearComposition")
local RadioProgram = require("game.hgss.src.pokegear.RadioProgram")

local DERIVED_ASSETS = {}
for _, key in ipairs(Fixture.JOURNEY_ASSETS) do
  DERIVED_ASSETS[#DERIVED_ASSETS + 1] = key
end

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = DERIVED_ASSETS,
    tags = { "pokegear", "encounter", "acceptance" },
  },
  tests = {},
}

local ROUTE_29 = "MAP_ROUTE_29"

---@return table<integer, table>
local function talkBanks()
  local codes, nextCode = {}, 0x8000
  local function glyph(text)
    local code = codes[text]
    if code == nil then
      nextCode = nextCode + 1
      code = nextCode
      codes[text] = code
    end
    return FieldMessageFixture.glyph(code, text)
  end
  local function line(text)
    return { glyph(text), FieldMessageFixture.eos() }
  end
  local talk = {}
  for id = 0, 40 do
    talk[id + 1] = line("TALK " .. id)
  end
  return { [414] = talk }
end

---@param provider table
---@return table adapter, table requests
local function providerLineAdapter(provider)
  local requests = {}
  local adapter = {}
  function adapter:line(bank, entry, params)
    requests[#requests + 1] = { bank = bank, entry = entry, params = params }
    local acquired, acquireErr = provider:acquireBank(bank)
    assert(acquired ~= nil, "message bank is available: " .. tostring(acquireErr))
    local ok, result = pcall(function()
      local template = assert(provider:get(bank, entry), "message entry is available")
      local formatted = provider:format(template, params or {}, {})
      assert(not formatted.hadUnresolvedSubstitutions, "template substitutions resolve")
      return formatted
    end)
    provider:releaseBank(bank)
    if not ok then
      error(result, 0)
    end
    return result
  end
  return adapter, requests
end

---@param game table
---@return table params, table requests
local function captureTalkBulletin(game)
  local runtime = game.runtime
  local region = assert(runtime.session.currentMap.fieldData.region, "the live map carries its header region"):lower()
  local world = PokegearComposition.radioWorld(
    runtime,
    assert(runtime.pokegearState, "the runtime owns companion state"),
    assert(runtime.pokegearCalendar, "the runtime owns its calendar"),
    region
  )
  local messages, requests = providerLineAdapter(assert(runtime.messageProvider, "the runtime owns its provider"))
  local program = RadioProgram.new({
    catalog = assert(runtime.pokegearCatalog, "the runtime owns its compiled catalog"),
    world = world,
    clock = assert(runtime.localClock, "the runtime owns its clock"),
    random = assert(runtime.pokegearRandom, "the runtime owns companion draw streams"),
    audio = PokegearBroadcastFixture.newAudioStandIn(),
    messages = messages,
    glyphAdvance = PokegearBroadcastFixture.glyphAdvance,
  })
  program:begin(1, "clear")
  local outbreakParams = nil
  for _, request in ipairs(requests) do
    if request.bank == 414 and request.entry == 32 then
      outbreakParams = assert(request.params, "the outbreak line carries its selected values")
    end
  end
  program:endProgram()
  program:dispose()
  return assert(outbreakParams, "the active talk broadcast announces the daily outbreak"), requests
end

---@param runtime table
---@return integer, table
local function worldSectionEntries(runtime)
  local world = assert(runtime.mapLoader and runtime.mapLoader.world, "the field owns its world catalog")
  local sections = {}
  for _, record in ipairs(assert(world.maps, "the world catalog lists maps")) do
    local section = record.mapSectionNativeId
    if type(section) == "number" then
      sections[section] = true
    end
  end
  return sections
end

---@param runtime table
---@param value unknown
---@return integer
local function speciesIdentity(runtime, value)
  if type(value) == "number" then
    return value
  end
  assert(type(value) == "string", "a species value is a native id or semantic key")
  local monCatalog = assert(runtime.monCatalog, "the field runtime owns its mon catalog")
  return assert(monCatalog:species(value).nativeId, "the semantic species key resolves a native identity")
end

-- Seeds the live encounter owner's swarm fact, matching the saved bucket the
-- field runtime restores when an outbreak is active. The owner itself stays
-- the one authoritative source of that fact during the scenario.
---@param runtime table
---@param active boolean
local function setSwarmActive(runtime, active)
  local roamers = assert(runtime.roamerState, "the field owns its encounter state")
  rawset(roamers, "_swarm", active == true)
end

function T.tests.bulletin_projection_save_day_and_field_encounters_share_one_selected_event()
  local versionId = AcceptanceHarness.defaultVersion()
  local banks = {}
  for bankId, messages in pairs(talkBanks()) do
    banks[FieldMessageCache.bankPath(bankId)] = FieldMessageFixture.encode(FieldMessageFixture.bank(bankId, messages))
  end
  local overlay = GeneratedCacheFixture.overlay(versionId, banks)
  local harness = AcceptanceHarness.new({
    generatedView = function()
      return overlay.reader
    end,
  })
  local moment = { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
  local clock = LocalClock.new(function()
    return {
      year = moment.year,
      month = moment.month,
      day = moment.day,
      hour = moment.hour,
      minute = moment.minute,
      second = moment.second,
    }
  end)
  local game = harness:boot({
    versionId = versionId,
    map = ROUTE_29,
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      audioHost = "recording",
      localClock = clock,
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local runtime = game.runtime
    setSwarmActive(runtime, true)
    local state = assert(runtime.pokegearState, "the field owns companion state")
    local calendar = assert(runtime.pokegearCalendar, "the field owns its companion calendar")
    local fixedSeed = 123456789
    state:commitCalendar({
      checkpoint = nil,
      daySerial = nil,
      dailyGroupSeed = fixedSeed,
      outbreakSeed = fixedSeed,
    })

    -- The seed-derived arbitrary pair is not an actual eligible event: the
    -- bulletin must name a real map section and a species present in that
    -- selected member's applicable replacements.
    local outbreakParams = captureTalkBulletin(game)
    local sections = worldSectionEntries(runtime)
    Assert.isTrue(
      sections[outbreakParams.landmark] == true,
      "the talk bulletin names an actual map section, not seed arithmetic (got "
        .. tostring(outbreakParams.landmark)
        .. ")"
    )
    local oldIdentity = state:readDailyIdentity()
    local expectedOldSpecies = (oldIdentity.outbreakSeed % 493) + 1
    Assert.isTrue(
      outbreakParams.species ~= expectedOldSpecies
        or outbreakParams.landmark ~= (math.floor(oldIdentity.outbreakSeed / 493) % 24) + 1,
      "the bulletin must not reuse the retired seed-derived species and landmark pair"
    )

    Assert.notNil(runtime.currentOutbreak, "the field runtime projects its authoritative daily outbreak")
    local selected = assert(runtime:currentOutbreak(), "an active swarm projects a selected outbreak")
    local catalog = assert(runtime.pokegearCatalog, "the runtime owns its compiled catalog")
    local outbreakMaps = assert(catalog.outbreakMaps, "the compiled catalog publishes outbreak map bindings")
    Assert.isTrue(type(outbreakMaps) == "table" and #outbreakMaps > 0, "the real catalog binds eligible maps")
    local previous = nil
    for index, entry in ipairs(outbreakMaps) do
      Assert.equal(entry.memberId >= 0, true, "outbreak map " .. index .. " carries a valid member")
      Assert.isTrue(type(entry.mapSymbol) == "string" and entry.mapSymbol ~= "", "outbreak maps name symbols")
      Assert.isTrue(type(entry.sectionEntry) == "number", "outbreak maps carry section entries")
      if previous ~= nil then
        Assert.isTrue(entry.mapId > previous, "outbreak map bindings are sorted and unique")
      end
      previous = entry.mapId
    end
    local selectedEntry = nil
    for _, entry in ipairs(outbreakMaps) do
      if entry.mapId == selected.mapId then
        selectedEntry = entry
      end
    end
    selectedEntry = assert(selectedEntry, "the selected map is one of the eligible catalog bindings")
    Assert.equal(selected.mapSymbol, selectedEntry.mapSymbol, "projection symbol agrees with catalog binding")
    Assert.equal(selected.memberId, selectedEntry.memberId, "projection member agrees with catalog binding")
    Assert.equal(selected.sectionEntry, selectedEntry.sectionEntry, "projection section agrees with catalog binding")
    Assert.equal(selected.seed, oldIdentity.outbreakSeed, "projection uses the shared daily outbreak seed")
    Assert.isTrue(type(selected.methods) == "table", "projection exposes its applicable method list")
    Assert.equal(outbreakParams.landmark, selected.sectionEntry, "bulletin landmark matches the selected event")
    local announcedSpecies = speciesIdentity(runtime, outbreakParams.species)
    local methodMatch = false
    for _, method in ipairs(selected.methods) do
      if speciesIdentity(runtime, method.species) == announcedSpecies then
        methodMatch = true
      end
    end
    Assert.isTrue(methodMatch, "the announced species is one of the selected event's applicable replacements")

    -- The real normalized encounter catalog exposes actual replacement facts
    -- for the selected member and a second distinct member, with no invented
    -- advertisement species.
    local compiledEncounters = assert(BattleDataCache.loadEncounters(runtime.cacheFs), "compiled encounters load")
    local encounterCatalog = HgssEncounterCatalog.new(compiledEncounters)
    Assert.notNil(encounterCatalog.swarmOptions, "the encounter catalog exposes actual swarm options")
    local selectedOptions = assert(encounterCatalog:swarmOptions(selected.memberId, versionId))
    Assert.isTrue(#selectedOptions > 0, "at least one actual replacement applies to the selected member")
    for _, option in ipairs(selectedOptions) do
      Assert.isTrue(
        option.method == "land"
          or option.method == "surf"
          or option.method == "old_rod"
          or option.method == "good_rod"
          or option.method == "super_rod",
        "swarm options name supported field methods"
      )
      Assert.isTrue(option.species ~= nil and option.species ~= "NONE", "swarm options name real species")
    end
    local otherMember = nil
    for _, entry in ipairs(outbreakMaps) do
      if entry.memberId ~= selected.memberId then
        otherMember = entry.memberId
        break
      end
    end
    Assert.notNil(otherMember, "the catalog carries a second distinct eligible member")
    local otherOptions = assert(encounterCatalog:swarmOptions(assert(otherMember), versionId))
    Assert.isTrue(type(otherOptions) == "table", "another valid member still answers a detached list")
    local invalidSucceeded = pcall(function()
      encounterCatalog:swarmOptions(999, versionId)
    end)
    Assert.isFalse(invalidSucceeded, "invalid member lookups fail rather than returning an empty list")

    -- Actual live sweet-scent preparation on the current map agrees with the
    -- selected map/member admission: only the selected eligible map swaps the
    -- rewritten slots, while every other map keeps its ordinary table.
    local currentMap = assert(runtime.session and runtime.session.currentMap, "the field owns its current map")
    local currentMember = assert(currentMap.fieldData.wildEncounterMemberId, "the current map names its table member")
    local plainTable = encounterCatalog:tableFor(currentMember, {
      timeOfDay = "day",
      swarm = false,
      radio = "none",
      game = versionId,
    })
    local swarmedTable = encounterCatalog:tableFor(currentMember, {
      timeOfDay = "day",
      swarm = true,
      radio = "none",
      game = versionId,
    })
    local expectedSwarm = selected.mapId == currentMap.mapId and selected.memberId == currentMember
    local expectedSpecies = (expectedSwarm and swarmedTable or plainTable).day[1].species
    local grassX, grassZ = nil, nil
    local collision = assert(runtime.runtimeMap.collision, "the live map carries collision")
    for localZ = 0, 255 do
      for localX = 0, 255 do
        if collision:containsLocal(localX, localZ) then
          local cell = collision:getLocal(localX, localZ)
          if not cell.blocked and cell.behavior == 2 then
            local fieldX, fieldZ = FieldCoordinates.localToField(runtime.runtimeMap, localX, localZ)
            grassX, grassZ = fieldX, fieldZ
            break
          end
        end
      end
      if grassX ~= nil then
        break
      end
    end
    Assert.notNil(grassX, "the live route carries a grass tile for the sweet-scent check")
    local originalFieldX, originalFieldZ = runtime.player.fieldX, runtime.player.fieldZ
    runtime.player:setScriptPosition({ fieldX = grassX, fieldZ = grassZ })
    local worldState = assert(runtime.scripts and runtime.scripts.worldState, "the field owns its world state")
    local savedRng = worldState.rng
    worldState.rng = {
      nextRaw = function()
        return 0
      end,
      capture = function()
        return savedRng:capture()
      end,
      serialize = function()
        return savedRng:serialize()
      end,
    }
    local attempt = runtime:attemptSweetScentEncounter()
    worldState.rng = savedRng
    if runtime.pendingEncounterId ~= nil then
      runtime:consumePendingEncounter()
    end
    runtime.player:setScriptPosition({ fieldX = originalFieldX, fieldZ = originalFieldZ })
    Assert.notNil(attempt, "the grass sweet-scent attempt resolves on the live route")
    Assert.equal(attempt.kind, "prepared", "the grass sweet-scent attempt prepares a real encounter")
    Assert.equal(
      attempt.encounter.mons[1].mon.species,
      expectedSpecies,
      "sweet-scent admission matches the selected map and member"
    )

    -- Save and reload preserves the same selected event and seed.
    local selectedMapId = selected.mapId
    local selectedSeed = selected.seed
    Assert.isTrue(Fixture.drainField(game, 480), "the field settles before saving")
    Assert.isTrue(game:snapshot().player.motion == "idle", "the field is stable before saving")
    game:save()
    game:restart()
    game:waitForFieldEntry()
    local reloaded = game.runtime
    local reloadedOutbreak = assert(reloaded:currentOutbreak(), "the reloaded field restores the active outbreak")
    Assert.equal(reloadedOutbreak.seed, selectedSeed, "save/reload keeps the daily outbreak seed")
    Assert.equal(reloadedOutbreak.mapId, selectedMapId, "save/reload keeps the selected outbreak map")

    -- A day boundary advances the shared daily identity and reprojects.
    local reloadedState = assert(reloaded.pokegearState, "the reloaded field owns companion state")
    local checkpoint = assert(reloadedState:readCalendar().checkpoint, "the reloaded calendar carries its checkpoint")
    local advanced = assert(reloaded.pokegearCalendar):observeField({
      year = checkpoint.year,
      month = checkpoint.month,
      day = checkpoint.day + 1,
      hour = checkpoint.hour,
      minute = checkpoint.minute,
      second = checkpoint.second,
    })
    Assert.equal(advanced.dayAdvance, 1, "crossing to the next civil day advances one daily identity")
    moment.year, moment.month, moment.day = checkpoint.year, checkpoint.month, checkpoint.day + 1
    moment.hour, moment.minute, moment.second = checkpoint.hour, checkpoint.minute, checkpoint.second
    local nextOutbreak = assert(reloaded:currentOutbreak(), "the next day still selects an outbreak while active")
    Assert.equal(
      nextOutbreak.seed,
      reloadedState:readDailyIdentity().outbreakSeed,
      "the next day projects through the shared daily identity"
    )
    Assert.isTrue(nextOutbreak.seed ~= selectedSeed, "a day boundary changes the shared outbreak seed")
    local nextBulletinParams = captureTalkBulletin(game)
    Assert.equal(
      nextBulletinParams.landmark,
      nextOutbreak.sectionEntry,
      "the bulletin after the day boundary agrees with the new selected event"
    )

    -- Deactivating the field owner removes the projected event; reactivating
    -- projects the same shared identity again.
    setSwarmActive(reloaded, false)
    Assert.isNil(reloaded:currentOutbreak(), "an inactive outbreak projects no event")
    setSwarmActive(reloaded, true)
    local restored = assert(reloaded:currentOutbreak(), "reactivating the outbreak projects an event")
    Assert.equal(restored.seed, nextOutbreak.seed, "reactivation never rerolls the shared daily identity")
  end, debug.traceback)
  game:close()
  pcall(function()
    GeneratedCacheFixture.close(overlay)
  end)
  if not ok then
    error(err, 0)
  end
end

return T
