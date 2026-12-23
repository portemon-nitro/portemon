-- Production-composed photographer journey: the real town interaction
-- offers a photograph to a badge-carrying player on the appointed
-- weekday, the source script stages the party and exposes exactly one
-- record through the blocking capture, saving stays denied until the
-- script's return tail completes, and the saved album survives reload
-- edits and a later capture in the same field session.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local PlayerProgression = require("libs.hgss.src.save.PlayerProgression")
local LocalClock = require("game.src.LocalClock")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "audio-bank:700",
      "audio-bank:702",
      "audio-bank:709",
      "message-bank:30",
      -- The town's streamed coverage reaches its own cells plus the same
      -- neighbor records the corridor journeys boot with.
      "map-data:31",
      "map-data:33",
      "map-data:34",
      "map-data:47",
      "map-data:48",
      "map-data:60",
      "map-data:61",
      "map-data:67",
      "map:33",
      "map:34",
      "map:60",
      "map:61",
      "map:67",
    },
    tags = { "field", "photographer", "acceptance" },
  },
  tests = {},
}

local TOWN = "MAP_NEW_BARK"
local FLAG_HIDE_CAMERON = FieldScriptSymbols.flagsByName.FLAG_HIDE_CAMERON
local FLAG_PHOTO_GUARD = FieldScriptSymbols.flagsByName.FLAG_UNK_189
local FLAG_SAVE_UNLOCK = FieldScriptSymbols.flagsByName.FLAG_GOT_SAVE_BUTTON

-- 2024-02-27 is a Tuesday, the weekday the town photographer appears.
local function tuesdayClock(state)
  return LocalClock.new(function()
    return {
      year = 2024,
      month = 2,
      day = 27,
      hour = 12,
      minute = state.minute,
      second = 0,
    }
  end)
end

-- The headless preparation seam for one journey runtime, mirroring
-- the inscription drive's binding: a staged scene lease that becomes
-- ready over a few preparation advances. The presented field binds
-- the real scene and chrome lease at this same seam (proven by the
-- graphics layer); the journey itself runs the production script,
-- host, album, and save owners.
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

local function bootTown(clockState)
  local harness = AcceptanceHarness.new()
  local defaultFactory = harness.gameFactory
  harness.gameFactory = function(versionId, map)
    local game = defaultFactory(versionId, map)
    PlayerProgression.new(game.playerData.profile):awardBadge("plain")
    return game
  end
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = TOWN,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true, localClock = tuesdayClock(clockState) },
  })
  bindHeadlessCapture(game.runtime)
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    game:advanceUntil("the town transition lifecycle settles", function()
      return game.runtime.scripts.scheduler:foregroundEnvironmentId() == nil and not game:snapshot().fieldLocked
    end, 240)
    local mons = assert(game.runtime.monService, "the field runtime owns the live party service")
    Assert.isTrue(mons:giveMon({ species = "CHIKORITA", level = 5 }), "the party gains its living lead")
  end, debug.traceback)
  if not ok then
    game:close()
    error(err, 0)
  end
  return game
end

local function cameronEvent(game)
  local runtimeMap = game.runtime.runtimeMap
  for _, event in ipairs(runtimeMap.fieldData.events.objects) do
    if event.eventFlag == FLAG_HIDE_CAMERON then
      return event
    end
  end
  error("New Bark must declare the photographer object event", 0)
end

local function settleToIdle(game)
  game:advanceUntil("the field returns to ordinary control", function(snapshot)
    return snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal
  end, 600)
end

local function choiceOpen(game)
  local dialogueHost = game.runtime.scripts.dialogueHost
  return game:contextChoiceStatus() ~= nil or (dialogueHost ~= nil and dialogueHost:yesNoPresentation() ~= nil)
end

local function pressDirection(game, direction)
  game.runtime:press(direction, "acceptance")
  game:step()
  game.runtime:release(direction, "acceptance")
end

-- Drive the running interaction script to its end through semantic
-- input only, failing loudly on the first script fault so an
-- unsupported capture surfaces as the missing behavior. `onTick` may
-- probe the transient state (save gate, guard flag) each step.
local function driveToScriptEnd(game, scriptId, decline, onTick)
  local endedBefore = #game:recordsForScript(scriptId, "script.ended")
  local answeredChoice = false
  for _ = 1, 7200 do
    local faults = game:recordsForScript(scriptId, "script.error")
    Assert.equal(
      #faults,
      0,
      "the photographer interaction must not fault; got "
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
    if choiceOpen(game) then
      if decline and not answeredChoice then
        answeredChoice = true
        pressDirection(game, "south")
      end
      game:pressAction()
    elseif game:snapshot().dialogue.modal then
      game:pressAction()
    else
      game:step()
    end
  end
  error("the photographer interaction never finished", 0)
end

local function talkToPhotographer(game)
  local event = cameronEvent(game)
  local actorId = "map:" .. game.runtime.runtimeMap.mapId .. ":object:" .. event.objectEventId
  local actor = assert(game:actor(actorId), "the appointed photographer must be visible on the appointed weekday")
  local sides = {
    { dx = 0, dz = 1, face = "north" },
    { dx = 0, dz = -1, face = "south" },
    { dx = 1, dz = 0, face = "west" },
    { dx = -1, dz = 0, face = "east" },
  }
  for _, side in ipairs(sides) do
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
        Assert.notNil(scriptId, "the photographer interaction starts its generated script")
        return actorId, scriptId
      end
    end
  end
  error("the player never started the photographer interaction", 0)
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

-- Publishes through the production Start Menu save action; the
-- harness snapshot named save only proves a stable capture exists.
local function saveThroughFieldMenu(game)
  game.runtime.scripts.worldState:setFlag(FLAG_SAVE_UNLOCK)
  game.runtime:pressMenu()
  game:advanceUntil("the Start Menu opens", function()
    local current = game.runtime.applicationHost
    return current ~= nil and current:status() ~= nil and current:status().menu ~= nil
  end, 240)
  game.runtime:releaseMenu()
  local host = game.runtime.applicationHost
  local status = assert(host:status().menu, "the unlocked Start Menu is active")
  local savePosition = nil
  for _, action in ipairs(status.actions) do
    if action.id == "vanilla.save" then
      Assert.isTrue(action.enabled, "the seeded save action is enabled")
      savePosition = action.position
    end
  end
  savePosition = assert(savePosition, "the production menu includes Save")
  for _ = 1, 24 do
    status = assert(host:status().menu)
    if status.selectedPosition == savePosition then
      break
    end
    game:move("south")
  end
  Assert.equal(assert(host:status().menu).selectedPosition, savePosition, "semantic menu navigation selects Save")
  game:pressAction()
  Assert.equal(host:phase(), "closed", "the save action returns to the field")
  Assert.isTrue(game.lifecycle.saveWrites > 0, "the normal field action publishes through the save store")
end

local function reloadSavedRuntime(game)
  local saveId = game.runtime.saveId
  local persisted = assert(game.runtime.saveStore:load(saveId), "the save store reloads the published record")
  game:_disposeRuntime()
  local runtime =
    game.harness:_newRuntime(persisted, game.saveNamespace, game.faults, game.lifecycle, game.fieldOptions, false)
  game.runtime = runtime
  -- The reloaded runtime is headless by design (no GPU image owner);
  -- the viewer scene borrows the established headless pool fake at
  -- the loader seam so the rebuilt photograph can stage.
  runtime.mapLoader.imageAssets = SharedImagePoolFake.new()
  bindHeadlessCapture(runtime)
  game.hosts = runtime.scriptHosts or {}
  game.runtimeDisposed = false
  game.disposeErr = nil
  game.saveStatus = runtime.saveStatus
  game:waitForFieldEntry()
  settleToIdle(game)
end

local function albumMinutes(game)
  local album = assert(game.runtime.photoAlbum, "the field runtime owns the photo album")
  local minutes = {}
  for slot = 0, 35 do
    local record = album:get(slot)
    if record ~= nil then
      minutes[#minutes + 1] = record.minute
    end
  end
  return minutes
end

local function seededPhoto(minute)
  return {
    schema = "g4-photo-v2",
    icon = 5,
    playerName = "GOLD",
    playerGender = 0,
    leadNickname = "LEAF",
    avatarState = "normal",
    mapSymbol = TOWN,
    fieldX = 10,
    fieldZ = 12,
    date = { year = 2024, month = 2, day = 27, weekday = 2 },
    hour = 12,
    minute = minute,
    party = {
      { species = "CHIKORITA", form = 0, gender = 0, shiny = false },
      false,
      false,
      false,
      false,
      false,
    },
    sourcePartyCount = 1,
    hiddenPropModels = { false, false },
  }
end

function T.tests.a_full_album_answers_the_source_full_message_without_a_capture()
  local game = bootTown({ minute = 10 })
  local ok, err = xpcall(function()
    local album = assert(game.runtime.photoAlbum, "the field runtime owns the photo album")
    local updates = {}
    for slot = 0, 35 do
      updates[#updates + 1] = { slot = slot, value = seededPhoto(slot) }
    end
    local prepared = assert(album:prepareChanges(album:revision(), updates), "the full album seeds")
    prepared:publish()
    Assert.equal(album:usedCount(), 36, "the seeded album is at source capacity")

    local _, scriptId = talkToPhotographer(game)
    driveToScriptEnd(game, scriptId, false)
    settleToIdle(game)
    Assert.equal(album:usedCount(), 36, "the full-album branch saves no thirty-seventh photograph")
    Assert.equal(shutterEffectCount(game), 0, "the full-album branch plays no shutter")
    Assert.isFalse(game.runtime.photoCaptureHost:isActive(), "the full-album branch stages no capture host")
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

function T.tests.an_accepted_offer_captures_saves_and_returns_to_the_field()
  local clockState = { minute = 10 }
  local game = bootTown(clockState)
  local ok, err = xpcall(function()
    local photographerId, scriptId = talkToPhotographer(game)
    -- New Bark's photo script moves no actor at all: the
    -- photographer must end exactly where the interaction found him.
    local photographerBefore = assert(game:actor(photographerId), "the photographer is resident at the offer")
    local sawGuardedCapture = false
    local sawShutter = false
    driveToScriptEnd(game, scriptId, false, function()
      local album = game.runtime.photoAlbum
      if album:usedCount() >= 1 then
        -- The source script clears its guard before its closing
        -- message, so the flag covers the capture and the fade-in
        -- tail, while the save gate must hold until the script ends.
        if game.runtime.scripts.worldState:isFlagSet(FLAG_PHOTO_GUARD) then
          sawGuardedCapture = true
        end
        Assert.isNil(
          game.runtime:captureGameSave(),
          "no save may describe the field before the script return tail completes"
        )
      end
      if shutterEffectCount(game) >= 1 then
        sawShutter = true
        Assert.isNil(game.runtime:captureGameSave(), "no save may describe the field during the capture")
      end
    end)
    Assert.isTrue(sawShutter, "the capture plays its shutter sound")
    Assert.isTrue(sawGuardedCapture, "the exposure lands inside the guarded script")
    Assert.equal(shutterEffectCount(game), 1, "the shutter sound plays exactly once")
    Assert.isFalse(
      game.runtime.scripts.worldState:isFlagSet(FLAG_PHOTO_GUARD),
      "the script clears its guard after the capture"
    )
    local album = assert(game.runtime.photoAlbum)
    Assert.equal(album:usedCount(), 1, "the accepted offer saves exactly one photograph")
    local record = assert(album:get(0))
    Assert.equal(record.date.weekday, 2, "the record carries the appointed weekday")
    Assert.equal(record.minute, 10, "the record carries the exposure minute")
    Assert.equal(record.party[1].species, "CHIKORITA", "the record stages the living party lead")

    settleToIdle(game)
    local photographerAfter = assert(game:actor(photographerId), "the photographer stays resident after the capture")
    Assert.equal(photographerAfter.fieldX, photographerBefore.fieldX, "the New Bark photographer never moves")
    Assert.equal(photographerAfter.fieldZ, photographerBefore.fieldZ, "the New Bark photographer never moves")
    Assert.equal(photographerAfter.facing, photographerBefore.facing, "the New Bark photographer keeps his facing")
    game:advanceUntil("ordinary saving resumes after the return tail", function()
      return game.runtime:captureGameSave() ~= nil
    end, 600)
    saveThroughFieldMenu(game)
    reloadSavedRuntime(game)
    Assert.equal(assert(game.runtime.photoAlbum):usedCount(), 1, "the photograph survives save and reload")
    Assert.equal(assert(game.runtime.photoAlbum:get(0)).minute, 10, "the reloaded record keeps its exposure minute")
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

function T.tests.a_declined_offer_returns_without_a_capture()
  local clockState = { minute = 10 }
  local game = bootTown(clockState)
  local ok, err = xpcall(function()
    local _, scriptId = talkToPhotographer(game)
    driveToScriptEnd(game, scriptId, true)
    settleToIdle(game)
    Assert.equal(assert(game.runtime.photoAlbum):usedCount(), 0, "declining saves no photograph")
    Assert.equal(shutterEffectCount(game), 0, "declining plays no shutter")
    Assert.isFalse(
      game.runtime.scripts.worldState:isFlagSet(FLAG_PHOTO_GUARD),
      "declining never leaves the script guard set"
    )
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function pcStep(game, host, handle, events)
  host:step(handle, events or {})
end

local function pcUntil(game, host, handle, predicate, label)
  for _ = 1, 600 do
    if predicate(host:status()) then
      return host:status()
    end
    pcStep(game, host, handle)
  end
  local last = host:status()
  local viewerPhase = last ~= nil and last.viewer ~= nil and last.viewer.phase or nil
  error(
    "the PC album never reached: "
      .. label
      .. " (viewer phase="
      .. tostring(viewerPhase)
      .. ", failure="
      .. tostring(last ~= nil and last.viewer ~= nil and last.viewer.failure)
      .. ")",
    0
  )
end

local function openAlbum(game)
  local host = assert(game.runtime.pcApplicationHost, "the field runtime owns the PC application host")
  local handle = host:open({ app = "photoAlbum" })
  if type(host.setPresentationReady) == "function" then
    host:setPresentationReady(handle, true)
  end
  local status = pcUntil(game, host, handle, function(current)
    return current ~= nil and current.draftPhotos ~= nil
  end, "the dense draft")
  return host, handle, status
end

local function closeAlbum(game, host, handle)
  for _ = 1, 600 do
    if host:result(handle) ~= nil then
      local failure = host:close(handle)
      Assert.isNil(failure, "closing the album succeeds")
      return
    end
    pcStep(game, host, handle, { { type = "cancel" } })
  end
  error("the PC album never closed", 0)
end

function T.tests.captures_survive_album_editing_and_a_later_capture()
  local clockState = { minute = 10 }
  local game = bootTown(clockState)
  local ok, err = xpcall(function()
    local _, repeatScriptId = talkToPhotographer(game)
    driveToScriptEnd(game, repeatScriptId, false)
    settleToIdle(game)
    for _, minute in ipairs({ 20, 30 }) do
      clockState.minute = minute
      game:startScript(repeatScriptId)
      driveToScriptEnd(game, repeatScriptId, false)
      settleToIdle(game)
    end
    Assert.deepEqual(albumMinutes(game), { 10, 20, 30 }, "three source captures save in order")

    local host, handle, status = openAlbum(game)
    Assert.equal(#status.draftPhotos, 3, "the album opens with the three captures")
    pcStep(game, host, handle, { { type = "navigate", direction = "right" } })
    Assert.equal(host:status().selectedOrdinal, 1, "navigation selects the second photograph")
    pcStep(game, host, handle, { { type = "confirm" } })
    Assert.equal(host:status().phase, "actions", "confirm opens the photo actions")
    pcStep(game, host, handle, { { type = "navigate", direction = "down" } })
    pcStep(game, host, handle, { { type = "confirm" } })
    Assert.equal(host:status().phase, "delete_confirm", "delete asks before removing")
    Assert.equal(host:status().deleteChoice, "no", "the prompt selects No first")
    pcStep(game, host, handle, { { type = "navigate", direction = "down" } })
    pcStep(game, host, handle, { { type = "confirm" } })
    pcUntil(game, host, handle, function(current)
      return current ~= nil and current.phase == "list"
    end, "the grid after deletion")
    Assert.equal(#host:status().draftPhotos, 2, "the draft drops the deleted photograph")
    closeAlbum(game, host, handle)
    Assert.deepEqual(albumMinutes(game), { 10, 30 }, "leaving the album publishes the dense order")

    clockState.minute = 40
    game:startScript(repeatScriptId)
    driveToScriptEnd(game, repeatScriptId, false)
    settleToIdle(game)
    Assert.deepEqual(albumMinutes(game), { 10, 30, 40 }, "a later capture appends after the edited order")

    saveThroughFieldMenu(game)
    reloadSavedRuntime(game)
    Assert.deepEqual(albumMinutes(game), { 10, 30, 40 }, "the edited order survives save and reload")
    local viewerHost, viewerHandle = openAlbum(game)
    pcStep(game, viewerHost, viewerHandle, { { type = "confirm" } })
    pcStep(game, viewerHost, viewerHandle, { { type = "confirm" } })
    -- This layer stops before GPU work (the harness traps live image
    -- and quad creation), so it proves the viewer requests the rebuilt
    -- scene for the reloaded first photograph; the ready view itself
    -- is proven where real graphics exist.
    local viewerStatus = pcUntil(game, viewerHost, viewerHandle, function(current)
      return current ~= nil and current.viewer ~= nil and current.viewer.phase == "pending"
    end, "the first rebuilt photograph")
    Assert.equal(viewerStatus.viewer.phase, "pending", "the viewer requests the saved scene")
    Assert.equal(
      assert(viewerStatus.selectedPhoto).minute,
      10,
      "the viewer rebuilt scene belongs to the first reloaded photograph"
    )
    closeAlbum(game, viewerHost, viewerHandle)
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
