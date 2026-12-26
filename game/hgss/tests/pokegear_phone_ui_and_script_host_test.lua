-- Foreground phone lifetime shared by menu and script entry: one feature
-- lease admits the authorized parent, refuses unrelated owners, keeps
-- routing and save capture balanced, and never recreates a lost handle.
-- A call past its committed stage reports an attributed lifecycle fault
-- on a missing handle instead of replaying its conversation, and
-- cancellation is idempotent and terminal. Script coverage runs through
-- the real scheduler lane with injected phone services; only the host
-- audio boundary and the world fixture are fakes, and the real
-- conversation engine stages every effect underneath.

local Assert = require("tests.support.Assert")

local T = {
  metadata = {
    tags = { "pokegear" },
  },
  tests = {},
}

-- Recognizable browse-mode context labels: the normal card carries its
-- eight labels as injected values, while direct call entry omits them.
-- Synthetic non-English strings keep the assertions off any fixed language.
---@return string[]
local function browseTooltips()
  return {
    "browse-tip-α-20",
    "browse-tip-α-21",
    "browse-tip-α-22",
    "browse-tip-α-23",
    "browse-tip-α-24",
    "browse-tip-α-25",
    "browse-tip-α-26",
    "browse-tip-α-27",
  }
end

-- Recognizable browse-mode menu labels: the source bank entries 0-7 in
-- order, beside the eight tooltip labels. Synthetic non-English strings
-- keep the assertions off any fixed language.
---@return string[]
local function browseMenuLabels()
  return {
    "browse-menu-\u{03b1}-0",
    "browse-menu-\u{03b1}-1",
    "browse-menu-\u{03b1}-2",
    "browse-menu-\u{03b1}-3",
    "browse-menu-\u{03b1}-4",
    "browse-menu-\u{03b1}-5",
    "browse-menu-\u{03b1}-6",
    "browse-menu-\u{03b1}-7",
  }
end

---@return string[]
local function browseMenuLabelsMain()
  local labels = browseMenuLabels()
  return { labels[1], labels[2], labels[3] }
end

---@return string[]
local function browseMenuLabelsSort()
  local labels = browseMenuLabels()
  return { labels[4], labels[5], labels[6], labels[7], labels[8] }
end

-- Source bank271 UI text behind direct and menu calls: every message
-- facade in this suite carries a provider-style resolver returning one
-- distinguishable record per entry, so hangup and choice assertions
-- read localized labels instead of invented literals.
---@param messages table the borrowed message facade to extend
---@return table the same facade with its UI resolver attached
local function withUiMessages(messages)
  messages.resolvePhoneUiMessage = function(_, entryId)
    assert(type(entryId) == "number" and entryId % 1 == 0, "phone UI text resolves through its source bank entry")
    local text = "suite-ui-271-" .. entryId
    return { text = text, tokens = { { kind = "glyph", code = 1, text = text, raw = { 1 } } } }
  end
  return messages
end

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
-- below never paint the phone card, but the generated family identity
-- requires the dim roles on every validating manifest, and a presented
-- call resolves its plates and window palette through the same family.
local function phoneDimSection()
  local section = {
    panel = visualRef("assets/generated/pokegear/phone-panel.g4im"),
    foregroundDim = {},
    foregroundDimChoice = {},
    dimShellForeground = {},
    upper = {},
    windowPalette = {},
    listPaletteDim = {},
  }
  for skin = 0, 5 do
    local suffix = "-skin-" .. skin .. ".png"
    section.foregroundDim[skin] = visualRef("assets/generated/pokegear/phone-foreground-dim" .. suffix)
    section.foregroundDimChoice[skin] = visualRef("assets/generated/pokegear/phone-foreground-dim-choice" .. suffix)
    section.dimShellForeground[skin] = visualRef("assets/generated/pokegear/phone-dim-shell-foreground" .. suffix)
    section.upper[skin] = visualRef("assets/generated/pokegear/phone-upper" .. suffix)
    local palette = {}
    local windowPalette = {}
    for index = 1, 16 do
      palette[index] = { r = index, g = index, b = index }
      windowPalette[index] = { r = 255 - index, g = index, b = 128 }
    end
    section.listPaletteDim[skin] = palette
    section.windowPalette[skin] = windowPalette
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

-- Synthetic companion catalog with one ordinary contact and one
-- invitation contact, validated through the real asset schema so the
-- host tests borrow only genuine semantic references.
---@return table
local function fixtureManifest()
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
      contacts = {
        { key = "custom.mom", family = "mother", id = 0, trainerId = 0, messageBank = 664, sortWeight = 10 },
        { key = "custom.trainer-plain", family = "kurt", id = 5, trainerId = 40, messageBank = 643, sortWeight = 20 },
        {
          key = "custom.leader-falkner",
          family = "kurt",
          id = 18,
          trainerId = 7,
          messageBank = 648,
          sortWeight = 30,
          rematchWeekday = 6,
          rematchTimeOfDay = 0,
        },
      },
      contactOrder = {
        "custom.mom",
        "custom.trainer-plain",
        "custom.leader-falkner",
      },
      callDefinitions = {},
      callTriggers = {},
      -- The gym caller's own source rematch set: base trainer first, then one
      -- later tier behind its rematch-group flag.
      rematches = { [7] = { 7, 7, 8, 0, 0, 0 } },
      gifts = {},
      momPurchases = {},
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

-- A deterministic audio boundary that counts its tones: every effect
-- wait completes on the next poll, so the conversation advances through
-- completion state rather than wall-clock waits, and every dial and
-- hangup tone is counted to prove exactly-once release. Named sequence
-- plays (the menu callback tones and the pre-hangup button tone) land in
-- `plays` in order.
---@return table
local function countingAudio()
  local completed = true
  return {
    dials = 0,
    hangups = 0,
    plays = {},
    play = function(self, sequence)
      self.plays[#self.plays + 1] = sequence
    end,
    playDialing = function(self)
      self.dials = self.dials + 1
      completed = false
    end,
    playHangup = function(self)
      self.hangups = self.hangups + 1
    end,
    isEffectWaitComplete = function(_)
      local done = completed
      completed = true
      return done
    end,
  }
end

---@param record table
---@return table services
local function worldFixture()
  local rematches = {}
  local rematchReady = {}
  local flags = {}
  return {
    flags = flags,
    momCallIntroParam = 10,
    read = function(_, key)
      return flags[key]
    end,
    setMomSavingsChoice = function(_, choice)
      flags["mom.savings-choice"] = choice
      flags.savingsChoice = choice
    end,
    -- The scripted Mother branch marks the after-naming conversation held.
    setFlag = function(_, flag)
      flags[flag] = true
    end,
    rematchReady = rematchReady,
    rematches = rematches,
    trainerDefeated = function(_, trainerNo)
      return flags["trainer." .. tostring(trainerNo)] == true
    end,
    rematchGroupUnlocked = function(_, rematchNo)
      return flags["rematch-group." .. tostring(rematchNo)] == true
    end,
    queryRematch = function(_, contact)
      return rematches[contact]
    end,
    setRematch = function(_, contact, record)
      rematches[contact] = record
      rematchReady[contact] = record.stage > 0
    end,
    nativeSelectorFacts = function()
      return {
        localMap = true,
        gaveRivalName = false,
        talkedAfterNamingRival = false,
        eggCallPending = false,
      }
    end,
    weekday = 6,
    timeOfDay = 0,
    player = { x = 5, y = 7 },
  }
end

---@param record table
---@param world table
---@param audio table
---@return table host
local function openHost(record, world, audio)
  local PokegearScriptHost = require("game.hgss.src.pokegear.PokegearScriptHost")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 4242 }, { catalog = record.catalog })
  state:registerContact("custom.mom")
  state:registerContact("custom.trainer-plain")
  state:registerContact("custom.leader-falkner")
  return PokegearScriptHost.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({
      greeting = "custom.greeting",
      program = "custom.program",
      resolveLine = function()
        return { tokens = { { kind = "glyph", code = 1, text = "X", raw = { 1 } } } }
      end,
      -- Dynamic conversations (the scripted Mother savings offer, Kurt,
      -- and the other incoming/outgoing handlers) resolve their bank
      -- entries through this reader.
      resolveContactEntry = function(_, _contact, entry)
        return { tokens = { { kind = "glyph", code = entry, text = "dyn-" .. tostring(entry), raw = { 1 } } } }
      end,
    }),
    world = world,
    audio = audio,
    random = PokegearRandom.new(4242),
    assets = record,
    regionMapOwners = function()
      local MapFixture = require("tests.support.PokegearMapFixture")
      return MapFixture.messages(), MapFixture.facts()
    end,
  }),
    state
end

---@param host table
---@param action string
---@return table handle
local function openCall(host, action)
  return host:open({
    mode = "call",
    request = { id = action, contact = "custom.trainer-plain", direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:test-parent",
  })
end

-- Steps the host until the call reports its terminal result. The bound
-- only guards against a stuck host; a healthy call settles in a few
-- fixed steps with no wall-clock waits.
---@param host table
---@param handle table
---@return table terminal result
local function settleCall(host, handle)
  for _ = 1, 40 do
    local result = host:result(handle)
    if result ~= nil then
      return result --[[@as table]]
    end
    host:step(handle, { { type = "advance" } })
  end
  error("the foreground call never reached its terminal result", 0)
end

-- The script surface the scheduler lane needs. Each missing builder
-- fails naming its absent operation, never as a nil call, so the red
-- stays attributable to the phone script surface.
---@return table
local function phoneScriptSurface()
  local S = require("gen4.script")
  assert(
    type(S.phoneSetCall) == "function",
    "the script surface has no phone call setup operation yet: a script cannot stage its pending call request"
  )
  assert(
    type(S.phoneRunCall) == "function",
    "the script surface has no phone call run operation yet: a script cannot consume its pending call request and block"
  )
  return S
end

-- Stand-in for the field's phone call manager on the script-platform
-- boundary. The real manager (IncomingCalls) is covered by its own suites;
-- the platform only needs the stage/consume contract here.
---@return table manager
local function callManagerFake()
  local manager = { staged = nil }
  function manager:stageCall(request)
    self.staged = request
  end
  function manager:takePendingCall()
    local staged = self.staged
    self.staged = nil
    if staged == nil then
      return nil
    end
    return {
      contactKey = staged.contact,
      isScriptedCall = staged.isScriptedCall,
      callScriptID = staged.callScriptID,
    }
  end
  return manager
end

---@param host table
---@param calls table?
---@return table harness
local function schedulerHarness(host, calls)
  local Registry = require("libs.script.src.Registry")
  local Composition = require("libs.script.src.Composition")
  local TaskRegistry = require("libs.script.src.TaskRegistry")
  local Scheduler = require("libs.script.src.Scheduler")
  local HgssComposition = require("libs.hgss.src.script.Composition")
  local services = { pokegearApplications = host, phoneCalls = calls or callManagerFake() }
  local registry = Registry.new()
  local composition = Composition.new(registry)
  local taskRegistry = HgssComposition.registerTasks(TaskRegistry.new())
  local scheduler = Scheduler.new({
    semantics = require("libs.hgss.src.script.RuntimeValues"),
    services = services,
    taskRegistry = taskRegistry,
    resolveComposition = function(id)
      return composition:effective(id)
    end,
  })
  return { registry = registry, composition = composition, scheduler = scheduler, services = services }
end

-- One modal owner with two entry paths: the authorized parent script
-- stages its pending request without taking the lease, blocks only when
-- it runs the call, refuses unrelated owners while active, never leaks
-- player movement, and keeps save capture denied until the return
-- transition settles. Cancellation releases exactly once.
function T.tests.script_application_lease_balances_input_routing_and_save_capture()
  require("libs.hgss.src.script.tasks.PokegearApplicationTask")
  local S = phoneScriptSurface()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local world = worldFixture()
  world.flags["mom.savings-choice"] = false
  local audio = countingAudio()
  local host, _ = openHost(record, world, audio)

  Assert.isFalse(host:isActive(), "no call owns the lease before the script runs")
  Assert.isTrue(host:isStableForSave(), "an idle host captures saves")

  local h = schedulerHarness(host)
  local resource = S.script({
    api = 1,
    id = "test.phone_lease",
    steps = {
      S.phoneSetCall({ contact = "custom.mom", scriptedCall = 2, callScriptID = 0 }),
      S.phoneRunCall(),
      S.stop(),
    },
  })
  h.registry:installBase("test.phone_lease", resource, "generated")
  local instanceId = h.scheduler:createForeground(assert(h.composition:effective("test.phone_lease")), nil, 100)

  -- Staging the pending request evaluates its operands without taking
  -- the lease or blocking the parent.
  h.scheduler:step(100, {})
  Assert.isFalse(host:isActive(), "staging the pending request takes no lease")
  Assert.notNil(h.scheduler:instance(instanceId), "the parent script stays live past its setup operation")

  -- Running the staged request takes the lease and blocks the parent.
  h.scheduler:step(101, {})
  Assert.isTrue(host:isActive(), "running the staged request takes the lease")
  Assert.isFalse(host:isStableForSave(), "an active call denies save capture")
  Assert.notNil(h.scheduler:instance(instanceId), "the parent script stays blocked while its call is live")

  -- An unrelated owner is refused while the lease is held, and the
  -- refusal leaves the authorized call untouched.
  local busy = Assert.throws(function()
    host:open({
      mode = "call",
      request = { id = "rival-1", contact = "custom.trainer-plain", direction = "outgoing", kind = "ordinary" },
      parentOwner = "script:unrelated-rival",
    })
  end, "an unrelated owner never steals the active lease")
  Assert.notNil(
    tostring(busy):find("active", 1, true)
      or tostring(busy):find("busy", 1, true)
      or tostring(busy):find("lease", 1, true),
    "the refusal names the held lease"
  )
  Assert.throws(function()
    host:open({
      mode = "townMap",
      request = { id = "map-1" },
      parentOwner = "Arrival",
    })
  end, "unrelated modal work never preempts the active call")
  Assert.isTrue(host:isActive(), "the refused admissions leave the authorized call active")

  -- Call input never moves the field player: movement-flavoured events
  -- stepped through the host leave the borrowed player position alone.
  local handle = host:activeHandle()
  Assert.notNil(handle, "the active call exposes its handle")
  host:step(handle, { { type = "move", direction = "north" }, { type = "advance" } })
  Assert.deepEqual(world.player, { x = 5, y = 7 }, "call input never leaks into field movement")

  -- The settled call reports one terminal result; the return transition
  -- keeps save capture denied until the owner closes the handle.
  for _ = 1, 40 do
    if host:result(handle) ~= nil then
      break
    end
    host:step(handle, { { type = "confirm" } })
  end
  local terminal = host:result(handle)
  Assert.notNil(terminal, "the confirmed savings choice reaches a terminal result")
  terminal = terminal --[[@as table]]
  Assert.equal(terminal.contact, "custom.mom", "the terminal result names its contact")
  Assert.equal(terminal.kind, "incoming", "the terminal result names its call kind")
  local again = host:result(handle)
  Assert.deepEqual(again, terminal, "the terminal result reads back identically until closed")
  Assert.isFalse(host:isStableForSave(), "save capture stays denied until the return transition settles")
  host:close(handle)
  Assert.isFalse(host:isActive(), "closing the handle releases the lease")
  Assert.isTrue(host:isStableForSave(), "a closed call captures saves again")
  Assert.equal(audio.hangups, 1, "the completed call released its tones exactly once")

  -- A fresh owner is admitted once the lease is free.
  local second = host:open({
    mode = "call",
    request = { id = "second-1", contact = "custom.mom", direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:second-parent",
  })
  host:cancel("test hangup")
  Assert.notNil(host:result(second), "cancelling a live call still reports its terminal result")
  Assert.isFalse(host:isActive(), "cancellation releases the lease")
  Assert.isTrue(host:isStableForSave(), "a cancelled call captures saves again")
  Assert.equal(audio.hangups, 2, "cancellation unwinds acquired tones exactly once")
  host:close(second)

  -- Task cancellation is idempotent: two cancels release once, mark the
  -- task terminal, and never reopen the line.
  local PokegearApplicationTask = require("libs.hgss.src.script.tasks.PokegearApplicationTask")
  local third = host:open({
    mode = "call",
    request = { id = "third-1", contact = "custom.mom", direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:third-parent",
  })
  local cancels = 0
  local realCancel = host.cancel
  host.cancel = function(self, reason)
    cancels = cancels + 1
    return realCancel(self, reason)
  end
  local taskCtx = { services = { pokegearApplications = host }, input = { uiEvents = {} } }
  local taskState = PokegearApplicationTask.create({
    kind = "call",
    request = { id = "third-1", contact = "custom.mom", direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:third-parent",
  }, taskCtx)
  PokegearApplicationTask.cancel(taskState, "test cancellation", taskCtx)
  PokegearApplicationTask.cancel(taskState, "test cancellation", taskCtx)
  Assert.equal(cancels, 1, "two task cancels release the host call exactly once")
  Assert.isFalse(host:isActive(), "the cancelled task leaves no active handle behind")
  local finished = PokegearApplicationTask.poll(taskState, taskCtx)
  Assert.isTrue(finished.complete, "the cancelled task polls terminal without reopening the line")
  Assert.isFalse(host:isActive(), "polling a cancelled task never recreates its call")
  Assert.isNil(PokegearApplicationTask.validate(taskState), "the terminal task state keeps its closed shape")
  Assert.notNil(
    PokegearApplicationTask.validate({ kind = "call", request = { id = "third-1" }, handle = {} }),
    "an open task shape carrying a live handle never validates"
  )
  host.cancel = realCancel
  host:close(third)
end

-- A call past its committed stage with a deliberately missing host
-- handle is an attributed lifecycle fault: the conversation is never
-- recreated, earlier effects are neither repeated nor undone, and
-- repeated cancellation stays terminal without replay.
function T.tests.missing_call_handle_after_commit_fails_without_replaying_effects()
  local PokegearApplicationTask = require("libs.hgss.src.script.tasks.PokegearApplicationTask")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local world = worldFixture()
  local audio = countingAudio()
  local host, _ = openHost(record, world, audio)
  local taskCtx = { services = { pokegearApplications = host }, input = { uiEvents = {} } }

  -- Open through the scheduler task, then drive the static mother call
  -- to its terminal result: no savings choice is owed, so the durable
  -- savings flags stay untouched before losing the handle.
  world.flags.savingsChoice = false
  world.flags["mom.savings-choice"] = false
  local taskState = PokegearApplicationTask.create({
    kind = "call",
    request = { id = "offer-1", contact = "custom.mom", direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:invite-parent",
  }, taskCtx)
  for _ = 1, 10 do
    local polled = PokegearApplicationTask.poll(taskState, taskCtx)
    if polled.complete then
      break
    end
  end
  local handle = host:activeHandle()
  if handle ~= nil then
    for _ = 1, 20 do
      if host:result(handle) ~= nil then
        break
      end
      host:step(handle, { { type = "confirm" } })
    end
  end
  Assert.isTrue(
    world.flags.savingsChoice == false and world.flags["mom.savings-choice"] == false,
    "the static call commits no savings write before result publication"
  )
  local dialsAfterCommit = audio.dials
  Assert.isTrue(dialsAfterCommit >= 1, "the committed call dialled exactly through its audio boundary")

  -- Lose the handle out of band, as a disposed view would: the next
  -- poll is a lifecycle fault naming the missing handle, never a
  -- silent reopen that replays the conversation.
  local live = host:activeHandle()
  if live ~= nil then
    host:close(live)
  end
  Assert.isFalse(host:isActive(), "the lost handle leaves no active call behind")
  local ok, fault = pcall(PokegearApplicationTask.poll, taskState, taskCtx)
  Assert.isFalse(ok, "polling with a missing handle never succeeds")
  local faultText = tostring((type(fault) == "table" and (fault.message or fault.code)) or fault):lower()
  Assert.isTrue(
    faultText:find("handle", 1, true) ~= nil
      or faultText:find("missing", 1, true) ~= nil
      or faultText:find("stale", 1, true) ~= nil
      or faultText:find("lifecycle", 1, true) ~= nil,
    "the lifecycle fault names its missing handle"
  )
  Assert.isFalse(host:isActive(), "the fault never recreates the lost conversation")
  Assert.equal(audio.dials, dialsAfterCommit, "the fault replays no dial tone")
  Assert.isTrue(world.flags.savingsChoice == false, "the fault neither repeats nor undoes any savings write")

  -- Repeated cancellation after the fault stays terminal: no error, no
  -- replay, no rollback.
  PokegearApplicationTask.cancel(taskState, "test cancellation", taskCtx)
  PokegearApplicationTask.cancel(taskState, "test cancellation", taskCtx)
  Assert.isFalse(host:isActive(), "cancelling a faulted task recreates nothing")
  Assert.equal(audio.dials, dialsAfterCommit, "cancellation replays no conversation audio")
  Assert.isTrue(world.flags.savingsChoice == false, "cancellation preserves the untouched savings flag")

  -- The released line still opens fresh: the fault consumed nothing it
  -- did not own.
  local fresh = host:open({
    mode = "call",
    request = { id = "fresh-1", contact = "custom.mom", direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:fresh-parent",
  })
  host:cancel("fresh call cleanup")
  host:close(fresh)
  Assert.isTrue(host:isStableForSave(), "the faulted host still settles fresh calls cleanly")
end

function T.tests.menu_calls_return_to_list_while_host_calls_retain_their_result()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 77 }, { catalog = record.catalog })
  state:registerContact("custom.trainer-plain")
  state:registerContact("custom.leader-falkner")
  local audio = countingAudio()
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = worldFixture(),
    audio = audio,
    random = PokegearRandom.new(77),
    tooltips = browseTooltips(),
    menuLabels = browseMenuLabels(),
  })

  local function dialSelected()
    controller:updateFixed({ { type = "confirm" } })
    controller:updateFixed({ { type = "confirm" } })
    return controller:status().view.call
  end

  local first = dialSelected()
  Assert.notNil(first, "the first contact starts a menu call")
  local firstId = first.id
  -- A menu cancellation stages the normal hangup instead of cutting
  -- it: the call stays live behind its single tone, a second cancel
  -- restarts nothing, and empty ticks settle it back to the list.
  controller:updateFixed({ { type = "cancel" } })
  Assert.isTrue(controller:status().busy, "a menu cancellation stages the hangup instead of cutting it")
  Assert.notNil(controller:status().view.call, "the staged hangup keeps its conversation projection")
  Assert.isNil(controller:takeResult(), "a staged menu cancellation publishes no script-host result")
  controller:updateFixed({ { type = "cancel" } })
  Assert.notNil(controller:status().view.call, "a second cancel never restarts the staged hangup")
  for _ = 1, 48 do
    if controller:status().view.call == nil then
      break
    end
    controller:updateFixed({})
    if controller:status().view.call == nil then
      break
    end
    controller:updateFixed({ { type = "advance" } })
  end
  local returned = controller:status()
  Assert.isFalse(returned.busy, "a completed menu call releases the child call owner")
  Assert.isFalse(returned.nestedCancel, "the returned list no longer owns nested cancel")
  Assert.isTrue(returned.dismissible, "the returned list permits gear dismissal")
  Assert.isNil(returned.view.call, "the returned list has no stale call view")
  Assert.isNil(controller:takeResult(), "a menu call result does not escape to a script host")

  controller:updateFixed({ { type = "navigate", direction = "down" } })
  local second = dialSelected()
  Assert.notNil(second, "the next registered contact starts another call")
  Assert.equal("custom.leader-falkner", second.contact, "the contact list remains usable after a call")
  Assert.isTrue(firstId ~= second.id, "each menu dial receives a distinct call id")
  controller:dispose()

  local host, _ = openHost(record, worldFixture(), countingAudio())
  local handle = openCall(host, "host-terminal")
  local terminal = settleCall(host, handle)
  Assert.deepEqual(host:result(handle), terminal, "the host retains its terminal result")
  Assert.deepEqual(host:result(handle), terminal, "the host result remains stable until close")
  host:close(handle)
  Assert.isFalse(host:isActive(), "the host closes and releases its own child once")
  Assert.throws(function()
    host:result(handle)
  end, "a closed host call rejects its stale handle")
end

-- Cancellation at each foreground stage stays terminal and exactly-once:
-- list cancellation is a no-op, menu and move cancellations return to
-- the list without persisting, and call cancellation hangs up once with
-- one terminal result. Disposal with a pending acquisition releases the
-- lease exactly once and refuses later opens.
function T.tests.call_cancellation_is_terminal_at_each_stage_and_disposal_releases_once()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 99 }, { catalog = record.catalog })
  state:registerContact("custom.trainer-plain")
  state:registerContact("custom.leader-falkner")
  local world = worldFixture()
  local audio = countingAudio()
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = world,
    audio = audio,
    random = PokegearRandom.new(99),
    tooltips = browseTooltips(),
    menuLabels = browseMenuLabels(),
  })

  -- List cancellation selects nothing and opens nothing.
  controller:updateFixed({ { type = "cancel" } })
  Assert.equal(controller:status().view.list.selected, 0, "list cancellation keeps the opening selection")
  Assert.isNil(controller:status().view.contextMenu, "list cancellation opens no menu")

  -- Menu cancellation returns to the list.
  controller:updateFixed({ { type = "confirm" } })
  Assert.notNil(controller:status().view.contextMenu, "confirming a row opens its action menu")
  controller:updateFixed({ { type = "cancel" } })
  Assert.isNil(controller:status().view.contextMenu, "menu cancellation returns to the list")

  -- Sort submenu cancellation returns to the action menu.
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(
    assert(controller:status().view, "the sort state exports its view").contextMenu.options,
    browseMenuLabelsSort(),
    "choosing Sort opens its submenu"
  )
  controller:updateFixed({ { type = "cancel" } })
  Assert.deepEqual(
    assert(controller:status().view, "the menu state exports its view").contextMenu.options,
    browseMenuLabelsMain(),
    "sort cancellation returns to the action menu"
  )
  controller:updateFixed({ { type = "cancel" } })

  -- Manual cancellation leaves move mode without persisting the order.
  local savedBefore = state:readPhone().contactOrder
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  for _ = 1, 3 do
    controller:updateFixed({ { type = "navigate", direction = "down" } })
  end
  controller:updateFixed({ { type = "confirm" } })
  Assert.isTrue(controller:status().view.list.manual, "choosing Move enters manual move mode")
  controller:updateFixed({ { type = "cancel" } })
  Assert.isFalse(controller:status().view.list.manual, "manual cancellation leaves move mode")
  Assert.deepEqual(state:readPhone().contactOrder, savedBefore, "manual cancellation persists no order")

  -- Call cancellation stages the normal hangup exactly once: the call
  -- stays live behind its single tone, a second cancel restarts
  -- nothing, and empty ticks settle it back to the list.
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.notNil(controller:status().view.call, "choosing Call starts its conversation")
  controller:updateFixed({ { type = "cancel" } })
  Assert.isTrue(controller:status().busy, "a menu cancellation stages the hangup instead of cutting it")
  Assert.notNil(controller:status().view.call, "the staged hangup keeps its conversation projection")
  Assert.isNil(controller:takeResult(), "a staged menu cancellation publishes no script-host result")
  controller:updateFixed({ { type = "cancel" } })
  Assert.notNil(controller:status().view.call, "a second cancel never restarts the staged hangup")
  for _ = 1, 48 do
    if controller:status().view.call == nil then
      break
    end
    controller:updateFixed({})
    if controller:status().view.call == nil then
      break
    end
    controller:updateFixed({ { type = "advance" } })
  end
  Assert.isFalse(controller:status().busy, "the settled hangup returns to list mode")
  Assert.isNil(controller:takeResult(), "repeated cancellation does not publish a result")
  Assert.equal(audio.hangups, 1, "call cancellation unwinds its tones exactly once")
  controller:dispose()
  controller:dispose()
  Assert.isNil(controller:takeResult(), "disposal reports no further result")

  -- Host disposal with a pending acquisition releases the lease once.
  local host, _ = openHost(record, worldFixture(), countingAudio())
  host:open({
    mode = "call",
    request = { id = "dispose-1", contact = "custom.trainer-plain", direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:dispose-parent",
  })
  Assert.isTrue(host:isActive(), "the pending acquisition owns the lease")
  host:dispose()
  Assert.isFalse(host:isActive(), "host disposal releases the pending acquisition")
  host:dispose()
  Assert.isNil(host:activeHandle(), "the released lease exposes no handle")
  Assert.throws(function()
    host:open({
      mode = "call",
      request = { id = "dispose-2", contact = "custom.trainer-plain", direction = "outgoing", kind = "ordinary" },
      parentOwner = "script:dispose-parent",
    })
  end, "a disposed host opens nothing")
end

function T.tests.phone_uses_saved_contact_order_and_keeps_automatic_sort_temporary()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic companion catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 99 }, { catalog = record.catalog })
  state:registerContact("custom.trainer-plain")
  state:registerContact("custom.mom")
  local function phone()
    return PhoneController.new({
      state = state,
      catalog = record.catalog,
      messages = withUiMessages({ greeting = "custom.greeting" }),
      world = worldFixture(),
      random = PokegearRandom.new(99),
      tooltips = browseTooltips(),
      menuLabels = browseMenuLabels(),
    })
  end

  local controller = phone()
  local rows = controller:status().view.list.rows
  Assert.deepEqual(
    { rows[1].contact, rows[2].contact },
    { "custom.trainer-plain", "custom.mom" },
    "the phone opens in the durable registration order"
  )
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  rows = controller:status().view.list.rows
  Assert.deepEqual(
    { rows[1].contact, rows[2].contact },
    { "custom.mom", "custom.trainer-plain" },
    "automatic source sorting changes only the visible order"
  )
  Assert.deepEqual(
    state:readPhone().contactOrder,
    { "custom.trainer-plain", "custom.mom" },
    "automatic sorting leaves canonical order untouched"
  )
  controller:dispose()

  state:registerContact("custom.leader-falkner")
  local reopened = phone()
  rows = reopened:status().view.list.rows
  Assert.deepEqual(
    { rows[1].contact, rows[2].contact, rows[3].contact },
    { "custom.trainer-plain", "custom.mom", "custom.leader-falkner" },
    "new registrations append after the saved order"
  )
  reopened:dispose()
end

-- Manual-mode touch bands are 16px tall (sContactListTouchHitboxes2:
-- top 8+24i, bottom +16, x4..36). Taps in the lower 8px of a 24px band
-- must not move the manual cursor; the upper 16px must.
function T.tests.manual_move_touch_bands_are_sixteen_pixels_tall()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 7 }, { catalog = record.catalog })
  state:registerContact("custom.trainer-plain")
  state:registerContact("custom.mom")
  state:registerContact("custom.leader-falkner")
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = worldFixture(),
    random = PokegearRandom.new(7),
    tooltips = browseTooltips(),
    menuLabels = browseMenuLabels(),
  })
  -- Enter manual move mode.
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.isTrue(controller:status().view.list.manual, "choosing Move enters manual mode")
  local before = controller:status().view.list.selected
  -- Tap in the lower 8px of row 0 (y = 8+16..8+24 → y=20 is dead).
  controller:updateFixed({ { type = "pointer_down", pointerId = "touch:1", x = 10, y = 20 } })
  controller:updateFixed({ { type = "pointer_up", pointerId = "touch:1", x = 10, y = 20 } })
  Assert.equal(controller:status().view.list.selected, before, "a tap in the lower 8px of a manual band moves nothing")
  -- Tap in the upper 16px of row 2 (y = 8+48+4 = 60) moves there.
  controller:updateFixed({ { type = "pointer_down", pointerId = "touch:2", x = 10, y = 60 } })
  controller:updateFixed({ { type = "pointer_up", pointerId = "touch:2", x = 10, y = 60 } })
  Assert.equal(controller:status().view.list.selected, 2, "a tap in the upper 16px moves the cursor")
  controller:dispose()
end

-- The declarative script surface stays closed and delegates meaning:
-- builders return ordinary records, the schema rejects extra keys and
-- bad enums, and runtime routes queries and updates through the
-- injected companion service while staging evaluates its operands.
function T.tests.phone_script_operations_validate_route_and_fail_with_context()
  local S = phoneScriptSurface()
  local Runtime = require("libs.script.src.Runtime")
  local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")
  Assert.deepEqual(
    S.phoneSetCall({ contact = "custom.trainer-plain", scriptedCall = 2, callScriptID = 4 }),
    { op = "phone_set_call", contact = "custom.trainer-plain", scriptedCall = 2, callScriptID = 4 },
    "setup builds its source-shaped op record"
  )
  Assert.deepEqual(S.phoneRunCall(), { op = "phone_run_call" }, "run builds its operand-free record")
  Assert.deepEqual(S.pokegearQuery({ kind = "contact_registered", contact = "custom.mom", result = S.var("seen") }), {
    op = "pokegear_query",
    kind = "contact_registered",
    contact = "custom.mom",
    result = { value = "var", id = "seen" },
  }, "query builds its typed record")
  Assert.isTrue(
    S.validate(S.script({
      api = 1,
      id = "test.phone_shapes",
      steps = {
        S.phoneSetCall({ contact = S.var("caller"), scriptedCall = 2, callScriptID = 9 }),
        S.phoneRunCall(),
        S.pokegearQuery({ kind = "rematch_trainer", contact = "custom.leader-falkner", result = S.var("tier") }),
        S.pokegearUpdate({ kind = "register_contact", contact = "custom.mom" }),
        S.stop(),
      },
    })),
    "staged operands and sync operations validate"
  )
  Assert.isNil(
    S.validate(S.script({
      api = 1,
      id = "test.phone_extra",
      steps = { S.phoneSetCall({ contact = "c", scriptedCall = 2, callScriptID = 0, extra = 1 }), S.stop() },
    })),
    "extra setup keys never validate"
  )
  Assert.isNil(
    S.validate(S.script({
      api = 1,
      id = "test.phone_bad_kind",
      steps = { S.pokegearQuery({ kind = "live_score", result = S.var("ready") }), S.stop() },
    })),
    "open query kinds never validate"
  )

  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local world = worldFixture()
  local host = openHost(record, world, countingAudio())
  local variables = {}
  local worldService = {
    getVar = function(_, id)
      return variables[id] or 0
    end,
    setVar = function(_, id, value)
      variables[id] = value
    end,
    queryRematch = function(_, contact)
      return world.rematches[contact]
    end,
    setRematch = function(_, contact, record)
      world.rematches[contact] = record
    end,
  }
  local tasks = {}
  local calls = callManagerFake()
  local run = {
    instance = { scriptId = "test.phone_ops", mode = "foreground", instanceId = "ops-1" },
    services = { pokegearApplications = host, world = worldService, phoneCalls = calls },
    semantics = RuntimeValues,
    scheduler = {
      createTask = function(_, taskType, spec)
        tasks[#tasks + 1] = { type = taskType, spec = spec }
        return "task-ops"
      end,
    },
    tick = 7,
    input = {},
  }
  Assert.equal(
    Runtime.executeNode({
      op = "pokegear_query",
      kind = "contact_registered",
      contact = "custom.trainer-plain",
      result = {
        value = "var",
        id = "plain_seen",
      },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "registration queries resolve synchronously"
  )
  Assert.equal(variables.plain_seen, 1, "an acquired contact reads back registered")
  Assert.equal(
    Runtime.executeNode({
      op = "pokegear_query",
      kind = "rematch_trainer",
      contact = "custom.leader-falkner",
      result = {
        value = "var",
        id = "tier",
      },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "rematch queries resolve synchronously"
  )
  Assert.equal(variables.tier, 0, "an unstaged invitation answers no trainer")
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_update", kind = "register_contact", contact = "custom.mom" }, run),
    Runtime.OUTCOME_CONTINUE,
    "registration updates commit synchronously"
  )
  Assert.equal(
    Runtime.executeNode({
      op = "pokegear_query",
      kind = "contact_registered",
      contact = "custom.mom",
      result = {
        value = "var",
        id = "mom_seen",
      },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "the registered contact reads back registered"
  )
  Assert.equal(variables.mom_seen, 1, "the update committed through the durable owner")
  -- A staged invitation answers the source trainer tier, and only the
  -- explicit seeking clear ends it.
  world.setRematch(world, "custom.leader-falkner", { stage = 1, wins = 2 })
  Assert.equal(
    Runtime.executeNode({
      op = "pokegear_query",
      kind = "rematch_trainer",
      contact = "custom.leader-falkner",
      result = {
        value = "var",
        id = "staged_tier",
      },
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "staged rematch queries resolve synchronously"
  )
  Assert.equal(variables.staged_tier, 7, "the staged invitation answers its own unbeaten tier")
  Assert.equal(
    Runtime.executeNode(
      { op = "pokegear_update", kind = "clear_rematch_seeking", contact = "custom.leader-falkner" },
      run
    ),
    Runtime.OUTCOME_CONTINUE,
    "seeking clears commit synchronously"
  )
  local cleared = world.queryRematch(world, "custom.leader-falkner")
  Assert.equal(cleared.stage, 0, "the clear ends the saved invitation")
  Assert.equal(cleared.wins, 2, "the clear keeps the accumulated win count")

  local updateOk, updateErr =
    pcall(Runtime.executeNode, { op = "pokegear_update", kind = "register_contact", contact = "custom.stranger" }, run)
  Assert.isFalse(updateOk, "unknown contacts never register")
  Assert.notNil(tostring(updateErr):find("custom.stranger", 1, true), "the failure names its contact")
  local scriptedOk, scriptedErr = pcall(
    Runtime.executeNode,
    { op = "phone_set_call", contact = "custom.trainer-plain", scriptedCall = -1, callScriptID = 0 },
    run
  )
  Assert.isFalse(scriptedOk, "negative scripted markers never stage")
  Assert.equal(scriptedErr.code, "SCRIPT_INVALID_REFERENCE", "the failure carries its closed vocabulary")
  variables.caller = "custom.leader-falkner"
  Assert.equal(
    Runtime.executeNode({
      op = "phone_set_call",
      contact = { value = "var", id = "caller" },
      scriptedCall = 2,
      callScriptID = 9,
    }, run),
    Runtime.OUTCOME_CONTINUE,
    "setup evaluates its operands at staging time"
  )
  Assert.deepEqual(
    calls:takePendingCall(),
    { contactKey = "custom.leader-falkner", isScriptedCall = 2, callScriptID = 9 },
    "the staged request carries its evaluated contact and source markers"
  )
  local lonelyOk, lonelyErr = pcall(Runtime.executeNode, { op = "phone_run_call" }, run)
  Assert.isFalse(lonelyOk, "running without a staged request never blocks")
  local lonelyText = tostring(lonelyErr.message or lonelyErr.code):lower()
  Assert.isTrue(
    lonelyText:find("phone", 1, true) ~= nil and lonelyText:find("pending", 1, true) ~= nil,
    "the missing-request failure carries its script context"
  )
  Assert.equal(
    Runtime.executeNode({ op = "pokegear_open", mode = "townMap" }, run),
    Runtime.OUTCOME_BLOCK,
    "explicit opens without a child still route through the shared task"
  )
  Assert.equal(tasks[#tasks].type, "pokegear_application", "the open blocks on the companion task")
  Assert.equal(tasks[#tasks].spec.kind, "townMap", "the open carries its explicit mode")
  local PokegearApplicationTask = require("libs.hgss.src.script.tasks.PokegearApplicationTask")
  -- The Town map entry has a real child: construction succeeds, the
  -- first poll opens the view-only map through the shared host, a
  -- view-only confirmation settles nothing, and cancellation closes it
  -- back to its script with no travel.
  local mapState = PokegearApplicationTask.create({
    kind = "townMap",
    parentOwner = "script:test-map",
  }, { services = { pokegearApplications = host } })
  Assert.isNil(PokegearApplicationTask.validate(mapState), "town map task state stays serializable")
  local mapServices = { services = { pokegearApplications = host }, input = { uiEvents = {} } }
  local mapOpened = PokegearApplicationTask.poll(mapState, mapServices)
  Assert.isFalse(mapOpened.complete, "opening the view-only map waits for its close")
  Assert.isTrue(host:isActive(), "the task opens the town map through the shared host")
  local mapConfirmed = PokegearApplicationTask.poll(mapState, {
    services = { pokegearApplications = host },
    input = { uiEvents = { { type = "confirm" } } },
  })
  Assert.isFalse(mapConfirmed.complete, "a view-only confirmation settles nothing")
  PokegearApplicationTask.cancel(mapState, "test map close", mapServices)
  Assert.isFalse(host:isActive(), "cancelling the town map releases the lease")
  Assert.isTrue(host:isStableForSave(), "a closed map captures saves again")
  -- Fly task construction still needs its field-move selection, which no
  -- script opcode supplies yet; the host-level Fly child stays reachable
  -- through the field-move owner instead.
  local flyOk, flyErr = pcall(PokegearApplicationTask.create, {
    kind = "fly",
    parentOwner = "script:test-fly",
  }, { services = { pokegearApplications = host } })
  Assert.isFalse(flyOk, "fly task construction waits for its field-move selection")
  Assert.equal(flyErr.code, "FEATURE_UNAVAILABLE", "the failure names its missing selection")
end

-- Direct call entry never reaches menu text: a scripted request opens
-- without injected context labels, starts its conversation at once,
-- and disposes cleanly.
function T.tests.direct_call_entry_opens_without_context_labels()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 4242 }, { catalog = record.catalog })
  state:registerContact("custom.trainer-plain")
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = worldFixture(),
    audio = countingAudio(),
    random = PokegearRandom.new(4242),
    request = {
      id = "direct-1",
      contact = "custom.trainer-plain",
      direction = "outgoing",
      kind = "ordinary",
    },
  })
  Assert.notNil(controller:status().view.call, "direct entry starts its conversation without menu labels")
  Assert.isNil(controller:status().view.tooltip, "direct entry shows no context tooltip")
  controller:dispose()
end

-- Menu options ride the injected ROM-derived labels, never hardcoded
-- English: the browse card carries its three action labels and five
-- sort labels through the composition, and the detached menus publish
-- those exact strings.
function T.tests.context_menus_publish_their_injected_labels()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 4242 }, { catalog = record.catalog })
  state:registerContact("custom.mom")
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = worldFixture(),
    audio = countingAudio(),
    random = PokegearRandom.new(4242),
    tooltips = browseTooltips(),
    menuLabels = browseMenuLabels(),
    menuLabels = {
      "denwa-label-\u{03b1}-0",
      "denwa-label-\u{03b1}-1",
      "denwa-label-\u{03b1}-2",
      "denwa-label-\u{03b1}-3",
      "denwa-label-\u{03b1}-4",
      "denwa-label-\u{03b1}-5",
      "denwa-label-\u{03b1}-6",
      "denwa-label-\u{03b1}-7",
    },
  })
  controller:updateFixed({ { type = "confirm" } })
  local menu = assert(controller:status().view.contextMenu, "confirming a row opens its action menu") --[[@as table]]
  Assert.deepEqual(menu.options, {
    "denwa-label-\u{03b1}-0",
    "denwa-label-\u{03b1}-1",
    "denwa-label-\u{03b1}-2",
  }, "the action menu publishes its injected labels")
  Assert.deepEqual(
    menu.frame,
    { x = 13, y = 9, width = 16, height = 10 },
    "the call menu sits at its source tile frame"
  )
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  local submenu = assert(controller:status().view.contextMenu, "choosing Sort opens its submenu") --[[@as table]]
  Assert.deepEqual(submenu.options, {
    "denwa-label-\u{03b1}-3",
    "denwa-label-\u{03b1}-4",
    "denwa-label-\u{03b1}-5",
    "denwa-label-\u{03b1}-6",
    "denwa-label-\u{03b1}-7",
  }, "the sort menu publishes its injected labels")
  Assert.deepEqual(
    submenu.frame,
    { x = 13, y = 3, width = 16, height = 16 },
    "the sort menu sits at its source tile frame"
  )
  controller:dispose()
end

-- Production audio speaks generic sequence identities: dialing plays the
-- source dial tone twice and waits on that sequence, and hangup plays
-- the source hangup tone. A strict boundary that rejects a nil
-- reference exactly like the production provider proves the call never
-- asks for an unindexed sequence.
function T.tests.phone_calls_dial_and_hang_up_through_indexed_sequences()
  local PhoneCall = require("game.hgss.src.pokegear.PhoneCall")
  local AudioErrors = require("libs.hgss.src.audio.AudioErrors")
  local played = {}
  local waits = {}
  local audio = {
    play = function(_, sequence)
      if sequence == nil then
        local Errors = require("libs.errors.src.Errors")
        error(
          Errors.new(
            AudioErrors.AUDIO_PROVIDER_SEQUENCE_UNKNOWN,
            "no indexed audio sequence for reference " .. tostring(sequence),
            { reference = sequence }
          ),
          0
        )
      end
      played[#played + 1] = sequence
    end,
    isEffectWaitComplete = function(_, sequence)
      if sequence == nil then
        local Errors = require("libs.errors.src.Errors")
        error(
          Errors.new(
            AudioErrors.AUDIO_PROVIDER_SEQUENCE_UNKNOWN,
            "no indexed audio sequence for reference " .. tostring(sequence),
            { reference = sequence }
          ),
          0
        )
      end
      waits[#waits + 1] = sequence
      return true
    end,
  }
  local call = PhoneCall.new({
    state = {
      readPhone = function()
        return { contacts = { ["custom.mom"] = true }, contactOrder = { "custom.mom" } }
      end,
    },
    catalog = {
      contacts = {
        { key = "custom.mom", family = "mother", messageBank = 664, greeting = 23, sortWeight = 1 },
      },
      contactOrder = { "custom.mom" },
    },
    messages = withUiMessages({
      greeting = "custom.greeting",
      resolveLine = function()
        return { tokens = { { kind = "glyph", code = 1, text = "X", raw = { 1 } } } }
      end,
    }),
    world = worldFixture(),
    audio = audio,
  })
  local handle = call:begin({ id = "seq-call", contact = "custom.mom", direction = "outgoing", kind = "ordinary" })
  Assert.deepEqual(played, { "SEQ_SE_GS_PHONE0" }, "opening a call starts the source dial tone")
  -- The source dials one tone per stage: the second tone follows the
  -- first one's wait, and the conversation waits on it in turn.
  call:step(handle, { advance = true })
  Assert.deepEqual(
    played,
    { "SEQ_SE_GS_PHONE0", "SEQ_SE_GS_PHONE0" },
    "the second dial stage plays the source dial tone again"
  )
  call:step(handle, { advance = true })
  Assert.isTrue(#waits >= 1, "the connecting stage waits on the dial sequence")
  for _, sequence in ipairs(waits) do
    Assert.equal(sequence, "SEQ_SE_GS_PHONE0", "every dial wait names the source dial tone")
  end
  call:cancel(handle, "test-hangup")
  Assert.equal(played[#played], "SEQ_SE_GS_PHONE_OFF", "hanging up plays the source hangup tone")
end

-- The list background flag mirrors the source scroll state: it opens
-- cleared, flips once per scrolled row, and survives view-only sorts,
-- so the alternating bands follow slots instead of contacts.
function T.tests.phone_list_background_flag_tracks_scrolled_rows()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local manifest = fixtureManifest()
  for index = 4, 8 do
    local key = "custom.extra-" .. index
    manifest.catalog.contacts[#manifest.catalog.contacts + 1] = { key = key, family = "kurt", sortWeight = 30 + index }
    manifest.catalog.contactOrder[#manifest.catalog.contactOrder + 1] = key
  end
  local record = PokegearAssetSchema.validate(manifest)
  Assert.notNil(record, "the extended companion catalog must validate")
  assert(record ~= nil, "extended catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 7 }, { catalog = record.catalog })
  for _, key in ipairs(manifest.catalog.contactOrder) do
    state:registerContact(key)
  end
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = worldFixture(),
    random = PokegearRandom.new(7),
    tooltips = browseTooltips(),
    menuLabels = browseMenuLabels(),
  })
  local function settle()
    for _ = 1, 4 do
      controller:updateFixed({})
    end
  end
  Assert.equal(controller:status().view.list.firstBgColor, 0, "the list background flag opens cleared")
  for _ = 1, 5 do
    controller:updateFixed({ { type = "navigate", direction = "down" } })
    settle()
  end
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  local sliding = controller:status().view.list
  Assert.equal(sliding.scrollOffset, 1, "six downs scroll one row")
  Assert.equal(sliding.slide.from, 0, "the sliding strip anchors at its scroll start")
  Assert.equal(sliding.firstBgColor, 0, "the background flag waits while the bitmap shifts")
  settle()
  Assert.equal(controller:status().view.list.firstBgColor, 1, "one scrolled row flips the background flag at settle")
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  settle()
  Assert.equal(controller:status().view.list.firstBgColor, 0, "two scrolled rows restore the background flag")
  controller:dispose()
end

-- A source press reaches the live call even where the tab strip
-- overlaps it. gPhoneCallFastForwardHitbox orders its edges
-- top,bottom,left,right, so the normalized rectangle is half-open
-- x in [8,248), y in [136,184): the strip band y160..192 overlaps it,
-- and point (170,172) sits inside both. While a call holds the input
-- lease the strip forwards those touches to the phone; idle tabs keep
-- their press-to-arm, release-to-select behavior.
function T.tests.busy_phone_keeps_strip_touches_while_idle_tabs_still_select()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearInterface = require("game.hgss.src.pokegear.PokegearInterface")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 4242 }, { catalog = record.catalog })
  state:registerContact("custom.mom")
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = worldFixture(),
    audio = countingAudio(),
    random = PokegearRandom.new(4242),
    request = {
      id = "overlap-1",
      contact = "custom.mom",
      direction = "outgoing",
      kind = "ordinary",
    },
  })
  local call = assert(controller:status().view.call, "direct entry starts its conversation without menu labels")
  assert(type(call) == "table", "the live call keeps its conversation projection")
  local fastForward = assert(
    (call --[[@as table<string, unknown>]]).fastForward,
    "the live call publishes the source fast-forward rectangle"
  )
  assert(type(fastForward) == "table", "the fast-forward publication is a record")
  local published = fastForward --[[@as table<string, integer>]]
  Assert.deepEqual(
    { x = published.x, y = published.y, width = published.width, height = published.height },
    { x = 8, y = 136, width = 240, height = 48 },
    "the live call publishes the normalized source hitbox, not the misread edges"
  )
  -- The independent source oracle, kept outside the controller under
  -- test: inside probes must sit inside the published rectangle and
  -- edge-negative probes must sit outside it.
  local function insideSource(x, y)
    return x >= 8 and x < 248 and y >= 136 and y < 184
  end
  local function insidePublished(x, y)
    return x >= published.x
      and x < published.x + published.width
      and y >= published.y
      and y < published.y + published.height
  end
  for _, probe in ipairs({ { 8, 136 }, { 247, 183 }, { 10, 140 }, { 170, 172 } }) do
    Assert.isTrue(insideSource(probe[1], probe[2]), "the oracle admits its inside probe")
    Assert.isTrue(insidePublished(probe[1], probe[2]), "the published hitbox admits the source inside probe")
  end
  for _, probe in ipairs({ { 7, 136 }, { 248, 136 }, { 8, 135 }, { 8, 184 } }) do
    Assert.isFalse(insideSource(probe[1], probe[2]), "the oracle rejects its edge-negative probe")
    Assert.isFalse(insidePublished(probe[1], probe[2]), "the published hitbox rejects the source edge-negative probe")
  end
  controller:dispose()

  -- The real shell plan maps the real strip slots: the overlap point
  -- resolves to the phone card, so routing is decided by the busy
  -- lease rather than invented geometry.
  local plan = PokegearInterface.nativeLike(
    { measurement = { pixelRatio = 1 }, primary = { usableBounds = { x = 0, y = 0, width = 256, height = 384 } } },
    { assets = record, skin = 0 }
  )
  local mapInput = assert(plan.mapInput, "the shell plan maps controls input through the strip")
  assert(type(mapInput) == "function", "the strip mapper is callable")
  local busyView = { tab = "phone", dismissible = false, child = { busy = true } }
  local down = { type = "pointer_down", pointerId = "touch:1", x = 170, y = 172 }
  Assert.deepEqual(
    mapInput(down, busyView, plan),
    down,
    "a strip-overlap press reaches the busy call instead of the tabs"
  )
  local up = { type = "pointer_up", pointerId = "touch:1", x = 170, y = 172 }
  Assert.deepEqual(
    mapInput(up, busyView, plan),
    up,
    "the matching release reaches the busy call instead of switching tabs"
  )
  local idleView = { tab = "phone", dismissible = true, child = { busy = false } }
  Assert.deepEqual(mapInput(down, idleView, plan), down, "an idle strip press proceeds to the admitted strip target")
  Assert.deepEqual(mapInput(up, idleView, plan), up, "an idle strip release proceeds through the admitted strip target")
end

-- The live call owns the fixed tick: an empty batch still steps the
-- engine once, a batch of several raw events collapses into one engine
-- action, and a source-valid press acts on touch rather than release.
-- A recording fake engine observes the step count instead of walking a
-- whole dialogue for every input shape.
function T.tests.active_calls_step_once_per_fixed_tick_with_single_press_semantics()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 4242 }, { catalog = record.catalog })
  state:registerContact("custom.trainer-plain")
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = worldFixture(),
    audio = countingAudio(),
    random = PokegearRandom.new(4242),
    request = {
      id = "tick-1",
      contact = "custom.trainer-plain",
      direction = "outgoing",
      kind = "ordinary",
    },
  })
  Assert.notNil(controller:status().view.call, "direct entry starts its conversation without menu labels")
  local steps = {}
  local spy = {
    view = function()
      return { stage = "message", page = 1, id = "spy", contact = "custom.trainer-plain" }
    end,
    step = function(_, _, edge)
      steps[#steps + 1] = edge or {}
    end,
    cancel = function() end,
    result = function()
      return nil
    end,
    release = function() end,
  }
  controller._call = spy
  controller:updateFixed({})
  Assert.equal(#steps, 1, "an empty fixed tick still advances the live call once")
  controller:updateFixed({ { type = "advance" }, { type = "advance" } })
  Assert.equal(#steps, 2, "one batch carries at most one engine action")
  controller:updateFixed({ { type = "pointer_down", pointerId = "touch:1", x = 10, y = 140 } })
  Assert.equal(#steps, 3, "a source-valid press advances on touch, not on release")
  controller:updateFixed({ { type = "pointer_up", pointerId = "touch:1", x = 10, y = 140 } })
  Assert.equal(#steps, 3, "the matching release issues no second advance")
  controller:dispose()
end

-- Call text types at the configured text speed instead of appearing
-- at once: empty ticks reveal one glyph per configured tick, a forced
-- edge completes the open page instead of turning it, and the next
-- forced edge turns the completed page with the reveal reset.
function T.tests.call_text_types_at_the_configured_text_speed()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 11 }, { catalog = record.catalog })
  state:registerContact("custom.mom")
  local function glyphs(word)
    local tokens = {}
    for index = 1, #word do
      tokens[#tokens + 1] = { kind = "glyph", code = index, text = word:sub(index, index), raw = { index } }
    end
    return tokens
  end
  local pageTokens = glyphs("HELLO")
  pageTokens[#pageTokens + 1] = { kind = "prompt_break", raw = {} }
  for _, token in ipairs(glyphs("BYE")) do
    pageTokens[#pageTokens + 1] = token
  end
  local world = worldFixture()
  world.textSpeed = function()
    return "fastest"
  end
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({
      greeting = "custom.greeting",
      resolveLine = function()
        return { tokens = pageTokens, text = "HELLO\rBYE" }
      end,
    }),
    world = world,
    audio = countingAudio(),
    random = PokegearRandom.new(11),
    tooltips = browseTooltips(),
    menuLabels = browseMenuLabels(),
  })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.notNil(controller:status().view.call, "choosing Call starts its conversation")
  local call = nil
  for _ = 1, 10 do
    controller:updateFixed({ { type = "advance" } })
    call = controller:status().view.call
    if call ~= nil and call.stage == "message" then
      break
    end
  end
  call = assert(call, "the conversation reaches its message stage")
  Assert.equal(call.stage, "message", "the conversation waits on its first page")
  Assert.equal(call.total, 5, "the first page carries five glyphs")
  Assert.equal(call.revealed, 0, "the fresh page starts unrevealed")
  -- At the fastest speed one empty tick reveals two glyphs behind the
  -- shared fastest budget, so it stays distinct from fast.
  controller:updateFixed({})
  call = assert(controller:status().view.call, "the conversation stays on its first page")
  Assert.equal(call.page, 1, "empty ticks never turn the page")
  Assert.equal(call.revealed, 2, "one empty tick reveals two glyphs at the fastest budget")
  -- A forced edge completes the open page instead of turning it, and
  -- the next forced edge turns the completed page with reset reveal.
  controller:updateFixed({ { type = "advance" } })
  call = assert(controller:status().view.call, "completing the page keeps the conversation")
  Assert.equal(call.page, 1, "the completing edge turns nothing")
  Assert.equal(call.revealed, 5, "the forced edge completes the open page")
  controller:updateFixed({ { type = "advance" } })
  call = assert(controller:status().view.call, "turning the page keeps the conversation")
  Assert.equal(call.page, 2, "the next forced edge turns the completed page")
  Assert.equal(call.total, 3, "the second page carries three glyphs")
  Assert.equal(call.revealed, 0, "the turned page starts unrevealed")
  controller:dispose()
end

-- The phone list and its menus voice their named source tones through the
-- shared one-shot effect boundary, and only on input that moves or decides:
-- list steps play the cursor tone and stay silent at the ends, opening the
-- action menu plays the decide tone, and every TouchscreenListMenu callback
-- (motion, quit, cancel) voices the gear decide tone.
function T.tests.phone_list_and_menu_input_voices_the_source_tones()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 101 }, { catalog = record.catalog })
  for _, key in ipairs({ "custom.mom", "custom.trainer-plain", "custom.leader-falkner" }) do
    state:registerContact(key)
  end
  local audio = countingAudio()
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = worldFixture(),
    audio = audio,
    random = PokegearRandom.new(101),
    tooltips = browseTooltips(),
    menuLabels = browseMenuLabels(),
  })
  local function lastPlay()
    return audio.plays[#audio.plays]
  end
  local function view()
    return assert(controller:status().view, "the phone card publishes its view")
  end

  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.deepEqual(audio.plays, { "SEQ_SE_GS_GEARCURSOR" }, "stepping down the list plays the cursor tone")
  controller:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.deepEqual(
    audio.plays,
    { "SEQ_SE_GS_GEARCURSOR", "SEQ_SE_GS_GEARCURSOR" },
    "stepping back up the list plays it again"
  )
  controller:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(#audio.plays, 2, "bumping the list end plays nothing")
  controller:updateFixed({ { type = "confirm" } })
  Assert.notNil(view().contextMenu, "confirming a row opens its action menu")
  Assert.equal(lastPlay(), "SEQ_SE_GS_GEARDECIDE", "opening the action menu plays the decide tone")
  audio.plays = {}
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(lastPlay(), "SEQ_SE_GS_GEARDECIDE", "action-menu motion plays the source callback tone")
  audio.plays = {}
  controller:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(lastPlay(), "SEQ_SE_GS_GEARDECIDE", "every action-menu motion plays the source callback tone")
  audio.plays = {}
  controller:updateFixed({ { type = "cancel" } })
  Assert.equal(lastPlay(), "SEQ_SE_GS_GEARDECIDE", "action-menu cancellation plays the source callback tone")
  Assert.isNil(view().contextMenu, "action-menu cancellation returns to the list")

  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  audio.plays = {}
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(lastPlay(), "SEQ_SE_GS_GEARDECIDE", "quitting the action menu plays the source callback tone")
  Assert.isNil(view().contextMenu, "the action-menu Quit selection returns to the list")

  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(view().contextMenu.options, browseMenuLabelsSort(), "choosing Sort opens its submenu")
  audio.plays = {}
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(lastPlay(), "SEQ_SE_GS_GEARDECIDE", "sort-menu motion plays the source callback tone")
  for _ = 1, 3 do
    controller:updateFixed({ { type = "navigate", direction = "down" } })
  end
  audio.plays = {}
  controller:updateFixed({ { type = "confirm" } })
  Assert.equal(lastPlay(), "SEQ_SE_GS_GEARDECIDE", "quitting the sort menu plays the source callback tone")

  controller:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(view().contextMenu.options, browseMenuLabelsSort(), "the sort menu reopens on demand")
  audio.plays = {}
  controller:updateFixed({ { type = "cancel" } })
  Assert.equal(lastPlay(), "SEQ_SE_GS_GEARDECIDE", "sort-menu cancellation plays the source callback tone")
  controller:dispose()
end

-- Builds the dynamic-Mother outgoing call controller over the synthetic
-- catalog: a fresh companion state, the native selector facts that reach
-- the savings offer, the entry resolver, and the recording audio.
---@param seed integer deterministic companion-stream seed
---@return table controller, table audio, table written
local function dynamicMotherCall(seed)
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = seed }, { catalog = record.catalog })
  state:registerContact("custom.mom")
  state:setMom({ balance = 800, purchases = {}, gifts = {} })
  local written = {}
  local world = {
    flags = {},
    momCallIntroParam = 10,
    read = function(_, key)
      return nil
    end,
    setMomSavingsChoice = function(_, choice)
      written.choice = choice
    end,
    rematchReady = {},
    nativeSelectorFacts = function()
      return { localMap = false, gaveRivalName = true, talkedAfterNamingRival = true }
    end,
  }
  local messages = withUiMessages({ greeting = "custom.greeting" })
  messages.resolveContactEntry = function(_, contact, entry)
    Assert.equal(contact, "custom.mom", "dynamic entries resolve for Mom")
    return { tokens = { { kind = "glyph", code = entry, text = "dyn-" .. entry, raw = { 1 } } } }
  end
  messages.resolveLine = function()
    error("dynamic mother never resolves a static script", 0)
  end
  local audio = countingAudio()
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = messages,
    world = world,
    audio = audio,
    random = PokegearRandom.new(seed),
    request = { id = "dyn-mom-" .. seed, contact = "custom.mom", direction = "outgoing", kind = "ordinary" },
  })
  return controller, audio, written
end

-- Advances a live conversation to its owed choice menu.
---@param controller table
---@return table view the published view, with callMenu when the choice is owed
local function advanceToChoice(controller)
  for _ = 1, 10 do
    controller:updateFixed({})
    local view = controller:status().view
    if view.callMenu ~= nil then
      return view
    end
    controller:updateFixed({ { type = "advance" } })
  end
  return controller:status().view
end

-- Advances the dynamic Mother conversation to its owed savings choice and
-- returns the published menu frame. The in-call menu is the source
-- TouchscreenListMenu with the static tooltip callback, so a cursor move
-- voices the gear decide tone.
---@param controller table live phone controller
---@param audio table recording audio boundary
---@return table frame the owed choice menu frame
local function owedChoiceFrame(controller, audio)
  -- Advance to the owed choice: connecting → greeting → message pages →
  -- program (prompt + waiting) → choice.
  local owed = advanceToChoice(controller)
  Assert.notNil(owed.callMenu, "dynamic mother owes its choice menu")
  Assert.equal(owed.callMenu.frame.x, 7, "the choice frame carries menu-2 x")
  Assert.equal(owed.callMenu.frame.y, 11, "the choice frame carries menu-2 y")
  Assert.equal(#owed.callMenu.options, 2, "the choice carries two source labels")
  audio.plays = {}
  controller:updateFixed({ { type = "navigate", direction = "down" } })
  Assert.equal(
    audio.plays[#audio.plays],
    "SEQ_SE_GS_GEARDECIDE",
    "moving the in-call choice cursor voices the gear decide tone"
  )
  return owed.callMenu.frame
end

-- Steps an answered conversation to its terminal result.
---@param controller table live phone controller
local function settleAnsweredChoice(controller)
  for _ = 1, 80 do
    if controller:takeResult() ~= nil then
      break
    end
    controller:updateFixed({ { type = "advance" } })
  end
  Assert.notNil(controller:takeResult(), "the dynamic choice completes")
end

-- Dynamic Mother end-to-end through the controller: outgoing, non-local,
-- rival named+introduced reaches the intro, owes the savings choice with
-- menu-2 geometry, and answers from either input path with its own decide
-- callback tone. Frame, labels, and input routing ride the shared choice
-- projection; static calls never owe a choice (pinned elsewhere).
function T.tests.dynamic_mother_choice_answers_through_controller_input()
  -- The keyboard decides through the confirm key.
  do
    local controller, audio, written = dynamicMotherCall(12)
    owedChoiceFrame(controller, audio)
    controller:updateFixed({ { type = "confirm" } })
    Assert.equal(
      audio.plays[#audio.plays],
      "SEQ_SE_GS_GEARDECIDE",
      "confirming an in-call choice voices the gear decide tone"
    )
    Assert.isTrue(written.choice == false, "confirming keep writes the native savings flag")
    settleAnsweredChoice(controller)
    controller:dispose()
  end
  -- A touch answers the pressed label band, computed from the frame.
  do
    local controller, audio, written = dynamicMotherCall(11)
    local frame = owedChoiceFrame(controller, audio)
    local x = frame.x * 8 + 4
    local y = frame.y * 8 + 8 + 8
    audio.plays = {}
    controller:updateFixed({ { type = "pointer_down", pointerId = "touch:9", x = x, y = y } })
    controller:updateFixed({ { type = "pointer_up", pointerId = "touch:9", x = x, y = y } })
    Assert.equal(
      audio.plays[#audio.plays],
      "SEQ_SE_GS_GEARDECIDE",
      "tapping an in-call choice voices the gear decide tone"
    )
    Assert.isTrue(written.choice == true, "tapping save writes the native savings flag")
    settleAnsweredChoice(controller)
    controller:dispose()
  end
end

-- The remaining source menu identities keep their own geometry without
-- enabling new conversation programs. Synthetic projections for menu
-- IDs 4 and 6 ride local fake shown objects through the shared framed
-- painter: the rendered frame and the touch hit test consume the same
-- projection, a label tap answers its own semantic id, and border or
-- outside taps answer nothing.
function T.tests.other_call_menus_keep_their_own_frames_without_new_programs()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 4242 }, { catalog = record.catalog })
  state:registerContact("custom.mom")
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = worldFixture(),
    audio = countingAudio(),
    random = PokegearRandom.new(4242),
    tooltips = browseTooltips(),
    menuLabels = browseMenuLabels(),
  })
  controller:updateFixed({ { type = "confirm" } })
  controller:updateFixed({ { type = "confirm" } })
  Assert.notNil(controller:status().view.call, "choosing Call starts the live conversation")
  local uiProbe = withUiMessages({})
  local tip = uiProbe.resolvePhoneUiMessage(uiProbe, 22).text
  local seen = {}
  local projection = {
    stage = "choice",
    id = "synthetic-4",
    contact = "custom.trainer-plain",
    choices = { "syn-a", "syn-b", "syn-c" },
    menuId = 4,
    choiceLabels = { "syn-L12", "syn-L13", "syn-L14" },
    choiceTooltip = "suite-ui-271-22",
  }
  controller._call = {
    view = function()
      return projection
    end,
    step = function(_, _, edge)
      seen[#seen + 1] = edge
    end,
    cancel = function() end,
    result = function()
      return nil
    end,
    release = function() end,
  }
  local menu =
    assert(controller:status().view.callMenu, "the synthetic choice projects its menu through the shared frame")
  assert(type(menu) == "table", "the synthetic menu is a record")
  local frame = assert((menu --[[@as table<string, unknown>]]).frame, "the menu carries its window frame")
  assert(type(frame) == "table", "the menu frame is a record")
  local frameRecord = frame --[[@as table<string, integer>]]
  Assert.deepEqual(
    { x = frameRecord.x, y = frameRecord.y, width = frameRecord.width, height = frameRecord.height },
    { x = 7, y = 9, width = 22, height = 10 },
    "the three-option menu frames at its own source tiles"
  )
  Assert.deepEqual(
    (menu --[[@as table<string, unknown>]]).options,
    { "syn-L12", "syn-L13", "syn-L14" },
    "the menu rows print their own display labels"
  )
  Assert.equal(controller:status().view.tooltip, tip, "the owed choice carries the source tooltip")
  -- The third text band answers its own semantic id through the very
  -- frame the renderer paints.
  local thirdY = (frameRecord.y + 3 * 2 + 1) * 8 + 8
  local thirdX = frameRecord.x * 8 + 16
  controller:updateFixed({ { type = "pointer_down", pointerId = "touch:4", x = thirdX, y = thirdY } })
  controller:updateFixed({ { type = "pointer_up", pointerId = "touch:4", x = thirdX, y = thirdY } })
  Assert.deepEqual(seen[#seen], { choice = "syn-c" }, "a label tap answers its own semantic id")
  -- The source border and the outside never answer.
  local before = #seen
  controller:updateFixed({
    { type = "pointer_down", pointerId = "touch:4", x = frameRecord.x * 8 + 2, y = frameRecord.y * 8 + 2 },
  })
  controller:updateFixed({
    { type = "pointer_up", pointerId = "touch:4", x = frameRecord.x * 8 + 2, y = frameRecord.y * 8 + 2 },
  })
  Assert.equal(#seen, before, "a border tap answers nothing")
  -- The two-option identity frames narrower and taller-columner at its
  -- own tiles while answering through the same projection.
  projection = {
    stage = "choice",
    id = "synthetic-6",
    contact = "custom.trainer-plain",
    choices = { "syn-yes", "syn-no" },
    menuId = 6,
    choiceLabels = { "syn-L18", "syn-L19" },
    choiceTooltip = "suite-ui-271-22",
  }
  local narrow = assert(controller:status().view.callMenu, "the second synthetic choice projects its own menu")
  assert(type(narrow) == "table", "the second synthetic menu is a record")
  local narrowFrame =
    assert((narrow --[[@as table<string, unknown>]]).frame, "the second menu carries its window frame")
  assert(type(narrowFrame) == "table", "the second menu frame is a record")
  local narrowRecord = narrowFrame --[[@as table<string, integer>]]
  Assert.deepEqual(
    { x = narrowRecord.x, y = narrowRecord.y, width = narrowRecord.width, height = narrowRecord.height },
    { x = 13, y = 11, width = 16, height = 7 },
    "the two-option menu frames at its own source tiles"
  )
  Assert.deepEqual(
    (narrow --[[@as table<string, unknown>]]).options,
    { "syn-L18", "syn-L19" },
    "the narrow menu rows print their own display labels"
  )
  local secondY = (narrowRecord.y + 3 * 1 + 1) * 8 + 8
  local secondX = narrowRecord.x * 8 + 16
  controller:updateFixed({ { type = "pointer_down", pointerId = "touch:6", x = secondX, y = secondY } })
  controller:updateFixed({ { type = "pointer_up", pointerId = "touch:6", x = secondX, y = secondY } })
  Assert.deepEqual(seen[#seen], { choice = "syn-no" }, "a narrow label tap answers its own semantic id")
  controller:dispose()
end

-- A player cancel stages the normal hangup through the direct host:
-- the staged call keeps its lease and reports no result, a second
-- cancel restarts nothing, and empty ticks settle the three source
-- messages behind one tone with no rollback of the committed savings
-- write. Forced disposal stays outside this path.
function T.tests.direct_host_player_cancel_stages_the_hangup_and_releases_once()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local world = worldFixture()
  world.flags["mom.savings-choice"] = false
  local writes = 0
  local writeChoice = world.setMomSavingsChoice
  world.setMomSavingsChoice = function(_, choice)
    writes = writes + 1
    writeChoice(world, choice)
  end
  local played, dials, hangups = {}, 0, 0
  local audio = {
    play = function(_, sequence)
      played[#played + 1] = sequence
    end,
    playDialing = function()
      dials = dials + 1
    end,
    playHangup = function()
      hangups = hangups + 1
    end,
    isEffectWaitComplete = function()
      return true
    end,
  }
  local host, _ = openHost(record, world, audio)
  local handle = host:open({
    mode = "call",
    request = { id = "mom-stage-1", contact = "custom.mom", direction = "outgoing", kind = "ordinary" },
    parentOwner = "script:stage-parent",
  })
  local function speechLine()
    local active = assert(host._active, "the staged call keeps its lease")
    local view = (active.controller --[[@as table]]):status().view
    local call = assert(view.call, "the staged hangup keeps its conversation projection")
    local lines = assert((call --[[@as table<string, unknown>]]).lines, "the staged hangup prints into speech")
    local firstLine = assert((lines --[[@as table<integer, unknown>]])[1], "the staged hangup prints its message")
    if type(firstLine) == "table" then
      return tostring((firstLine --[[@as table<string, unknown>]]).text)
    end
    return tostring(firstLine)
  end
  local function activeCall()
    local active = assert(host._active, "the staged call keeps its lease")
    local view = (active.controller --[[@as table]]):status().view
    return assert(view.call, "the staged hangup keeps its conversation projection")
  end
  local function countSelects()
    local count = 0
    for _, sequence in ipairs(played) do
      if sequence == "SEQ_SE_DP_SELECT" then
        count = count + 1
      end
    end
    return count
  end
  local selectsBeforeLastPress = 0
  for _ = 1, 40 do
    local call = activeCall()
    if
      (call --[[@as table<string, unknown>]]).stage == "hangingUp"
    then
      break
    end
    Assert.isTrue(
      (call --[[@as table<string, unknown>]]).stage ~= "choice",
      "a static mother call never owes its savings choice"
    )
    selectsBeforeLastPress = countSelects()
    host:step(handle, { { type = "advance" } })
  end
  Assert.equal(
    (activeCall() --[[@as table<string, unknown>]]).stage,
    "hangingUp",
    "the static mother call stages its hangup with no choice"
  )
  host:step(handle, { { type = "move", direction = "north" } })
  Assert.deepEqual(world.player, { x = 5, y = 7 }, "call input never leaks into field movement")
  Assert.equal(writes, 0, "the static call commits no savings write")
  local uiProbe = withUiMessages({})
  local first = uiProbe.resolvePhoneUiMessage(uiProbe, 33).text
  local second = uiProbe.resolvePhoneUiMessage(uiProbe, 34).text
  local third = uiProbe.resolvePhoneUiMessage(uiProbe, 35).text
  Assert.equal(
    (activeCall() --[[@as table<string, unknown>]]).stage,
    "hangingUp",
    "the completed call enters the staged normal hangup"
  )
  Assert.equal(speechLine(), first, "the hangup entry prints the first source message")
  Assert.equal(hangups, 1, "the hangup entry plays the source tone once")
  -- A player cancel during the hangup restarts nothing and replays
  -- nothing; the staged call reports no result yet.
  host:step(handle, { { type = "cancel" } })
  Assert.isTrue(host:isActive(), "a hangup cancel keeps the staged call on its lease")
  Assert.isNil(host:result(handle), "a hangup cancel completes nothing at once")
  Assert.equal(hangups, 1, "a hangup cancel replays no tone")
  Assert.equal(writes, 0, "a hangup cancel repeats no committed effect")
  host:step(handle, { { type = "cancel" } })
  Assert.isTrue(host:isActive(), "a second hangup cancel keeps the staged call on its lease")
  Assert.equal(hangups, 1, "a second hangup cancel replays no tone")
  -- Empty ticks settle the three source messages on the source waits.
  local snapshots = { speechLine() }
  for _ = 1, 10 do
    host:step(handle, {})
    snapshots[#snapshots + 1] = speechLine()
  end
  Assert.equal(speechLine(), first, "the first source message holds across its wait")
  host:step(handle, {})
  snapshots[#snapshots + 1] = speechLine()
  Assert.equal(speechLine(), second, "the wait prints the second source message")
  for _ = 1, 10 do
    host:step(handle, {})
    snapshots[#snapshots + 1] = speechLine()
  end
  Assert.equal(speechLine(), second, "the second source message holds across its wait")
  host:step(handle, {})
  snapshots[#snapshots + 1] = speechLine()
  Assert.equal(speechLine(), third, "the wait prints the third source message")
  for _ = 1, 10 do
    host:step(handle, {})
    snapshots[#snapshots + 1] = speechLine()
  end
  Assert.notNil(host._active, "the call stays live through the final wait")
  host:step(handle, {})
  local terminal = host:result(handle)
  Assert.notNil(terminal, "empty ticks settle the staged hangup")
  terminal = terminal --[[@as table]]
  Assert.equal(terminal.contact, "custom.mom", "the terminal result names its contact")
  Assert.equal(terminal.kind, "ordinary", "the terminal result names its call kind")
  for _, snapshot in ipairs(snapshots) do
    Assert.isTrue(
      snapshot == first or snapshot == second or snapshot == third,
      "every staged line is one of the three source messages"
    )
  end
  local debug = 0
  for _, sequence in ipairs(played) do
    if sequence == "SEQ_SE_DP_BOX03" then
      debug = debug + 1
    end
  end
  Assert.equal(debug, 0, "the staged hangup plays no debug click tone")
  Assert.equal(countSelects(), selectsBeforeLastPress + 1, "the pre-hangup wait plays the source button tone once")
  Assert.equal(hangups, 1, "the settled hangup played its tone exactly once")
  Assert.equal(writes, 0, "the settled hangup repeats no committed effect")
  Assert.deepEqual(host:result(handle), terminal, "the terminal result reads back identically until close")
  host:close(handle)
  Assert.isFalse(host:isActive(), "closing the handle releases the lease")
  Assert.isTrue(host:isStableForSave(), "a closed call captures saves again")
  Assert.throws(function()
    host:result(handle)
  end, "a closed host call rejects its stale handle")
end

-- Opening the phone list resolves display names only for registered
-- contacts: catalogued-but-unregistered contacts never appear in the
-- session order, so formatting their names and classes at open is pure
-- wasted message-provider work on the open path.
function T.tests.open_resolves_labels_only_for_registered_contacts()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local resolvedNames, resolvedClasses = {}, {}
  local messages = {
    greeting = "custom.greeting",
    resolveName = function(_, key)
      resolvedNames[#resolvedNames + 1] = key
      return "Name-" .. key
    end,
    resolveClass = function(_, key)
      resolvedClasses[#resolvedClasses + 1] = key
      return "Class-" .. key
    end,
  }
  local catalog = {
    contacts = {
      {
        key = "reg.one",
        family = "mother",
        name = { bank = 1, entry = 0 },
        class = { bank = 2, entry = 0 },
        sortWeight = 1,
      },
      {
        key = "unreg.two",
        family = "kurt",
        name = { bank = 1, entry = 0 },
        class = { bank = 2, entry = 0 },
        sortWeight = 2,
      },
      {
        key = "unreg.three",
        family = "kurt",
        name = { bank = 1, entry = 0 },
        class = { bank = 2, entry = 0 },
        sortWeight = 3,
      },
    },
    contactOrder = { "reg.one", "unreg.two", "unreg.three" },
  }
  local state = {
    readPhone = function(_)
      return { contacts = { ["reg.one"] = true }, contactOrder = { "reg.one" } }
    end,
    setContactOrder = function(_, _) end,
    readPreferences = function(_)
      return { skin = 0 }
    end,
  }
  local controller = PhoneController.new({
    state = state,
    catalog = catalog,
    messages = messages,
    world = {},
    tooltips = browseTooltips(),
    menuLabels = browseMenuLabels(),
  })
  Assert.deepEqual(resolvedNames, { "reg.one" }, "open resolves names only for registered contacts")
  Assert.deepEqual(resolvedClasses, { "reg.one" }, "open resolves classes only for registered contacts")
  Assert.equal(controller:status().view.list.total, 1, "the session order still carries its registered contact")
  controller:dispose()
end

-- The published phone render answers card focus through the shell
-- snapshot: while the strip owns focus the strip paints its own
-- corners, so the waiting list must hide its frame instead of doubling
-- the indicator. The presentation wrapper must forward the shell it is
-- given, or the composed card always paints both.
function T.tests.phone_presentation_forwards_shell_focus_to_renderer()
  local PhoneController = require("game.hgss.src.pokegear.PhoneController")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local PokegearState = require("libs.hgss.src.save.PokegearState")
  local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
  local state = PokegearState.new({ seed = 4242 }, { catalog = record.catalog })
  state:registerContact("custom.mom")
  local controller = PhoneController.new({
    state = state,
    catalog = record.catalog,
    messages = withUiMessages({ greeting = "custom.greeting" }),
    world = worldFixture(),
    audio = countingAudio(),
    random = PokegearRandom.new(4242),
    tooltips = browseTooltips(),
    menuLabels = browseMenuLabels(),
  })
  local status = controller:status()
  local presentation = assert(status.presentation, "the phone card publishes its presentation")
  local render = assert(presentation.render, "the phone card publishes its render entry")
  local PokegearPhoneRenderer = require("libs.hgss.src.presentation.PokegearPhoneRenderer")
  local original = PokegearPhoneRenderer.draw
  local seen = {}
  PokegearPhoneRenderer.draw = function(_, _, _, shell)
    seen[#seen + 1] = shell == nil and "nil-shell" or shell
  end
  local ok, err = pcall(render, {}, status, presentation, { entered = false })
  PokegearPhoneRenderer.draw = original
  Assert.isTrue(ok, "the phone presentation renders: " .. tostring(err))
  Assert.equal(#seen, 1, "the phone presentation reaches its renderer once")
  Assert.isTrue(type(seen[1]) == "table", "the phone presentation forwards the shell snapshot to its renderer")
  Assert.isFalse(seen[1].entered, "the forwarded shell carries the strip-owned focus")
  controller:dispose()
end

-- Scripted calls thread their source flags through the task: the
-- staged request keeps isScriptedCall and callScriptID, and the poll
-- opens the host with the same scripted identity instead of dropping
-- it to an unscripted call.
function T.tests.scripted_calls_thread_their_source_flags_through_the_task()
  local PokegearApplicationTask = require("libs.hgss.src.script.tasks.PokegearApplicationTask")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")
  local host, _ = openHost(record, worldFixture(), countingAudio())
  local taskCtx = { services = { pokegearApplications = host }, input = { uiEvents = {} } }
  local taskState = PokegearApplicationTask.create({
    kind = "call",
    request = {
      id = "scripted-1",
      contact = "custom.trainer-plain",
      direction = "incoming",
      kind = "ordinary",
      isScriptedCall = 2,
      callScriptID = 5,
    },
    parentOwner = "script:staged",
  }, taskCtx)
  Assert.equal(taskState.request.isScriptedCall, 2, "the staged request keeps its scripted flag")
  Assert.equal(taskState.request.callScriptID, 5, "the staged request keeps its script identity")
  local opened = nil
  local realOpen = host.open
  host.open = function(self, args)
    opened = args
    return realOpen(self, args)
  end
  PokegearApplicationTask.poll(taskState, taskCtx)
  host.open = realOpen
  Assert.notNil(opened, "the poll opens the host")
  assert(type(opened) == "table", "host open args recorded above")
  local request = assert(opened.request, "the host open carries its request")
  Assert.equal(request.isScriptedCall, 2, "the host open keeps the scripted flag")
  Assert.equal(request.callScriptID, 5, "the host open keeps the script identity")
  host:cancel("test teardown")
end

-- A script-opened call borrows the same compiled family as the menu card:
-- the published plan resolves the call plates and the window palette of the
-- active skin, and it publishes the call window render the field draws over
-- the live field. A host without the family publishes an unresolved plan and
-- fails at its first draw.
function T.tests.host_calls_borrow_the_compiled_phone_family()
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local manifest = fixtureManifest()
  local record = PokegearAssetSchema.validate(manifest)
  Assert.notNil(record, "the synthetic companion family must validate through the asset schema")
  assert(record ~= nil, "synthetic family validated above")
  local host = openHost(record, worldFixture(), countingAudio())
  local handle = openCall(host, "host-plates")
  local status = assert(host:status(), "the opened call publishes its status") --[[@as table]]
  local plan = assert(status.presentation, "the call publishes its plan") --[[@as table]]
  local content = assert(plan.content, "the plan carries its payload") --[[@as table]]
  local skin = assert(content.skin, "the plan names the skin it resolved") --[[@as integer]]
  Assert.equal(
    content.upper,
    assert(manifest.phone.upper[skin], "the fixture carries the skin's information plates").image,
    "the call plan resolves the active skin's information plates"
  )
  Assert.equal(
    content.windowPalette,
    assert(manifest.phone.windowPalette[skin], "the fixture carries the skin's window palette"),
    "the call plan resolves the active skin's window palette"
  )
  Assert.equal(#content.windowPalette, 16, "the window palette carries one entry per source color")
  Assert.equal(type(plan.renderCallWindow), "function", "the plan publishes the field call window render")
  host:close(handle)
end

function T.tests.menu_surface_phone_scope_matches_the_real_menu_bands()
  local MenuSurface = require("libs.ui.src.MenuSurface")
  local MenuGesture = require("libs.ui.src.MenuGesture")
  local PokegearInterface = require("game.hgss.src.pokegear.PokegearInterface")
  local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
  local record = PokegearAssetSchema.validate(fixtureManifest())
  Assert.notNil(record, "the synthetic contact catalog must validate through the asset schema")
  assert(record ~= nil, "synthetic catalog validated above")

  -- Transcription of PhoneController's main-menu geometry: frame
  -- {x=13, y=9, width=16} tiles with a 128px span, text top 8, row
  -- pitch 24, text height 16, three options, and the 8px press window
  -- menuPointerRow enforces. The recipe must admit the same bands.
  -- The tolerance/scope routing itself is raw `MenuGesture` policy
  -- (the phone controller owns it), so the admitted bands carry only
  -- geometry and actions; the raw steps below supply the policy.
  local bands = {}
  for rowIndex = 0, 2 do
    bands[rowIndex + 1] = { x = 104, y = 80 + rowIndex * 24, width = 128, height = 16 }
  end
  local plan = MenuSurface.build(
    { "rows" },
    MenuSurface.group({
      children = MenuSurface.each(bands, function(band, rowIndex)
        return MenuSurface.control({
          id = "menu:" .. (rowIndex - 1),
          layer = "rows",
          hitRect = band,
          action = { kind = "chooseMain", row = rowIndex - 1 },
        })
      end),
    })
  )
  local function hitAt(x, y)
    return MenuSurface.hitTest(plan, x, y)
  end
  local function rawBandTarget(x, y)
    local band = assert(hitAt(x, y), "the raw band target resolves under the point")
    return {
      id = band.id,
      identity = band.identity,
      action = band.action,
      gesture = "releaseWithinTolerance",
      gestureParams = { toleranceX = 8, toleranceY = 8 },
      scope = "phone-menu",
    }
  end

  for rowIndex, band in ipairs(bands) do
    local center = hitAt(band.x + 16, band.y + 8)
    Assert.notNil(center, "each real menu band hits")
    Assert.equal(center.action.row, rowIndex - 1, "the band resolves its zero-based menu row")
    Assert.isNil(hitAt(band.x + 16, band.y + 20), "the gap below the text band hits no row")
  end

  -- A press in the gap between bands captures by scope (the real
  -- controller holds any press point), and a release inside the 8px
  -- window resolves the row under the release point.
  local gapCapture = MenuGesture.down(nil, nil, {
    pointerId = "p",
    x = 120,
    y = 100,
    scope = "phone-menu",
    gestureParams = { toleranceX = 8, toleranceY = 8 },
  })
  Assert.notNil(gapCapture)
  local _, gapEvents = MenuGesture.up(gapCapture, rawBandTarget(120, 106), { pointerId = "p", x = 120, y = 104 })
  Assert.equal(#gapEvents, 1, "the gap press releases into the row under the release")
  Assert.equal(gapEvents[1].action.row, 1)

  -- Travelling past the window on move clears the held press, exactly
  -- like menuPointerRow retiring `held`; returning cannot resurrect it.
  local pressed = rawBandTarget(120, 88)
  local held = MenuGesture.down(nil, pressed, { pointerId = "p", x = 120, y = 88 })
  Assert.notNil(held)
  Assert.equal(held.scope, "phone-menu", "the capture takes its scope from the resolved target")
  local cleared = MenuGesture.move(held, { pointerId = "p", x = 120, y = 110 })
  Assert.isNil(cleared, "travel past 8px clears the held press")
  local _, clearedEvents = MenuGesture.up(cleared, rawBandTarget(120, 106), { pointerId = "p", x = 120, y = 104 })
  Assert.equal(#clearedEvents, 0)

  -- A release beyond the window without an intervening move also
  -- activates nothing, while an in-window release on the same row does.
  local far = MenuGesture.down(nil, pressed, { pointerId = "p", x = 120, y = 88 })
  local _, farEvents = MenuGesture.up(far, rawBandTarget(120, 106), { pointerId = "p", x = 120, y = 104 })
  Assert.equal(#farEvents, 0, "release travel past 8px activates nothing")
  local near = MenuGesture.down(nil, pressed, { pointerId = "p", x = 120, y = 88 })
  local _, nearEvents = MenuGesture.up(near, rawBandTarget(120, 92), { pointerId = "p", x = 120, y = 92 })
  Assert.equal(#nearEvents, 1)
  Assert.equal(nearEvents[1].action.row, 0)

  -- Modal seam at the real composition owner: while a call is busy,
  -- the real PokegearInterface strip mapper passes the strip-band
  -- press to the phone untouched, and that point sits below the menu
  -- frame, so no menu row claims it either.
  local shellPlan = PokegearInterface.nativeLike(
    { measurement = { pixelRatio = 1 }, primary = { usableBounds = { x = 0, y = 0, width = 256, height = 384 } } },
    { assets = record, skin = 0 }
  )
  local mapInput = assert(shellPlan.mapInput, "the shell plan maps controls input through the strip")
  local busyDown = { type = "pointer_down", pointerId = "touch:1", x = 170, y = 172 }
  Assert.deepEqual(
    mapInput(busyDown, { tab = "phone", dismissible = false, child = { busy = true } }, shellPlan),
    busyDown,
    "a busy call owns the strip-band press at the real seam"
  )
  Assert.isNil(hitAt(170, 172), "the strip band is below the menu frame and hits no row")
end

return T
