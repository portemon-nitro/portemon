-- Incoming calls across the real FieldSession: a competing field claim
-- owns the tick while an eligible call waits, ringing never opens a
-- second modal on its own, preemption clears only transient ring state
-- while the pending trigger survives, and only genuine producer facts
-- raise triggers while absent world systems stay silent. The session
-- owns the claim, the accepted host handle, and terminal release; the
-- phone side runs through the real companion state, calendar, random
-- streams, policy, reward, and world-context providers. Host audio, host
-- input snapshots, and the companion application lease are the only
-- recording boundaries.

local Assert = require("tests.support.Assert")
local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
local PokegearCalendar = require("game.hgss.src.pokegear.PokegearCalendar")
local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
local PokegearState = require("libs.hgss.src.save.PokegearState")
local PhoneRewards = require("game.hgss.src.pokegear.PhoneRewards")
local PhoneWorldContext = require("game.hgss.src.pokegear.PhoneWorldContext")
local FieldSession = require("libs.hgss.src.field.FieldSession")
local PokegearSources = require("romdump.src.config.PokegearSources")

local T = {
  metadata = {
    tags = { "pokegear" },
  },
  tests = {},
}

local MOM_KEY = "custom.mom"
local TRAINER_KEY = "custom.trainer-plain"
local BILL_KEY = "custom.bill"
local OAK_KEY = "custom.oak"
local MOM_TRIGGER = PhoneRewards.MOM_GIFT_TRIGGER
local BILL_TRIGGER = "custom.bill-pc-full"
local OAK_TRIGGER = "custom.oak-dex-threshold"
local MOM_PURCHASES = PokegearSources.momPurchaseRecords("heartgold")
local ITEM_KEYS = {}
for _, purchase in ipairs(MOM_PURCHASES) do
  ITEM_KEYS[purchase.nativeItemId] = "test.native-item-" .. tostring(purchase.nativeItemId)
end
local ITEM_CATALOG = {
  itemKeyByNativeId = function(_, nativeId)
    local key = ITEM_KEYS[nativeId]
    assert(key ~= nil, "test catalog contains each compiled Mom item")
    return key
  end,
  item = function(_, key)
    for nativeId, itemKey in pairs(ITEM_KEYS) do
      if itemKey == key then
        return { nativeId = nativeId }
      end
    end
    error("test catalog has no item " .. key, 0)
  end,
}

---@param path string
---@return table
local function visualRef(path)
  return { image = path, width = 32, height = 32, anchorX = 0, anchorY = 0 }
end

-- Per-skin radio text palette banks (title and window, sixteen colors
-- each): the schema requires them on every validating manifest.
local function radioTextPalette()
  local bank = {}
  for index = 1, 16 do
    bank[index] = { r = index, g = index, b = index }
  end
  local palettes = {}
  for skin = 0, 5 do
    palettes[skin] = { title = bank, window = bank }
  end
  return palettes
end

-- The required phone call-dim roles beside the panel stub: the suites
-- below never paint the phone, but the generated family identity
-- requires the dim roles on every validating manifest.
local function phoneDimSection()
  local section = {
    panel = visualRef("assets/generated/pokegear/phone-panel.g4im"),
    foregroundDim = {},
    foregroundDimChoice = {},
    dimShellForeground = {},
    listPaletteDim = {},
  }
  for skin = 0, 5 do
    local suffix = "-skin-" .. skin .. ".png"
    section.foregroundDim[skin] = visualRef("assets/generated/pokegear/phone-foreground-dim" .. suffix)
    section.foregroundDimChoice[skin] = visualRef("assets/generated/pokegear/phone-foreground-dim-choice" .. suffix)
    section.dimShellForeground[skin] = visualRef("assets/generated/pokegear/phone-dim-shell-foreground" .. suffix)
    local palette = {}
    for index = 1, 16 do
      palette[index] = { r = index, g = index, b = index }
    end
    section.listPaletteDim[skin] = palette
  end
  local dimSprites = {}
  for sequence = 1, 9 do
    dimSprites[sequence] = {
      frames = {
        {
          image = "assets/generated/pokegear/phone-sprite-dim-phone-" .. sequence .. "-1.g4im",
          width = 16,
          height = 16,
          anchorX = -8,
          anchorY = -8,
          duration = 1,
        },
      },
      playMode = "forward",
      loopStartFrameIdx = 0,
    }
  end
  section.spritesDim = { phone = dimSprites }
  return section
end

---@param key string
---@param name string
---@param weight integer
---@return table
local function contactRecord(key, name, weight, family)
  return { key = key, name = name, sortWeight = weight, family = family }
end

-- The durable trigger facts the coordinator selects from: the trigger
-- key, its owning contact, and its source slot. Every trigger launches
-- with the source isScriptedCall marker 3, so the launch clears the
-- trigger it picked; the single-fire behaviour below is the locked
-- contract.
---@param key string
---@param contact string
---@return table
local function triggerRecord(key, contact)
  local slot = key == MOM_TRIGGER and 12 or key == BILL_TRIGGER and 13 or 14
  return { key = key, contact = contact, slot = slot, forcePickUp = false }
end

---@param contacts table[]
---@param triggers table[]
---@return table
local function fixtureManifest(contacts, triggers)
  local order = {}
  for _, contact in ipairs(contacts) do
    order[#order + 1] = contact.key
  end
  return {
    schema = "g4-pokegear-assets-v9",
    skins = { 0, 1, 2, 3, 4, 5 },
    shell = { foreground = visualRef("assets/generated/pokegear/shell-foreground-skin-0.g4im") },
    configure = {
      foreground = { [0] = visualRef("assets/generated/pokegear/configure-foreground-skin-0.g4im") },
      patch = { [0] = visualRef("assets/generated/pokegear/configure-patch-skin-0.g4im") },
      sprites = {
        configure = {
          [1] = {
            frames = {
              {
                image = "assets/generated/pokegear/configure-sprite-1-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
        },
      },
    },
    phone = phoneDimSection(),
    map = {
      foreground = { [0] = visualRef("assets/generated/pokegear/map-foreground-skin-0.g4im") },
      world = { [0] = visualRef("assets/generated/pokegear/map-world-skin-0.g4im") },
      markingPanel = { [0] = visualRef("assets/generated/pokegear/map-marking-panel-skin-0.g4im") },
      markingBackdrop = { [0] = visualRef("assets/generated/pokegear/map-marking-backdrop-skin-0.g4im") },
      upper = { [0] = visualRef("assets/generated/pokegear/map-upper-skin-0.g4im") },
      previews = { [0] = visualRef("assets/generated/pokegear/map-previews-skin-0.g4im") },
      sprites = {
        markers = {
          [1] = {
            frames = {
              {
                image = "assets/generated/pokegear/map-sprite-markers-1-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
        },
      },
      textPalette = { [0] = { { r = 0, g = 0, b = 0 } } },
      wordPalette = { { r = 0, g = 0, b = 0 } },
    },
    fly = {
      world = { [0] = visualRef("assets/generated/pokegear/fly-world-skin-0.g4im") },
      foreground = { [0] = visualRef("assets/generated/pokegear/fly-foreground-skin-0.g4im") },
      top = { [0] = visualRef("assets/generated/pokegear/fly-top-skin-0.g4im") },
      upper = { [0] = visualRef("assets/generated/pokegear/fly-upper-skin-0.g4im") },
      previews = { [0] = visualRef("assets/generated/pokegear/fly-previews-skin-0.g4im") },
      menuTiles = { [0] = visualRef("assets/generated/pokegear/fly-menu-tiles-skin-0.g4im") },
      menuPalette = { { r = 0, g = 0, b = 0 } },
      textPalette = { [0] = { { r = 0, g = 0, b = 0 } } },
    },
    radio = {
      main = { [0] = visualRef("assets/generated/pokegear/radio-main-skin-0.g4im") },
      second = { [0] = visualRef("assets/generated/pokegear/radio-second-skin-0.g4im") },
      upper = { [0] = visualRef("assets/generated/pokegear/radio-upper-skin-0.g4im") },
      sprites = {
        radio = {
          [1] = {
            frames = {
              {
                image = "assets/generated/pokegear/radio-sprite-radio-1-1.g4im",
                width = 16,
                height = 16,
                anchorX = -8,
                anchorY = -8,
                duration = 1,
              },
            },
            playMode = "forward",
            loopStartFrameIdx = 0,
          },
        },
      },
      textPalette = radioTextPalette(),
    },
    catalog = {
      contacts = contacts,
      contactOrder = order,
      callDefinitions = {},
      callTriggers = triggers,
      rematches = {},
      gifts = {},
      momPurchases = MOM_PURCHASES,
      locations = {
        { key = "custom.new-bark" },
      },
      flypoints = {},
      regionMap = require("tests.support.PokegearRegionMapFixture").build(),
      reception = {},
      shows = {},
      radioEffects = {},
      radioAudio = {},
      outbreakMaps = {},
      outbreakOrder = {},
      talkMaps = {},
    },
    text = {},
    sequences = {},
  }
end

-- One civil sample on a fixed morning that never crosses a day boundary,
-- so expectations need no date arithmetic. Minutes past the hour carry
-- into the hour, keeping every sample a valid civil time.
---@param minute integer
---@param second integer?
---@return table<string, integer>
local function moment(minute, second)
  return {
    year = 2024,
    month = 1,
    day = 8,
    hour = 10 + math.floor(minute / 60),
    minute = minute % 60,
    second = second or 0,
  }
end

---@param overrides table<string, unknown>?
---@return table<string, unknown>
local function opportunityArgs(overrides)
  local args = {
    mapId = 1,
    movementState = "none",
    higherPriorityClaimed = false,
  }
  for key, value in pairs(overrides or {}) do
    args[key] = value
  end
  return args
end

---@param stuck boolean?
---@return table
local function ringAudio(stuck)
  local audio = { plays = {}, playing = false, stuck = stuck == true }
  ---@param sequence string
  function audio:playRing(sequence)
    self.plays[#self.plays + 1] = sequence
    self.playing = true
  end
  function audio:isRingPlaying()
    return self.playing == true
  end
  function audio:completeRing()
    if not self.stuck then
      self.playing = false
    end
  end
  return audio
end

---@return table
local function recordingHost()
  local host = {
    opens = {},
    active = false,
    steps = 0,
    closes = 0,
    cancels = 0,
    finishOnStep = false,
  }
  ---@param args table<string, unknown>
  ---@return table
  function host:open(args)
    assert(type(args) == "table", "companion opens carry their request record")
    if self.failOpen then
      error("companion host acquisition failed: test-injected busy lease", 0)
    end
    self.opens[#self.opens + 1] = args
    self.handle = { id = #self.opens }
    self.active = true
    return self.handle
  end
  function host:isActive()
    return self.active
  end
  function host:activeHandle()
    return self.handle
  end
  function host:step(handle)
    assert(handle == self.handle, "the field steps only its acquired handle")
    self.steps = self.steps + 1
  end
  function host:result(handle)
    assert(handle == self.handle, "the field reads only its acquired handle")
    return self.finishOnStep and self.steps > 0 and { status = "complete" } or nil
  end
  function host:close(handle)
    assert(handle == self.handle, "the field closes only its acquired handle")
    self.closes = self.closes + 1
    self.active = false
  end
  function host:cancel(reason)
    assert(type(reason) == "string", "field cancellation identifies its reason")
    self.cancels = self.cancels + 1
    self.active = false
  end
  return host
end

-- A coordinator over real companion providers with the durable trigger
-- facts under test. Only the coordinator itself is the behaviour under
-- test; the host is fixed at construction.
---@param seed integer
---@param contacts table[]
---@param triggers table[]
---@param setTriggers string[]
---@return table
local function freshCoordinator(seed, contacts, triggers, setTriggers)
  local IncomingCalls = require("game.hgss.src.pokegear.IncomingCalls")
  local record = PokegearAssetSchema.validate(fixtureManifest(contacts, triggers))
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local state = PokegearState.new({ seed = seed }, { catalog = record.catalog })
  for _, contact in ipairs(contacts) do
    state:registerContact(contact.key)
  end
  for _, key in ipairs(setTriggers) do
    state:setTrigger(key, true)
  end
  local trace = {}
  local host = recordingHost()
  local scriptStarts = {}
  return {
    calls = IncomingCalls.new({
      state = state,
      catalog = record.catalog,
      calendar = PokegearCalendar.new(state),
      random = PokegearRandom.new(seed, { trace = trace, traceLimit = 4096 }),
      world = PhoneWorldContext.new({ state = state, flags = {} }),
      host = host,
      audio = ringAudio(false),
      startCallScript = function()
        scriptStarts[#scriptStarts + 1] = true
        return "scene-" .. tostring(#scriptStarts)
      end,
      mapReceivesCalls = function()
        return true
      end,
    }),
    scriptStarts = scriptStarts,
    state = state,
    trace = trace,
    record = record,
    host = host,
  }
end

---@param calls table
local function driveEligible(calls)
  calls:onFieldClock(moment(0))
  calls:onFieldClock(moment(10))
  calls:onFieldClock(moment(20))
end

-- Finds a seed whose first eight random-gate draws all fail, so silence
-- sweeps stay deterministic no matter how many evaluations they drive.
-- Labels never perturb stream values, so the throwaway probe predicts
-- the coordinator's draws exactly.
---@return integer
local function findSilentSeed()
  for seed = 1, 100000 do
    local probe = PokegearRandom.new(seed)
    local silent = true
    for _ = 1, 8 do
      if probe:mt("probe") % 100 <= 50 then
        silent = false
        break
      end
    end
    if silent then
      return seed
    end
  end
  error("the seed scan finds no eight-fold silent gate seed", 0)
  return -1
end

-- The real field session in the established session-test shape: every
-- tick collaborator the session steps is present, input stays idle, and
-- only the script lock, battle flag, and menu modality move under test
-- control. The incoming-call collaborator rides the optional
-- construction seam the coordinator owns.
---@param opts table<string, unknown>
---@return table session, table controls
local function makeFieldSession(opts)
  local controls = {
    scriptOwnsInput = false,
    menuModal = false,
    dialogueModal = false,
    applicationActive = false,
    menuRequests = 0,
    uiBegins = 0,
    uiClears = 0,
    interactions = 0,
  }
  local player = {
    fieldX = 4,
    fieldZ = 13,
    worldX = 0,
    worldY = 0,
    worldZ = 0,
    surfaceId = 0,
    facing = "south",
    motion = "idle",
    updateFixed = function()
      return false
    end,
    takeCommittedTerrainSteps = function()
      return nil
    end,
    takeSpinSlideEvents = function()
      return nil
    end,
    takeInputMovementStart = function()
      return nil
    end,
    playOutWallBump = function() end,
    advanceTickMotion = function()
      return false
    end,
    isForcedMoving = function()
      return false
    end,
    isIceForcedMoving = function()
      return false
    end,
    stopAndFace = function() end,
    collisionCandidates = function(self)
      return { { fieldX = self.fieldX, fieldZ = self.fieldZ, surfaceId = self.surfaceId } }
    end,
    collisionCandidatesInto = function(self, out)
      local current = out[1]
      if current == nil then
        current = {}
        out[1] = current
      end
      current.fieldX = self.fieldX
      current.fieldZ = self.fieldZ
      current.surfaceId = self.surfaceId
      out[2] = nil
      return out
    end,
    collapseRenderInterpolation = function() end,
    clearGesturePresentation = function() end,
    presentationState = function(self)
      return {
        locomotionActive = self.motion == "walking",
        gesturePose = nil,
        gestureTick = nil,
        gestureOffsetY = 0,
      }
    end,
    presentationStateInto = function(self, out)
      out.locomotionActive = self.motion == "walking"
      out.gesturePose = nil
      out.gestureTick = nil
      out.gestureOffsetY = 0
      return out
    end,
  }
  controls.player = player
  local transition = {
    phase = "idle",
    locked = false,
    updateFixed = function() end,
    start = function()
      error("no warp", 0)
    end,
  }
  controls.transition = transition
  local scheduler = {
    step = function() end,
    playerInputLocked = function()
      return controls.scriptOwnsInput
    end,
    playerInputOwned = function()
      return controls.scriptOwnsInput
    end,
    foregroundEnvironmentId = function()
      return nil
    end,
    foregroundTrigger = function()
      return nil
    end,
    autonomousActorsLocked = function()
      return false
    end,
    autonomousActorLocked = function()
      return false
    end,
  }
  local menuHost = {
    isModal = function()
      return controls.menuModal
    end,
    inputEvents = function(_, events)
      return events
    end,
    advance = function() end,
  }
  local session = FieldSession.new({
    versionId = "heartgold",
    currentMap = { mapId = 61, fieldData = { events = { warps = {} } }, updateAnimated = function() end },
    player = player,
    camera = { updateFixed = function() end },
    transition = transition,
    actors = {
      beginFixedStep = function() end,
      step = function() end,
      takeCommittedSteps = function()
        return nil
      end,
      cameraTargetId = function()
        return nil
      end,
    },
    input = {
      snapshot = function()
        return {}
      end,
      uiSnapshot = function()
        return {}
      end,
      clearEdges = function() end,
      beginUi = function()
        controls.uiBegins = controls.uiBegins + 1
      end,
      clearUi = function()
        controls.uiClears = controls.uiClears + 1
      end,
    },
    dialogue = {
      isModal = function()
        return controls.dialogueModal
      end,
      step = function()
        controls.dialogueSteps = (controls.dialogueSteps or 0) + 1
      end,
    },
    scriptScheduler = scheduler,
    scriptClient = {
      consume = function()
        return require("libs.hgss.src.script.ScriptInteractionClient").RESULTS.blocked
      end,
    },
    menuHost = menuHost,
    contextChoice = {
      isActive = function()
        return false
      end,
    },
    contextChoicePresentation = function()
      return nil
    end,
    signpost = {
      isModal = function()
        return false
      end,
    },
    applicationHost = {
      isActive = function()
        return controls.applicationActive
      end,
      phase = function()
        return "menu"
      end,
      updateFixed = function() end,
      activeUiInput = function()
        return nil
      end,
      requestOpen = function()
        controls.menuRequests = controls.menuRequests + 1
        return false
      end,
      takeReopen = function()
        return false
      end,
    },
    pcApplications = {
      isActive = function()
        return false
      end,
      cancelPointerCapture = function() end,
    },
    interactions = {
      resolve = function()
        controls.interactions = controls.interactions + 1
        return nil
      end,
    },
    fishingHost = { updateFixed = function() end, notice = function() end },
    fieldEntranceIndicator = { updateFixed = function() end },
    eventResolver = {
      resolveCoordinate = function()
        return nil
      end,
      resolvePassiveSign = function()
        return nil
      end,
    },
    eventState = {
      getVar = function() end,
      setFlag = function() end,
    },
    incomingCalls = opts.incomingCalls,
    pokegearApplications = opts.pokegearApplications,
  })
  return session, controls
end

local function answerThroughFieldInput(rig)
  local session = makeFieldSession({ incomingCalls = rig.calls, pokegearApplications = rig.host })
  session:updateFixed({ actionPressed = true })
  Assert.equal(#rig.host.opens, 1, "one field Action edge acquires one incoming call")
  Assert.isTrue(rig.host:isActive(), "the field owns the accepted host handle")
  Assert.equal(rig.host.opens[1].parentOwner, "field:incoming", "ambient calls use the stable field owner")
  Assert.equal(rig.host.steps, 0, "the answer edge does not step the newly acquired conversation")
  session:dispose()
end

-- A competing field claim owns the tick while an eligible call waits:
-- script ownership, battle activity, and menu modality each suppress the
-- ring through the real session, ringing never opens a modal on its own,
-- and preemption resets the manager while the trigger survives.
function T.tests.a_competing_field_claim_owns_the_tick_and_ringing_never_opens_a_second_modal()
  local rig = freshCoordinator(4242, {
    contactRecord(MOM_KEY, "MOM", 10, "mother"),
    contactRecord(TRAINER_KEY, "JACE", 20, "trainer"),
  }, { triggerRecord(MOM_TRIGGER, MOM_KEY) }, { MOM_TRIGGER })
  local calls = rig.calls
  driveEligible(calls)
  local session, controls = makeFieldSession({ incomingCalls = calls, pokegearApplications = rig.host })

  -- A foreground script owns the tick: no ring starts and the companion
  -- lease stays untouched.
  controls.scriptOwnsInput = true
  session:updateFixed({})
  Assert.isFalse(calls:notification(), "a script-owned tick never rings")
  Assert.equal(#rig.host.opens, 0, "a script-owned tick opens no companion modal")
  controls.scriptOwnsInput = false

  -- An active battle owns the tick the same way.
  session:setBattleActive(true)
  session:updateFixed({})
  Assert.isFalse(calls:notification(), "a battle-active tick never rings")
  Assert.equal(#rig.host.opens, 0, "a battle-active tick opens no companion modal")
  session:setBattleActive(false)

  -- A modal menu owns the tick the same way.
  controls.menuModal = true
  session:updateFixed({})
  Assert.isFalse(calls:notification(), "a menu-modal tick never rings")
  Assert.equal(#rig.host.opens, 0, "a menu-modal tick opens no companion modal")
  controls.menuModal = false

  -- With every claim released, the next stable tick rings without
  -- opening anything: the ring waits for acceptance, never steals input.
  session:updateFixed({})
  local ringing = calls:notification()
  Assert.notNil(ringing, "the released tick rings the waiting caller")
  assert(type(ringing) == "table", "ringing publishes its caller view")
  Assert.equal(ringing.contactKey, MOM_KEY, "the released tick rings the pending trigger owner")
  Assert.equal(#rig.host.opens, 0, "ringing starts no companion modal on its own")

  -- A higher-priority event during the ring resets the manager like the
  -- source event dispatch: the view goes quiet, the pending trigger
  -- survives, and the eligibility clock restarts, so an instant re-ring is
  -- refused until ten fresh minutes have passed.
  controls.menuModal = true
  session:updateFixed({})
  Assert.isFalse(calls:notification(), "a higher-priority event quiets the active ring")
  Assert.isTrue(rig.state:readPhone().triggers[MOM_TRIGGER] == true, "preemption preserves the pending event trigger")
  Assert.equal(#rig.host.opens, 0, "preemption opens no companion modal")
  controls.menuModal = false
  session:updateFixed({})
  Assert.isFalse(calls:notification(), "the restarted eligibility clock refuses an instant re-ring")
  calls:onFieldClock(moment(30))
  calls:onFieldClock(moment(40))
  session:updateFixed({})
  local again = calls:notification()
  Assert.notNil(again, "the surviving trigger rings again after ten fresh minutes")
  assert(type(again) == "table", "ringing publishes its caller view")
  Assert.equal(again.contactKey, MOM_KEY, "the re-ring still names the trigger owner")

  -- The direct warp/battle seam resets only an active ring: with nothing
  -- pending the accumulated minutes survive it.
  calls:resetIfActive("transition")
  Assert.isFalse(calls:notification(), "the manager reset quiets the view")
  calls:onFieldClock(moment(50))
  calls:resetIfActive("transition")
  session:updateFixed({})
  Assert.notNil(calls:notification(), "an idle reset keeps the eligibility minutes")
  session:updateFixed({ actionPressed = true })
  Assert.equal(#rig.host.opens, 1, "only acceptance opens the companion modal, exactly once")
  Assert.isFalse(calls:notification(), "acceptance ends the ring")
  session:dispose()
  calls:dispose()
end

function T.tests.field_session_cancels_only_its_ambient_host_handle_once()
  local rig = freshCoordinator(4242, {
    contactRecord(MOM_KEY, "MOM", 10, "mother"),
  }, { triggerRecord(MOM_TRIGGER, MOM_KEY) }, { MOM_TRIGGER })
  driveEligible(rig.calls)
  rig.calls:onOpportunity(opportunityArgs())
  local session = makeFieldSession({ incomingCalls = rig.calls, pokegearApplications = rig.host })
  session:updateFixed({ actionPressed = true })
  Assert.equal(#rig.host.opens, 1, "field input acquires the ambient handle")

  local foreignHandle = { id = 99 }
  rig.host.handle = foreignHandle
  session:dispose()
  Assert.equal(rig.host.cancels, 0, "session teardown leaves another host owner's handle alone")
  Assert.isTrue(rig.host.active, "the unrelated host lease remains active")
  Assert.equal(rig.host.handle, foreignHandle, "the unrelated handle remains the host owner")
  rig.calls:dispose()

  local ownedRig = freshCoordinator(4242, {
    contactRecord(MOM_KEY, "MOM", 10, "mother"),
  }, { triggerRecord(MOM_TRIGGER, MOM_KEY) }, { MOM_TRIGGER })
  driveEligible(ownedRig.calls)
  ownedRig.calls:onOpportunity(opportunityArgs())
  local ownedSession = makeFieldSession({
    incomingCalls = ownedRig.calls,
    pokegearApplications = ownedRig.host,
  })
  ownedSession:updateFixed({ actionPressed = true })
  ownedSession:dispose()
  ownedSession:dispose()
  Assert.equal(ownedRig.host.cancels, 1, "repeated teardown cancels the owned handle exactly once")
  Assert.isFalse(ownedRig.host.active, "owned teardown releases the accepted host lease")
  ownedRig.calls:dispose()
end

function T.tests.ambient_call_steps_once_per_tick_and_closes_once_on_terminal_result()
  local rig = freshCoordinator(4242, {
    contactRecord(MOM_KEY, "MOM", 10, "mother"),
  }, { triggerRecord(MOM_TRIGGER, MOM_KEY) }, { MOM_TRIGGER })
  driveEligible(rig.calls)
  rig.calls:onOpportunity(opportunityArgs())
  local session, controls = makeFieldSession({ incomingCalls = rig.calls, pokegearApplications = rig.host })
  session:updateFixed({ actionPressed = true })
  Assert.equal(rig.host.steps, 0, "the initiating action is not replayed into the phone UI")

  rig.host.finishOnStep = true
  session:updateFixed({})
  Assert.equal(rig.host.steps, 1, "the ambient handle advances once on its owned fixed tick")
  Assert.equal(rig.host.closes, 1, "the terminal result closes the accepted handle exactly once")
  Assert.equal(rig.host.cancels, 0, "terminal completion does not route through cancellation")
  Assert.isFalse(rig.host:isActive(), "terminal completion releases the host lease")
  Assert.equal(controls.uiClears, 1, "terminal completion restores field input capture")

  session:updateFixed({})
  session:dispose()
  Assert.equal(rig.host.steps, 1, "the closed handle never steps again")
  Assert.equal(rig.host.closes, 1, "the closed handle never closes again")
  rig.calls:dispose()
end

function T.tests.failed_host_acquisition_keeps_the_ring_and_does_not_dispatch_the_action()
  local rig = freshCoordinator(4242, {
    contactRecord(MOM_KEY, "MOM", 10, "mother"),
  }, { triggerRecord(MOM_TRIGGER, MOM_KEY) }, { MOM_TRIGGER })
  driveEligible(rig.calls)
  rig.calls:onOpportunity(opportunityArgs())
  rig.host.failOpen = true
  local session, controls = makeFieldSession({ incomingCalls = rig.calls, pokegearApplications = rig.host })

  Assert.throws(function()
    session:updateFixed({ actionPressed = true })
  end, "a field answer propagates the attributed host acquisition failure")
  Assert.isTrue(type(rig.calls:notification()) == "table", "failed acquisition preserves the ringing view")
  Assert.isTrue(rig.state:readPhone().triggers[MOM_TRIGGER] == true, "failed acquisition preserves Mom's trigger")
  Assert.isFalse(rig.host:isActive(), "failed acquisition leaves no host lease active")
  Assert.equal(controls.interactions, 0, "the failed answer edge never dispatches ordinary interaction")
  Assert.equal(controls.uiBegins, 0, "failed acquisition never transfers field input capture")
  rig.calls:dispose()
end

function T.tests.ambient_answer_action_yields_to_higher_priority_field_claims()
  local cases = {
    {
      name = "script lock",
      claim = function(_, controls)
        controls.scriptOwnsInput = true
      end,
    },
    {
      name = "battle",
      claim = function(session)
        session:setBattleActive(true)
      end,
    },
    {
      name = "modal dialogue",
      claim = function(_, controls)
        controls.dialogueModal = true
      end,
    },
    {
      name = "transition",
      claim = function(_, controls)
        controls.transition.phase = "locked"
      end,
    },
    {
      name = "mid-step movement",
      claim = function(_, controls)
        controls.player.motion = "walking"
      end,
    },
    {
      name = "Start Menu edge",
      menuPressed = true,
      claim = function() end,
    },
    {
      name = "active application",
      claim = function(_, controls)
        controls.applicationActive = true
      end,
    },
  }

  for _, case in ipairs(cases) do
    local rig = freshCoordinator(4242, {
      contactRecord(MOM_KEY, "MOM", 10, "mother"),
    }, { triggerRecord(MOM_TRIGGER, MOM_KEY) }, { MOM_TRIGGER })
    driveEligible(rig.calls)
    rig.calls:onOpportunity(opportunityArgs())
    local session, controls = makeFieldSession({ incomingCalls = rig.calls, pokegearApplications = rig.host })
    case.claim(session, controls)
    session:updateFixed({ actionPressed = true, menuPressed = case.menuPressed == true })
    Assert.equal(#rig.host.opens, 0, case.name .. " keeps ambient acceptance from acquiring a host")
    Assert.isTrue(rig.state:readPhone().triggers[MOM_TRIGGER] == true, case.name .. " preserves Mom's trigger")
    if case.name == "Start Menu edge" then
      Assert.equal(controls.menuRequests, 1, "the simultaneous menu edge gets its existing arbitration turn")
    end
    if case.name == "modal dialogue" then
      Assert.equal(controls.dialogueSteps, 1, "the modal dialogue keeps its own input tick")
    end
    rig.calls:dispose()
  end
end

-- Only genuine producer facts raise triggers and each fires once: an
-- earned savings purchase rings its owner a single time, a genuinely
-- full box reads full while absent box data fails with attribution and
-- raises nothing, below-threshold and absent dex facts stay silent, and
-- absent daycare, safari, and kurt systems never fabricate a call across
-- a long silence sweep.
---@param seenCount integer
---@param caughtCount integer
---@return table live Dex owner fixture
local function dexOwner(seenCount, caughtCount)
  local seen, caught = {}, {}
  for index = 1, seenCount do
    seen[index] = index
  end
  for index = 1, caughtCount do
    caught[index] = index
  end
  return {
    bucket = function()
      return { seen = seen, caught = caught }
    end,
    isNationalDexComplete = function()
      return false
    end,
    -- Phone dex facts read the live owner counts, never the serialized
    -- bucket arrays: the fixture answers the same narrow query surface.
    countSeen = function()
      return seenCount
    end,
    countCaught = function()
      return caughtCount
    end,
  }
end

function T.tests.only_genuine_producer_facts_raise_triggers_and_absent_owners_stay_silent()
  local contacts = {
    contactRecord(MOM_KEY, "MOM", 10, "mother"),
    contactRecord(BILL_KEY, "BILL", 20, "bill"),
    contactRecord(OAK_KEY, "OAK", 30, "oak"),
  }
  local triggers = {
    triggerRecord(MOM_TRIGGER, MOM_KEY),
    triggerRecord(BILL_TRIGGER, BILL_KEY),
    triggerRecord(OAK_TRIGGER, OAK_KEY),
  }
  local seed = findSilentSeed()

  -- An earned savings purchase is a genuine producer fact: the real
  -- reward path sets the gift trigger, the coordinator rings its owner,
  -- and answering closes the source launch boundary like every other
  -- trigger launch.
  do
    local rig = freshCoordinator(seed, contacts, triggers, {})
    local candidate = PhoneRewards.preparePurchases(rig.state:revision(), {
      state = rig.state,
      balance = 950,
      previousBalance = 800,
      random = PokegearRandom.new(seed),
      itemCatalog = ITEM_CATALOG,
      momPurchases = rig.record.catalog.momPurchases,
    })
    candidate.publish()
    Assert.isTrue(
      rig.state:readPhone().triggers[MOM_TRIGGER] == true,
      "the earned purchase sets the gift trigger through the real reward path"
    )
    driveEligible(rig.calls)
    rig.calls:onOpportunity(opportunityArgs())
    local ringing = rig.calls:notification()
    Assert.notNil(ringing, "the genuine purchase trigger rings")
    assert(type(ringing) == "table", "ringing publishes its caller view")
    Assert.equal(ringing.contactKey, MOM_KEY, "the purchase trigger rings its owner")
    Assert.equal(#rig.host.opens, 0, "the genuine ring opens no modal before acceptance")
    answerThroughFieldInput(rig)
    Assert.deepEqual(rig.state:readPhone().triggers, {}, "answering Mom clears the launched gift trigger")
    rig.calls:dispose()
  end

  -- A genuinely full box is a fact while absent box data is an attributed
  -- failure: the full read reports zero free slots, the absent read names
  -- its missing owner and raises no trigger, and the placed full-box
  -- trigger fires exactly once.
  do
    local rig = freshCoordinator(seed, contacts, triggers, {})
    local full = PhoneWorldContext.new({ state = rig.state, flags = {}, pc = { freeSlots = 0 } })
    Assert.equal(full:read("bill.pc-free"), 0, "a genuinely full box reports zero free slots")
    local bare = PhoneWorldContext.new({ state = rig.state, flags = {} })
    local failure = Assert.throws(function()
      bare:read("bill.pc-free")
    end, "absent box data must fail instead of inventing a full box")
    Assert.equal((failure --[[@as table]]).domain, "pc", "the absent box failure attributes the pc domain")
    Assert.deepEqual(rig.state:readPhone().triggers, {}, "the absent box raises no trigger")
    rig.state:setTrigger(BILL_TRIGGER, true)
    driveEligible(rig.calls)
    rig.calls:onOpportunity(opportunityArgs())
    local ringing = rig.calls:notification()
    Assert.notNil(ringing, "the genuine full-box trigger rings")
    assert(type(ringing) == "table", "ringing publishes its caller view")
    Assert.equal(ringing.contactKey, BILL_KEY, "the full-box trigger rings its owner")
    answerThroughFieldInput(rig)
    Assert.deepEqual(rig.state:readPhone().triggers, {}, "the fired trigger clears at acceptance")
    rig.calls:onFieldClock(moment(30))
    rig.calls:onOpportunity(opportunityArgs())
    Assert.isFalse(rig.calls:notification(), "the fired trigger never rings twice")
    rig.calls:dispose()
  end

  -- Below-threshold dex knowledge stays silent while a genuine
  -- at-threshold fact is honoured once; absent dex knowledge fails with
  -- attribution and raises nothing.
  do
    local rig = freshCoordinator(seed, contacts, triggers, {})
    local low = PhoneWorldContext.new({ state = rig.state, flags = {}, dex = dexOwner(5, 2) })
    Assert.equal(low:read("dex.seen"), 5, "below-threshold dex knowledge reads through")
    driveEligible(rig.calls)
    rig.calls:onOpportunity(opportunityArgs())
    Assert.isFalse(rig.calls:notification(), "below-threshold knowledge without a trigger stays silent")
    Assert.deepEqual(rig.state:readPhone().triggers, {}, "below-threshold knowledge raises no trigger")
    local missing = PhoneWorldContext.new({ state = rig.state, flags = {} })
    local failure = Assert.throws(function()
      missing:read("dex.seen")
    end, "absent dex knowledge must fail instead of inventing a threshold")
    Assert.equal((failure --[[@as table]]).domain, "dex", "the absent dex failure attributes the dex domain")
    local high = PhoneWorldContext.new({ state = rig.state, flags = {}, dex = dexOwner(200, 100) })
    Assert.equal(high:read("dex.seen"), 200, "at-threshold dex knowledge reads through")
    rig.state:setTrigger(OAK_TRIGGER, true)
    rig.calls:onFieldClock(moment(30))
    rig.calls:onOpportunity(opportunityArgs())
    local ringing = rig.calls:notification()
    Assert.notNil(ringing, "the genuine threshold trigger rings")
    assert(type(ringing) == "table", "ringing publishes its caller view")
    Assert.equal(ringing.contactKey, OAK_KEY, "the threshold trigger rings its owner")
    answerThroughFieldInput(rig)
    Assert.deepEqual(rig.state:readPhone().triggers, {}, "the fired trigger clears at acceptance")
    rig.calls:onFieldClock(moment(40))
    rig.calls:onOpportunity(opportunityArgs())
    Assert.isFalse(rig.calls:notification(), "the fired trigger never rings twice")
    rig.calls:dispose()
  end

  -- Absent daycare, safari, and kurt systems never fabricate a call: each
  -- read fails naming its domain, and a long sweep of eligible ticks
  -- with no triggers raises nothing and draws only failing gates.
  do
    local rig = freshCoordinator(seed, contacts, triggers, {})
    local bare = PhoneWorldContext.new({ state = rig.state, flags = {} })
    for _, key in ipairs({ "daycare.egg", "safari.test", "kurt.production" }) do
      local failure = Assert.throws(function()
        bare:read(key)
      end, "absent " .. key .. " must fail instead of fabricating a call")
      local domain = key:match("^([^.]+)%.")
      Assert.equal((failure --[[@as table]]).domain, domain, "the absent failure attributes " .. domain)
    end
    rig.calls:onFieldClock(moment(0))
    rig.calls:onFieldClock(moment(10))
    for minute = 20, 80, 10 do
      rig.calls:onFieldClock(moment(minute))
      rig.calls:onOpportunity(opportunityArgs())
      Assert.isFalse(rig.calls:notification(), "minute " .. minute .. " with no producers stays silent")
    end
    Assert.deepEqual(rig.state:readPhone().triggers, {}, "the sweep raises no trigger")
    Assert.isFalse(rig.calls:notification(), "polling after the sweep stays silent")
    for _, entry in ipairs(rig.trace) do
      Assert.equal(entry.stream, "mt", "the sweep draws only random gates")
      assert(type(entry.value) == "number", "gate draw recorded above")
      Assert.isTrue(entry.value % 100 > 50, "every swept gate fails")
    end
    rig.calls:dispose()
  end
end

return T
