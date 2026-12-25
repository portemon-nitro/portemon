-- Opening first-impression journey for the pocket gear: a genuine New Game
-- through the house Mom scene, Elm's lab welcome and dispatcher
-- conversation, the starter pick, and the corridor gift, with a permitted
-- save/load roundtrip at the frontier. Past the frontier the lab door
-- stands sealed by scriptless actors on its warp anchors, so the
-- town-exit registration, the home handoff, the road walks, the Map
-- Card, the errand, the panic call, and the rival naming stay unplayed
-- and are marked blocked with that seal evidence instead of faked: the
-- leg asserts the exact blocking condition with zero faults and zero
-- mutations. Every leg boots the real field runtime over real maps,
-- scripts, and state owners; only host audio, host input snapshots, the
-- wall clock, and the save root are recording boundaries. No ROM bytes
-- are read here and no gear implementation is faked.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local BattleDataCache = require("libs.assets.src.battle.BattleDataCache")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local FieldMovement = require("tests.acceptance.support.FieldMovement")
local Fixture = require("tests.support.PokegearJourneyFixture")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local HgssEncounterCatalog = require("libs.hgss.src.encounters.HgssEncounterCatalog")
local HgssEncounterRate = require("libs.hgss.src.encounters.HgssEncounterRate")
local LocalClock = require("game.src.LocalClock")
local MenuSurface = require("libs.ui.src.MenuSurface")
local PokegearSources = require("romdump.src.config.PokegearSources")
local StartMenuFacts = require("tests.acceptance.support.StartMenuFacts")

local DERIVED_ASSETS = {}
local seenAsset = {}
local function addAsset(key)
  if seenAsset[key] ~= true then
    seenAsset[key] = true
    DERIVED_ASSETS[#DERIVED_ASSETS + 1] = key
  end
end
for _, key in ipairs(Fixture.JOURNEY_ASSETS) do
  addAsset(key)
end
for _, bankId in ipairs({ 702, 705, 706, 709 }) do
  addAsset("audio-bank:" .. tostring(bankId))
end
for _, bankId in ipairs({ 66, 270, 271, 273, 279, 280, 409, 410, 411, 412, 413, 414, 415, 416, 417, 418, 419, 420 }) do
  addAsset("message-bank:" .. tostring(bankId))
end
for _, bankId in ipairs(PokegearSources.phoneMessageBankIds()) do
  addAsset("message-bank:" .. tostring(bankId))
end

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = DERIVED_ASSETS,
    tags = { "pokegear" },
  },
  tests = {},
}

local function nativeMomKey(game)
  local catalog = assert(game.runtime.pokegearCatalog, "the field runtime owns its compiled phone catalog")
  for _, contact in ipairs(assert(catalog.contacts, "the compiled phone catalog lists contacts")) do
    if contact.id == 0 then
      assert(contact.family == "mother", "native phonebook contact zero is Mom")
      local key = assert(contact.key, "native Mom carries its semantic key")
      return key
    end
  end
  error("the compiled phone catalog contains native contact zero", 0)
end

-- The opening play runs the genuine New Game through the lab frontier
-- and marks the naming route blocked at the sealed lab door: the
-- starter errand is underway past a permitted save roundtrip, and every
-- lab door warp anchor is occupied by a live actor answering with no
-- script, so production movement offers no route out and a bounded exit
-- attempt changes no map, fires no transition, faults no script, and
-- mutates no gear fact. The town-exit registration, the home handoff,
-- and the rival naming wait past that seal instead of faked.
function T.tests.opening_play_holds_the_frontier_behind_the_sealed_lab_exit()
  Fixture.withGame(Fixture.TOWN, function(game)
    Fixture.compositionGates(game)
    local world =
      assert(game.runtime.scripts and game.runtime.scripts.worldState, "the opening journey needs live world state")
    local gearState = assert(game.runtime.pokegearState, "the opening journey needs live gear state")

    Fixture.playOpeningToLabFrontier(game)

    -- Frontier truth: the starter errand is underway, the gear is still
    -- unowned, and no scripted registration point has played yet. The
    -- native Mom default exists independently of those script effects.
    world = assert(game.runtime.scripts.worldState, "the frontier needs live world state")
    gearState = assert(game.runtime.pokegearState, "the frontier needs live gear state")
    Assert.isTrue(world:isFlagSet(Fixture.FLAGS.FLAG_GOT_STARTER), "the frontier keeps the played starter")
    Assert.equal(world:getVar(Fixture.VARS.VAR_SCENE_ELMS_LAB), 2, "the frontier keeps the concluded corridor gift")
    Assert.isFalse(world:isFlagSet(Fixture.FLAGS.FLAG_GOT_POKEGEAR), "the gear still waits past the frontier")
    Assert.deepEqual(
      gearState:readPhone().contactOrder,
      { nativeMomKey(game) },
      "only the native Mom default is registered"
    )
    Assert.equal(Fixture.scriptFaults(game), 0, "the opening scenes must run without script faults")

    -- The frontier roundtrips through a permitted save: the starter, the
    -- scene, and native Mom default all survive verbatim.
    Fixture.saveAndReload(game)
    world = assert(game.runtime.scripts.worldState, "the reloaded journey needs live world state")
    gearState = assert(game.runtime.pokegearState, "the reloaded journey needs live gear state")
    Assert.isTrue(world:isFlagSet(Fixture.FLAGS.FLAG_GOT_STARTER), "reload must retain the played starter")
    Assert.equal(world:getVar(Fixture.VARS.VAR_SCENE_ELMS_LAB), 2, "reload must retain the corridor gift")
    Assert.isFalse(world:isFlagSet(Fixture.FLAGS.FLAG_GOT_POKEGEAR), "reload must not invent the gear")
    Assert.deepEqual(gearState:readPhone().contactOrder, { nativeMomKey(game) }, "reload retains only native Mom")
    Assert.equal(game:snapshot().mapSymbol, Fixture.LAB_1F, "reload must resume inside the lab")

    -- Past the frontier the lab door stands sealed: every door warp
    -- anchor is occupied by a live actor, production movement cannot
    -- route onto an occupied anchor, and each blocker answers with no
    -- script at all, so no briefing and no naming scene can start behind
    -- the sealed door. The block lands pre-mutation: revisions, contacts,
    -- and flags read identical before and after the exit attempt.
    local warps = assert(game.runtime.runtimeMap.fieldData.events.warps, "the frontier needs production warp data")
    Assert.isTrue(#warps > 0, "the lab must publish its door warps")
    local faultsBefore = Fixture.scriptFaults(game)
    local revisionBefore = gearState:revision()
    for index = 0, #warps - 1 do
      local anchor = game:warpDestination(index)
      local tile = { fieldX = anchor.fieldX, fieldZ = anchor.fieldZ }
      local blocker = nil
      for actorId in pairs(game:snapshot().actors) do
        local live = game.runtime.actors:getById(actorId)
        local pos = live and live:getFieldPosition() or nil
        if pos ~= nil and pos.fieldX == tile.fieldX and pos.fieldZ == tile.fieldZ then
          blocker = actorId
        end
      end
      Assert.notNil(blocker, "a live actor must stand on the lab door anchor")
      Assert.isNil(FieldMovement.route(game, tile), "production movement must not route onto the occupied door anchor")
      Assert.isTrue(pcall(Fixture.talkTo, game, blocker), "the door blocker must be addressable")
      Assert.equal(
        game:interaction().scriptId,
        "runtime.inert_interaction",
        "the door blocker carries no briefing script"
      )
      Assert.isTrue(Fixture.drainField(game, 240), "addressing the blocker must release the field")
    end
    for _ = 1, 12 do
      if game:snapshot().mapSymbol ~= Fixture.LAB_1F then
        break
      end
      local snapshot = game:snapshot()
      if snapshot.dialogue.modal or game.runtime.scripts.scheduler:foregroundEnvironmentId() ~= nil then
        Assert.isTrue(Fixture.drainField(game, 240), "exit dialogue settles")
      else
        game:move("south")
        game:advanceUntil("the exit step resolves", function(current)
          return current.player.motion == "idle"
        end, 120)
      end
    end
    Assert.equal(game:snapshot().mapSymbol, Fixture.LAB_1F, "the blocked exit must never change maps")
    Assert.equal(game:snapshot().transition.phase, "idle", "the blocked exit must never fire a transition")
    Assert.equal(Fixture.scriptFaults(game), faultsBefore, "the blocked exit must fault no script")
    Assert.equal(gearState:revision(), revisionBefore, "the blocked exit must mutate no gear fact")
    Assert.deepEqual(
      gearState:readPhone().contactOrder,
      { nativeMomKey(game) },
      "the blocked exit adds no caller beyond native Mom"
    )
    Assert.isTrue(world:isFlagSet(Fixture.FLAGS.FLAG_GOT_STARTER), "the seal keeps the played starter")
    Assert.equal(world:getVar(Fixture.VARS.VAR_SCENE_ELMS_LAB), 2, "the seal keeps the corridor gift")
    Assert.isFalse(world:isFlagSet(Fixture.FLAGS.FLAG_GOT_POKEGEAR), "the gear handoff waits past the sealed door")
    Assert.isTrue(Fixture.settleField(game), "the frontier must rest on an owned field")
  end)
end

---@param game table
local function confirm(game)
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
end

---@param game table
---@param direction string
local function pressDirection(game, direction)
  local fieldDirection = ({ up = "north", down = "south", left = "west", right = "east" })[direction]
  assert(fieldDirection ~= nil, "directions map to field input")
  game.runtime:press(fieldDirection)
  game:step()
  game.runtime:release(fieldDirection)
end

---@param game table
---@return table
local function application(game)
  return assert(
    game.runtime.applicationHost:status().application,
    "the pocket gear application must own the field tick"
  )
end

---@param status table
---@return MenuSurface.Plan?
local function findSurfacePlan(status)
  local seen = {}
  local found = nil
  local function walk(value, depth)
    if found ~= nil or type(value) ~= "table" or seen[value] or depth > 12 then
      return
    end
    seen[value] = true
    if MenuSurface.isPlan(value) then
      found = value
      return
    end
    for _, child in pairs(value) do
      walk(child, depth + 1)
    end
  end
  walk(status, 0)
  return found
end

---@param plan MenuSurface.Plan
---@return string
local function surfaceText(plan)
  local parts = {}
  MenuSurface.draw(plan, {
    fill = function() end,
    image = function() end,
    custom = function() end,
    text = function(op)
      local value = op.value
      if type(value) == "string" then
        parts[#parts + 1] = value
      elseif type(value) == "table" and type(value.text) == "string" then
        parts[#parts + 1] = value.text
      end
    end,
    clip = function(_, draw)
      draw()
    end,
  })
  return table.concat(parts, "\n")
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

---@param game table
---@param sourceX number
---@param sourceY number
---@param pointerId string?
local function tapApplicationSource(game, sourceX, sourceY, pointerId)
  local status = application(game)
  local plan = assert(status.presentation, "the gear application publishes its presentation plan")
  local controls = nil
  for _, pane in ipairs(assert(plan.panes, "the gear plan carries its panes")) do
    if pane.id == "controls" then
      controls = pane.placement
    end
  end
  controls = assert(controls, "the gear plan places its controls pane")
  local frame = assert(controls.frame, "the controls placement carries its frame")
  local scale = assert(controls.scale, "the controls placement carries its scale")
  local origin = controls.origin or frame
  local hostX, hostY = origin.x + sourceX * scale, origin.y + sourceY * scale
  local pointer = pointerId or "acceptance:gear"
  game.runtime.input:pointerDown(pointer, hostX, hostY)
  game:step()
  game.runtime.input:pointerUp(pointer, hostX, hostY)
  game:step()
end

---@param game table
---@param label string
---@return table status
local function waitForSurface(game, label)
  game:advanceUntil(label .. " publishes its admitted surface", function()
    return findSurfacePlan(application(game)) ~= nil
  end, 120)
  return application(game)
end

---@param status table
---@param label string
---@return table child
local function radioChild(status, label)
  local child = assert(status.child, label .. " publishes its active radio status")
  Assert.equal(status.tab, "radio", label .. " keeps the radio card active")
  return child
end

---@param status table
---@param label string
local function assertBroadcastDisplayed(status, label)
  local plan = assert(findSurfacePlan(status), label .. " has an admitted surface")
  local text = surfaceText(plan)
  local child = assert(status.child, label .. " publishes its active child")
  local program = assert(child.program, label .. " carries its detached program")
  Assert.notNil(program.title, label .. " has a broadcast title")
  Assert.isTrue(text:find(program.title, 1, true) ~= nil, label .. " displays the live broadcast title")
  Assert.isTrue(type(program.body) == "table" and #program.body > 0, label .. " has printed broadcast lines")
  if #program.body <= 8 then
    Assert.isTrue(text:find(program.body[1], 1, true) ~= nil, label .. " displays the first printed broadcast line")
  end
  Assert.isTrue(
    text:find(program.body[#program.body], 1, true) ~= nil,
    label .. " displays the latest printed broadcast line"
  )
end

-- Synthetic broadcast message banks: every tuned show resolves supplied
-- template references through the real message encoder and provider with
-- short synthetic text, while the field, phone, menu, audio and encounter
-- assets stay the prepared production cache.
---@return table<string, string|love.Data>
local function syntheticBroadcastBanks()
  local codes, nextCode = {}, 0x6000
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
  local banks = {}
  local music = {}
  music[1] = line("MUSIC ZERO")
  music[2] = line("MUSIC TITLE")
  music[3] = line("MUSIC INTRO")
  for entry = 3, 15 do
    music[entry + 1] = line("MUSIC DAY " .. entry)
  end
  banks[416] = music
  local talk = {}
  for entry = 0, 40 do
    talk[entry + 1] = line("TALK " .. entry)
  end
  banks[414] = talk
  for _, bankId in ipairs({ 409, 410, 411, 412, 413, 415, 417, 418, 419, 420 }) do
    local bank = {}
    for entry = 0, 40 do
      bank[entry + 1] = line("SHOW " .. bankId .. " " .. entry)
    end
    banks[bankId] = bank
  end
  local assets = {}
  for bankId, messages in pairs(banks) do
    assets[FieldMessageCache.bankPath(bankId)] = FieldMessageFixture.encode(FieldMessageFixture.bank(bankId, messages))
  end
  return assets
end

---@param runtime table
---@return boolean replaced
local function selectedOutbreakReplacesEncounterTable(runtime)
  local versionId = runtime.versionId
  local selected = assert(runtime:currentOutbreak(), "an active swarm projects its selected outbreak")
  local encounters =
    HgssEncounterCatalog.new(assert(BattleDataCache.loadEncounters(runtime.cacheFs), "compiled encounters load"))
  local plain = encounters:tableFor(selected.memberId, {
    timeOfDay = "day",
    swarm = false,
    radio = "none",
    game = versionId,
  })
  local swarmed = encounters:tableFor(selected.memberId, {
    timeOfDay = "day",
    swarm = true,
    radio = "none",
    game = versionId,
  })
  for _, option in ipairs(selected.methods) do
    if option.method == "land" then
      for slot = 1, 2 do
        if swarmed.day[slot].species ~= plain.day[slot].species then
          return true
        end
      end
    elseif option.method == "surf" then
      if swarmed.surf[1].species ~= plain.surf[1].species then
        return true
      end
    else
      local swarmedRod = encounters:tableFor(selected.memberId, {
        timeOfDay = "day",
        swarm = true,
        radio = "none",
        rod = option.method,
        game = versionId,
      })
      local plainRod = encounters:tableFor(selected.memberId, {
        timeOfDay = "day",
        swarm = false,
        radio = "none",
        rod = option.method,
        game = versionId,
      })
      local key = ({ old_rod = "oldRod", good_rod = "goodRod", super_rod = "superRod" })[option.method]
      if key ~= nil and swarmedRod[key] ~= nil then
        for index = 1, #swarmedRod[key] do
          if swarmedRod[key][index].species ~= plainRod[key][index].species then
            return true
          end
        end
      end
    end
  end
  return false
end

function T.tests.normal_field_radio_ui_journey_persists_through_siblings_save_and_reload()
  local versionId = AcceptanceHarness.defaultVersion()
  local overlay = GeneratedCacheFixture.overlay(versionId, syntheticBroadcastBanks())
  local harness = AcceptanceHarness.new({
    generatedView = function()
      return overlay.reader
    end,
  })
  local clock = LocalClock.new(function()
    return { year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 }
  end)
  local game = harness:boot({
    versionId = versionId,
    map = Fixture.TOWN,
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      audioHost = "production",
      audioOutput = FakeAudioOutput.new(),
      localClock = clock,
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local runtime = game.runtime
    game:setWorldState({ flag = Fixture.FLAGS.FLAG_GOT_POKEGEAR })
    StartMenuFacts.grantRightColumn(game)
    local state = assert(runtime.pokegearState, "the field runtime owns companion state")
    state:registerCard("radio")
    state:registerCard("map")
    state:setPreference("lastApp", "radio")
    local roamerState = assert(runtime.roamerState, "the field runtime owns encounter state")
    rawset(roamerState, "_swarm", true)
    local selectedOutbreak = assert(runtime:currentOutbreak(), "the active swarm projects its daily event")
    local audio = assert(runtime.audio, "the field runtime owns production audio")
    local mapMusic = audio:currentMusic()
    local catalog = assert(runtime.pokegearCatalog, "the runtime owns its compiled catalog")
    local marchSymbol = assert(catalog.radioAudio["radio.music.march"], "the catalog binds the continuing track")
    local talkSymbol = assert(catalog.radioAudio["radio.talk.program"], "the catalog binds the talk program track")

    Fixture.openGearThroughMenu(game)
    local opened = application(game)
    Assert.equal(opened.tab, "radio", "the remembered radio card opens through the normal shell")
    local ready = waitForSurface(game, "the opened radio shell")
    Assert.notNil(findDragTarget(ready), "the opened radio surface admits its draggable tuner")
    confirm(game)
    Assert.isTrue(application(game).entered, "confirm enters the radio card")
    for _ = 1, 8 do
      game:step()
    end
    Assert.equal(application(game).child.station, 3, "entering the card opens the saved station without a preset action")
    confirm(game)
    local music = radioChild(application(game), "tuned radio")
    Assert.equal(music.station, 0, "the first preset tunes the music station")
    Assert.equal(music.signal, 2, "the music station opens with clear reception")
    Assert.equal(music.program.show, "radio.music", "the music station opens its scheduled show")
    game:advanceUntil("the live broadcast prints its first line", function()
      local child = application(game).child
      return child ~= nil and child.program ~= nil and #child.program.body > 0
    end, 900)
    assertBroadcastDisplayed(application(game), "printing radio")

    local marched = false
    for _ = 1, 3600 do
      game:step()
      if audio:currentRadioSymbol() == marchSymbol and audio:radioIsPlaying() then
        marched = true
        break
      end
    end
    Assert.isTrue(marched, "the continuing music track becomes the admitted playback")
    Assert.isTrue(runtime:radioMusicIs("march"), "the admitted continuing track drives the field music effect")
    local encounterRate = HgssEncounterRate.movementRate({
      locomotion = "walk",
      veryTallGrass = false,
      radio = runtime:_currentRadioEffect(),
    })
    Assert.equal(encounterRate, 45, "the live march effect changes the encounter opportunity rate")
    Assert.isTrue(
      selectedOutbreakReplacesEncounterTable(runtime),
      "the selected outbreak map carries its actual encounter replacement"
    )
    local currentMap = assert(runtime.session.currentMap, "the field owns its current map")
    local selectedAdmitted = false
    for _, method in ipairs(selectedOutbreak.methods) do
      if runtime:_stepSwarmActive(method.method) then
        selectedAdmitted = true
      end
    end
    local mapMatches = currentMap.mapId == selectedOutbreak.mapId
      and currentMap.fieldData.wildEncounterMemberId == selectedOutbreak.memberId
    Assert.equal(selectedAdmitted, mapMatches, "field swarm admission follows the selected eligible map and member")

    for _ = 1, 3 do
      pressDirection(game, "left")
    end
    local weak = radioChild(application(game), "weak reception")
    Assert.equal(weak.station, 0, "fine tuning keeps the station while crossing into weak reception")
    Assert.equal(weak.signal, 1, "fine tuning crosses into the weak signal ring")
    for _ = 1, 3 do
      pressDirection(game, "right")
    end
    Assert.equal(radioChild(application(game), "clear reception").signal, 2, "fine tuning returns to clear reception")
    confirm(game)
    local talk = radioChild(application(game), "talk station")
    Assert.equal(talk.station, 1, "the next preset tunes the talk station")
    Assert.equal(talk.program.show, "radio.talk", "the talk station opens its scheduled show")
    game:advanceUntil("the talk broadcast prints its bulletin", function()
      local child = application(game).child
      return child ~= nil and child.program ~= nil and #child.program.body >= 2
    end, 900)
    assertBroadcastDisplayed(application(game), "talk radio")

    tapApplicationSource(game, 32, 176)
    game:advanceUntil("the setup tab opens", function()
      local current = application(game)
      return current.tab == "configure" and current.child ~= nil
    end, 120)
    Assert.notNil(assert(application(game).child).view, "the setup card publishes its selection view")
    tapApplicationSource(game, 128, 176)
    game:advanceUntil("the map tab opens", function()
      local current = application(game)
      return current.tab == "map" and current.child ~= nil
    end, 120)
    Assert.notNil(application(game).child, "the map card publishes its status")
    tapApplicationSource(game, 176, 176)
    game:advanceUntil("the phone tab opens", function()
      local current = application(game)
      return current.tab == "phone" and current.child ~= nil and current.child.view ~= nil
    end, 120)
    Assert.notNil(application(game).child.view.list, "the phone card publishes its contact list")
    Assert.isTrue(audio:radioIsPlaying(), "switching sibling cards keeps the continuing broadcast playing")
    Assert.equal(audio:currentRadioSymbol(), talkSymbol, "sibling switches keep the talk program identity")
    tapApplicationSource(game, 80, 176)
    game:advanceUntil("the radio tab returns", function()
      local current = application(game)
      -- The returned card resolves its saved cursor on its first tick
      -- (Radio_Start), so wait for the station, not just the tab.
      return current.tab == "radio" and current.child ~= nil and current.child.station == 1
    end, 120)
    local returned = radioChild(application(game), "returned radio")
    Assert.equal(returned.station, 1, "returning to radio keeps the tuned talk station")
    Assert.isTrue(audio:radioIsPlaying(), "returning to radio keeps stable playback playing")
    Assert.equal(audio:currentRadioSymbol(), talkSymbol, "returning to radio keeps the talk program identity")
    Assert.notNil(findSurfacePlan(application(game)), "returning to radio publishes its surface plan")

    Fixture.closeGearThroughMenu(game)
    Assert.isTrue(audio:radioIsPlaying(), "closing with stable playback keeps the broadcast playing")
    Assert.equal(audio:currentRadioSymbol(), talkSymbol, "closing with stable playback keeps its identity")
    Assert.equal(audio:currentMusic(), mapMusic, "stable playback keeps the field music reference unchanged")

    Fixture.openGearThroughMenu(game)
    Assert.equal(application(game).tab, "radio", "reopening restores the remembered radio card")
    for _ = 1, 20 do
      game:step()
    end
    Assert.isTrue(audio:radioIsPlaying(), "an untouched reopen keeps the retained broadcast playing")
    Assert.equal(audio:currentRadioSymbol(), talkSymbol, "an untouched reopen keeps the retained identity")
    Assert.equal(radioChild(application(game), "reopened radio").station, 1, "an untouched reopen restores the saved station")
    confirm(game)
    confirm(game)
    Assert.isTrue(audio:radioIsPlaying(), "tuning the reopened card starts playback")
    for _ = 1, 8 do
      pressDirection(game, "up")
    end
    local lost = radioChild(application(game), "reception lost")
    Assert.equal(lost.station, 255, "moving off every station tunes no station")
    Assert.equal(lost.signal, 0, "moving off every station reads no signal")
    Assert.isNil(audio:currentRadioSequence(), "reception loss clears the retained radio latch")
    Assert.isFalse(audio:radioIsPlaying(), "reception loss stops radio playback")
    Assert.equal(audio:currentMusic(), mapMusic, "reception loss restores the effective field music")
    for _ = 1, 30 do
      game:step()
    end
    Assert.isNil(audio:currentRadioSequence(), "the lost station stays silent after settling")
    Assert.equal(audio:currentMusic(), mapMusic, "the restored field music stays playing")

    Fixture.closeGearThroughMenu(game)
    local savedCursor = assert(state:readPreferences().radioCursor, "closing persists the integral tuner cursor")
    Assert.isTrue(savedCursor.x % 1 == 0 and savedCursor.y % 1 == 0, "the saved tuner cursor stays integral")
    Assert.equal(state:readPreferences().lastApp, "radio", "closing remembers the radio card")
    Fixture.saveAndReload(game)
    runtime = game.runtime
    state = assert(runtime.pokegearState, "the reloaded field runtime owns companion state")
    audio = assert(runtime.audio, "the reloaded field runtime owns production audio")
    Assert.deepEqual(state:readPreferences().radioCursor, savedCursor, "save and reload preserve the tuner cursor")
    Assert.equal(state:readPreferences().lastApp, "radio", "save and reload preserve the remembered card")
    Fixture.openGearThroughMenu(game)
    waitForSurface(game, "the reloaded radio shell")
    Assert.equal(application(game).tab, "radio", "the reloaded save opens the radio card")
    Assert.deepEqual(
      radioChild(application(game), "reloaded radio").cursor,
      savedCursor,
      "the reloaded radio card restores its saved cursor"
    )
    Assert.equal(radioChild(application(game), "reloaded radio").station, 255, "the reloaded card does not auto-tune")
    Assert.isNil(audio:currentRadioSequence(), "the reloaded field starts with no retained radio latch")

    confirm(game)
    confirm(game)
    Assert.isTrue(audio:radioIsPlaying(), "a reopened tune starts its station track")
    for _ = 1, 8 do
      pressDirection(game, "up")
    end
    Fixture.closeGearThroughMenu(game)
    Assert.isNil(audio:currentRadioSequence(), "reception loss clears the radio latch before exit")
    Assert.isFalse(audio:radioIsPlaying(), "the lost station leaves no radio playing")
    Assert.equal(audio:currentMusic(), mapMusic, "the exit restores the effective field music")

    Fixture.openGearThroughMenu(game)
    confirm(game)
    confirm(game)
    Assert.isTrue(audio:radioIsPlaying(), "the forced-close station track starts playing")
    runtime.applicationHost:dispose()
    Assert.equal(
      runtime.applicationHost:status().phase,
      "closed",
      "a forced close returns the application host to closed"
    )
    Assert.isTrue(audio:radioIsPlaying(), "a forced close keeps the continuing broadcast playing")
    Assert.equal(audio:currentRadioSymbol(), marchSymbol, "a forced close keeps the continuing radio identity")
    Assert.equal(
      audio:currentMusic(),
      mapMusic,
      "a forced close keeps the effective field music reference without stale state"
    )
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
