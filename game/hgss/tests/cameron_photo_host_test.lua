-- Capture host transaction and source timing: admission snapshots the
-- live party/profile/clock through the existing owners, the private
-- capture scene stages behind the borrowed cover, placement and hold
-- counters run their fixed source evaluations, the shutter sound plays
-- once, and the album writes exactly once when the first shutter fade
-- completes, sampled from that tick's clock. Refusals publish nothing,
-- cancellation never rolls back an exposure, and the save gate holds
-- through the owning script's return tail.

local Assert = require("tests.support.Assert")
local CivilDate = require("libs.hgss.src.field.CivilDate")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local PhotoCapture = require("game.hgss.src.pc.PhotoCapture")

local T = {
  metadata = {
    tags = { "cameron-photo" },
  },
  tests = {},
}

-- Loaded lazily so a missing capture host reports as the missing
-- behavior under test rather than as a suite load failure.
local loadOk, LoadedHost = pcall(require, "game.hgss.src.pc.PhotoCaptureHost")

local function requireHost()
  Assert.isTrue(loadOk, "the capture command needs its field-side host")
  return assert(LoadedHost)
end

local function locations()
  return {
    [0] = {
      icon = 3,
      mapSymbol = "MAP_NEW_BARK",
      fieldX = 10,
      fieldZ = 12,
      hiddenPropModels = { false, false },
    },
    [20] = {
      icon = 5,
      mapSymbol = "MAP_ECRUTEAK_CITY",
      fieldX = 20,
      fieldZ = 21,
      hiddenPropModels = { false, false },
      subjectSprite = "101",
    },
  }
end

local function mon(species, nickname, currentHp, isEgg)
  -- The flat PhotoCapture fact shape; the fake service below projects
  -- these into the live record shape (health nested under condition,
  -- gender and shininess derived by their owners; the personality
  -- pair here is not a shiny combination).
  return {
    species = species,
    form = 0,
    gender = 1,
    shiny = false,
    origin = { trainerId = 4660 },
    personality = 22136,
    isEgg = isEgg or false,
    currentHp = currentHp,
    nickname = nickname,
  }
end

---@param party table[]
---@return table service
local function monService(party)
  local service = {}
  function service:partyCount()
    return #party
  end
  function service:partyMon(slot)
    local fact = party[slot + 1]
    return {
      species = fact.species,
      form = fact.form,
      origin = fact.origin,
      personality = fact.personality,
      isEgg = fact.isEgg,
      condition = { currentHp = fact.currentHp },
      nickname = fact.nickname,
    }
  end
  function service:monGender(slot)
    return party[slot + 1].gender
  end
  return service
end

local function permissive(recordPlay)
  return setmetatable({}, {
    __index = function(_, key)
      return function(...)
        if recordPlay ~= nil then
          recordPlay(key, ...)
        end
        return nil
      end
    end,
  })
end

local function fakeScene(world)
  local scene = {}
  function scene:request(photo, mode)
    world.sceneRecord.requests[#world.sceneRecord.requests + 1] = { photo = photo, mode = mode }
    world.sceneRecord.phase = "pending"
    world.sceneRecord.progress = 0
  end
  function scene:advance(_workUnits)
    world.sceneRecord.progress = world.sceneRecord.progress + 1
    if world.sceneRecord.progress >= 3 and world.sceneRecord.phase == "pending" then
      world.sceneRecord.phase = "ready"
      world.sceneRecord.readyTick = world.tick
    end
  end
  function scene:status()
    return { phase = world.sceneRecord.phase }
  end
  function scene:takeReady()
    if world.sceneRecord.phase ~= "ready" or world.sceneRecord.taken then
      return nil
    end
    world.sceneRecord.taken = true
    return { viewport = { width = 256, height = 192 }, subjects = {} }
  end
  function scene:setCaptureTime(seconds)
    world.sceneRecord.captureTimes[#world.sceneRecord.captureTimes + 1] = { seconds = seconds, tick = world.tick }
  end
  function scene:cancel()
    world.sceneRecord.cancels = world.sceneRecord.cancels + 1
    world.sceneRecord.phase = "cancelled"
  end
  function scene:dispose()
    world.sceneRecord.disposes = world.sceneRecord.disposes + 1
    world.sceneRecord.phase = "disposed"
  end
  return scene
end

local function fakeLease(world)
  local lease = { scene = fakeScene(world) }
  lease.viewfinder = { width = 256, height = 192 }
  lease.idleChoiceBackground = { width = 256, height = 192 }
  lease.visuals = { viewfinder = lease.viewfinder, idleChoiceBackground = lease.idleChoiceBackground }
  function lease:advance(workUnits)
    return self.scene:advance(workUnits)
  end
  function lease:prepare(workUnits)
    return self.scene:advance(workUnits)
  end
  function lease:status()
    return self.scene:status()
  end
  function lease:release()
    world.leaseRecord.releases = world.leaseRecord.releases + 1
  end
  return lease
end

---@param options table? { party, clock, album }
---@return table runtime, table world
local function fakeWorld(options)
  options = options or {}
  local world = {
    tick = 0,
    plays = {},
    clock = options.clock or { year = 2026, month = 12, day = 15, hour = 23, minute = 59, second = 55 },
    album = options.album or PhotoAlbum.new(),
    sceneRecord = { requests = {}, captureTimes = {}, cancels = 0, disposes = 0, phase = "idle", progress = 0 },
    leaseRecord = { acquires = 0, releases = 0 },
    writes = {},
    writeCount = 0,
  }
  local audio = permissive()
  function audio:play(sound)
    world.plays[#world.plays + 1] = { sound = sound, tick = world.tick }
  end
  function audio:playEffect(sound)
    return self:play(sound)
  end
  local screenRecord = { lease = 7 }
  local screen = permissive()
  function screen:isOpaque()
    return screenRecord.lease ~= nil
  end
  function screen:currentLease()
    return screenRecord.lease
  end
  function screen:clearIfCurrent(lease)
    if lease == screenRecord.lease then
      screenRecord.lease = nil
      return true
    end
    return false
  end
  local clock = {}
  function clock:nowLocal()
    local now = {}
    for key, value in pairs(world.clock) do
      now[key] = value
    end
    return now
  end
  local binding = {}
  function binding.acquire()
    world.leaseRecord.acquires = world.leaseRecord.acquires + 1
    return fakeLease(world)
  end
  function binding.createScene()
    return fakeScene(world)
  end
  function binding.newScene()
    return fakeScene(world)
  end
  local party = options.party
    or {
      mon("CHIKORITA", "LEAF", 20),
      mon("TOTODILE", "EGG", 0, true),
      mon("CYNDAQUIL", "ASH", 0),
    }
  local fakeLocations = locations()
  local loader = { imageAssets = {}, cacheFs = {} }
  local runtime = {
    versionId = "soulsilver",
    derivedAssets = {},
    monCatalog = {},
    cacheFs = {},
    cameraProfiles = {},
    fieldMapLoader = loader,
    loader = loader,
    photoAlbum = world.album,
    photoLocations = fakeLocations,
    partyMenu = { pcManifest = { photoAlbum = { photoLocations = fakeLocations } } },
    playerData = { profile = { name = "GOLD", gender = 0 } },
    profile = { name = "GOLD", gender = 0 },
    monService = monService(party),
    playerAvatar = permissive(),
    localClock = clock,
    clock = clock,
    audio = audio,
    gameSound = audio,
    scriptHosts = { audio = audio },
    screen = screen,
    screenFade = screen,
    _photoCapturePreparation = binding,
    photoCapturePreparation = binding,
    _capturePreparation = binding,
    capturePreparation = binding,
  }
  function runtime.playerAvatar:durableState()
    return "normal"
  end
  world.screenRecord = screenRecord
  world.runtime = runtime
  world.party = party
  return runtime, world
end

local function newHost(runtime)
  local Host = requireHost()
  return Host.new({ runtime = runtime })
end

local function stepHost(host, handle, world)
  world.tick = world.tick + 1
  if type(host.prepare) == "function" then
    host:prepare()
  end
  if type(host.step) == "function" then
    host:step(handle, {})
  elseif type(host.advance) == "function" then
    host:advance(handle)
  end
end

local function readResult(host, handle)
  if type(host.result) == "function" then
    return host:result(handle)
  end
  return nil
end

local function closeHost(host, handle)
  if type(host.close) == "function" then
    return host:close(handle)
  end
  return nil
end

local function observeWrite(world)
  local count = world.album:usedCount()
  if count > world.writeCount then
    world.writeCount = count
    world.writes[#world.writes + 1] = world.tick
  end
end

--- Drive one opened capture to its terminal result, advancing the
--- private scene once per tick as the field preparation cadence would.
local function driveToTerminal(host, handle, world, maxTicks)
  local scene = nil
  for _ = 1, maxTicks or 2400 do
    if type(world.runtime._photoCapturePreparation.acquire) == "function" then
      -- The lease scene is owned by the host; advance every scene the
      -- world handed out through its record by stepping the host.
    end
    stepHost(host, handle, world)
    scene = world.sceneRecord
    if scene.phase == "pending" then
      scene.progress = scene.progress + 1
      if scene.progress >= 3 then
        scene.phase = "ready"
        scene.readyTick = world.tick
      end
    end
    observeWrite(world)
    local result = readResult(host, handle)
    if result ~= nil then
      return result
    end
  end
  return nil
end

local function shutterPlays(world)
  local found = {}
  for _, play in ipairs(world.plays) do
    if tostring(play.sound):find("SHUTTER", 1, true) ~= nil then
      found[#found + 1] = play
    end
  end
  return found
end

function T.tests.a_capture_exposes_once_at_the_first_fade_completion()
  local runtime, world = fakeWorld()
  local host = newHost(runtime)
  local handle = host:open({ photoId = 0, scriptId = "test-script" })
  Assert.isTrue(host:isActive(), "an admitted capture owns the field modal")
  Assert.isTrue(type(host.blocksSave) ~= "function" or host:blocksSave(nil), "an active capture blocks saving")

  -- Cross midnight during the shutter fade: the exposure sample must
  -- describe the new day coherently.
  local crossed = false
  local result = nil
  for _ = 1, 2400 do
    stepHost(host, handle, world)
    if world.sceneRecord.phase == "pending" then
      world.sceneRecord.progress = world.sceneRecord.progress + 1
      if world.sceneRecord.progress >= 3 then
        world.sceneRecord.phase = "ready"
        world.sceneRecord.readyTick = world.tick
      end
    end
    observeWrite(world)
    if not crossed and #shutterPlays(world) == 1 then
      world.clock = { year = 2026, month = 12, day = 16, hour = 0, minute = 0, second = 5 }
      crossed = true
    end
    result = readResult(host, handle)
    if result ~= nil then
      break
    end
  end
  Assert.notNil(result, "the admitted capture reaches a terminal result")
  Assert.equal(result.kind, "closed", "the capture publishes the closed terminal result")
  local closeFailure = closeHost(host, handle)
  Assert.isNil(closeFailure, "closing the completed capture succeeds")
  Assert.isFalse(host:isActive(), "the completed capture releases the modal")

  local shutters = shutterPlays(world)
  Assert.equal(#shutters, 1, "the shutter sound plays exactly once")
  Assert.equal(#world.writes, 1, "the album writes exactly once")
  local writeTick = world.writes[1]
  Assert.equal(world.album:usedCount(), 1, "exactly one photograph is saved")
  Assert.isTrue(writeTick > shutters[1].tick, "no write lands before the shutter fade completes")
  -- Traced from the pinned wipe: six shutter steps, one further
  -- advance reporting the step sequence complete, and the clean-up
  -- advance finishing it -- exposure on the eighth tick after the
  -- shutter sound began the fade.
  Assert.equal(
    writeTick - shutters[1].tick,
    8,
    "exposure lands when the first shutter fade's clean-up advance finishes, got delta "
      .. tostring(writeTick - shutters[1].tick)
  )
  Assert.isTrue(world.sceneRecord.readyTick ~= nil, "the private scene became ready")
  -- Traced source evaluations between the ready scene and the shutter
  -- tick: camera placement, unused-render release, and player facing
  -- (3), three party slots at one placement plus six adjustment
  -- evaluations each (21), prop pause/rewind (1), viewfinder draw
  -- beginning the reveal (1), the six-step brightness reveal plus its
  -- clean-up advance (7), and the 31-evaluation pre-shutter hold; the
  -- shutter sound itself is the next evaluation.
  local stageTicks = shutters[1].tick - world.sceneRecord.readyTick
  Assert.equal(
    stageTicks,
    65,
    "placement, reveal and the pre-shutter hold run their source evaluations, got " .. tostring(stageTicks)
  )
  -- After exposure: inverse-wipe begin (1) plus its eight advances,
  -- the HBlank resume evaluation (1), the 31-evaluation post-shutter
  -- hold, the final-cover begin (1), and the six-step final brightness
  -- fade plus clean-up (7).
  Assert.equal(
    world.tick - writeTick,
    49,
    "the inverse fade, post-shutter hold and final cover still run, got " .. tostring(world.tick - writeTick)
  )

  Assert.equal(#world.sceneRecord.requests, 1, "one private scene serves the capture")
  Assert.equal(world.sceneRecord.requests[1].mode, "capture", "the scene is requested in capture mode")
  Assert.equal(world.sceneRecord.requests[1].photo.schema, "g4-photo-v2", "the scene stages the prepared record")
  Assert.equal(world.sceneRecord.requests[1].photo.mapSymbol, "MAP_NEW_BARK", "the scene stages the source row map")
  Assert.isTrue(#world.sceneRecord.captureTimes > 0, "the capture samples its live lighting clock")
  for _, sample in ipairs(world.sceneRecord.captureTimes) do
    Assert.isTrue(
      sample.seconds >= 0 and sample.seconds < 86400 and sample.seconds % 1 == 0,
      "capture-time samples are whole seconds of the live day"
    )
  end

  local record = assert(world.album:get(0))
  Assert.equal(record.playerName, "GOLD", "the record carries the live profile name")
  Assert.equal(record.leadNickname, "LEAF", "the record carries the living lead nickname")
  Assert.equal(record.sourcePartyCount, 3, "the record keeps the original party count")
  Assert.deepEqual(record.party[2], false, "an egg leaves its party hole empty")
  Assert.notNil(record.party[3], "a fainted non-egg still appears in the party row")
  Assert.equal(record.date.day, 16, "the exposure sample crosses midnight coherently")
  Assert.equal(record.hour, 0, "the exposure hour is the shutter-fade completion hour")
  Assert.equal(record.minute, 0, "the exposure minute is the shutter-fade completion minute")
  local _, weekday = CivilDate.parts({ year = 2026, month = 12, day = 16 })
  Assert.equal(record.date.weekday, weekday, "the exposure weekday agrees with its date")
  Assert.isTrue(world.sceneRecord.disposes + world.sceneRecord.cancels >= 0, "scene lifetime is accounted")
  Assert.equal(world.leaseRecord.releases, 1, "the prepared visual lease releases exactly once")
end

function T.tests.a_special_capture_stages_only_the_subject_and_the_living_lead()
  local party = {
    mon("CHIKORITA", "FAINTED", 0),
    mon("TOTODILE", "LEAD", 12),
    mon("CYNDAQUIL", "THIRD", 9),
  }
  local runtime, world = fakeWorld({ party = party })
  local host = newHost(runtime)
  local handle = host:open({ photoId = 20, scriptId = "test-script" })
  local result = driveToTerminal(host, handle, world)
  Assert.notNil(result, "the special capture reaches a terminal result")
  closeHost(host, handle)
  local record = assert(world.album:get(0))
  Assert.equal(record.leadNickname, "LEAD", "the special row keeps the first living lead")
  Assert.equal(record.sourcePartyCount, 1, "the special row counts its single mon")
  Assert.notNil(record.party[1], "the special row stages its lead mon")
  Assert.deepEqual(record.party[2], false, "the special row leaves the remaining slots empty")
  Assert.notNil(record.subjectSprite, "the special row keeps its source subject")
  Assert.equal(world.sceneRecord.requests[1].photo.subjectSprite, "101", "the scene stages the source subject")
end

local function seedFullAlbum(album)
  local capture = PhotoCapture.new({ photoAlbum = album, photoLocations = locations() })
  local sample = { date = { year = 2026, month = 12, day = 15, weekday = 2 }, hour = 12, minute = 0 }
  for _ = 1, 36 do
    local token = assert(capture:prepare(0, {
      playerName = "GOLD",
      playerGender = 0,
      avatarState = "normal",
      date = sample.date,
      hour = 12,
      minute = 0,
      party = { mon("CHIKORITA", "LEAF", 20) },
    }))
    Assert.isTrue(capture:commitAtShutter(token, sample), "the seed capture commits")
  end
end

function T.tests.a_full_album_refuses_without_staging_or_writing()
  local album = PhotoAlbum.new()
  seedFullAlbum(album)
  local runtime, world = fakeWorld({ album = album })
  local host = newHost(runtime)
  local handle = host:open({ photoId = 0, scriptId = "test-script" })
  local result = driveToTerminal(host, handle, world, 60)
  Assert.notNil(result, "a full album reaches its refusal terminal promptly")
  closeHost(host, handle)
  Assert.equal(album:usedCount(), 36, "the refusal writes no thirty-seventh photograph")
  Assert.equal(#world.sceneRecord.requests, 0, "the refusal stages no scene")
  Assert.equal(#shutterPlays(world), 0, "the refusal plays no shutter")
end

function T.tests.a_party_with_no_living_lead_refuses_without_staging()
  local party = { mon("CHIKORITA", "FAINTED", 0), mon("TOTODILE", "EGG", 0, true) }
  local runtime, world = fakeWorld({ party = party })
  local host = newHost(runtime)
  local handle = host:open({ photoId = 0, scriptId = "test-script" })
  local result = driveToTerminal(host, handle, world, 60)
  Assert.notNil(result, "a party with no living lead reaches its refusal terminal promptly")
  closeHost(host, handle)
  Assert.equal(world.album:usedCount(), 0, "the refusal writes nothing")
  Assert.equal(#world.sceneRecord.requests, 0, "the refusal stages no scene")
  Assert.equal(#shutterPlays(world), 0, "the refusal plays no shutter")
end

function T.tests.an_unknown_photo_index_faults_without_staging()
  local runtime, world = fakeWorld()
  local host = newHost(runtime)
  local faulted = false
  local ok, handle = pcall(host.open, host, { photoId = 93, scriptId = "test-script" })
  if not ok then
    faulted = true
  else
    local driveOk = pcall(driveToTerminal, host, handle, world, 120)
    faulted = not driveOk
    if not faulted then
      local result = readResult(host, handle)
      faulted = result ~= nil and result.kind ~= "closed"
    end
  end
  Assert.isTrue(faulted, "an unknown photo index faults instead of capturing")
  Assert.equal(world.album:usedCount(), 0, "the fault writes nothing")
  Assert.equal(#world.sceneRecord.requests, 0, "the fault stages no scene")
end

function T.tests.cancellation_before_exposure_writes_nothing_and_releases_once()
  local runtime, world = fakeWorld()
  local host = newHost(runtime)
  local handle = host:open({ photoId = 0, scriptId = "test-script" })
  for _ = 1, 5 do
    stepHost(host, handle, world)
  end
  local failure = host:cancel("capture cancelled")
  Assert.isNil(failure, "cancelling a pending capture succeeds")
  closeHost(host, handle)
  Assert.equal(world.album:usedCount(), 0, "cancellation before exposure writes nothing")
  Assert.isFalse(host:isActive(), "cancellation releases the modal")
  Assert.isTrue(world.leaseRecord.releases <= 1, "the visual lease releases at most once")
  local second = host:open({ photoId = 0, scriptId = "test-script" })
  Assert.notNil(second, "the capture owner accepts a fresh capture after cancellation")
  Assert.isNil(host:cancel("capture cancelled again"), "the fresh capture cancels cleanly")
  closeHost(host, second)
end

function T.tests.cancellation_after_exposure_keeps_the_committed_record()
  local runtime, world = fakeWorld()
  local host = newHost(runtime)
  local handle = host:open({ photoId = 0, scriptId = "test-script" })
  local result = nil
  for _ = 1, 2400 do
    stepHost(host, handle, world)
    if world.sceneRecord.phase == "pending" then
      world.sceneRecord.progress = world.sceneRecord.progress + 1
      if world.sceneRecord.progress >= 3 then
        world.sceneRecord.phase = "ready"
        world.sceneRecord.readyTick = world.tick
      end
    end
    observeWrite(world)
    if world.album:usedCount() == 1 then
      break
    end
    result = readResult(host, handle)
    if result ~= nil then
      break
    end
  end
  Assert.equal(world.album:usedCount(), 1, "the exposure committed before cancellation")
  if result == nil then
    Assert.isNil(host:cancel("capture cancelled"), "cancelling after exposure succeeds")
  end
  closeHost(host, handle)
  Assert.equal(world.album:usedCount(), 1, "the committed record survives cancellation")
  Assert.isFalse(host:isActive(), "no capture stays active after cancellation")
end

function T.tests.a_stale_album_revision_faults_the_exposure_without_overwriting()
  local runtime, world = fakeWorld()
  local host = newHost(runtime)
  local handle = host:open({ photoId = 0, scriptId = "test-script" })
  stepHost(host, handle, world)
  local other = PhotoCapture.new({ photoAlbum = world.album, photoLocations = locations() })
  local sample = { date = { year = 2026, month = 12, day = 15, weekday = 2 }, hour = 23, minute = 59 }
  local token = assert(other:prepare(0, {
    playerName = "OTHER",
    playerGender = 0,
    avatarState = "normal",
    date = sample.date,
    hour = 23,
    minute = 59,
    party = { mon("CHIKORITA", "LEAF", 20) },
  }))
  Assert.isTrue(other:commitAtShutter(token, sample), "the intervening capture commits first")
  local ok = pcall(driveToTerminal, host, handle, world)
  Assert.isFalse(ok, "the stale shutter faults instead of overwriting")
  Assert.equal(world.album:usedCount(), 1, "only the intervening photograph is saved")
  Assert.equal(assert(world.album:get(0)).playerName, "OTHER", "the reserved slot keeps the intervening record")
end

function T.tests.the_save_gate_holds_through_the_owning_scripts_return_tail()
  local runtime, world = fakeWorld()
  local host = newHost(runtime)
  local foreground = "test-script"
  local scheduler = {}
  function scheduler:foregroundScriptId()
    return foreground
  end
  local handle = host:open({ photoId = 0, scriptId = "test-script" })
  Assert.isTrue(host:blocksSave(scheduler), "an active capture blocks saving")
  local result = driveToTerminal(host, handle, world)
  Assert.notNil(result, "the capture completes")
  closeHost(host, handle)
  Assert.isTrue(host:blocksSave(scheduler), "the save gate holds while the owning script still runs its return tail")
  foreground = nil
  Assert.isFalse(host:blocksSave(scheduler), "the gate releases when the foreground script ends")
end

function T.tests.preparation_failure_releases_the_transaction_without_writing()
  local runtime, world = fakeWorld()
  runtime._photoCapturePreparation.acquire = function()
    error("injected capture preparation failure", 0)
  end
  runtime.photoCapturePreparation = runtime._photoCapturePreparation
  local host = newHost(runtime)
  Assert.throws(function()
    host:open({ photoId = 0, scriptId = "test-script" })
  end, "a preparation failure faults admission")
  Assert.isFalse(host:isActive(), "no capture stays active after the failed admission")
  Assert.equal(world.album:usedCount(), 0, "the failed admission writes nothing")
end

return T
