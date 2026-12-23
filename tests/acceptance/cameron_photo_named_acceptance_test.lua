-- Named and alternate photographer journeys through the real field
-- scripts: gym-leader subjects whose visibility the source map-init
-- scripts gate on phone registration, rematch state, weekday and
-- hour; the two Saffron photographers the weekday alternates; and
-- the Goldenrod Tunnel Rocket-disguise photograph, where the source
-- script wears the costume before the capture and restores the
-- walking avatar after it. Each journey talks to the visible actor,
-- accepts the source offer, and proves the saved record through the
-- production album owner. The capture presentation itself is proven
-- by the town and graphics suites; here the headless preparation
-- seam stands in at the same binding the town journey uses.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local LocalClock = require("game.src.LocalClock")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "audio-bank:700",
      "audio-bank:702",
      "audio-bank:709",
      "message-bank:30",
      "message-bank:47",
      "message-bank:59",
      "message-bank:117",
      "message-bank:256",
      "message-bank:529",
      "map-data:6",
      "map-data:13",
      "map-data:14",
      "map-data:15",
      "map-data:16",
      "map-data:15",
      "map-data:17",
      "map-data:19",
      "map-data:52",
      "map-data:54",
      "map-data:55",
      "map-data:59",
      "map-data:106",
      "map-data:199",
      "map-data:330",
      "map:6",
      "map:13",
      "map:14",
      "map:15",
      "map:16",
      "map:15",
      "map:17",
      "map:19",
      "map:52",
      "map:54",
      "map:55",
      "map:59",
      "map:106",
      "map:199",
      "map:330",
    },
    tags = { "field", "photographer", "acceptance" },
  },
  tests = {},
}

local FLAGS = FieldScriptSymbols.flagsByName
local FLAG_HIDE_CAMERON = FLAGS.FLAG_HIDE_CAMERON
local FLAG_SAFFRON_SECOND = FLAGS.FLAG_UNK_27F
local FLAG_MORTY_HIDDEN = FLAGS.FLAG_UNK_2CA
local FLAG_SABRINA_HIDDEN = FLAGS.FLAG_UNK_2C9
local FLAG_ROCKET_MIDDLEMAN = FLAGS.FLAG_HIDE_ROCKET_TAKEOVER_2
local FLAG_ROCKET_COSTUME = FLAGS.FLAG_SYS_ROCKET_COSTUME
local FLAG_GAME_CLEAR = FLAGS.FLAG_GAME_CLEAR

-- Native phonebook identities (phone_contacts.h) for the gym-leader
-- subjects; the contact key itself is resolved through the compiled
-- catalog the runtime owns.
local PHONE_SABRINA = 35
local PHONE_MORTY = 37

local function makeClock(state)
  return LocalClock.new(function()
    return {
      year = state.year,
      month = state.month,
      day = state.day,
      hour = state.hour,
      minute = state.minute,
      second = 0,
    }
  end)
end

-- Same headless preparation seam as the town photographer journey:
-- a staged scene lease that becomes ready over a few preparation
-- advances, bound at the runtime's capture-preparation owner.
local function bindHeadlessCapture(runtime)
  local bind = assert(runtime.bindPhotoCapturePreparation, "the field runtime binds the capture preparation lease")
  bind(runtime, function()
    local scene = { phase = "idle", progress = 0 }
    function scene:request(_photo, _mode)
      self.phase = "pending"
      self.progress = 0
    end
    function scene:advance(_workUnits)
      self.progress = self.progress + 1
      if self.progress >= 3 and self.phase == "pending" then
        self.phase = "ready"
      end
    end
    function scene:status()
      return { phase = self.phase }
    end
    function scene:takeReady()
      if self.phase ~= "ready" then
        return nil
      end
      return { viewport = { x = 0, y = 0, width = 256, height = 192 }, subjects = {} }
    end
    function scene:setCaptureTime(_seconds) end
    function scene:cancel()
      self.phase = "cancelled"
    end
    function scene:dispose()
      self.phase = "disposed"
    end
    local lease = { scene = scene }
    function lease:prepare(_workUnits)
      scene:advance()
      return scene:status()
    end
    function lease:status()
      return scene:status()
    end
    function lease:release()
      scene:dispose()
      return nil
    end
    return lease
  end)
end

local function settleToIdle(game)
  game:advanceUntil("the field returns to ordinary control", function(snapshot)
    return snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal
  end, 1200)
end

-- Boots one map beside its photographer, with the mutable clock
-- state shared so a journey can cross a weekday by mutating the
-- same table the LocalClock owner reads.
local function bootJourney(mapSymbol, spawn, clockState, opts)
  opts = opts or {}
  local baseFactory = AcceptanceHarness.new().gameFactory
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId, requestedMap)
      local flags = {}
      for _, flagId in ipairs(opts.flags or {}) do
        flags[flagId] = true
      end
      local game = FinalizedGameFixture.build(versionId, {
        location = {
          mapSymbol = requestedMap,
          fieldX = spawn.fieldX,
          fieldZ = spawn.fieldZ,
          facing = "north",
        },
        worldState = FieldEventState.new({ flags = flags }),
      })
      if opts.mons ~= nil then
        game.mons = opts.mons
      end
      local _ = baseFactory
      return game
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = mapSymbol,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true, localClock = makeClock(clockState) },
  })
  bindHeadlessCapture(game.runtime)
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    settleToIdle(game)
  end, debug.traceback)
  if not ok then
    game:close()
    error(err, 0)
  end
  return game
end

local function giveLivingLead(game, species)
  local mons = assert(game.runtime.monService, "the field runtime owns the live party service")
  Assert.isTrue(mons:giveMon({ species = species, level = 12 }), "the party gains its living lead")
end

-- An egg ahead of the living lead: the special rows stage only the
-- first living non-egg party member, so the saved party proves the
-- lead search skipped the egg slot.
local function giveEggThenLivingLead(game, eggSpecies, leadSpecies)
  local mons = assert(game.runtime.monService, "the field runtime owns the live party service")
  Assert.isTrue(mons:giveEgg({ species = eggSpecies, locationOffset = 14 }), "the party gains an egg in the first slot")
  Assert.isTrue(mons:giveMon({ species = leadSpecies, level = 12 }), "the party gains its living lead behind the egg")
end

local function contactKeyByPhoneId(game, phoneId)
  local catalog = assert(game.runtime.pokegearCatalog, "the field runtime owns the phone catalog")
  for _, record in ipairs(assert(catalog.contacts, "the phone catalog carries its contacts")) do
    local entry = record --[[@as table<string, unknown>]]
    if entry.id == phoneId then
      return assert(entry.key, "the catalogued contact carries its key")
    end
  end
  error("the phone catalog carries no contact for phonebook id " .. phoneId, 0)
end

local function registeredContactKeys(game)
  local phone = assert(game.runtime.pokegearState, "the runtime owns the phone state"):readPhone()
  local keys = {}
  for key in pairs(assert(phone.contacts, "the phone carries its contacts")) do
    keys[key] = true
  end
  return keys
end

-- Seeds registration through the durable phone owner, then re-runs
-- the map's own init script so the source eligibility branches
-- (registered, rematch, weekday, hour) decide visibility exactly as
-- a map entry after registration would.
local function registerAndReinit(game, phoneId, initScriptId)
  local state = assert(game.runtime.pokegearState, "the runtime owns the phone state")
  state:registerContact(contactKeyByPhoneId(game, phoneId))
  game:startScript(initScriptId)
  settleToIdle(game)
end

local function actorForFlag(game, flagId, eventX, eventZ)
  local runtimeMap = game.runtime.runtimeMap
  for _, event in ipairs(runtimeMap.fieldData.events.objects) do
    if event.eventFlag == flagId and (eventX == nil or (event.x == eventX and event.z == eventZ)) then
      local actorId = "map:" .. runtimeMap.mapId .. ":object:" .. event.objectEventId
      local actor = game:actor(actorId)
      if actor ~= nil then
        return actorId, actor
      end
    end
  end
  error("no visible actor carries hide flag " .. tostring(flagId), 0)
end

local function choiceOpen(game)
  local dialogueHost = game.runtime.scripts.dialogueHost
  return game:contextChoiceStatus() ~= nil or (dialogueHost ~= nil and dialogueHost:yesNoPresentation() ~= nil)
end

-- Faults are asserted before the ended return so a fault recorded
-- in the same tick as completion can never mask itself.
local function driveToScriptEnd(game, scriptId, onTick)
  local endedBefore = #game:recordsForScript(scriptId, "script.ended")
  for _ = 1, 12000 do
    local faults = game:recordsForScript(scriptId, "script.error")
    Assert.equal(
      #faults,
      0,
      "the interaction must not fault; got "
        .. tostring(faults[1] and faults[1].payload and faults[1].payload.code)
        .. " message="
        .. tostring(faults[1] and faults[1].payload and faults[1].payload.message)
        .. " bank="
        .. tostring(
          faults[1]
            and faults[1].payload
            and (faults[1].payload.bankId or (faults[1].payload.context and faults[1].payload.context.bankId))
        )
    )
    if #game:recordsForScript(scriptId, "script.ended") > endedBefore then
      return
    end
    if onTick ~= nil then
      onTick()
    end
    if choiceOpen(game) or game:snapshot().dialogue.modal then
      game:pressAction()
    else
      game:step()
    end
  end
  error("the interaction never finished", 0)
end

local function talkToActor(game, actorId)
  local sides = {
    { dx = 0, dz = 1, face = "north" },
    { dx = 0, dz = -1, face = "south" },
    { dx = 1, dz = 0, face = "west" },
    { dx = -1, dz = 0, face = "east" },
  }
  for _, side in ipairs(sides) do
    -- Wandering subjects move between attempts, so every side
    -- starts from the actor's live tile, never a stale snapshot.
    local actor = assert(game:actor(actorId), "the subject stays on the map")
    local reached = pcall(game.moveTo, game, { fieldX = actor.fieldX + side.dx, fieldZ = actor.fieldZ + side.dz })
    if reached then
      game:face(side.face)
      game:pressAction()
      local started = false
      for _ = 1, 90 do
        local snapshot = game:snapshot()
        if snapshot.fieldLocked or snapshot.dialogue.modal then
          started = true
          break
        end
        game:step()
      end
      if started then
        local scriptId = game:interaction().scriptId
        Assert.notNil(scriptId, "the interaction starts its generated script")
        return scriptId
      end
    end
  end
  error("the player never started the interaction", 0)
end

local function shutterEffectCount(game)
  local count = 0
  for _, effect in ipairs(game:hostEffects()) do
    if tostring(effect):find("SHUTTER", 1, true) ~= nil then
      count = count + 1
    end
  end
  return count
end

local function photoRow(game, photoId)
  local manifest = assert(game.runtime.partyMenu.pcManifest, "capture borrows the compiled PC manifest")
  local rows = assert(
    assert(manifest.photoAlbum, "the manifest carries the photo album").photoLocations,
    "the manifest carries the photo rows"
  )
  return assert(rows[photoId], "the manifest carries photo row " .. photoId)
end

local function savedRecord(game)
  local album = assert(game.runtime.photoAlbum, "the field runtime owns the photo album")
  Assert.equal(album:usedCount(), 1, "the journey saves exactly one photograph")
  return assert(album:get(0), "the photograph occupies the first slot")
end

local function assertSpecialRecord(game, photoId, leadSpecies)
  local record = savedRecord(game)
  local row = photoRow(game, photoId)
  Assert.equal(record.mapSymbol, row.mapSymbol, "the record keeps the source row map")
  Assert.equal(record.subjectSprite, row.subjectSprite, "the record carries the named subject")
  Assert.equal(record.sourcePartyCount, 1, "a special row stages the subject and the lead only")
  Assert.equal(
    assert(record.party[1]).species,
    leadSpecies,
    "the special row stages the first living lead, skipping the egg slot"
  )
  return record
end

local function runJourney(game, fn)
  local ok, err = xpcall(fn, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

function T.tests.morty_unregistered_tuesday_offers_registration_without_a_capture()
  -- 2024-02-27 is a Tuesday: with the game cleared and no rematch on
  -- offer, the source init script shows Morty on Monday/Tuesday and
  -- the interaction offers phone registration instead of a photo.
  local clock = { year = 2024, month = 2, day = 27, hour = 12, minute = 10 }
  local game = bootJourney("MAP_BELLCHIME_TOWER", { fieldX = 30, fieldZ = 12 }, clock, {
    flags = { FLAG_GAME_CLEAR },
  })
  runJourney(game, function()
    giveLivingLead(game, "CHIKORITA")
    Assert.isFalse(
      game.runtime.scripts.worldState:isFlagSet(FLAG_MORTY_HIDDEN),
      "the Tuesday init branch shows the unregistered leader"
    )
    local before = registeredContactKeys(game)
    local actorId = actorForFlag(game, FLAG_MORTY_HIDDEN)
    local scriptId = talkToActor(game, actorId)
    driveToScriptEnd(game, scriptId)
    settleToIdle(game)
    local after = registeredContactKeys(game)
    local gained = nil
    for key in pairs(after) do
      if not before[key] then
        Assert.isNil(gained, "the offer registers exactly one new contact")
        gained = key
      end
    end
    Assert.notNil(gained, "accepting the offer registers the leader through the source script")
    Assert.isTrue(
      game.runtime.scripts.worldState:isFlagSet(FLAG_MORTY_HIDDEN),
      "the registration tail hides the leader again"
    )
    Assert.equal(assert(game.runtime.photoAlbum):usedCount(), 0, "registration saves no photograph")
    Assert.equal(shutterEffectCount(game), 0, "registration plays no shutter")
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end)
end

function T.tests.morty_registered_friday_captures_the_special_row_with_the_living_lead()
  -- Friday is the registered leader's weekday: the init script
  -- shows him only then (rematch none), and the interaction goes
  -- straight to the photograph offer.
  local clock = { year = 2024, month = 2, day = 27, hour = 12, minute = 10 }
  local game = bootJourney("MAP_BELLCHIME_TOWER", { fieldX = 30, fieldZ = 12 }, clock, {
    flags = { FLAG_GAME_CLEAR },
  })
  runJourney(game, function()
    giveEggThenLivingLead(game, "TOGEPI", "CYNDAQUIL")
    registerAndReinit(game, PHONE_MORTY, "vanilla.hgss.scr_seq.0022.script_000")
    clock.day = 1
    clock.month = 3
    clock.hour = 12
    clock.minute = 20
    game:startScript("vanilla.hgss.scr_seq.0022.script_000")
    settleToIdle(game)
    Assert.isFalse(
      game.runtime.scripts.worldState:isFlagSet(FLAG_MORTY_HIDDEN),
      "the registered Friday init branch shows the leader"
    )
    local actorId = actorForFlag(game, FLAG_MORTY_HIDDEN)
    local scriptId = talkToActor(game, actorId)
    local sawShutter = false
    driveToScriptEnd(game, scriptId, function()
      if shutterEffectCount(game) >= 1 then
        sawShutter = true
      end
    end)
    settleToIdle(game)
    Assert.isTrue(sawShutter, "the capture plays its shutter sound")
    Assert.equal(shutterEffectCount(game), 1, "the shutter sound plays exactly once")
    local record = assertSpecialRecord(game, 20, "CYNDAQUIL")
    Assert.equal(record.date.weekday, 5, "the record carries the Friday exposure")
    Assert.equal(record.minute, 20, "the record carries the exposure minute")
    Assert.isFalse(
      game.runtime.scripts.worldState:isFlagSet(FLAGS.FLAG_UNK_189),
      "the script clears its guard after the capture"
    )
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end)
end

local function saffronJourney(weekdayClock, hideFlag, photoId, spawn, scriptTail)
  local game = bootJourney("MAP_SAFFRON", spawn, weekdayClock, {})
  runJourney(game, function()
    giveLivingLead(game, "CHIKORITA")
    local actorId = actorForFlag(game, hideFlag)
    local scriptId = talkToActor(game, actorId)
    Assert.isTrue(
      scriptId:find(scriptTail, 1, true) ~= nil,
      "the weekday branch starts its own photographer script, got " .. tostring(scriptId)
    )
    driveToScriptEnd(game, scriptId)
    settleToIdle(game)
    local record = savedRecord(game)
    local row = photoRow(game, photoId)
    Assert.equal(record.mapSymbol, row.mapSymbol, "the record keeps the alternate row map")
    Assert.equal(record.fieldX, row.fieldX, "the record keeps the alternate row position")
    Assert.equal(record.fieldZ, row.fieldZ, "the record keeps the alternate row position")
    Assert.equal(record.icon, row.icon, "the record keeps the alternate row icon")
    Assert.equal(assert(record.party[1]).species, "CHIKORITA", "the record stages the living party lead")
    Assert.equal(shutterEffectCount(game), 1, "the shutter sound plays exactly once")
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end)
end

function T.tests.saffron_monday_captures_photo_52()
  -- Monday-Wednesday the init script clears the first
  -- photographer's hide flag and sets the second one's.
  saffronJourney(
    { year = 2024, month = 2, day = 26, hour = 12, minute = 10 },
    FLAG_HIDE_CAMERON,
    52,
    { fieldX = 7, fieldZ = 24 },
    "scr_seq.0827.script_014"
  )
end

function T.tests.saffron_friday_captures_photo_53()
  -- Friday-Saturday the init script sets the first photographer's
  -- hide flag and clears the second one's.
  saffronJourney(
    { year = 2024, month = 3, day = 1, hour = 12, minute = 10 },
    FLAG_SAFFRON_SECOND,
    53,
    { fieldX = 27, fieldZ = 45 },
    "scr_seq.0827.script_015"
  )
end

function T.tests.rocket_disguise_is_worn_for_photo_10_and_restored_after()
  -- The tunnel middleman's script dresses the player in the Rocket
  -- costume before the capture command and restores the walking
  -- avatar and costume flag after it.
  local clock = { year = 2024, month = 2, day = 28, hour = 12, minute = 10 }
  local game = bootJourney("MAP_GOLDENROD_TUNNEL_B1F", { fieldX = 22, fieldZ = 9 }, clock, {})
  runJourney(game, function()
    giveLivingLead(game, "CHIKORITA")
    local before = game.runtime.playerAvatar:status().durableState
    Assert.isFalse(game.runtime.scripts.worldState:isFlagSet(FLAG_ROCKET_COSTUME), "no costume is worn at entry")
    local actorId = actorForFlag(game, FLAG_ROCKET_MIDDLEMAN, 22, 8)
    local scriptId = talkToActor(game, actorId)
    local sawCostumeDuringCapture = false
    driveToScriptEnd(game, scriptId, function()
      local album = assert(game.runtime.photoAlbum)
      if album:usedCount() >= 1 then
        local record = assert(album:get(0))
        if record.avatarState == "rocket" then
          sawCostumeDuringCapture = true
        end
        Assert.isNil(game.runtime:captureGameSave(), "no save may describe the field during the disguise tail")
      end
    end)
    settleToIdle(game)
    Assert.isTrue(sawCostumeDuringCapture, "the exposure snapshots the Rocket costume avatar")
    local record = savedRecord(game)
    local row = photoRow(game, 10)
    Assert.equal(record.avatarState, "rocket", "the saved record keeps the costume avatar")
    Assert.equal(record.mapSymbol, row.mapSymbol, "the record keeps the tunnel row map")
    Assert.equal(record.icon, row.icon, "the record keeps the tunnel row icon")
    Assert.equal(
      game.runtime.playerAvatar:status().durableState,
      before,
      "the source tail restores the walking avatar after the capture"
    )
    Assert.isFalse(
      game.runtime.scripts.worldState:isFlagSet(FLAG_ROCKET_COSTUME),
      "the source tail clears the costume flag after the capture"
    )
    Assert.equal(shutterEffectCount(game), 1, "the shutter sound plays exactly once")
    -- Retail moves the player back after the exposure but never
    -- moves Cameron back: he stays at (18,10) facing north (the
    -- defined return movement is unused) until the map reloads.
    local middleman = assert(game:actor(actorId), "the middleman stays resident after the capture")
    Assert.equal(middleman.fieldX, 18, "Cameron ends on his photo tile, never moved back")
    Assert.equal(middleman.fieldZ, 10, "Cameron ends on his photo tile, never moved back")
    Assert.equal(middleman.facing, "north", "Cameron keeps his photo facing")
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end)
end

function T.tests.sabrina_registered_monday_captures_the_special_row()
  -- A registered leader with no rematch on offer appears on Monday;
  -- the dockside interaction takes the direct photo offer.
  local clock = { year = 2024, month = 2, day = 26, hour = 12, minute = 10 }
  local game = bootJourney("MAP_SS_AQUA_OLIVINE_PORT_EXTERIOR", { fieldX = 18, fieldZ = 23 }, clock, {})
  runJourney(game, function()
    giveEggThenLivingLead(game, "TOGEPI", "CHIKORITA")
    registerAndReinit(game, PHONE_SABRINA, "vanilla.hgss.scr_seq.0153.script_005")
    -- Sabrina was hidden at entry (unregistered), and retail flag
    -- writes never create live map objects mid-map: her actor only
    -- becomes resident when a fresh boot enters the map with the
    -- cleared flag already saved, exactly as after a warp re-entry.
    -- Restarting captures that saved state and re-enters the map.
    game:restart()
    bindHeadlessCapture(game.runtime)
    game:waitForFieldEntry()
    settleToIdle(game)
    Assert.isFalse(
      game.runtime.scripts.worldState:isFlagSet(FLAG_SABRINA_HIDDEN),
      "the registered Monday init branch shows the leader"
    )
    local actorId = actorForFlag(game, FLAG_SABRINA_HIDDEN)
    local scriptId = talkToActor(game, actorId)
    driveToScriptEnd(game, scriptId)
    settleToIdle(game)
    local record = assertSpecialRecord(game, 88, "CHIKORITA")
    Assert.equal(record.date.weekday, 1, "the record carries the Monday exposure")
    Assert.equal(shutterEffectCount(game), 1, "the shutter sound plays exactly once")
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end)
end

return T
