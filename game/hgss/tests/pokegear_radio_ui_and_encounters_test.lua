-- Radio channel selection and exact tuner behavior: every map and story
-- condition resolves to its ordered source channel table, tuning
-- coordinates resolve to stations through paired clear/weak circles with
-- the native strict boundary, held keys move the cursor two source pixels
-- per update with per-axis circle gating, the preset key snaps through the
-- fixed center table even where the active table has fewer stations, touch
-- drags only follow inside the tuning circle, and station changes follow
-- the native lifecycle where a same-station signal change only alters
-- static, a changed station tears down and reopens, and leaving every
-- station closes the show with a music stop. All coordinates, radii,
-- station identities, and transition outcomes below are transcribed from
-- the native radio hitbox tables and station switch; nothing is read out
-- of the modules under test.

local Assert = require("tests.support.Assert")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PokegearAssetSchema = require("libs.assets.src.PokegearAssetSchema")
local PokegearState = require("libs.hgss.src.save.PokegearState")
local PokegearCalendar = require("game.hgss.src.pokegear.PokegearCalendar")
local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local RadioProgram = require("game.hgss.src.pokegear.RadioProgram")
local RadioShellFixture = require("tests.support.PokegearRadioShellFixture")
local RadioWorldContext = require("game.hgss.src.pokegear.RadioWorldContext")
local Fixture = require("tests.support.PokegearBroadcastFixture")
local RadioMenuSurface = require("game.hgss.src.pokegear.RadioMenuSurface")
local SharedImagePoolFake = require("tests.support.SharedImagePoolFake")

local T = {
  metadata = {
    tags = { "pokegear" },
  },
  tests = {},
}

-- Loads a radio module that does not exist yet at this baseline. The
-- failure names the missing behaviour instead of surfacing as a suite load
-- error, so the pre-implementation red stays attributable.
---@param moduleName string
---@param missingMessage string
---@return table
local function requireFeature(moduleName, missingMessage)
  local ok, mod = pcall(require, moduleName)
  if not ok then
    error(missingMessage, 0)
  end
  assert(type(mod) == "table", missingMessage)
  return mod --[[@as table]]
end

---@param overrides table<string, unknown>?
---@return table<string, unknown> semantic map facts for channel selection
local function mapFacts(overrides)
  local facts = {
    key = "route-29",
    region = "johto",
    allowsRadio = true,
    alph = false,
    mahogany = false,
  }
  for key, value in pairs(overrides or {}) do
    facts[key] = value
  end
  return facts --[[@as table<string, unknown>]]
end

---@param overrides table<string, unknown>?
---@return table<string, unknown> story flags for channel selection
local function worldFlags(overrides)
  local flags = {
    powerRestored = false,
    kantoExpansion = false,
    hideoutCleared = false,
    rocketTakeover = false,
  }
  for key, value in pairs(overrides or {}) do
    flags[key] = value
  end
  return flags --[[@as table<string, unknown>]]
end

---@return table validated catalog, table refs
local function catalogAndRefs()
  local validated = PokegearAssetSchema.validate(Fixture.fixtureManifest())
  Assert.notNil(validated, "the synthetic broadcast catalog must validate through the asset schema")
  local record = assert(validated, "scenario setup keeps the validated catalog")
  return record, Fixture.catalogRefs(record)
end

---@return table presentation stub recording every call without drawing
local function stubPresentation()
  local stub = { calls = {} }
  return setmetatable(stub, {
    __index = function(holder, key)
      local seen = rawget(holder, "calls")
      local fn = function(...)
        seen[#seen + 1] = { method = key, args = { ... } }
      end
      rawset(holder, key, fn)
      return fn
    end,
  })
end

---@param seed integer
---@return table program, table audio, table messages, table state, table record
local function freshProgram(seed)
  local record = catalogAndRefs()
  local refs = Fixture.catalogRefs(record)
  local state = PokegearState.new({ seed = seed }, refs)
  local calendar = PokegearCalendar.new(state)
  local random = PokegearRandom.new(seed, { trace = {}, traceLimit = 8192 })
  local events = FieldEventState.new()
  local world = RadioWorldContext.new({
    state = state,
    calendar = calendar,
    eventState = events,
    currentOutbreak = function()
      return nil
    end,
    dex = Fixture.newDexReader(false),
    bag = Fixture.newBagReader({}),
    badges = Fixture.newBadgeReader(0),
    talkMaps = Fixture.newTalkMaps(),
    region = "johto",
  })
  local civil = Fixture.newCivilCell({ year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 })
  local audio = Fixture.newAudioStandIn()
  local messages = Fixture.newMessageLog()
  local program = RadioProgram.new({
    catalog = record.catalog,
    world = world,
    clock = civil.clock,
    random = random,
    audio = audio,
    messages = messages,
    glyphAdvance = Fixture.glyphAdvance,
  })
  return program, audio, messages, state, record
end

---@param seed integer
---@param map table<string, unknown>
---@param flags table<string, unknown>
---@param effect fun(sequence: string)?
---@return table box with controller, program, audio, state
local function openController(seed, map, flags, effect)
  local Reception = requireFeature(
    "game.hgss.src.pokegear.RadioReception",
    "radio channel selection has no ordered reception policy yet: no map can choose its source channel table"
  )
  local Controller = requireFeature(
    "game.hgss.src.pokegear.RadioController",
    "radio tuning has no input owner yet: cursor motion, presets, drags, and station changes do nothing"
  )
  local program, audio, _, state, record = freshProgram(seed)
  local controller = Controller.new({
    state = state,
    catalog = record.catalog,
    program = program,
    reception = Reception,
    presentation = stubPresentation(),
    map = map,
    flags = flags,
    effect = effect,
  })
  -- A committed card receives its first fixed ticks at entry: the
  -- entry fade runs six ticks before Radio_Start opens the station.
  for _ = 1, 6 do
    controller:updateFixed({})
  end
  return { controller = controller, program = program, audio = audio, state = state }
end

---@param box table
---@return integer station, integer signal, table cursor
local function selectionOf(box)
  local status = box.controller:status()
  assert(type(status) == "table", "the tuner publishes its selection")
  return assert(status.station, "the tuner names its station"),
    assert(status.signal, "the tuner names its signal"),
    assert(status.cursor, "the tuner names its cursor")
end

---@param box table
---@param station integer
---@param signal integer
---@param x integer
---@param y integer
local function checkSelection(box, station, signal, x, y)
  local actualStation, actualSignal, cursor = selectionOf(box)
  Assert.equal(actualStation, station, string.format("cursor (%d,%d) tunes station %s", x, y, tostring(station)))
  Assert.equal(actualSignal, signal, string.format("cursor (%d,%d) carries signal %s", x, y, tostring(signal)))
  Assert.equal(cursor.x, x, "the cursor keeps its horizontal position")
  Assert.equal(cursor.y, y, "the cursor keeps its vertical position")
end

-- Drags the cursor to one dial point through the admitted semantic pad
-- events: begin at the cursor, move once, release.
---@param box table
---@param x integer
---@param y integer
local function dragTo(box, x, y)
  local _, _, cursor = selectionOf(box)
  box.controller:updateFixed({ { type = "radio_tune_begin", x = cursor.x, y = cursor.y } })
  box.controller:updateFixed({ { type = "radio_tune_move", x = x, y = y } })
  box.controller:updateFixed({ { type = "radio_tune_end", x = x, y = y } })
end

---@param box table
---@param direction string
---@param count integer
local function hold(box, direction, count)
  for _ = 1, count do
    box.controller:updateFixed({ { type = "navigate", direction = direction } })
  end
end

-- Advances the single child tick until the program settles on a
-- scheduled show past any one-shot commercial interruption.
---@param box table
---@param budget integer?
---@return string settled show key
local function settleShow(box, budget)
  for _ = 1, budget or 1500 do
    box.controller:updateFixed({})
    local show = box.program:status().show
    if show ~= nil and show ~= "radio.commercial" then
      return show
    end
  end
  error("the tuned station never settles on its scheduled show", 0)
end

function T.tests.tuning_selects_source_channels_and_resolves_exact_circular_boundaries()
  local Reception = requireFeature(
    "game.hgss.src.pokegear.RadioReception",
    "radio channel selection has no ordered reception policy yet: no map can choose its source channel table"
  )
  requireFeature(
    "game.hgss.src.pokegear.RadioController",
    "radio tuning has no input owner yet: cursor motion, presets, drags, and station changes do nothing"
  )

  -- Ordered channel priority: a map that forbids radio wins over every
  -- special set, Alph beats the takeover, Kanto branches on restored power
  -- and the expansion card before any takeover, Mahogany holds only while
  -- its hideout stands uncleared, and Johto falls back to the takeover.
  local receptionCases = {
    {
      map = mapFacts({ allowsRadio = false, alph = true }),
      flags = worldFlags({ rocketTakeover = true }),
      want = "none",
    },
    { map = mapFacts({ alph = true, mahogany = true }), flags = worldFlags({ rocketTakeover = true }), want = "alph" },
    {
      map = mapFacts({ key = "route-28", region = "kanto" }),
      flags = worldFlags({ powerRestored = true, kantoExpansion = true, rocketTakeover = true }),
      want = "kanto-expn",
    },
    {
      map = mapFacts({ key = "route-28", region = "kanto" }),
      flags = worldFlags({ powerRestored = false, rocketTakeover = true }),
      want = "none",
    },
    {
      map = mapFacts({ key = "route-28", region = "kanto" }),
      flags = worldFlags({ powerRestored = true }),
      want = "kanto",
    },
    {
      map = mapFacts({ key = "mahogany", mahogany = true }),
      flags = worldFlags({ rocketTakeover = true }),
      want = "mahogany",
    },
    {
      map = mapFacts({ key = "mahogany", mahogany = true }),
      flags = worldFlags({ hideoutCleared = true, rocketTakeover = true }),
      want = "rocket",
    },
    { map = mapFacts(), flags = worldFlags({ rocketTakeover = true }), want = "rocket" },
    { map = mapFacts(), flags = worldFlags(), want = "johto" },
  }
  for _, case in ipairs(receptionCases) do
    Assert.equal(
      Reception.forContext(case.map, case.flags),
      case.want,
      "channel priority resolves " .. tostring(case.map.key)
    )
  end
  local rejected = 0
  for _, bad in ipairs({ { map = nil, flags = worldFlags() }, { map = {}, flags = worldFlags() } }) do
    local ok = pcall(function()
      Reception.forContext(bad.map, bad.flags)
    end)
    if not ok then
      rejected = rejected + 1
    end
  end
  Assert.equal(rejected, 2, "missing map signal metadata is rejected instead of defaulting to a channel")

  -- Exact circular boundaries on the four-station table. Clear circles use
  -- radii 4 and weak circles 16/20/16/20; points exactly on a clear rim
  -- fall out to weak, and points exactly on a weak rim tune nothing.
  local johto = openController(11, mapFacts(), worldFlags())
  local johtoPoints = {
    { x = 112, y = 76, station = 0, signal = 2 },
    { x = 152, y = 76, station = 1, signal = 2 },
    { x = 96, y = 108, station = 2, signal = 2 },
    { x = 136, y = 116, station = 3, signal = 2 },
    { x = 116, y = 76, station = 0, signal = 1 },
    { x = 112, y = 72, station = 0, signal = 1 },
    { x = 115, y = 76, station = 0, signal = 2 },
    { x = 148, y = 76, station = 1, signal = 1 },
    { x = 152, y = 96, station = 255, signal = 0 },
    { x = 99, y = 108, station = 2, signal = 2 },
    { x = 96, y = 104, station = 2, signal = 1 },
    { x = 132, y = 76, station = 255, signal = 0 },
    { x = 128, y = 92, station = 255, signal = 0 },
    { x = 140, y = 116, station = 3, signal = 1 },
  }
  for _, point in ipairs(johtoPoints) do
    dragTo(johto, point.x, point.y)
    checkSelection(johto, point.station, point.signal, point.x, point.y)
  end

  -- Remaining tables: the expansion card adds the fourth station and the
  -- flute pair, Alph resolves every hit to the fifth station, Rocket and
  -- Mahogany resolve theirs, and a dead table tunes nothing anywhere.
  local expn =
    openController(12, mapFacts({ region = "kanto" }), worldFlags({ powerRestored = true, kantoExpansion = true }))
  dragTo(expn, 128, 48)
  checkSelection(expn, 4, 2, 128, 48)
  dragTo(expn, 128, 52)
  checkSelection(expn, 4, 1, 128, 52)
  dragTo(expn, 128, 56)
  checkSelection(expn, 255, 0, 128, 56)
  local alph = openController(13, mapFacts({ alph = true }), worldFlags())
  dragTo(alph, 128, 92)
  checkSelection(alph, 5, 2, 128, 92)
  dragTo(alph, 132, 92)
  checkSelection(alph, 5, 1, 132, 92)
  dragTo(alph, 128, 108)
  checkSelection(alph, 255, 0, 128, 108)
  local rocket = openController(14, mapFacts(), worldFlags({ rocketTakeover = true }))
  dragTo(rocket, 128, 92)
  checkSelection(rocket, 6, 2, 128, 92)
  dragTo(rocket, 166, 92)
  checkSelection(rocket, 6, 1, 166, 92)
  dragTo(rocket, 180, 92)
  checkSelection(rocket, 6, 1, 166, 92)
  local mahogany = openController(15, mapFacts({ key = "mahogany", mahogany = true }), worldFlags())
  dragTo(mahogany, 128, 92)
  checkSelection(mahogany, 7, 2, 128, 92)
  local silent = openController(16, mapFacts({ allowsRadio = false }), worldFlags())
  dragTo(silent, 112, 76)
  checkSelection(silent, 255, 0, 112, 76)
  dragTo(silent, 128, 92)
  checkSelection(silent, 255, 0, 128, 92)

  -- Presets snap through the fixed four-center table in order, starting
  -- from the third remembered button, and never filter to the active
  -- table: the fourth preset lands on empty air under Kanto.
  local presets = openController(17, mapFacts(), worldFlags())
  local presetTrail = {
    { x = 112, y = 76, station = 0, signal = 2 },
    { x = 152, y = 76, station = 1, signal = 2 },
    { x = 96, y = 108, station = 2, signal = 2 },
    { x = 136, y = 116, station = 3, signal = 2 },
    { x = 112, y = 76, station = 0, signal = 2 },
  }
  for _, preset in ipairs(presetTrail) do
    presets.controller:updateFixed({ { type = "confirm" } })
    checkSelection(presets, preset.station, preset.signal, preset.x, preset.y)
  end
  local shortTable = openController(18, mapFacts({ region = "kanto" }), worldFlags({ powerRestored = true }))
  shortTable.controller:updateFixed({ { type = "confirm" } })
  shortTable.controller:updateFixed({ { type = "confirm" } })
  shortTable.controller:updateFixed({ { type = "confirm" } })
  checkSelection(shortTable, 2, 2, 96, 108)
  shortTable.controller:updateFixed({ { type = "confirm" } })
  checkSelection(shortTable, 255, 0, 136, 116)

  -- Held keys move two source pixels per update with per-axis circle
  -- gating: motion stops at the tuning rim, each axis is checked
  -- separately with the updated horizontal position, and a blocked axis
  -- never drags the other one along.
  local walk = openController(19, mapFacts(), worldFlags())
  hold(walk, "right", 1)
  checkSelection(walk, 3, 1, 130, 128)
  hold(walk, "right", 40)
  checkSelection(walk, 255, 0, 164, 128)
  hold(walk, "up", 28)
  checkSelection(walk, 1, 1, 164, 72)
  hold(walk, "right", 10)
  checkSelection(walk, 255, 0, 174, 72)
  hold(walk, "right", 1)
  checkSelection(walk, 255, 0, 174, 72)
  hold(walk, "down", 14)
  checkSelection(walk, 255, 0, 174, 100)
  hold(walk, "right", 4)
  checkSelection(walk, 255, 0, 178, 100)
  hold(walk, "right", 1)
  checkSelection(walk, 255, 0, 178, 100)
  hold(walk, "down", 1)
  checkSelection(walk, 255, 0, 178, 102)

  -- Semantic pad drags follow only inside the tuning circle; aim outside
  -- the rim is rejected and keeps the cursor.
  local touch = openController(20, mapFacts(), worldFlags())
  touch.controller:updateFixed({ { type = "radio_tune_begin", x = 200, y = 100 } })
  touch.controller:updateFixed({ { type = "radio_tune_end", x = 200, y = 100 } })
  checkSelection(touch, 3, 1, 128, 128)
  dragTo(touch, 135, 128)
  checkSelection(touch, 3, 1, 135, 128)
  touch.controller:updateFixed({ { type = "radio_tune_begin", x = 135, y = 128 } })
  touch.controller:updateFixed({ { type = "radio_tune_move", x = 200, y = 100 } })
  touch.controller:updateFixed({ { type = "radio_tune_end", x = 200, y = 100 } })
  checkSelection(touch, 3, 1, 135, 128)

  -- Station lifecycle on a fresh tuner. Entry resolves the remembered
  -- cursor like the source Radio_Start: the fresh-save center sits in
  -- station 3's weak circle, so the scheduled drama opens at once and
  -- idle ticks never retune it. A same-station signal change keeps the
  -- show and its audio while a changed station reopens, leaving every
  -- station closes the show with a stopped latch, cancel reports no
  -- close, and unloading persists the cursor.
  local live = openController(21, mapFacts(), worldFlags())
  local station, signal, cursor = selectionOf(live)
  Assert.equal(station, 3, "the remembered cursor opens its station on entry")
  Assert.equal(signal, 1, "the remembered cursor reads weak reception")
  Assert.deepEqual({ x = cursor.x, y = cursor.y }, { x = 128, y = 128 }, "a fresh save remembers the dial center")
  Assert.equal(live.program:status().show, "radio.serial-drama", "entry opens the scheduled show")
  Assert.isTrue(live.audio:playCallCount() >= 1, "entry starts the show audio")
  local playsAtEntry = live.audio:playCallCount()
  for _ = 1, 5 do
    live.controller:updateFixed({})
  end
  station = selectionOf(live)
  Assert.equal(station, 3, "idle ticks retune nothing")
  Assert.equal(live.audio:playCallCount(), playsAtEntry, "idle ticks start no audio")

  live.controller:updateFixed({ { type = "confirm" } })
  checkSelection(live, 0, 2, 112, 76)
  Assert.equal(settleShow(live), "radio.music", "the first preset opens the music show")
  local playsBefore = live.audio:playCallCount()
  Assert.isTrue(playsBefore >= 1, "tuning the music show starts its audio")
  dragTo(live, 116, 76)
  checkSelection(live, 0, 1, 116, 76)
  Assert.equal(live.program:status().show, "radio.music", "a same-station signal change keeps the show")
  Assert.equal(live.audio:playCallCount(), playsBefore, "a same-station signal change never restarts the audio")
  dragTo(live, 112, 76)
  checkSelection(live, 0, 2, 112, 76)
  Assert.equal(live.program:status().show, "radio.music", "returning to clear keeps the same show")
  Assert.equal(live.audio:playCallCount(), playsBefore, "returning to clear restarts nothing")

  dragTo(live, 132, 76)
  checkSelection(live, 255, 0, 132, 76)
  Assert.isNil(live.program:status().show, "leaving every station closes the show")
  Assert.isNil(live.audio:currentRadioSequence(), "leaving every station clears the radio latch")
  Assert.isFalse(live.audio:radioIsPlaying(), "leaving every station stops playback")
  dragTo(live, 152, 76)
  checkSelection(live, 1, 2, 152, 76)
  Assert.equal(settleShow(live), "radio.talk", "the next station opens its own show")

  local latchBefore = live.audio:currentRadioSequence()
  local showBefore = live.program:status().show
  live.controller:updateFixed({ { type = "cancel" } })
  Assert.isNil(live.controller:takeResult(), "the back key returns focus without closing")
  Assert.equal(live.program:status().show, showBefore, "the back key keeps the running show")
  if latchBefore == nil then
    Assert.isNil(live.audio:currentRadioSequence(), "the back key keeps a clear latch clear")
  else
    Assert.equal(live.audio:currentRadioSequence(), latchBefore, "the back key keeps the audio latch")
  end

  dragTo(live, 96, 108)
  checkSelection(live, 2, 2, 96, 108)
  live.controller:dispose()
  Assert.deepEqual(
    live.state:readPreferences().radioCursor,
    { x = 96, y = 108 },
    "unloading persists the tuner position"
  )
end

function T.tests.radio_card_plays_its_source_tones()
  local effects = {}
  local function play(sequence)
    effects[#effects + 1] = sequence
  end
  local live = openController(31, mapFacts(), worldFlags(), play)
  live.controller:updateFixed({ { type = "cancel" } })
  Assert.equal(effects[#effects], "SEQ_SE_GS_GEARCANCEL", "the back key plays the cancel tone")
  Assert.isNil(live.controller:takeResult(), "the back key still closes nothing")
  live.controller:updateFixed({ { type = "confirm" } })
  Assert.equal(effects[#effects], "SEQ_SE_GS_GEARCURSOR", "stepping the preset plays the cursor tone")
  local walked = #effects
  live.controller:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(#effects, walked, "walking the dial plays no card tone")
  local cursor = live.controller:status().cursor
  live.controller:updateFixed({ { type = "radio_tune_begin", x = cursor.x, y = cursor.y } })
  Assert.equal(#effects, walked, "grabbing the tuner plays no tone")
  live.controller:updateFixed({ { type = "radio_tune_end", x = cursor.x, y = cursor.y } })
  Assert.equal(#effects, walked, "releasing the drag plays nothing further")
  live.controller:dispose()
end

-- Production shell pointer, focus, and persistence checks for the radio
-- card: the real composed shell and its admitted interaction route host
-- coordinates through the fractional placement, keep one gesture owner
-- across the strip and child surface, cancel held drags on host/child
-- cancellation, and serialize only integral legal tuner positions.
---@param facts table
---@return table box, table pool, table shell
local function openRadioShell(facts)
  local manifest = RadioShellFixture.validatedManifest()
  local pool = SharedImagePoolFake.new()
  local box = RadioShellFixture.compose({
    manifest = manifest,
    pool = pool,
    facts = facts,
    skin = 0,
    lastApp = "radio",
    radioCursor = { x = 112, y = 76 },
  })
  local shell = box.bundle.screenFactory({ kind = "browse" })
  for _ = 1, 60 do
    if pool:stats().outstandingLeases > 0 then
      break
    end
    shell:updateFixed({})
  end
  return box, pool, shell
end

---@param shell table
---@return table placement
local function controlsPlacement(shell)
  for _ = 1, 60 do
    local status = shell:status()
    local plan = status.presentation
    if plan ~= nil then
      for _, pane in ipairs(assert(plan.panes, "the shell plan publishes its panes")) do
        if pane.id == "controls" and pane.placement ~= nil then
          return pane.placement
        end
      end
    end
    if status.transition ~= nil or plan ~= nil then
      shell:updateFixed({})
    end
  end
  error("the shell never published its controls pane placement", 0)
end

---@param placement table
---@param sourceX number
---@param sourceY number
---@return number x
---@return number y
local function hostPoint(placement, sourceX, sourceY)
  local frame = assert(placement.frame, "the pane placement carries its frame")
  local scale = assert(placement.scale, "the pane placement carries its scale")
  local origin = placement.origin or frame
  return origin.x + sourceX * scale, origin.y + sourceY * scale
end

---@param shell table
---@param sourceX number
---@param sourceY number
---@param pointerId string?
local function tapSource(shell, sourceX, sourceY, pointerId)
  local pointer = pointerId or "touch:1"
  local placement = controlsPlacement(shell)
  local x, y = hostPoint(placement, sourceX, sourceY)
  shell:updateFixed({ { type = "pointer_down", pointerId = pointer, x = x, y = y } })
  shell:updateFixed({ { type = "pointer_up", pointerId = pointer, x = x, y = y } })
end

---@param shell table
---@param label string
local function enterRadio(shell, label)
  for _ = 1, 30 do
    if shell:status().entered then
      break
    end
    shell:updateFixed({ { type = "confirm" } })
    shell:updateFixed({})
  end
  Assert.isTrue(shell:status().entered, label .. " confirm enters the focused card")
  -- The station opens only after the six-tick entry fade.
  for _ = 1, 6 do
    shell:updateFixed({})
  end
end

---@param status table
---@return table?
local function findDragTarget(status)
  local seen = {}
  local found = nil
  local function walk(value, depth)
    if found ~= nil or type(value) ~= "table" or seen[value] or depth > 12 then
      return
    end
    seen[value] = true
    if MenuSurface.isPlan(value) then
      for _, target in ipairs(MenuSurface.targets(value)) do
        if target.touchable == true and target.gesture == "drag" then
          found = target
          return
        end
      end
      return
    end
    for _, child in pairs(value) do
      walk(child, depth + 1)
    end
  end
  walk(status, 0)
  return found
end

---@param status table
---@param placement table
---@return number downX
---@return number downY
---@return number moveX
---@return number moveY
local function dragPoints(status, placement)
  -- Only a press within eight pixels of the cursor grabs it (the
  -- source touch-new shape), so drags start on the cursor itself.
  local cursor = assert(status.child.cursor, "the radio card publishes its cursor")
  local startX, startY = hostPoint(placement, cursor.x, cursor.y)
  local target = findDragTarget(status)
  if target ~= nil then
    local rect = assert(target.hitRect or target.dropRect, "the tuned drag control carries admitted geometry")
    local endX, endY = hostPoint(placement, rect.x + rect.width * 0.2, rect.y + rect.height * 0.8)
    return startX, startY, endX, endY
  end
  local endX, endY = hostPoint(placement, 152, 76)
  return startX, startY, endX, endY
end

---@param cursor table
local function assertLegalCursor(cursor)
  Assert.isTrue(cursor.x % 1 == 0 and cursor.y % 1 == 0, "the tuner cursor stays integral")
  local dx, dy = cursor.x - 128, cursor.y - 92
  Assert.isTrue(dx * dx + dy * dy <= 52 * 52, "the tuner cursor stays inside the dial rim")
end

function T.tests.radio_card_publishes_the_held_key_tuner_profile_only_while_entered()
  local _, _, shell = openRadioShell(RadioShellFixture.displayFacts(400, 150))
  Assert.isNil(shell.uiInput, "the strip keeps the default input cadence")
  enterRadio(shell, "profile host")
  local profile = assert(shell.uiInput, "the entered radio card publishes its tuner profile")
  Assert.equal(profile.repeatDelay, 1, "held directions repeat from the next tick")
  Assert.equal(profile.repeatInterval, 1, "held directions repeat every tick like heldKeys")
  Assert.isTrue(profile.allDirections == true, "diagonal held directions arrive together")
  shell:updateFixed({ { type = "cancel" } })
  for _ = 1, 10 do
    shell:updateFixed({})
  end
  Assert.isFalse(shell:status().entered, "cancel returns focus to the strip")
  Assert.isNil(shell.uiInput, "leaving the card restores the default cadence")
end

function T.tests.fractional_host_drag_keeps_integral_cursor_and_crossing_strip_never_selects_tab()
  local _, pool, shell = openRadioShell(RadioShellFixture.displayFacts(400, 150))
  enterRadio(shell, "fractional host")
  local placement = controlsPlacement(shell)
  Assert.isTrue(math.abs(placement.scale - 1) > 0.0001, "the fractional host placement scales the surface")

  local status = shell:status()
  local startX, startY, endX, endY = dragPoints(status, placement)
  local initialCursor = assert(status.child.cursor, "radio shell publishes its saved cursor")
  shell:updateFixed({ { type = "pointer_down", pointerId = "touch:1", x = startX, y = startY } })
  shell:updateFixed({ { type = "pointer_move", pointerId = "touch:1", x = endX, y = endY } })
  shell:updateFixed({ { type = "pointer_up", pointerId = "touch:1", x = endX, y = endY } })
  local dragged = shell:status()
  Assert.equal(dragged.tab, "radio", "a host drag keeps the radio card active")
  local cursor = assert(dragged.child.cursor, "the dragged radio card publishes its cursor")
  assertLegalCursor(cursor)
  Assert.isTrue(cursor.x ~= initialCursor.x or cursor.y ~= initialCursor.y, "host drag updates the tuner cursor")

  -- A drag entering the strip and releasing over the setup slot stays with
  -- the drag owner and never switches tabs.
  local current = shell:status()
  local downX, downY = dragPoints(current, placement)
  local stripX, stripY = hostPoint(placement, 32, 176)
  shell:updateFixed({ { type = "pointer_down", pointerId = "touch:2", x = downX, y = downY } })
  shell:updateFixed({ { type = "pointer_move", pointerId = "touch:2", x = stripX, y = stripY } })
  shell:updateFixed({ { type = "pointer_up", pointerId = "touch:2", x = stripX, y = stripY } })
  Assert.equal(shell:status().tab, "radio", "releasing a tuner drag over the strip never selects a tab")
  Assert.isTrue(shell:status().entered, "the radio card stays entered after a crossing release")

  -- A second pointer id cannot move or end the held gesture; the matching
  -- id still owns it.
  local moveX, moveY = dragPoints(shell:status(), placement)
  shell:updateFixed({ { type = "pointer_down", pointerId = "touch:3", x = moveX, y = moveY } })
  local heldCursor = shell:status().child.cursor
  shell:updateFixed({ { type = "pointer_move", pointerId = "touch:4", x = stripX, y = stripY } })
  shell:updateFixed({ { type = "pointer_up", pointerId = "touch:4", x = stripX, y = stripY } })
  Assert.equal(shell:status().tab, "radio", "a mismatched pointer release never selects the strip")
  local afterMismatch = shell:status().child.cursor
  Assert.equal(afterMismatch.x, heldCursor.x, "a mismatched pointer move leaves the tuner cursor unchanged")
  Assert.equal(afterMismatch.y, heldCursor.y, "a mismatched pointer move leaves the tuner cursor unchanged")
  shell:updateFixed({ { type = "pointer_up", pointerId = "touch:3", x = moveX, y = moveY } })
  assertLegalCursor(shell:status().child.cursor)

  -- A matched strip press and release still selects its tab.
  tapSource(shell, 32, 176, "strip:matched")
  Assert.equal(shell:status().tab, "configure", "a matched strip press and release selects setup")
  tapSource(shell, 80, 176, "strip:matched")
  Assert.equal(shell:status().tab, "radio", "a matched strip press and release returns to radio")
  shell:dispose()
  pool:dispose()
end

function T.tests.pointer_cancel_clears_held_drag_and_ignores_stale_move_and_up()
  local _, pool, shell = openRadioShell(RadioShellFixture.displayFacts(400, 150))
  enterRadio(shell, "cancel host")
  local placement = controlsPlacement(shell)
  local status = shell:status()
  local downX, downY, moveX, moveY = dragPoints(status, placement)
  local staleX, staleY = hostPoint(placement, 96, 108)

  shell:updateFixed({ { type = "pointer_down", pointerId = "touch:7", x = downX, y = downY } })
  shell:updateFixed({ { type = "pointer_move", pointerId = "touch:7", x = moveX, y = moveY } })
  local beforeCancel = assert(shell:status().child.cursor, "the drag publishes its cursor before cancellation")
  shell:updateFixed({ { type = "pointer_cancel", pointerId = "touch:7" } })
  local cancelled = assert(shell:status().child.cursor, "cancellation keeps a coherent cursor")
  Assert.equal(cancelled.x, beforeCancel.x, "host pointer cancellation keeps the cursor position")
  Assert.equal(cancelled.y, beforeCancel.y, "host pointer cancellation keeps the cursor position")
  shell:updateFixed({ { type = "pointer_move", pointerId = "touch:7", x = staleX, y = staleY } })
  shell:updateFixed({ { type = "pointer_up", pointerId = "touch:7", x = staleX, y = staleY } })
  local afterStale = assert(shell:status().child.cursor, "the cancelled drag publishes its cursor")
  Assert.equal(afterStale.x, cancelled.x, "stale move after cancellation never tunes")
  Assert.equal(afterStale.y, cancelled.y, "stale move after cancellation never tunes")
  Assert.equal(shell:status().tab, "radio", "cancelled drag never crosses into the strip")
  assertLegalCursor(afterStale)

  -- Capture clearing on focus loss also ends the child drag before any
  -- stale release can act.
  local freshDownX, freshDownY, freshMoveX, freshMoveY = dragPoints(shell:status(), placement)
  shell:updateFixed({ { type = "pointer_down", pointerId = "touch:8", x = freshDownX, y = freshDownY } })
  shell:updateFixed({ { type = "pointer_move", pointerId = "touch:8", x = freshMoveX, y = freshMoveY } })
  local beforeBlur = assert(shell:status().child.cursor, "focus loss starts from a held drag")
  shell:cancelPointerCapture()
  shell:updateFixed({ { type = "pointer_move", pointerId = "touch:8", x = staleX, y = staleY } })
  shell:updateFixed({ { type = "pointer_up", pointerId = "touch:8", x = staleX, y = staleY } })
  local afterBlur = assert(shell:status().child.cursor, "focus loss keeps the cursor")
  Assert.equal(afterBlur.x, beforeBlur.x, "stale move after focus loss never tunes")
  Assert.equal(afterBlur.y, beforeBlur.y, "stale move after focus loss never tunes")
  shell:dispose()
  pool:dispose()
end

function T.tests.keyboard_preset_back_and_saved_cursor_round_trip()
  local box, pool, shell = openRadioShell(RadioShellFixture.displayFacts(512, 192))
  enterRadio(shell, "keyboard radio")
  local entered = shell:status()
  Assert.equal(entered.child.station, 0, "entering the card opens the saved station without a preset command")
  shell:updateFixed({ { type = "confirm" } })
  local tuned = shell:status()
  Assert.equal(tuned.child.station, 0, "controller confirm selects the next preset")
  Assert.equal(tuned.child.signal, 2, "the selected preset reads clear reception")
  Assert.equal(tuned.child.program.show, "radio.music", "the preset starts its scheduled show")
  shell:updateFixed({ { type = "cancel" } })
  Assert.isFalse(shell:status().entered, "back returns focus to the strip")
  Assert.equal(shell:status().child.station, 0, "back keeps the running station")
  Assert.equal(shell:status().child.program.show, "radio.music", "back keeps the running show")
  shell:updateFixed({ { type = "confirm" } })
  Assert.isTrue(shell:status().entered, "confirm re-enters the radio card")
  Assert.equal(shell:status().child.station, 0, "re-entering performs no duplicate preset command")
  shell:updateFixed({ { type = "confirm" } })
  Assert.equal(shell:status().child.station, 1, "the next preset tunes the talk station")
  local selected = assert(shell:status().child.cursor, "the selected preset publishes its cursor")
  assertLegalCursor(selected)

  tapSource(shell, 32, 176, "strip:matched")
  Assert.equal(shell:status().tab, "configure", "a matched strip tap switches to setup")
  local depart = shell:status()
  Assert.equal(depart.transition.toTab, "configure", "the switch transition names its destination")
  Assert.equal(depart.transition.fromTab, "radio", "the switch transition names the departing radio card")
  Assert.equal(depart.previousTab, "radio", "the departing radio generation stays retained for the slide")
  Assert.notNil(depart.previousPlan, "the departing radio plan stays drawable during the slide")
  tapSource(shell, 80, 176, "strip:matched")
  Assert.equal(shell:status().tab, "radio", "a matched strip tap returns to radio")
  local finalCursor = assert(shell:status().child.cursor, "returning to radio restores the saved cursor")
  Assert.deepEqual(finalCursor, selected, "switching cards keeps the saved cursor")
  shell:dispose()
  local persisted = assert(box.state:readPreferences().radioCursor, "unloading persists the tuner cursor")
  Assert.deepEqual(
    persisted,
    { x = finalCursor.x, y = finalCursor.y },
    "the saved tuner cursor keeps the integral selection"
  )
  local restored = PokegearState.restore(box.state:capture(), { catalog = box.catalog })
  Assert.deepEqual(
    restored:readPreferences().radioCursor,
    persisted,
    "a strict save/restore round trip retains the tuner cursor"
  )
  local restoredBox = RadioShellFixture.compose({
    manifest = box.manifest,
    pool = pool,
    facts = RadioShellFixture.displayFacts(512, 192),
    state = restored,
  })
  local reopened = restoredBox.bundle.screenFactory({ kind = "browse" })
  for _ = 1, 60 do
    if pool:stats().outstandingLeases > 0 then
      break
    end
    reopened:updateFixed({})
  end
  reopened:updateFixed({})
  for _ = 1, 20 do
    if reopened:status().child.station == 1 then
      break
    end
    reopened:updateFixed({})
  end
  local reopenedCursor = assert(reopened:status().child.cursor, "reopening restores the tuner cursor")
  Assert.deepEqual(reopenedCursor, persisted, "reopening restores the saved integral cursor")
  Assert.equal(reopened:status().child.station, 1, "reopening restores the saved station")
  reopened:dispose()
  pool:dispose()
end

function T.tests.unregistered_radio_stays_unavailable_in_the_production_shell()
  local manifest = RadioShellFixture.validatedManifest()
  local pool = SharedImagePoolFake.new()
  local box = RadioShellFixture.compose({
    manifest = manifest,
    pool = pool,
    facts = RadioShellFixture.displayFacts(512, 192),
    skin = 0,
    lastApp = "configure",
    radioRegistered = false,
  })
  local shell = box.bundle.screenFactory({ kind = "browse" })
  for _ = 1, 60 do
    if pool:stats().outstandingLeases > 0 then
      break
    end
    shell:updateFixed({})
  end
  Assert.equal(shell:status().tab, "configure", "an unavailable remembered radio falls back to setup")
  local placement = controlsPlacement(shell)
  local hostX, hostY = hostPoint(placement, 80, 176)
  shell:updateFixed({ { type = "pointer_down", pointerId = "touch:locked", x = hostX, y = hostY } })
  shell:updateFixed({ { type = "pointer_up", pointerId = "touch:locked", x = hostX, y = hostY } })
  Assert.equal(shell:status().tab, "configure", "tapping the locked radio slot keeps the current card")
  Assert.isNil(findDragTarget(shell:status()), "an unregistered radio publishes no tuner controls")
  shell:dispose()
  pool:dispose()
end

-- The second radio plane sits behind the main plane: retail loads the
-- main screen at the front priority and the second screen behind it,
-- both full-screen with transparent index-0 pixels, so the admitted
-- plan draws the second image first with no clip and the main image
-- over it.
function T.tests.radio_planes_composite_second_behind_main_without_a_clip()
  local function visual(image, width, height)
    return { image = image, width = width, height = height }
  end
  local plan = RadioMenuSurface.build({
    tab = "radio",
    busy = true,
    locked = false,
    cards = { radio = true },
    child = {
      cursor = { x = 128, y = 92 },
      station = 0,
      signal = 0,
      busy = true,
      locked = false,
    },
  }, {
    visuals = {
      main = visual("assets/generated/pokegear/radio-main-skin-0.g4im", 256, 304),
      second = visual("assets/generated/pokegear/radio-second-skin-0.g4im", 256, 192),
      upper = visual("assets/generated/pokegear/radio-upper-skin-0.g4im", 256, 192),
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
    },
  })
  local ops = {}
  local sink = {
    clip = function(_, draw)
      draw()
    end,
    fill = function(op)
      ops[#ops + 1] = op
    end,
    image = function(op)
      ops[#ops + 1] = op
    end,
    text = function(op)
      ops[#ops + 1] = op
    end,
    custom = function(op)
      ops[#ops + 1] = op
    end,
  }
  MenuSurface.emitTrusted(plan, "radioControls", sink)
  local images = {}
  for _, op in ipairs(ops) do
    if op.kind == "image" then
      images[#images + 1] = op
    end
  end
  Assert.isTrue(#images >= 3, "the radio controls plan carries both background planes and the cursor")
  Assert.equal(
    images[1].visual.image,
    "assets/generated/pokegear/radio-second-skin-0.g4im",
    "the second plane draws first"
  )
  Assert.isNil(images[1].clip, "the second plane carries no clip")
  Assert.equal(
    images[2].visual.image,
    "assets/generated/pokegear/radio-sprite-radio-1-1.g4im",
    "the cursor OBJ composites between the second and main planes"
  )
  Assert.equal(
    images[3].visual.image,
    "assets/generated/pokegear/radio-main-skin-0.g4im",
    "the main plane draws over the cursor"
  )
end

function T.tests.radio_preset_faces_sample_the_fixed_strip_columns()
  local function visual(image, width, height)
    return { image = image, width = width, height = height }
  end
  local plan = RadioMenuSurface.build({
    tab = "radio",
    busy = true,
    locked = false,
    cards = { radio = true },
    child = {
      cursor = { x = 128, y = 92 },
      station = 0,
      signal = 0,
      busy = true,
      locked = false,
      presetSelected = 1,
    },
  }, {
    visuals = {
      main = visual("assets/generated/pokegear/radio-main-skin-0.g4im", 256, 304),
      second = visual("assets/generated/pokegear/radio-second-skin-0.g4im", 256, 192),
      upper = visual("assets/generated/pokegear/radio-upper-skin-0.g4im", 256, 192),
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
    },
  })
  local faces = {}
  local sink = {
    clip = function(_, draw)
      draw()
    end,
    fill = function() end,
    image = function(op)
      if op.clip ~= nil and op.visual.image == "assets/generated/pokegear/radio-main-skin-0.g4im" then
        faces[#faces + 1] = op
      end
    end,
    text = function() end,
    custom = function() end,
  }
  MenuSurface.emitTrusted(plan, "radioControls", sink)
  Assert.equal(#faces, 4, "every preset button paints its clipped face")
  Assert.equal(faces[1].visual.offsetX, 0, "the top-left off face samples the strip origin")
  Assert.equal(faces[2].visual.offsetX, -32, "the selected top-right face samples the on column")
  Assert.equal(faces[3].visual.offsetX, 0, "the bottom-left off face samples the strip origin")
  Assert.equal(faces[4].visual.offsetX, 0, "the bottom-right off face samples the strip origin")
  for _, face in ipairs(faces) do
    Assert.equal(face.clip.height, 32, "faces clip to the full copied 4x4 tiles, not the 28px hitbox")
    Assert.equal(face.visual.offsetY, -192, "faces sample the button strip row")
  end
end

function T.tests.radio_cursor_requires_a_resolved_sprite_frame()
  local function visual(image, width, height)
    return { image = image, width = width, height = height }
  end
  Assert.throws(function()
    RadioMenuSurface.build({
      tab = "radio",
      busy = true,
      locked = false,
      cards = { radio = true },
      child = {
        cursor = { x = 128, y = 92 },
        station = 0,
        signal = 0,
        busy = true,
        locked = false,
      },
    }, {
      visuals = {
        main = visual("assets/generated/pokegear/radio-main-skin-0.g4im", 256, 304),
        second = visual("assets/generated/pokegear/radio-second-skin-0.g4im", 256, 192),
        upper = visual("assets/generated/pokegear/radio-upper-skin-0.g4im", 256, 192),
      },
    })
  end, "a missing cursor sprite frame is a loud failure, never an invented marker")
end

return T
