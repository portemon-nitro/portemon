-- Shared driver for the Berry Pots scenarios: the retail plan hitboxes,
-- the headless per-open preparation lease, the synthetic runtime the
-- composition factory borrows, and the production pointer/keyboard
-- vocabulary for both entry routes (the nested Bag child and the
-- registered direct application). Suites own their scenarios; this rig
-- owns only the driving. The native facts come from the retail planter
-- task: pot hitboxes are x [16+28i, 38+28i) with y [88,112) below the
-- growth threshold and [72,104) at or above it, pot anchors sit at
-- (27+27i, 96), the watering can rests at (31+27i, 56), harvest icons
-- launch at (35+27i, 80), and the close hitbox is x [192,256),
-- y [160,192). Sounds are recorded at the effect seam.

local Assert = require("tests.support.Assert")
local BerryPots = require("libs.hgss.src.field.BerryPots")
local BerryPotsSave = require("libs.hgss.src.save.BerryPotsSave")
local BagCache = require("libs.assets.src.BagCache")
local BerryPotsCache = require("libs.assets.src.BerryPotsCache")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local GameStats = require("libs.hgss.src.mons.GameStats")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local ItemFixture = require("libs.items.tests.item_fixture")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local Drive = {}

Drive.SELECT_CUE = "SEQ_SE_DP_SELECT"
Drive.DECIDE_CUE = "SEQ_SE_DP_DECIDE"
Drive.GROWTH_CUE = "SEQ_SE_PL_EFF05"
Drive.WATER_CUE = "SEQ_SE_GS_MIZU"
Drive.ITEM_USED_CUE = "SEQ_SE_GS_KP01"
Drive.PICK_CUE = "SEQ_ME_KINOMI"

Drive.CLOSE_POINT = { x = 224, y = 176 }
Drive.OUTSIDE_POINT = { x = 128, y = 40 }

-- 2024-02-28 12:00:00 as continuous Gregorian seconds from 0001-01-01.
Drive.BASE_SECONDS = 63844718400

---@param year integer
---@param month integer
---@param day integer
---@param hour integer
---@param minute integer
---@param second integer
---@return table civil sample
local function sample(year, month, day, hour, minute, second)
  return { year = year, month = month, day = day, hour = hour, minute = minute, second = second }
end
Drive.sample = sample
Drive.BASE = sample(2024, 2, 28, 12, 0, 0)

-- A sample this many whole minutes after BASE (leap day handled).
---@param minutes integer
---@return table civil sample
function Drive.laterMinutes(minutes)
  local total = 12 * 60 + minutes
  local dayOffset = math.floor(total / 1440)
  local minuteOfDay = total % 1440
  local day = 28 + dayOffset
  local month = 2
  if day > 29 then
    month = 3
    day = day - 29
  end
  return sample(2024, month, day, math.floor(minuteOfDay / 60), minuteOfDay % 60, 0)
end

---@param moduleName string
---@param missingMessage string
---@return table
function Drive.requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage .. " [" .. moduleName .. ": " .. tostring(mod) .. "]", 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@return table composition module
function Drive.requireComposition()
  return Drive.requireFeature(
    "game.hgss.src.berrypots.BerryPotsComposition",
    "the Berry Pots application has no shared composition factory yet: neither entry route can open the planter"
  )
end

---@return table screen state module
function Drive.requireScreenState()
  return Drive.requireFeature(
    "game.hgss.src.berrypots.BerryPotsScreenState",
    "the Berry Pots application has no screen controller yet: the pots cannot open, plant, water, or harvest"
  )
end

---@return table surface module
function Drive.requireSurface()
  return Drive.requireFeature(
    "game.hgss.src.berrypots.BerryPotsSurface",
    "the Berry Pots application has no native surface yet: the two panes cannot present the pots"
  )
end

---@return table presentation resources module
function Drive.requirePresentationResources()
  return Drive.requireFeature(
    "game.hgss.src.berrypots.BerryPotsPresentationResources",
    "the Berry Pots application has no preparation leaf yet: its art cannot be demanded before it shows"
  )
end

-- One cleared pot record in the persisted bucket shape.
---@param mulchKey string|false?
---@param moisture integer?
---@return table pot record
function Drive.clearedPot(mulchKey, moisture)
  return {
    berryKey = false,
    stage = 0,
    minutesToNextStage = 0,
    drainMinutes = 0,
    yield = 0,
    regrowthCount = 0,
    moisture = moisture or 0,
    health = 0,
    mulchKey = mulchKey or false,
  }
end

---@param overrides table<string, unknown>
---@return table pot record
function Drive.potRecord(overrides)
  local pot = Drive.clearedPot()
  for key, value in pairs(overrides) do
    pot[key] = value
  end
  return pot
end

-- A persisted bucket carrying the given dense pots at the BASE reference.
---@param pots table[] sparse zero-based overrides keyed by pot index + 1
---@param reference integer|false?
---@return table bucket
function Drive.recordWith(pots, reference)
  local dense = {}
  for index = 1, 4 do
    dense[index] = pots[index] or Drive.clearedPot()
  end
  return {
    schema = BerryPotsSave.SCHEMA,
    stateVersion = 1,
    lastRtcSeconds = reference == nil and Drive.BASE_SECONDS or reference,
    pots = dense,
  }
end

local function visual(image, width, height)
  return { image = image, width = width or 32, height = height or 32, offsetX = 0, offsetY = 0 }
end

local function clip(image)
  return {
    frames = { { image = image, width = 32, height = 32, offsetX = 0, offsetY = 0, ticks = 1 } },
    playback = "loop",
    loopFrom = 1,
    totalTicks = 1,
  }
end

-- The synthetic planter manifest in the realized generated shape: the
-- growth tuples the domain consumes plus inert clips/messages the
-- headless screen reads. Every berry key resolves so any stock works.
---@param world table
---@return table manifest
function Drive.berryManifest(world)
  local manifest = {
    schema = BerryPotsCache.SCHEMA,
    versionId = "heartgold",
    backgrounds = {
      top = visual("assets/generated/berry-pots/top.g4im", 256, 192),
      bottom = visual("assets/generated/berry-pots/bottom.g4im", 256, 192),
    },
    growth = {},
    plants = {},
    common = {},
    messages = {},
    listMenu = { tiles = {} },
    textColors = {},
  }
  for nativeId = 149, 212 do
    local key = world.catalog:itemKeyByNativeId(nativeId)
    manifest.growth[key] = { intervalMinutes = 180, drainPerHour = 15, yieldMultiplier = 1 }
    manifest.plants[key] = {
      growing = clip("assets/generated/berry-pots/plant-growing.g4im"),
      bloom = clip("assets/generated/berry-pots/plant-bloom.g4im"),
      ripe = clip("assets/generated/berry-pots/plant-ripe.g4im"),
    }
  end
  manifest.growth[world.cheri] = { intervalMinutes = 180, drainPerHour = 15, yieldMultiplier = 1 }
  manifest.growth[world.pomeg] = { intervalMinutes = 120, drainPerHour = 35, yieldMultiplier = 2 }
  manifest.growth[world.sitrus] = { intervalMinutes = 900, drainPerHour = 8, yieldMultiplier = 3 }
  manifest.growth[world.oddBerry] = { intervalMinutes = 121, drainPerHour = 7, yieldMultiplier = 2 }
  local prefix = "assets/generated/berry-pots/"
  for _, role in ipairs({
    "cancel",
    "cancelPressed",
    "cursorShort",
    "cursorTall",
    "soil",
    "seed",
    "sprout",
    "growthEffect",
    "canRest",
    "canPour",
  }) do
    manifest.common[role] = clip(prefix .. role .. ".g4im")
  end
  for _, role in ipairs({
    "close",
    "exit",
    "water",
    "plant",
    "fertilize",
    "take",
    "idle",
    "noBerries",
    "noFertilizer",
    "wateringHelp",
    "softSoil",
    "mulchLaid",
    "planted",
    "sprouted",
    "growing",
    "bloom",
    "hasBerries",
    "mulchScattered",
    "berryPlanted",
    "watered",
    "picked",
    "putAway",
    "bagFull",
  }) do
    manifest.messages[role] = { { kind = "text", value = role } }
  end
  for index = 1, 27 do
    manifest.listMenu.tiles[index] = visual(prefix .. "tile-" .. index .. ".g4im", 16, 16)
  end
  local ink = {
    foreground = { r = 0, g = 0, b = 0 },
    shadow = { r = 255, g = 255, b = 255 },
    background = { r = 255, g = 255, b = 255 },
  }
  manifest.textColors = { status = ink, close = ink, listNormal = ink, listSelected = ink }
  return manifest
end

-- The synthetic field-Bag manifest in the shape the concrete Bag screen
-- validates, including the single-pocket strips and the cannot-choose
-- refusal template the restricted context reads.
---@return table manifest
function Drive.bagManifest()
  local pockets = { "items", "medicine", "balls", "tmhm", "berries", "mail", "battle_items", "key_items" }
  local tabs = {}
  for index = 0, 7 do
    tabs[index + 1] = { x = index * 32, y = 0, width = 32, height = 32 }
  end
  local slots = {}
  local shapes = {
    { { 0, 32, 128, 42 }, { 48, 56 } },
    { { 128, 32, 128, 42 }, { 176, 56 } },
    { { 0, 74, 128, 44 }, { 48, 96 } },
    { { 128, 74, 128, 44 }, { 176, 96 } },
    { { 0, 118, 128, 36 }, { 48, 136 } },
    { { 128, 118, 128, 36 }, { 176, 136 } },
  }
  for index, shape in ipairs(shapes) do
    slots[index] = {
      rect = { x = shape[1][1], y = shape[1][2], width = shape[1][3], height = shape[1][4] },
      iconCenter = { x = shape[2][1], y = shape[2][2] },
    }
  end
  local states = {}
  for _, pocket in ipairs(pockets) do
    states[#states + 1] =
      { pocket = pocket, pose = "pocket." .. pocket .. ".pose", pattern = "pocket." .. pocket .. ".pattern" }
  end
  local function framingRecord(angleXDegrees, angleYDegrees, distance, modelY)
    return { angleXDegrees = angleXDegrees, angleYDegrees = angleYDegrees, distance = distance, modelY = modelY }
  end
  local function pocketRecords(base)
    local records = {}
    for index, pocket in ipairs(pockets) do
      records[pocket] = framingRecord(base + index, base + 2 * index, 100 + 10 * index, 5 + index)
    end
    return records
  end
  local strips = {}
  local singlePocketStrips = {}
  for _, pocket in ipairs(pockets) do
    strips[pocket] = { image = "test/bag/tabs-" .. pocket .. ".png", width = 256, height = 32 }
  end
  singlePocketStrips.items = { image = "test/bag/tabs-single-items.png", width = 256, height = 32 }
  singlePocketStrips.berries = { image = "test/bag/tabs-single-berries.png", width = 256, height = 32 }
  return {
    schema = BagCache.SCHEMA,
    hero = {
      animations = {
        states = states,
        material = { male = "bag.male.material", female = "bag.female.material" },
      },
      presentation = {
        framing = {
          transitionTicks = 7,
          baseline = { male = framingRecord(0, 0, 100, 5), female = framingRecord(1, 1, 110, 6) },
          byGender = { male = pocketRecords(10), female = pocketRecords(20) },
        },
      },
    },
    interactive = {
      pocketTabs = { rects = tabs, strips = strips, singlePocketStrips = singlePocketStrips },
      itemSlots = { slots = slots },
      pageIndicator = { rect = { x = 80, y = 168, width = 56, height = 16 }, textAt = { x = 0, y = 0 } },
      pageArrows = {
        previous = {
          visual = { image = "bag/page-arrow-previous", width = 16, height = 16 },
          center = { x = 24, y = 176 },
          hitRect = { x = 0, y = 168, width = 40, height = 24 },
        },
        next = {
          visual = { image = "bag/page-arrow-next", width = 16, height = 16 },
          center = { x = 64, y = 176 },
          hitRect = { x = 40, y = 168, width = 40, height = 24 },
        },
      },
      cancel = {
        rect = { x = 192, y = 168, width = 64, height = 24 },
        textRect = { x = 192, y = 168, width = 56, height = 16 },
        labelRect = { x = 200, y = 168, width = 48, height = 16 },
      },
      selectionEntry = {
        frames = {
          { image = "test/bag/selection-entry-0.png", width = 16, height = 16, durationTicks = 1 },
          { image = "test/bag/selection-entry-1.png", width = 16, height = 16, durationTicks = 2 },
        },
        playback = "once",
        totalTicks = 3,
      },
      text = {
        selectedItem = {
          segments = {
            { kind = "text", value = "The " },
            { kind = "item" },
            { kind = "text", value = " is selected." },
          },
        },
        berryPotsCannotChoose = {
          segments = {
            { kind = "text", value = "You cannot choose " },
            { kind = "item" },
            { kind = "text", value = "." },
          },
        },
        movePrompt = {
          segments = {
            { kind = "text", value = "Move " },
            { kind = "item" },
            { kind = "text", value = "?" },
          },
        },
        tmBoot = { segments = { { kind = "text", value = "Booted up a TM." } } },
        hmBoot = { segments = { { kind = "text", value = "Booted up an HM." } } },
        teachConfirm = {
          segments = {
            { kind = "text", value = "It contained\n" },
            { kind = "move" },
            { kind = "text", value = ".\rTeach " },
            { kind = "move" },
            { kind = "text", value = "\nto a Pokémon?" },
          },
        },
        tossConfirm = {
          segments = {
            { kind = "text", value = "Toss " },
            { kind = "quantity" },
            { kind = "text", value = " " },
            { kind = "item" },
            { kind = "text", value = "?" },
          },
        },
        tossResult = {
          segments = {
            { kind = "text", value = "Threw away " },
            { kind = "quantity" },
            { kind = "text", value = " " },
            { kind = "item" },
            { kind = "text", value = "." },
          },
        },
        escapeRopeHaveFollower = { segments = { { kind = "text", value = "with you" } } },
        escapeRopeNotNow = { segments = { { kind = "text", value = "not now" } } },
        escapeRopeNotHere = {
          segments = {
            { kind = "text", value = "words echoed... " },
            { kind = "player" },
            { kind = "text", value = "! But not now." },
          },
        },
      },
      feedback = { totalTicks = 4 },
      moveTransition = { unchanged = { totalTicks = 3 }, changed = { totalTicks = 5 } },
      overlays = {
        descriptionFallback = {
          frame = { x = 0, y = 144, width = 256, height = 48 },
          textRect = { x = 20, y = 144, width = 236, height = 48 },
        },
        tossPrompt = { x = 200, y = 48, shape = "compact", initialSelection = "yes" },
        actionMenu = {
          slots = {
            { hitRect = { x = 8, y = 136, width = 80, height = 16 } },
            { hitRect = { x = 104, y = 136, width = 80, height = 16 } },
            { hitRect = { x = 8, y = 168, width = 80, height = 16 } },
            { hitRect = { x = 104, y = 168, width = 80, height = 16 } },
          },
        },
        quantity = {
          controls = {
            { delta = 100, role = "increment", hitRect = { x = 0, y = 128, width = 32, height = 32 } },
            { delta = 10, role = "increment", hitRect = { x = 32, y = 128, width = 32, height = 32 } },
            { delta = 1, role = "increment", hitRect = { x = 64, y = 128, width = 32, height = 32 } },
            { delta = -100, role = "decrement", hitRect = { x = 0, y = 160, width = 32, height = 32 } },
            { delta = -10, role = "decrement", hitRect = { x = 32, y = 128, width = 32, height = 32 } },
            { delta = -1, role = "decrement", hitRect = { x = 64, y = 160, width = 32, height = 32 } },
          },
          pressTicks = 2,
          cancelHitRect = { x = 178, y = 168, width = 78, height = 24 },
          confirm = { hitRect = { x = 112, y = 160, width = 64, height = 32 } },
        },
      },
    },
  }
end

---@return table display measurement for the native dual-pane host
function Drive.measurement()
  return {
    width = 512,
    height = 192,
    pixelRatio = 1,
    signature = "berry-pots-drive:512x192",
    topology = ScreenTopology.dualDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      role = "world",
      touch = true,
    }, {
      id = "sub",
      rect = { x = 256, y = 0, width = 256, height = 192 },
      role = "auxiliary",
      touch = true,
    }),
  }
end

-- The controllable civil clock the composition borrows: the suite moves
-- it by whole minutes while the screen samples it only at its source
-- boundaries.
---@param world table
---@return table clock
local function makeClock(world)
  local clock = {}
  function clock:nowLocal()
    return world.now
  end
  return clock
end

-- The recording audio owner at the production effect seam: sequences,
-- fanfares, and fade-stops land in one ordered log the suite reads at
-- tick boundaries. Fanfare completion is the suite's to finish.
---@param world table
---@return table audio recorder
local function makeAudio(world)
  local audio = { played = {}, fanfares = {}, stops = {}, log = {}, fanfarePlaying = false }
  function audio:play(sequence)
    self.played[#self.played + 1] = sequence
    self.log[#self.log + 1] = "play:" .. tostring(sequence)
  end
  function audio:playFanfare(sequence)
    self.fanfares[#self.fanfares + 1] = sequence
    self.log[#self.log + 1] = "fanfare:" .. tostring(sequence)
    self.fanfarePlaying = true
  end
  function audio:stopSequenceWithFade(sequence, fade)
    self.stops[#self.stops + 1] = { sequence = sequence, fade = fade }
    self.log[#self.log + 1] = "stop:" .. tostring(sequence) .. ":" .. tostring(fade)
  end
  function audio:isFanfarePlaying()
    return self.fanfarePlaying == true
  end
  function audio:isEffectPlaying()
    return false
  end
  function audio:isAnyEffectPlaying()
    return false
  end
  function audio:suspendFieldPolicy() end
  function audio:resumeFieldPolicy() end
  _ = world
  return audio
end

-- One inert headless leaf: drawing it proves the headless rig never
-- paints bundle art, exactly as the production trap port did.
---@return table leaf
local function headlessLeaf()
  local leaf = {}
  function leaf:draw()
    error("the headless Berry Pots screen never draws through its port", 0)
  end
  return leaf
end

---@return table clip
local function headlessClip()
  local leaf = headlessLeaf()
  local clip = {}
  function clip:sample()
    return leaf
  end
  function clip:frame()
    return leaf
  end
  return clip
end

-- The content signature a projection change is judged by at the port:
-- every named pot's berry, yield, and mulch. A pending initial lease
-- ignores it; a delayed-change lease holds each new signature pending
-- for its configured count before reporting ready.
---@param projection table?
---@return string signature
local function projectionSignature(projection)
  if type(projection) ~= "table" or type(projection.pots) ~= "table" then
    return ""
  end
  local parts = {}
  for index, entry in ipairs(projection.pots) do
    parts[index] = tostring(entry.berryKey) .. "/" .. tostring(entry.yield) .. "/" .. tostring(entry.mulchKey)
  end
  return table.concat(parts, ",")
end

-- The strict headless per-open lease port shared by every binding:
-- prepare(projection, allowance) reports pending/failed/ready only,
-- ready carries bundle-shaped assets plus a mandatory single-use
-- adopt() returning an idempotent retire(), and discard() drops only
-- the current stage. Faults are injected at this port alone
-- (failNextPrepare, failRetire); counters record every crossing and
-- survive re-acquisition so a reopened world keeps its totals.
---@param config { mode: string, growth: table, pendingCount: integer?, delayedPending: integer? }
---@return table lease
local function makeStrictLease(config)
  local lease = {
    releases = 0,
    prepares = 0,
    adoptions = 0,
    retirements = 0,
    discards = 0,
    failNextPrepare = nil,
    failRetire = nil,
    failDiscard = nil,
    failDiscardRaise = nil,
    _released = false,
    _readySignature = nil,
    _pendingForSignature = 0,
    _pendingSignature = nil,
  }
  local port = { headlessTrap = true }
  function port.draw()
    error("the headless Berry Pots screen never draws through its port", 0)
  end
  function port.drawPair()
    error("the headless Berry Pots screen never draws through its port", 0)
  end
  function port.release() end
  lease._port = port
  local function visuals()
    local common = {}
    for _, role in ipairs({
      "cancel",
      "cancelPressed",
      "soil",
      "seed",
      "sprout",
      "growthEffect",
      "canRest",
      "canPour",
      "cursorTall",
      "cursorShort",
    }) do
      common[role] = headlessClip()
    end
    local tiles = {}
    for index = 1, 27 do
      tiles[index] = headlessLeaf()
    end
    return {
      backgrounds = { top = headlessLeaf(), bottom = headlessLeaf() },
      common = common,
      listMenu = { tiles = tiles },
      plants = {},
    }
  end
  local function texts()
    local roles = {}
    for _, role in ipairs({ "idle", "noBerries", "noFertilizer", "wateringHelp", "watered", "softSoil" }) do
      roles[role] = { { tokens = {}, x = 0, y = 0 } }
    end
    local closeLabel = { { tokens = {}, x = 0, y = 0 } }
    local view = { _buckets = { roles = roles, rows = {}, combos = {} } }
    view._buckets.rows.close = closeLabel
    function view:get(bucket, key)
      local bucketLines = self._buckets[bucket]
      if bucketLines == nil then
        return nil
      end
      return bucketLines[key]
    end
    return view
  end
  function lease:_resetForOpen()
    self._released = false
    self.prepares = 0
    self._readySignature = nil
    self._pendingForSignature = 0
    self._pendingSignature = nil
  end
  function lease:prepare(projection, allowance)
    self.prepares = self.prepares + 1
    _ = allowance
    if self._released then
      return { kind = "failed", error = "berry pots headless lease is released" }
    end
    if self.failNextPrepare ~= nil then
      local cause = self.failNextPrepare
      self.failNextPrepare = nil
      return { kind = "failed", error = cause }
    end
    if config.mode == "failed" then
      return { kind = "failed", error = "berry pots injected preparation failure" }
    end
    if config.mode == "pending" and self.prepares <= (config.pendingCount or 3) then
      return { kind = "pending" }
    end
    local signature = projectionSignature(projection)
    if config.mode == "delayed-change" and self._readySignature ~= nil and signature ~= self._readySignature then
      if self._pendingSignature ~= signature then
        self._pendingSignature = signature
        self._pendingForSignature = 0
      end
      self._pendingForSignature = self._pendingForSignature + 1
      if self._pendingForSignature <= (config.delayedPending or 3) then
        return { kind = "pending" }
      end
    end
    self._readySignature = signature
    self._pendingSignature = nil
    self._pendingForSignature = 0
    local adopted = false
    ---@return fun(): string?
    local function adopt()
      assert(not adopted, "a headless ready candidate adopts exactly once")
      adopted = true
      lease.adoptions = lease.adoptions + 1
      local retired = false
      ---@return string?
      local function retire()
        if retired then
          return nil
        end
        retired = true
        lease.retirements = lease.retirements + 1
        return lease.failRetire
      end
      return retire
    end
    return {
      kind = "ready",
      assets = {
        growth = config.growth,
        renderer = lease._port,
        visuals = visuals(),
        texts = texts(),
      },
      adopt = adopt,
    }
  end
  function lease:discard()
    self.discards = self.discards + 1
    if self.failDiscardRaise ~= nil then
      error(self.failDiscardRaise, 0)
    end
    return self.failDiscard
  end
  function lease:release()
    if self._released then
      return nil
    end
    self._released = true
    self.releases = self.releases + 1
    return nil
  end
  return lease
end
Drive._makeStrictLease = makeStrictLease

-- The headless per-open lease over one world's synthetic manifest.
---@param world table
---@param kind string "ready"|"failed"|"pending"|"delayed-change"
---@return table lease
function Drive.makeLease(world, kind)
  return makeStrictLease({
    mode = kind,
    growth = world.berryManifest.growth,
    delayedPending = world.delayedChangePending or 3,
  })
end

-- Builds one synthetic world: the real catalog, live Bag, live stats,
-- and the real four-pot domain over both, with the controllable clock
-- and the recording audio owner the composition borrows.
---@param opts table<string, unknown>? { pots: table[] dense overrides, reference: integer|false, leaseKind: string, delayedChangePending: integer? }
---@return table world
function Drive.makeWorld(opts)
  opts = opts or {}
  local catalog = ItemFixture.makeCatalog()
  local function keyByNative(nativeId)
    return catalog:itemKeyByNativeId(nativeId)
  end
  local bag = HgssBagService.new({ catalog = catalog })
  local stats = GameStats.new({ species = { CHIKORITA = true } })
  local world = {
    catalog = catalog,
    bag = bag,
    stats = stats,
    cheri = keyByNative(149),
    pecha = keyByNative(151),
    oran = keyByNative(155),
    pomeg = keyByNative(169),
    sitrus = keyByNative(158),
    oddBerry = keyByNative(150),
    growthMulch = keyByNative(95),
    dampMulch = keyByNative(96),
    stableMulch = keyByNative(97),
    gooeyMulch = keyByNative(98),
    rootFossil = keyByNative(99),
    smokeBall = keyByNative(228),
    squirtBottle = keyByNative(320),
    berryPotsItem = keyByNative(470),
    now = Drive.BASE,
    assetsReady = true,
    requestCount = 0,
    leaseKind = opts.leaseKind or "ready",
    delayedChangePending = opts.delayedChangePending,
  }
  world.berryManifest = Drive.berryManifest(world)
  world.growth = world.berryManifest.growth
  local record = Drive.recordWith(opts.pots or {}, opts.reference)
  world.pots = BerryPots.new(record, bag, stats)
  world.audio = makeAudio(world)
  world.clock = makeClock(world)
  world.lease = Drive.makeLease(world, world.leaseKind)
  world.cacheFs = {
    loadLua = function(_, path)
      if path == BerryPotsCache.manifestPath() then
        return world.berryManifest
      end
      if path == BagCache.manifestPath() then
        return world.bagManifest
      end
      return nil
    end,
    exists = function()
      return true
    end,
    read = function()
      return nil
    end,
  }
  world.bagManifest = Drive.bagManifest()
  world.cacheFs.loadLua = function(_, path)
    if path == BerryPotsCache.manifestPath() then
      return world.berryManifest
    end
    if path == BagCache.manifestPath() then
      return world.bagManifest
    end
    return nil
  end
  local derived = {}
  function derived.requestBerryPots(_urgency)
    world.requestCount = world.requestCount + 1
    if world.assetsReady then
      return true
    end
    return nil, "berry pots assets pending"
  end
  function derived.getCacheFs()
    return world.cacheFs
  end
  world.derivedAssets = derived
  return world
end

-- Moves the controllable clock to BASE plus the given whole minutes.
---@param world table
---@param minutes integer
function Drive.setClockMinutes(world, minutes)
  world.now = Drive.laterMinutes(minutes)
end

---@param world table
---@param key string
---@param quantity integer
function Drive.stock(world, key, quantity)
  Assert.isTrue(world.bag:add(key, quantity), "setup stocks " .. tostring(key))
end

-- The synthetic field runtime the composition factory borrows: exactly the
-- production FieldRuntime shape (strict collaborators, no aliases), bound
-- to the one world.
---@param world table
---@return table runtime
function Drive.makeRuntime(world)
  local measurement = Drive.measurement()
  local runtime = {
    berryPots = world.pots,
    bagService = world.bag,
    localClock = world.clock,
    derivedAssets = world.derivedAssets,
    cacheFs = world.cacheFs,
    presentationDisplay = measurement,
    audio = world.audio,
    scriptHosts = { audio = world.audio },
    menuInputMode = "buttons",
    playerData = {
      profile = { name = "TESTER", gender = 0 },
      options = { textSpeed = "fast", textFrame = 0 },
    },
    monCatalog = {
      moveByNativeId = function()
        return nil
      end,
    },
    uiManifest = FieldUiFixture.manifest(),
    _berryPotsPreparation = {
      acquire = function()
        if type(world.lease._resetForOpen) == "function" then
          world.lease:_resetForOpen()
        end
        return world.lease
      end,
    },
  }
  function runtime:bindBerryPotsPreparation(acquire)
    self._berryPotsPreparation = { acquire = acquire }
    return 1
  end
  function runtime:unbindBerryPotsPreparation(_binding)
    self._berryPotsPreparation = nil
  end
  return runtime
end

-- Opens one planter through the shared composition factory (the seam
-- both entry routes use) over the world's synthetic runtime.
---@param world table
---@param origin string?
---@return table screen, table runtime
function Drive.openScreen(world, origin)
  local Composition = Drive.requireComposition()
  local runtime = Drive.makeRuntime(world)
  local screen = Composition.open(runtime, { origin = origin or "registered" })
  return screen, runtime
end

---@param status table
---@return table view published screen view (the status itself for flat statuses)
function Drive.viewOf(status)
  assert(type(status) == "table", "the Berry Pots screen publishes its status")
  if type(status.view) == "table" then
    return status.view
  end
  if type(status.screen) == "table" then
    return status.screen
  end
  return status
end

---@param screen table
---@return string phase name
function Drive.phaseOf(screen)
  local view = Drive.viewOf(screen:status())
  return tostring(view.phase or view.stage or view.state or "")
end

---@param screen table
---@return boolean true while preparation owns the screen
function Drive.isPreparing(screen)
  local status = screen:status()
  local view = Drive.viewOf(status)
  return status.preparing == true or view.preparing == true or Drive.phaseOf(screen) == "preparation"
end

---@param screen table
---@return string? published preparation diagnostic
function Drive.preparationErrorOf(screen)
  local status = screen:status()
  local view = Drive.viewOf(status)
  return status.preparationError or view.preparationError or status.error or view.error
end

---@param screen table
---@return integer selected zero-based pot index
function Drive.selectedIndexOf(screen)
  local view = Drive.viewOf(screen:status())
  local selected = view.selectedIndex
    or view.selectedPotIndex
    or view.selectedPot
    or view.selectionIndex
    or view.potIndex
    or view.cursorIndex
    or view.index
  assert(type(selected) == "number", "the Berry Pots screen publishes its selected pot")
  return selected
end

---@param screen table
---@return string idle/context status message role
function Drive.messageRoleOf(screen)
  local view = Drive.viewOf(screen:status())
  local role = view.messageRole or view.statusMessageRole or view.message or view.statusTextRole or view.textRole
  assert(type(role) == "string" and role ~= "", "the Berry Pots screen publishes its status message role")
  return role
end

-- The published message role, or nil while no message stands (for
-- predicates that wait on a role appearing).
---@param screen table
---@return string? message role
function Drive.messageRoleOrNil(screen)
  local ok, role = pcall(Drive.messageRoleOf, screen)
  if ok then
    return role
  end
  return nil
end

-- The published pot projection at one zero-based index, in whichever
-- snapshot list the screen publishes its pots.
---@param screen table
---@param index integer zero-based pot index
---@return table projection
function Drive.potOf(screen, index)
  local view = Drive.viewOf(screen:status())
  local list = view.pots or view.plants or view.projection or view.renderPots
  assert(type(list) == "table", "the Berry Pots screen publishes its pot projection")
  local pot = list[index + 1] or list[index]
  assert(type(pot) == "table", "the projection carries pot " .. index)
  return pot
end

---@param screen table
---@param index integer
---@return integer visible stage
function Drive.potStageOf(screen, index)
  local pot = Drive.potOf(screen, index)
  local stage = pot.stage
  assert(type(stage) == "number", "the pot projection publishes its visible stage")
  return stage
end

---@param screen table
---@return boolean whether the selection cursor draws tall
function Drive.cursorTallOf(screen)
  local view = Drive.viewOf(screen:status())
  if type(view.cursorTall) == "boolean" then
    return view.cursorTall
  end
  local shape = view.cursorShape or view.cursor or view.cursorKind
  assert(type(shape) == "string", "the screen publishes its selection cursor shape")
  return shape:find("tall") ~= nil
end

-- The context menu rows currently offered, as semantic row ids in
-- source order; an empty list while no menu is open.
---@param screen table
---@return string[] rows
function Drive.menuRowsOf(screen)
  local view = Drive.viewOf(screen:status())
  local rows = view.contextRows or view.actionRows or view.menuRows or view.rows or view.actions
  if type(rows) ~= "table" then
    return {}
  end
  local ids = {}
  for index, row in ipairs(rows) do
    if type(row) == "table" then
      ids[index] = row.id or row.action or row.kind or row.role
    else
      ids[index] = row
    end
  end
  return ids
end

---@param screen table
---@return integer? focused context row index (zero-based)
function Drive.focusedRowOf(screen)
  local view = Drive.viewOf(screen:status())
  local row = view.focusedRow or view.selectedRow or view.actionFocus or view.focusIndex or view.menuIndex
  if type(row) == "number" then
    return row
  end
  if type(row) == "string" then
    local rows = Drive.menuRowsOf(screen)
    for index, id in ipairs(rows) do
      if id == row then
        return index - 1
      end
    end
  end
  return nil
end

-- The watering can projection: x position and visibility.
---@param screen table
---@return integer? can x, boolean visible
function Drive.canOf(screen)
  local view = Drive.viewOf(screen:status())
  local can = view.can or view.wateringCan
  if can == nil then
    return nil, false
  end
  if type(can) == "number" then
    return can, true
  end
  local x = can.x
  if type(x) ~= "number" then
    x = can.positionX or can.canX
  end
  return x, can.visible ~= false and can.hidden ~= true
end

-- The pot indices carrying a growth effect right now.
---@param screen table
---@return table<integer, boolean> active effects by zero-based pot index
function Drive.growthEffectsOf(screen)
  local view = Drive.viewOf(screen:status())
  local effects = {}
  local list = view.growthEffects or view.effects or view.sparkles or view.growth
  if type(list) == "table" then
    for _, entry in ipairs(list) do
      if type(entry) == "table" then
        local index = entry.index or entry.potIndex or entry.pot
        if type(index) == "number" then
          effects[index] = entry.active ~= false
        end
      elseif type(entry) == "number" then
        effects[entry] = true
      end
    end
  end
  for index = 0, 3 do
    local flag = view["effect" .. index]
    if flag == true then
      effects[index] = true
    end
  end
  return effects
end

-- The age of one pot's running growth effect, or nil when none runs:
-- the per-effect task age the renderer samples, never a screen clock.
---@param screen table
---@param index integer zero-based pot index
---@return integer? age ticks since the effect task started
function Drive.growthEffectAgeOf(screen, index)
  local view = Drive.viewOf(screen:status())
  for _, entry in ipairs(view.growthEffects or {}) do
    if type(entry) == "table" and entry.index == index then
      return entry.age
    end
  end
  return nil
end

-- The harvest flights currently airborne, as { index, x, y } records.
---@param screen table
---@return table[] flights
function Drive.flightsOf(screen)
  local view = Drive.viewOf(screen:status())
  local list = view.flights or view.harvestFlights or view.icons
  if type(list) ~= "table" then
    return {}
  end
  local flights = {}
  for _, entry in ipairs(list) do
    if type(entry) == "table" then
      flights[#flights + 1] = {
        index = entry.index or entry.potIndex or entry.pot,
        x = entry.x,
        y = entry.y,
      }
    end
  end
  return flights
end

---@param screen table
---@return boolean whether the real Bag child owns the screen now
function Drive.isBagChild(screen)
  local status = screen:status()
  local presentation = status.presentation or Drive.viewOf(status).presentation
  if type(presentation) == "table" and type(presentation.inputKey) == "string" then
    if presentation.inputKey == "bag" or presentation.inputKey == "bag-inactive" then
      return true
    end
  end
  local view = Drive.viewOf(status)
  local child = status.child or view.child
  return type(child) == "table" and (child.pocket ~= nil or child.selected ~= nil or child.state == "browsing")
end

-- The live Bag child status while the excursion owns the screen (the
-- parent forwards the child's own published status).
---@param screen table
---@return table child status
function Drive.bagChildOf(screen)
  local status = screen:status()
  Assert.isTrue(Drive.isBagChild(screen), "the planter shows its real Bag child during the excursion")
  if type(status.child) == "table" then
    return status.child
  end
  local view = Drive.viewOf(status)
  if type(view.child) == "table" then
    return view.child
  end
  return status
end

---@param screen table
---@param ticks integer
function Drive.step(screen, ticks)
  for _ = 1, ticks do
    screen:updateFixed({})
  end
end

---@param screen table
---@param events table[]
function Drive.batch(screen, events)
  screen:updateFixed(events)
end

---@param events table[] touch event in the scheduler vocabulary
---@param phase string
---@param pointerId string
---@param x number
---@param y number
---@return table touch event
local function touchEvent(phase, pointerId, x, y)
  return { type = "touch", phase = phase, pointerId = pointerId, x = x, y = y }
end
Drive.touch = touchEvent

---@param screen table
---@param pointerId string
---@param x number
---@param y number
function Drive.pointerDown(screen, pointerId, x, y)
  screen:updateFixed({ touchEvent("down", pointerId, x, y) })
end

---@param screen table
---@param pointerId string
---@param x number
---@param y number
function Drive.pointerUp(screen, pointerId, x, y)
  screen:updateFixed({ touchEvent("up", pointerId, x, y) })
end

-- One new-touch tap at a native MAIN-pane logical point: the press edge
-- is the retail activation, the release answers nothing.
---@param screen table
---@param x number
---@param y number
---@param pointerId string?
function Drive.tapLogical(screen, x, y, pointerId)
  local pointer = pointerId or "touch:berry-pots"
  Drive.pointerDown(screen, pointer, x, y)
  Drive.pointerUp(screen, pointer, x, y)
end

---@param screen table
function Drive.pressConfirm(screen)
  screen:updateFixed({ { type = "confirm" } })
end

---@param screen table
function Drive.pressCancel(screen)
  local wasOpening = Drive.isBagChild(screen) and Drive.bagChildOf(screen).phase == "opening"
  screen:updateFixed({ { type = "cancel" } })
  if not wasOpening then
    return
  end
  -- The press landed in the Bag child's opening gate and was consumed
  -- there; once the child settles interactive, press again.
  for _ = 1, 40 do
    if not Drive.isBagChild(screen) then
      return
    end
    if Drive.bagChildOf(screen).phase ~= "opening" then
      screen:updateFixed({ { type = "cancel" } })
      return
    end
    screen:updateFixed({})
  end
end

---@param screen table
---@param direction string navigate direction
function Drive.navigate(screen, direction)
  screen:updateFixed({ { type = "navigate", direction = direction } })
end

local IDLE_PHASES = { idle = true, input = true, ready = true, open = true }

---@param screen table
---@return boolean
function Drive.isIdlePhase(screen)
  if Drive.isBagChild(screen) then
    return false
  end
  if #Drive.menuRowsOf(screen) > 0 then
    return false
  end
  local view = Drive.viewOf(screen:status())
  return IDLE_PHASES[Drive.phaseOf(screen)] == true and view.animating ~= true
end

-- Steps until the screen accepts pot input: preparation committed, the
-- entry fade finished, no context menu open.
---@param screen table
---@return table view settled view
function Drive.waitIdle(screen)
  for _ = 1, 900 do
    if Drive.isPreparing(screen) then
      -- keep stepping
    elseif Drive.preparationErrorOf(screen) ~= nil then
      return Drive.viewOf(screen:status())
    elseif Drive.isIdlePhase(screen) then
      return Drive.viewOf(screen:status())
    end
    screen:updateFixed({})
  end
  error("the Berry Pots screen never settles to idle input (phase: " .. Drive.phaseOf(screen) .. ")", 0)
end

-- Steps until the predicate over the live screen holds.
---@param screen table
---@param predicate fun(screen: table): boolean
---@param label string
---@param budget integer?
---@return integer ticks stepped
function Drive.waitFor(screen, predicate, label, budget)
  for tick = 1, budget or 900 do
    if predicate(screen) then
      return tick - 1
    end
    screen:updateFixed({})
  end
  error("the Berry Pots screen never reaches " .. label .. " (phase: " .. Drive.phaseOf(screen) .. ")", 0)
end

---@param screen table
---@return table result
function Drive.waitResult(screen, budget)
  for _ = 1, budget or 900 do
    local result = screen:takeResult()
    if result ~= nil then
      return result
    end
    screen:updateFixed({})
  end
  error("the Berry Pots screen never publishes its close result", 0)
end

-- One latched context confirmation through its eight-tick feedback:
-- steps until the dispatch is observable (the menu leaves or the Bag
-- excursion opens), counting the updates the confirmation consumed.
---@param screen table
---@param label string
---@return integer ticks consumed by the feedback interval
function Drive.confirmContextRow(screen, label)
  -- Focus the labeled row first (the label names the intended row;
  -- callers that already focused it stay put).
  local rows = Drive.menuRowsOf(screen)
  for index, id in ipairs(rows) do
    if id == label then
      for _ = 1, #rows do
        if Drive.focusedRowOf(screen) == index - 1 then
          break
        end
        Drive.navigate(screen, "down")
      end
      break
    end
  end
  Drive.pressConfirm(screen)
  for tick = 1, 40 do
    -- The rows clear at dispatch. An excursion then spends the exit
    -- fade in the leaving phase before its Bag child opens, while a
    -- stock refusal lands in its message wait: observable dispatch
    -- is the cleared menu outside the leaving fade, or the child.
    if Drive.isBagChild(screen) then
      return tick
    end
    if #Drive.menuRowsOf(screen) == 0 and Drive.phaseOf(screen) ~= "leaving" then
      return tick
    end
    screen:updateFixed({})
  end
  error("confirming the context row never dispatched: " .. label, 0)
end

-- Focuses one stocked item in the live Bag child by cycling the grid
-- until the child's own selection names it; the child owns paging.
---@param screen table
---@param itemKey string
---@return table child status
function Drive.focusBagItem(screen, itemKey)
  -- Snake-walk the two-column grid so every cell is visited,
  -- whichever column the target stands in.
  local walk = { "right", "down", "left", "down", "right", "up", "left", "up" }
  local step = 0
  for _ = 1, 240 do
    local child = Drive.bagChildOf(screen)
    local selected = child.selected
    if selected ~= nil and selected.item == itemKey then
      return child
    end
    if child.focus == "tabs" then
      Drive.navigate(screen, "down")
    elseif child.focus == "cancel" then
      Drive.navigate(screen, "up")
    else
      step = step + 1
      Drive.navigate(screen, walk[((step - 1) % #walk) + 1])
    end
  end
  error("the restricted Bag never focuses " .. itemKey, 0)
end

-- Confirms the focused Bag row into its action menu and returns the
-- child's action rows as { id, slot, label } records.
---@param screen table
---@return table[] actions
function Drive.openBagActionMenu(screen)
  -- A confirm sent during the Bag child's opening gate is consumed
  -- there, so re-press while the child still browses.
  for _ = 1, 10 do
    Drive.pressConfirm(screen)
    for _ = 1, 40 do
      local child = Drive.bagChildOf(screen)
      if child.state == "action_menu" then
        local actions = {}
        for index, action in ipairs(child.actions or child.menuRows or {}) do
          actions[index] = { id = action.id, slot = action.slot, label = action.label }
        end
        return actions
      end
      screen:updateFixed({})
    end
    if Drive.bagChildOf(screen).state ~= "browsing" then
      break
    end
  end
  error("selecting a Bag row never opens its action menu", 0)
end

-- Confirms the slot-zero action through its feedback and steps until
-- the excursion outcome is observable (the pots screen returns).
---@param screen table
---@param slot integer
---@return table? intent consumed by the parent, if it publishes one
function Drive.chooseBagAction(screen, slot)
  local child = Drive.bagChildOf(screen)
  Assert.equal(child.state, "action_menu", "choosing an action requires the action menu")
  local node = child.actionNode
  Assert.equal(type(node), "number", "the action menu publishes its focused node")
  local neighbors = {
    [0] = { up = 2, down = 2, left = 1, right = 1 },
    [1] = { up = 3, down = 3, left = 0, right = 0 },
    [2] = { up = 0, down = 0, left = 4, right = 3 },
    [3] = { up = 1, down = 1, left = 2, right = 4 },
    [4] = { up = 4, down = 4, left = 3, right = 2 },
  }
  local keys = { up = "up", down = "down", left = "left", right = "right" }
  for _ = 1, 10 do
    child = Drive.bagChildOf(screen)
    if child.actionNode == slot then
      break
    end
    local queue = { { node = assert(child.actionNode), path = {} } }
    local seen = { [queue[1].node] = true }
    local path
    local head = 1
    while head <= #queue and path == nil do
      local current = queue[head]
      head = head + 1
      for direction, nextNode in pairs(neighbors[current.node]) do
        if not seen[nextNode] then
          local nextPath = {}
          for index, step in ipairs(current.path) do
            nextPath[index] = step
          end
          nextPath[#nextPath + 1] = direction
          if nextNode == slot then
            path = nextPath
            break
          end
          seen[nextNode] = true
          queue[#queue + 1] = { node = nextNode, path = nextPath }
        end
      end
    end
    Drive.navigate(screen, keys[assert(path and path[1], "the Bag action is reachable")])
  end
  local childNow = Drive.bagChildOf(screen)
  Assert.equal(childNow.actionNode, slot, "the Bag focus reaches the chosen slot")
  Drive.pressConfirm(screen)
  for _ = 1, 240 do
    if not Drive.isBagChild(screen) then
      return nil
    end
    screen:updateFixed({})
  end
  error("choosing in the restricted Bag never returns to the pots", 0)
end

---@param sounds string[]
---@param sequence string
---@return integer count
function Drive.cueCount(sounds, sequence)
  local count = 0
  for _, played in ipairs(sounds) do
    if played == sequence then
      count = count + 1
    end
  end
  return count
end

---@param audio table recorder
---@param sequence string
---@return integer count
function Drive.audioCueCount(audio, sequence)
  local count = Drive.cueCount(audio.played, sequence)
  if type(audio.fanfares) == "table" then
    count = count + Drive.cueCount(audio.fanfares, sequence)
  end
  return count
end

-- Binds the headless per-open preparation lease at the production seam
-- when the runtime exposes the binding. Returns the binding id (or nil
-- while the seam is missing, which the waits then name) and a release
-- counter. opts.delayedChangePending holds each changed projection
-- pending that many lease polls before it reports ready.
---@param runtime table
---@param world table?
---@param opts table? { delayedChangePending: integer? }
---@return unknown bindingId, fun(): integer releases, table lease
function Drive.bindHeadlessBerryPots(runtime, world, opts)
  opts = opts or {}
  local lease
  if world ~= nil then
    lease = world.lease
  else
    local cacheFs = assert(runtime.cacheFs, "the headless planter lease borrows the runtime cache")
    local manifest = BerryPotsCache.loadManifest(cacheFs)
    lease = makeStrictLease({
      mode = opts.delayedChangePending ~= nil and "delayed-change" or "ready",
      growth = manifest.growth,
      delayedPending = opts.delayedChangePending or 3,
    })
  end
  local binding = nil
  if type(runtime.bindBerryPotsPreparation) == "function" then
    binding = runtime:bindBerryPotsPreparation(function()
      lease:_resetForOpen()
      return lease
    end)
  end
  return binding, function()
    return lease.releases or 0
  end, lease
end

-- Binds a preparation lease whose demand always fails with the given
-- cause, for the production failure-cleanup journey.
---@param runtime table
---@param cause string
---@return unknown bindingId, fun(): integer releases
function Drive.bindFailingBerryPots(runtime, cause)
  local releases = 0
  local lease = {
    discards = 0,
    prepare = function()
      return { kind = "failed", error = cause }
    end,
    discard = function(self)
      self.discards = self.discards + 1
      return nil
    end,
    release = function()
      releases = releases + 1
    end,
  }
  local binding = assert(
    runtime.bindBerryPotsPreparation,
    "the field runtime binds the Berry Pots preparation lease (bindBerryPotsPreparation)"
  )
  return binding(runtime, function()
    return lease
  end), function()
    return releases
  end
end

---@param runtime table
---@param binding unknown
function Drive.unbindBerryPots(runtime, binding)
  if binding ~= nil and type(runtime.unbindBerryPotsPreparation) == "function" then
    runtime:unbindBerryPotsPreparation(binding)
  end
end

-- The production application-host status while the planter owns the
-- field through either route, or nil while the field is idle.
---@param runtime table
---@return table? status
function Drive.applicationStatusOf(runtime)
  if type(runtime.applicationHost) ~= "table" then
    return nil
  end
  local status = runtime.applicationHost:status()
  if status.phase == "application" then
    return status
  end
  return nil
end

---@param runtime table
---@return boolean whether the planter application owns the field
function Drive.applicationOpen(runtime)
  local status = Drive.applicationStatusOf(runtime)
  if status == nil then
    return false
  end
  if status.applicationId == "berry_pots" then
    return true
  end
  -- The nested Bag route rides the "bag" host destination under a
  -- berry_pots flow page, which the checks below still recognize.
  local application = status.application
  if type(application) ~= "table" then
    return false
  end
  if application.planterPage == "berry_pots" then
    return true
  end
  local page = application.page
  if type(page) == "string" then
    return page == "berry_pots"
  end
  local presentation = application.presentation
  if type(presentation) == "table" and type(presentation.inputKey) == "string" then
    return presentation.inputKey == "berry-pots" or presentation.inputKey == "berry-pots-inactive"
  end
  return application.pocket ~= nil or application.selectedIndex ~= nil
end

-- Waits until the planter application owns the production host.
---@param game table
---@param label string?
---@param budget integer?
---@return table status
function Drive.waitApplicationOpen(game, label, budget)
  local where = label or "the registered shortcut"
  for _ = 1, budget or 900 do
    if game.runtime.errorText ~= nil then
      error("the field faulted while the planter opened: " .. tostring(game.runtime.errorText), 0)
    end
    if Drive.applicationOpen(game.runtime) then
      return Drive.applicationStatusOf(game.runtime)
    end
    game:step()
  end
  error("the Berry Pots application never opened via " .. where .. ": the application host never owned the field", 0)
end

-- The planter child status inside the production host (the parent
-- itself, or its forwarded Bag child while the excursion is live).
---@param game table
---@return table child status
function Drive.childStatusOf(game)
  local status = Drive.applicationStatusOf(game.runtime)
  Assert.notNil(status, "the planter application owns the host")
  local application = assert(status.application, "the planter application publishes its status")
  if
    type(application.child) == "table"
    and (application.page == "berry_pots" or application.planterPage == "berry_pots")
  then
    return application.child
  end
  return application
end

-- Steps until the production planter accepts pot input through either
-- route. The entry fade gates every edge exactly as retail does, so a
-- press sent during preparation or the fade would be consumed there
-- instead of reaching the pots; drivers settle here first.
---@param game table
function Drive.waitApplicationInputPhase(game, budget)
  for _ = 1, budget or 1200 do
    if Drive.applicationOpen(game.runtime) then
      local child = Drive.childStatusOf(game)
      if
        child.preparing ~= true and Drive.isIdlePhase({
          status = function()
            return child
          end,
        })
      then
        return child
      end
      -- The prepared plan is the production readiness signal when the
      -- child publishes no phase vocabulary at all.
      if child.preparing ~= true and type(child.presentation) == "table" then
        local view = Drive.viewOf(child)
        if IDLE_PHASES[tostring(view.phase or view.stage or "idle")] == true then
          return child
        end
      end
    end
    game:step()
  end
  error("the Berry Pots application never reaches its input stage", 0)
end

-- The interactive plan pane placement from the host's published
-- presentation plan.
---@param status table
---@return table placement
function Drive.interactivePlacement(status)
  local plan = status.presentation or Drive.viewOf(status).presentation
  assert(type(plan) == "table", "the Berry Pots application publishes its presented plan")
  for _, pane in ipairs(assert(plan.panes, "the presented plan carries its panes")) do
    if pane.interactive then
      return assert(pane.placement, "the interactive pane carries its placement")
    end
  end
  error("the presented plan has no interactive pane for the Berry Pots application", 0)
end

---@param status table
---@param logicalX number
---@param logicalY number
---@return number hostX, number hostY
function Drive.hostPoint(status, logicalX, logicalY)
  local hostX, hostY = LayoutGeometry.logicalToHost(Drive.interactivePlacement(status), logicalX, logicalY)
  assert(hostX ~= nil and hostY ~= nil, "the native planter point must be visible")
  return hostX, hostY
end

return Drive
