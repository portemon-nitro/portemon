-- Fixture-driven presentation for battle contexts the field story and
-- facility launchers cannot produce yet: safari, pal-park, bug-contest,
-- tutorial, frontier-facility, and link/recording launches. Each fixture
-- drives the real battle screen behind explicit detached packets using the
-- staged manifest, so the assertions below test the presentation route
-- itself, never a mocked visual subsystem. The screen build and the
-- arrival on the command view are setup: they pass before the
-- context-specific contract is checked. Contexts whose specialized
-- controls are missing fail on the final assertion only. The link context
-- has no production entry seam, so it has no test expectation yet. Synthetic
-- fixtures only: no dump capability is needed.

local Assert = require("tests.support.Assert")
local BattleScreenState = require("game.hgss.tests.support.BattleScreenFixture")
local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
local FakeGraphics = require("tests.support.FakeGraphics")
local ItemFixture = require("libs.items.tests.item_fixture")
local ManifestFixture = require("tests.support.BattlePresentationManifestFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local SourceTick = require("libs.hgss.src.field.SourceTick")

local T = {}
local TICK = 1 / 60
local DRIVE_BUDGET = 1200

local ORDINARY_IDS = { fight = true, bag = true, pokemon = true, run = true }

---@return table preparation double resolving every key synthetically
local function stubAssets()
  local assets = { images = {}, demands = {} }
  function assets.prepare(demand)
    assets.demands[#assets.demands + 1] = demand
    return true
  end
  function assets.drawable(key)
    if assets.images[key] == nil then
      assets.images[key] = { handle = key }
    end
    return assets.images[key]
  end
  function assets.release(_) end
  -- Composition frames drain through the recording boundary so drawn
  -- content stays observable without a GPU.
  function assets.renderPictures(_, drawGraphics, frame)
    CompositionFrameDrain.drain(drawGraphics, frame)
    return { handle = "picture-composite" }
  end
  return assets
end

---@return table recording text boundary
local function recordingText()
  local text = { draws = {} }
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  function text.drawText(content, x, y)
    text.draws[#text.draws + 1] = { content = content, x = x, y = y }
  end
  return text
end

---@return table recording window boundary
local function recordingWindows()
  local windows = { calls = {}, background = { 0, 0, 0, 1 } }
  function windows.drawWindow(box, frameKey, background)
    windows.calls[#windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  function windows.drawApplicationFrame(box, frameKey)
    windows.calls[#windows.calls + 1] = { box = box, frame = frameKey }
  end
  return windows
end

---@return table single-surface display facts
local function compactMeasurement()
  return {
    width = 256,
    height = 192,
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 256, height = 192 },
      touch = true,
      role = "world",
    }),
    pixelRatio = 1,
    signature = "special-context-fixture:compact",
  }
end

---@param launchId string owning launch identity
---@param options table<string, unknown>? extra screen collaborators (monIconProvider, ...)
---@return table live screen plus its presentation port and launch identity
local function openScreen(launchId, options)
  local extra = options or {}
  local assets = stubAssets()
  local audio = { plays = {} }
  function audio.play(name)
    audio.plays[#audio.plays + 1] = name
    return true
  end
  local submitted = {}
  local text = recordingText()
  local screen = BattleScreenState.new({
    splRandomState = { state = 0 },
    launchId = launchId,
    manifest = ManifestFixture.launchView(
      { "back:PKMN_TRAINER_ETHAN", "back:PKMN_TRAINER_LYRA", "front:YOUNGSTER" },
      { "ball:POKE_BALL" }
    ),
    model = {},
    submit = function(reply)
      submitted[#submitted + 1] = reply
      return true
    end,
    measureDisplay = compactMeasurement,
    itemCatalog = ItemFixture.makeCatalog(),
    assets = assets,
    text = text,
    windows = recordingWindows(),
    audio = audio,
    monIconProvider = extra.monIconProvider,
    monCatalog = extra.monCatalog,
  })
  -- Preparation resolves on fixed updates, so the port acknowledges
  -- entry only after the holder reaches ready: settle first.
  for _ = 1, 10 do
    screen:updateFixed(TICK)
  end
  return {
    screen = screen,
    port = screen:presentationPort(),
    launchId = launchId,
    submitted = submitted,
    assets = assets,
    text = text,
  }
end

---@param combatant integer stable battler identity
---@param side integer 1 for own, 2 for foe
---@param species string staged species key
---@param name string displayed name
---@param portrait string exact canonical portrait selector
---@return table detached battler record
local function battlerRecord(combatant, side, species, name, portrait)
  return {
    combatant = combatant,
    participant = combatant,
    side = side,
    controller = side == 1 and "player" or "wild",
    active = true,
    position = combatant,
    activation = combatant,
    hp = 20,
    maxHp = 20,
    species = species,
    form = 0,
    name = name,
    level = 9,
    selector = side == 1 and "back" or "front",
    portraitSelector = portrait,
    moves = {},
    experience = 100,
  }
end

---@param fixture table open screen fixture
---@param choices table[] detached command choices for the acting lead
---@param packetId integer? packet and request sequence, defaulting to the first
---@param viewExtras table<string, unknown>? extra detached view facts (counter, held display)
local function presentCommandPacket(fixture, choices, packetId, viewExtras)
  local sequence = packetId or 1
  local view = {
    own = { battlerRecord(1, 1, "EEVEE", "LEADA", "EEVEE/0/male/plain/back") },
    foes = { battlerRecord(3, 2, "RATTATA", "FOEX", "RATTATA/0/male/plain/front") },
    playerName = "ETHAN",
    playerTrainer = { classKey = "PKMN_TRAINER_ETHAN", name = "ETHAN" },
  }
  for key, value in pairs(viewExtras or {}) do
    view[key] = value
  end
  fixture.port.present({
    launchId = fixture.launchId,
    packetId = sequence,
    events = {},
    before = view,
    after = view,
    request = {
      requestId = 6 + sequence,
      epoch = 1,
      controller = "player",
      actors = { { combatant = 1, activation = 1, kind = "command" } },
      options = {
        kind = "command",
        actors = { { combatant = 1, activation = 1, kind = "command", choices = choices } },
      },
    },
  })
end

---@param fixture table open screen fixture under driving
---@param contextName string presentation context under driving, for diagnostics
---@return table command-mode status once the request is exposed
local function driveToCommand(fixture, contextName)
  for _ = 1, DRIVE_BUDGET do
    fixture.screen:updateFixed(TICK)
    local status = fixture.screen:status()
    if status.mode == "failed" then
      error(contextName .. " fixture failed during setup: " .. tostring(status.error), 0)
    end
    if status.mode == "command" and status.request ~= nil then
      return status
    end
  end
  error(contextName .. " fixture never exposed its command request during setup", 0)
end

---@param view table detached public screen view
---@return table<string, boolean> command identity set on the view
local function commandIds(view)
  local ids = {}
  for _, command in ipairs(view.commands or {}) do
    if type(command) == "table" and type(command.id) == "string" then
      ids[command.id] = true
    end
  end
  return ids
end

---@param ids table<string, boolean> command identity set under inspection
---@return boolean true when the surface is exactly the ordinary four-command set
local function isOrdinarySurface(ids)
  for id in pairs(ids) do
    if ORDINARY_IDS[id] ~= true then
      return false
    end
  end
  for id in pairs(ORDINARY_IDS) do
    if ids[id] ~= true then
      return false
    end
  end
  return true
end

---@param fixture table open screen fixture resting on its command view
---@return table<string, boolean> labels drawn by the compact command dock
local function compactCommandLabels(fixture)
  fixture.screen:draw({ graphics = FakeGraphics.new({}) })
  local labels = {}
  for _, drawn in ipairs(fixture.text.draws) do
    labels[drawn.content:gsub("^‣ ", "")] = true
  end
  return labels
end

---@return table[] ordinary detached command choices with run permitted
local function ordinaryChoices()
  return {
    {
      role = "move",
      id = "move:0",
      enabled = true,
      display = { name = "TACKLE", pp = 35, maxPp = 35, type = "NORMAL" },
      choice = { kind = "attack", actor = { combatant = 1, activation = 1 }, payload = {} },
    },
    {
      role = "run",
      enabled = true,
      choice = { kind = "run", actor = { combatant = 1, activation = 1 }, payload = {} },
    },
  }
end

-- The ordinary wild surface stays available through the fixture route:
-- the setup itself (build, enter, present, command) must keep working
-- while the specialized contexts below fail on their own contracts.
function T.ordinary_command_surface_stays_available_through_the_fixture_route()
  local fixture = openScreen("special-context-ordinary")
  Assert.isTrue(fixture.port.enter({ launchId = fixture.launchId, kind = "wild" }), "setup: the ordinary launch enters")
  presentCommandPacket(fixture, ordinaryChoices())
  local status = driveToCommand(fixture, "ordinary")
  Assert.equal(status.mode, "command", "setup: the ordinary fixture rests on the command view")
  local ids = commandIds(fixture.screen:view())
  Assert.isTrue(isOrdinarySurface(ids), "the ordinary wild launch keeps its four-command surface")
  fixture.screen:dispose()
end

-- The safari presentation must not show the ordinary
-- fight/bag/pokemon/run surface: its native controls use the
-- ball/bait/rock families with ball-count state and no run command.
function T.safari_presentation_uses_its_own_controls()
  local fixture = openScreen("special-context-safari")
  -- Entering safari selects the ball-counter HUD role, which reopens
  -- launch preparation until that art resolves: poll entry across
  -- fixed updates until the holder acknowledges, as the runtime does.
  local entered = false
  for _ = 1, 30 do
    entered = fixture.port.enter({ launchId = fixture.launchId, kind = "safari" })
    if entered then
      break
    end
    fixture.screen:updateFixed(TICK)
  end
  Assert.isTrue(entered, "setup: the safari launch enters")
  presentCommandPacket(fixture, ordinaryChoices())
  local status = driveToCommand(fixture, "safari")
  Assert.equal(status.mode, "command", "setup: the safari fixture rests on the command view")
  Assert.isTrue(status.request ~= nil, "setup: the safari fixture exposes its decision request")
  local ids = commandIds(fixture.screen:view())
  Assert.isFalse(isOrdinarySurface(ids), "the safari surface never shows the ordinary four-command set")
  local labels = compactCommandLabels(fixture)
  Assert.isTrue(labels.BALL == true, "the compact safari draws its staged ball label")
  Assert.isTrue(labels.BAIT == true, "the compact safari draws its staged bait label")
  Assert.isTrue(labels.MUD == true, "the compact safari draws its staged mud label")
  Assert.isTrue(labels.RUN == true, "the compact safari draws its staged run label")
  Assert.isNil(labels.FIGHT, "the compact safari does not draw the replaced Fight label")
  Assert.isNil(labels.BAG, "the compact safari does not draw the replaced Bag label")
  Assert.isNil(labels.POKEMON, "the compact safari does not draw the replaced Pokemon label")
  fixture.screen:dispose()
end

-- The pal-park presentation must not show the ordinary
-- fight/bag/pokemon/run surface: its native controls use the park-ball
-- family with no run command.
function T.pal_park_presentation_uses_its_own_controls()
  local fixture = openScreen("special-context-pal-park")
  Assert.isTrue(
    fixture.port.enter({ launchId = fixture.launchId, kind = "pal-park" }),
    "setup: the pal-park launch enters"
  )
  presentCommandPacket(fixture, ordinaryChoices())
  local status = driveToCommand(fixture, "pal-park")
  Assert.equal(status.mode, "command", "setup: the pal-park fixture rests on the command view")
  Assert.isTrue(status.request ~= nil, "setup: the pal-park fixture exposes its decision request")
  local ids = commandIds(fixture.screen:view())
  Assert.isFalse(isOrdinarySurface(ids), "the pal-park surface never shows the ordinary four-command set")
  fixture.screen:dispose()
end

-- The bug-contest presentation tracks its remaining sport balls and the
-- held display on the command view instead of the ordinary surface:
-- Fight, the sport-ball command in the bag slot, Pokemon, and Run, with
-- the frozen held facts and the event-time counter updating per packet.
function T.bug_contest_presentation_tracks_balls_and_the_caught_display()
  local fixture = openScreen("special-context-bug-contest")
  local held = { species = "TOTODILE", form = 0, gender = "female", level = 7, iconKey = "TOTODILE/f0" }
  Assert.isTrue(
    fixture.port.enter({ launchId = fixture.launchId, kind = "bug-contest", contestHeld = held }),
    "setup: the bug-contest launch enters"
  )
  presentCommandPacket(fixture, ordinaryChoices(), 1, { sportBalls = 9 })
  local status = driveToCommand(fixture, "bug-contest")
  Assert.equal(status.mode, "command", "setup: the bug-contest fixture rests on the command view")
  Assert.isTrue(status.request ~= nil, "setup: the bug-contest fixture exposes its decision request")
  local view = fixture.screen:view()
  local ids = commandIds(view)
  Assert.isFalse(isOrdinarySurface(ids), "the bug-contest surface never shows the ordinary four-command set")
  Assert.isTrue(ids.fight == true, "the contest surface keeps Fight")
  Assert.isTrue(ids["bug-contest-ball"] == true, "the contest surface offers the sport-ball command")
  Assert.isNil(ids.bag, "the contest surface never offers the ordinary Bag")
  Assert.isTrue(ids.pokemon == true, "the contest surface keeps Pokemon")
  Assert.isTrue(ids.run == true, "the contest surface keeps Run")
  local labels = compactCommandLabels(fixture)
  Assert.isTrue(labels.BALL == true, "the compact contest draws its staged ball label")
  Assert.isNil(labels.BAG, "the compact contest does not draw the replaced Bag label")
  Assert.equal(view.sportBalls, 9, "the command view presents the packet ball counter")
  Assert.deepEqual(view.contestHeld, held, "the command view presents the frozen held facts")

  presentCommandPacket(fixture, ordinaryChoices(), 2, { sportBalls = 8 })
  for _ = 1, DRIVE_BUDGET do
    fixture.screen:updateFixed(TICK)
    if fixture.screen:view().sportBalls == 8 then
      break
    end
  end
  Assert.equal(fixture.screen:view().sportBalls, 8, "the next packet counter replaces the presented one")
  Assert.deepEqual(fixture.screen:view().contestHeld, held, "the held facts persist across packets")
  fixture.screen:dispose()
end

-- The tutorial presentation restricts its command family: the scripted
-- opening never offers the full ordinary decision set.
function T.tutorial_presentation_restricts_its_command_family()
  local fixture = openScreen("special-context-tutorial")
  Assert.isTrue(
    fixture.port.enter({ launchId = fixture.launchId, kind = "tutorial" }),
    "setup: the tutorial launch enters"
  )
  presentCommandPacket(fixture, ordinaryChoices())
  local status = driveToCommand(fixture, "tutorial")
  Assert.equal(status.mode, "command", "setup: the tutorial fixture rests on the command view")
  Assert.isTrue(status.request ~= nil, "setup: the tutorial fixture exposes its decision request")
  local ids = commandIds(fixture.screen:view())
  Assert.isFalse(isOrdinarySurface(ids), "the tutorial surface never shows the ordinary four-command set")
  fixture.screen:dispose()
end

-- The command icon's page is demanded from the first published own
-- roster, not the first command request: the acting lead's icon stages
-- while the opening plays instead of reopening the asset demand on the
-- frame the menu appears. Scripted lessons field no party slot, so the
-- demand falls back to the first active own battler.
function T.command_icon_demand_starts_with_the_first_own_roster()
  local fixture = openScreen("special-context-icon-demand", { monIconProvider = {} })
  Assert.isTrue(
    fixture.port.enter({ launchId = fixture.launchId, kind = "scripted", tutorial = true }),
    "setup: the marked scripted launch enters"
  )
  local view = {
    own = { battlerRecord(1, 1, "EEVEE", "LEADA", "EEVEE/0/male/plain/back") },
    foes = { battlerRecord(3, 2, "RATTATA", "FOEX", "RATTATA/0/male/plain/front") },
  }
  fixture.port.present({ launchId = fixture.launchId, packetId = 1, events = {}, before = view, after = view })
  for _ = 1, 5 do
    fixture.screen:updateFixed(TICK)
  end
  Assert.equal(fixture.screen:status().mode ~= "command", true, "setup: the opening has not reached the menu")
  local demand = fixture.assets.demands[#fixture.assets.demands]
  Assert.notNil(demand, "the opening asserts its resource demand")
  local demanded = {}
  for _, iconKey in ipairs(demand.iconKeys or {}) do
    demanded[iconKey] = true
  end
  Assert.isTrue(
    demanded["EEVEE/f0"] == true,
    "the acting lead's icon page is demanded before the command menu opens"
  )
  fixture.screen:dispose()
end

-- The scripted lesson reaches the same tutorial surface behind its
-- marker: a scripted launch carrying the tutorial flag offers only
-- fight and bag, never a new launch kind.
function T.scripted_tutorial_marker_reaches_the_lesson_surface()
  local fixture = openScreen("special-context-scripted-tutorial")
  Assert.isTrue(
    fixture.port.enter({ launchId = fixture.launchId, kind = "scripted", tutorial = true }),
    "setup: the marked scripted launch enters"
  )
  presentCommandPacket(fixture, ordinaryChoices())
  local status = driveToCommand(fixture, "scripted-tutorial")
  Assert.equal(status.mode, "command", "setup: the marked fixture rests on the command view")
  local ids = commandIds(fixture.screen:view())
  Assert.isTrue(ids.fight == true, "the lesson offers its scripted fight")
  Assert.isTrue(ids.bag == true, "the lesson offers its scripted bag")
  Assert.isTrue(ids.pokemon == nil, "the lesson never offers party selection")
  Assert.isTrue(ids.run == nil, "the lesson never offers flight")
  local labels = compactCommandLabels(fixture)
  Assert.isTrue(labels.FIGHT == true, "the compact lesson draws its offered Fight control")
  Assert.isTrue(labels.BAG == true, "the compact lesson draws its offered Bag control")
  Assert.isNil(labels.POKEMON, "the compact lesson draws no unavailable Pokemon control")
  Assert.isNil(labels.RUN, "the compact lesson draws no unavailable Run control")
  fixture.screen:dispose()
end

-- The lesson finger plays the scripted commands for the player's friend
-- (battle_input.c BattleInput_CatchingTutorialMain): it touches FIGHT and
-- then the first move on the first turn, and BAG on the next after the
-- lesson prompt (battle_controller_opponent.c msg_0197_01226 plus the
-- author's gender, the player's opposite). Each touch lands 76 ticks after
-- the finger arms, and the BAG finger arms 61 ticks after the menu opens.
-- The lesson never reads the player's menu input.
function T.scripted_tutorial_finger_plays_the_lesson_commands()
  local fixture = openScreen("special-context-tutorial-finger")
  Assert.isTrue(
    fixture.port.enter({ launchId = fixture.launchId, kind = "scripted", tutorial = true }),
    "setup: the marked scripted launch enters"
  )
  presentCommandPacket(fixture, ordinaryChoices())
  driveToCommand(fixture, "tutorial-finger")
  local screen = fixture.screen
  -- The friend fights the lesson (BattleSetup_New_Tutorial): the player
  -- side takes the opposite trainer and the gender-selected author name.
  Assert.deepEqual(
    screen:view().playerTrainer,
    { classKey = "PKMN_TRAINER_LYRA", name = "LYRA" },
    "the lesson author stands on the player side"
  )
  local opened = 0
  while not screen:view().menuInputEnabled do
    screen:updateFixed(SourceTick.DT)
    opened = opened + 1
    Assert.isTrue(opened < 30, "setup: the command menu opens")
  end
  Assert.deepEqual(
    screen:view().tutorialFinger,
    { id = "fight", x = 128, y = 59, dy = 0 },
    "the finger arms over FIGHT"
  )
  local graphics = FakeGraphics.new({})
  screen:draw({ graphics = graphics })
  local drawnFinger = false
  for _, drawn in ipairs(graphics.draws) do
    if type(drawn.image) == "table" and drawn.image.handle == "battle:finger" then
      drawnFinger = true
    end
  end
  Assert.isTrue(drawnFinger, "the compact command dock draws the lesson finger")
  local function holdFor(ticks, mode, what)
    for _ = 1, ticks do
      screen:input({ { type = "navigate", direction = "down" }, { type = "cancel" }, { type = "confirm" } })
      Assert.equal(screen:status().mode, mode, what)
      screen:updateFixed(SourceTick.DT)
    end
  end
  holdFor(75, "command", "the finger owns FIGHT until its touch")
  local pressed = 0
  while screen:status().mode == "command" do
    screen:updateFixed(SourceTick.DT)
    pressed = pressed + 1
    Assert.isTrue(pressed < 10, "the finger touches FIGHT")
  end
  Assert.equal(screen:status().mode, "moves", "the touch opens the move menu")
  while not screen:view().menuInputEnabled do
    screen:updateFixed(SourceTick.DT)
  end
  Assert.deepEqual(
    screen:view().tutorialFinger,
    { id = "move:0", x = 64, y = 21, dy = 0 },
    "the finger arms over the first move"
  )
  holdFor(75, "moves", "the finger owns the move menu until its touch")
  pressed = 0
  while #fixture.submitted == 0 do
    screen:updateFixed(SourceTick.DT)
    pressed = pressed + 1
    Assert.isTrue(pressed < 10, "the finger touches the first move")
  end
  Assert.equal(fixture.submitted[1].choices[1].kind, "attack", "the first turn seals the lesson attack")

  presentCommandPacket(fixture, ordinaryChoices(), 2)
  local prompted = nil
  for _ = 1, DRIVE_BUDGET do
    screen:updateFixed(SourceTick.DT)
    if screen:status().mode == "command" and screen:view().menuInputEnabled then
      break
    end
    local message = screen:view().message
    if type(message) == "string" and message:find("Poké Ball", 1, true) then
      prompted = message
    end
  end
  Assert.equal(prompted, "OK! Its HP is down!\nIt’s ready for a Poké Ball!", "the lesson prompt names its author")
  Assert.isNil(screen:view().tutorialFinger, "the BAG finger waits before arming")
  holdFor(61, "command", "the BAG finger waits out its lead")
  Assert.deepEqual(screen:view().tutorialFinger, { id = "bag", x = 40, y = 145, dy = 0 }, "the finger arms over BAG")
  holdFor(75, "command", "the finger owns BAG until its touch")
  pressed = 0
  while screen:status().mode == "command" do
    screen:updateFixed(SourceTick.DT)
    pressed = pressed + 1
    Assert.isTrue(pressed < 10, "the finger touches BAG")
  end
  Assert.equal(screen:status().mode, "child", "the touch opens the lesson bag")
  Assert.equal(screen:view().childView.kind, "bag", "the lesson bag opens")
  screen:dispose()
end

-- A frontier-facility presentation keeps its facility restrictions on
-- the command view instead of silently running ordinary rules.
function T.frontier_facility_presentation_keeps_facility_restrictions()
  local fixture = openScreen("special-context-frontier")
  Assert.isTrue(
    fixture.port.enter({ launchId = fixture.launchId, kind = "frontier" }),
    "setup: the frontier launch enters"
  )
  presentCommandPacket(fixture, ordinaryChoices())
  local status = driveToCommand(fixture, "frontier")
  Assert.equal(status.mode, "command", "setup: the frontier fixture rests on the command view")
  Assert.isTrue(status.request ~= nil, "setup: the frontier fixture exposes its decision request")
  local ids = commandIds(fixture.screen:view())
  Assert.isFalse(isOrdinarySurface(ids), "the frontier surface never shows the ordinary four-command set")
  fixture.screen:dispose()
end

-- Restricted facilities refuse bag items with the retail message
-- (battle_input.c BATTLE_INPUT_BAG prints msg_0197_00593 via
-- EmitPrintSelectionMessage) instead of an invented banner. Frontier and
-- link share the gate; one journey per kind proves the command stays
-- open for another selection.
function T.restricted_bags_refuse_with_their_retail_message()
  for _, case in ipairs({
    { fixture = "special-context-frontier-bag", kind = "frontier", label = "frontier" },
    { fixture = "special-context-link-bag", kind = "link", label = "link" },
  }) do
    local fixture = openScreen(case.fixture)
    Assert.isTrue(
      fixture.port.enter({ launchId = fixture.launchId, kind = case.kind }),
      "setup: the " .. case.label .. " launch enters"
    )
    presentCommandPacket(fixture, ordinaryChoices())
    driveToCommand(fixture, case.label .. "-bag")
    fixture.screen:input({ { type = "navigate", direction = "left" } })
    for _ = 1, 10 do
      fixture.screen:updateFixed(TICK)
    end
    -- The compact 2x2 grid draws Bag right of Fight, so the setup
    -- walk steps right after the reveal edge.
    fixture.screen:input({ { type = "navigate", direction = "right" } })
    for _ = 1, 10 do
      fixture.screen:updateFixed(TICK)
    end
    Assert.equal(fixture.screen:view().selection, "bag", "setup: the " .. case.label .. " cursor rests on Bag")
    fixture.screen:input({ { type = "confirm" } })
    for _ = 1, 10 do
      fixture.screen:updateFixed(TICK)
    end
    local statusAfter = fixture.screen:status()
    local view = fixture.screen:view()
    Assert.equal(statusAfter.mode, "command", "the refused Bag keeps the command open (" .. case.label .. ")")
    Assert.equal(
      view.message,
      "Items can’t be used here.",
      "the " .. case.label .. " Bag refuses with its asset-derived retail message"
    )
    fixture.screen:dispose()
  end
end

-- battle_controller_player.c SSI_STATE_11: a non-link trainer battle
-- prints msg_0197_00793 for Run and returns to command selection.
function T.trainer_run_refuses_with_the_no_running_message()
  local fixture = openScreen("special-context-trainer-run")
  Assert.isTrue(fixture.port.enter({ launchId = fixture.launchId, kind = "trainer" }), "setup: the trainer launch enters")
  local choices = ordinaryChoices()
  choices[2].enabled = false
  choices[2].reason = "refused"
  presentCommandPacket(fixture, choices)
  driveToCommand(fixture, "trainer-run")
  for _, direction in ipairs({ "left", "right", "down" }) do
    fixture.screen:input({ { type = "navigate", direction = direction } })
    for _ = 1, 10 do
      fixture.screen:updateFixed(TICK)
    end
  end
  Assert.equal(fixture.screen:view().selection, "run", "setup: the cursor rests on Run")
  fixture.screen:input({ { type = "confirm" } })
  for _ = 1, 10 do
    fixture.screen:updateFixed(TICK)
  end
  Assert.equal(fixture.screen:status().mode, "command", "the refused Run keeps the command open")
  Assert.equal(fixture.screen:view().message, "No! There’s no running\nfrom a Trainer battle!")
  fixture.screen:dispose()
end

-- battle_util.c::CantEscape refuses a trapped wild runner at selection: a
-- trapping ability names its wild holder (msg_0197_00040) and a volatile
-- trap prints msg_0197_00794, each keeping the command open.
function T.trapped_wild_run_refuses_with_the_source_escape_message()
  local catalog = {
    ability = function(_, key)
      Assert.equal(key, "SHADOW_TAG", "the refusal names the trapping ability")
      return { name = "Shadow Tag" }
    end,
  }
  for _, case in ipairs({
    {
      option = { reason = "ability_trap", trapper = 3, ability = "SHADOW_TAG" },
      message = "The wild FOEX prevents\nescape with Shadow Tag!",
    },
    { option = { reason = "trapped" }, message = "Can’t escape!" },
  }) do
    local fixture = openScreen("special-context-trapped-run", { monCatalog = catalog })
    Assert.isTrue(fixture.port.enter({ launchId = fixture.launchId, kind = "wild" }), "setup: the wild launch enters")
    local choices = ordinaryChoices()
    choices[2].enabled = false
    for key, value in pairs(case.option) do
      choices[2][key] = value
    end
    presentCommandPacket(fixture, choices)
    driveToCommand(fixture, "trapped-run")
    for _, direction in ipairs({ "left", "right", "down" }) do
      fixture.screen:input({ { type = "navigate", direction = direction } })
      for _ = 1, 10 do
        fixture.screen:updateFixed(TICK)
      end
    end
    Assert.equal(fixture.screen:view().selection, "run", "setup: the cursor rests on Run")
    fixture.screen:input({ { type = "confirm" } })
    for _ = 1, 10 do
      fixture.screen:updateFixed(TICK)
    end
    Assert.equal(fixture.screen:status().mode, "command", "the refused Run keeps the command open")
    Assert.equal(fixture.screen:view().message, case.message)
    Assert.equal(#fixture.submitted, 0, "the refusal spends no turn")
    fixture.screen:dispose()
  end
end

-- Drives the scripted lesson through its scripted fight until the
-- auto-played bag opens behind the tutorial finger.
---@param fixture table open screen fixture under driving
---@return table live lesson screen with its bag open
local function driveToLessonBag(fixture)
  local screen = fixture.screen
  local function holdFor(ticks, mode, what)
    for _ = 1, ticks do
      screen:input({ { type = "navigate", direction = "down" }, { type = "cancel" }, { type = "confirm" } })
      Assert.equal(screen:status().mode, mode, what)
      screen:updateFixed(SourceTick.DT)
    end
  end
  local opened = 0
  while not screen:view().menuInputEnabled do
    screen:updateFixed(SourceTick.DT)
    opened = opened + 1
    Assert.isTrue(opened < 30, "setup: the command menu opens")
  end
  holdFor(75, "command", "the finger owns FIGHT until its touch")
  local pressed = 0
  while screen:status().mode == "command" do
    screen:updateFixed(SourceTick.DT)
    pressed = pressed + 1
    Assert.isTrue(pressed < 10, "the finger touches FIGHT")
  end
  Assert.equal(screen:status().mode, "moves", "the touch opens the move menu")
  while not screen:view().menuInputEnabled do
    screen:updateFixed(SourceTick.DT)
  end
  holdFor(75, "moves", "the finger owns the move menu until its touch")
  pressed = 0
  while #fixture.submitted == 0 do
    screen:updateFixed(SourceTick.DT)
    pressed = pressed + 1
    Assert.isTrue(pressed < 10, "the finger touches the first move")
  end
  presentCommandPacket(fixture, ordinaryChoices(), 2)
  for _ = 1, DRIVE_BUDGET do
    screen:updateFixed(SourceTick.DT)
    if screen:status().mode == "command" and screen:view().menuInputEnabled then
      break
    end
  end
  holdFor(61, "command", "the BAG finger waits out its lead")
  holdFor(75, "command", "the finger owns BAG until its touch")
  pressed = 0
  while screen:status().mode == "command" do
    screen:updateFixed(SourceTick.DT)
    pressed = pressed + 1
    Assert.isTrue(pressed < 10, "the finger touches BAG")
  end
  Assert.equal(screen:status().mode, "child", "the touch opens the lesson bag")
  Assert.equal(screen:view().childView.kind, "bag", "the lesson bag opens")
  return screen
end

-- The lesson finger paints over its button labels in the tutorial bag:
-- the hand is a retail OBJ sprite above the BG text planes, so painting
-- it before the row labels leaves the text covering the indicator it
-- is supposed to point at. The shared paint log proves the hand draws
-- after every row label.
function T.tutorial_bag_finger_paints_over_its_row_labels()
  local fixture = openScreen("special-context-tutorial-finger-order")
  Assert.isTrue(
    fixture.port.enter({ launchId = fixture.launchId, kind = "scripted", tutorial = true }),
    "setup: the marked scripted launch enters"
  )
  presentCommandPacket(fixture, ordinaryChoices())
  driveToCommand(fixture, "tutorial-finger-order")
  local screen = driveToLessonBag(fixture)
  local order = {}
  local graphics = FakeGraphics.new({})
  local realDraw = graphics.draw
  graphics.draw = function(image, ...)
    if type(image) == "table" and image.handle == "battle:finger" then
      order[#order + 1] = "finger"
    end
    return realDraw(image, ...)
  end
  local realTextDraw = fixture.text.drawText
  fixture.text.drawText = function(content, x, y)
    order[#order + 1] = "text"
    return realTextDraw(content, x, y)
  end
  local ok, err = pcall(function()
    screen:draw({ graphics = graphics })
  end)
  fixture.text.drawText = realTextDraw
  Assert.isTrue(ok, "the lesson bag paints: " .. tostring(err))
  local fingerAt, texts = nil, 0
  for index, entry in ipairs(order) do
    if entry == "finger" then
      fingerAt = index
    else
      texts = texts + 1
      Assert.isTrue(fingerAt == nil, "no row label paints after the hand")
    end
  end
  Assert.notNil(fingerAt, "the lesson bag paints its hand indicator")
  Assert.isTrue(texts >= 1, "the lesson bag paints its row labels")
  screen:dispose()
end

-- The detail bag paints the same lesson finger over its row labels:
-- the fabricated pocket menu proves the hand draws after every label
-- on the native sprite path too.
function T.detail_bag_finger_paints_over_its_row_labels()
  local BattleRenderer = require("game.hgss.src.battle.BattleRenderer")
  local order = {}
  local graphics = FakeGraphics.new({})
  local realDraw = graphics.draw
  graphics.draw = function(image, ...)
    if type(image) == "table" and image.handle == "battle:finger" then
      order[#order + 1] = "finger"
    end
    return realDraw(image, ...)
  end
  local function colors()
    local list = {}
    for _ = 1, 256 do
      list[#list + 1] = { r = 0, g = 0, b = 0 }
    end
    return list
  end
  local text = {
    measure = function(content)
      return { width = 8 * #tostring(content), height = 16 }
    end,
    drawText = function(content, _, _)
      order[#order + 1] = "text"
    end,
  }
  local images = {}
  local assets = {
    drawable = function(_, key)
      if images[key] == nil then
        images[key] = {
          handle = key,
          getDimensions = function()
            return 80, 80
          end,
        }
      end
      return images[key]
    end,
  }
  local windows = {
    drawWindow = function(_, _, _) end,
  }
  local view = {
    mode = "child",
    childView = {
      kind = "bag",
      bagPage = "pocket_menu",
      native = { open = true, tutorial = true, fingerTicks = 0, bagPage = "pocket_menu" },
      rows = {
        { id = "bagpocket:2", label = "Balls" },
      },
    },
    textPalettes = {
      bag = { colors = colors() },
      hud = { colors = colors() },
      menu = { colors = colors() },
      narration = { colors = colors() },
    },
    bagCursorTick = 0,
  }
  BattleRenderer.drawPane(
    { graphics = graphics, text = text, windows = windows, assets = assets },
    view,
    "interaction",
    {},
    {}
  )
  local fingerAt, texts = nil, 0
  for index, entry in ipairs(order) do
    if entry == "finger" then
      fingerAt = index
    else
      texts = texts + 1
      Assert.isTrue(fingerAt == nil, "no row label paints after the hand")
    end
  end
  Assert.notNil(fingerAt, "the detail bag paints its hand indicator")
  Assert.isTrue(texts >= 1, "the detail bag paints its row labels")
end

return { tests = T }
