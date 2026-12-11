-- Capture nickname production-path regression: answering Yes must open a
-- naming lane that production pointer mapping and the published view
-- actually expose. Direct semantic events bypass the session mapper, so
-- this rig drives the real rig to the naming stage then probes the
-- production-mapped pointer and the published child view instead of the
-- controller alone.

local Assert = require("tests.support.Assert")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local ItemFixture = require("libs.items.tests.item_fixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local BattlePresentationModel = require("game.hgss.src.battle.BattlePresentationModel")
local BattlePresentationManifestFixture = require("tests.support.BattlePresentationManifestFixture")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local NamingScreenLayout = require("libs.hgss.src.ui.NamingScreenLayout")

local RUNTIME_MODULE = "game.hgss.src.battle.BattleRuntime"
local STATE_MODULE = "game.hgss.src.battle.BattleScreenState"
local SCENARIO_FACTORY_MODULE = "libs.hgss.src.battle.HgssBattleScenarioFactory"

local T = {}

local function dualMeasurement()
  return {
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
    ),
    pixelRatio = 1,
    signature = "capture-naming-input:dual",
  }
end

local function screenManifest()
  local manifest = BattlePresentationManifestFixture.launchView(
    { "back:PKMN_TRAINER_ETHAN" },
    { "ball:POKE_BALL", "ball:MASTER_BALL" }
  )
  manifest.scenes = { { key = "general/plain/day", background = "general", terrain = "plain", time = "day" } }
  return manifest
end

local function makePartyOwner(speciesList, catalog)
  local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
  local Lcrng = require("libs.mons.src.gen4.Lcrng")
  local MonsSave = require("libs.mons.src.MonsSave")
  local Party = require("libs.mons.src.Party")
  catalog = catalog or CatalogFixture.makeCatalog()
  local owner = HgssMonService.new({
    catalog = catalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(0x22222222):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
    mapSection = 7,
    date = CatalogFixture.metDate(),
  })
  local boxNames = {}
  for box = 0, owner:boxCount() - 1 do
    boxNames[#boxNames + 1] = { box = box, name = "BOX " .. tostring(box + 1) }
  end
  local metadata = owner:preparePcChanges({
    partyRevision = owner:partyRevision(),
    boxRevision = owner:boxRevision(),
  }, { metadata = boxNames })
  metadata.publish()
  local factory = CatalogFixture.makeFactory(0xCA900001, catalog)
  for _, key in ipairs(speciesList) do
    local record = factory:createNormal(CatalogFixture.normalRequest({ species = key, level = 9 }))
    record.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
    assert(owner:addMon(record))
  end
  return owner
end

local function makeFoe(species, level, seed, catalog)
  catalog = catalog or CatalogFixture.makeCatalog()
  local factory = CatalogFixture.makeFactory(seed, catalog)
  local record = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = level }))
  record.moves = { { move = "TACKLE", pp = 35, ppUps = 0 } }
  return record
end

local function openRig()
  local BattleRuntime = require(RUNTIME_MODULE)
  local BattleScreenState = require(STATE_MODULE)
  local ScenarioFactory = require(SCENARIO_FACTORY_MODULE)
  local holder = {}
  local rig = {
    measurement = dualMeasurement(),
    text = { draws = {} },
    windows = { calls = {} },
    audio = { plays = {} },
    assets = { prepared = {}, released = {}, images = {} },
  }
  function rig.text.measure(content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  function rig.text.drawText(content, x, y)
    rig.text.draws[#rig.text.draws + 1] = { content = tostring(content), x = x, y = y }
  end
  function rig.windows.drawWindow(box, frameKey, background)
    rig.windows.calls[#rig.windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  function rig.windows.drawApplicationFrame(box, frameIndex)
    rig.windows.calls[#rig.windows.calls + 1] = { applicationBox = box, frame = frameIndex }
  end
  function rig.audio.play(first, second)
    rig.audio.plays[#rig.audio.plays + 1] = second ~= nil and second or first
    return true
  end
  function rig.audio.setEffectPan(_, _pan)
    return true
  end
  function rig.audio.playPanned(_, symbol)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    return true
  end
  function rig.audio.playFanfare(_, symbol)
    rig.audio.plays[#rig.audio.plays + 1] = symbol
    return true
  end
  function rig.assets.prepare(_)
    rig.assets.prepared[#rig.assets.prepared + 1] = true
    return true
  end
  local function fakeImage(key)
    return {
      handle = key,
      width = 80,
      height = 80,
      getWidth = function(self)
        return 80
      end,
      getHeight = function(self)
        return 80
      end,
      getDimensions = function(self)
        return 80, 80
      end,
      setFilter = function() end,
    }
  end
  function rig.assets.drawable(key)
    if rig.assets.images[key] == nil then
      rig.assets.images[key] = fakeImage(key)
    end
    return rig.assets.images[key]
  end
  function rig.assets.release(key)
    rig.assets.released[key] = (rig.assets.released[key] or 0) + 1
  end
  local catalog = CatalogFixture.makeCatalog()
  local party = makePartyOwner({ "CHIKORITA", "TOTODILE", "EEVEE", "CHIKORITA", "TOTODILE" }, catalog)
  local bag = HgssBagService.new({ catalog = ItemFixture.makeCatalog() })
  assert(bag:add("MASTER_BALL", 1))
  local launchId = "launch-naming-input"
  local foe = makeFoe("EEVEE", 3, 0x5EED0002, catalog)
  local scenario = ScenarioFactory.fromEncounter({ attemptId = launchId .. "-attempt", mon = foe }, {
    party = party,
    bag = bag,
    player = { trainerId = 99, trainerName = "MINT", language = "french", trainerClassKey = "PKMN_TRAINER_ETHAN" },
  })
  local screen = BattleScreenState.new({
    splRandomState = { state = 0 },
    launchId = launchId,
    manifest = screenManifest(),
    model = BattlePresentationModel,
    submit = function(reply)
      return holder.battle:submit(reply)
    end,
    measureDisplay = function()
      return rig.measurement
    end,
    itemCatalog = ItemFixture.makeCatalog(),
    monCatalog = catalog,
    assets = rig.assets,
    text = rig.text,
    windows = rig.windows,
    audio = rig.audio,
  })
  rig.screen = screen
  local battle = BattleRuntime.new({
    request = {
      id = launchId,
      kind = "wild",
      payload = {
        attemptId = launchId .. "-attempt",
        species = "EEVEE",
        form = 0,
        level = 3,
        personality = 1,
        ability = "RUN_AWAY",
      },
    },
    scenario = scenario,
    party = party,
    bag = bag,
    presentation = screen:presentationPort(),
    seed = 0x12345678,
  })
  holder.battle = battle
  rig.battle = battle
  rig.party = party
  function rig.pump(ticks)
    for _ = 1, ticks or 1 do
      rig.battle:update()
      rig.screen:updateFixed(1 / 30)
    end
  end
  return rig
end

local function ackNarration(rig)
  local mode = rig.screen:status().mode
  if
    mode == "intro"
    or mode == "narration"
    or rig.screen._timeline:messageActive()
    or rig.screen._timeline:levelUpStats() ~= nil
  then
    rig.screen:input({ { type = "confirm" } })
  end
end

local function driveToQuestion(rig)
  local SessionFixture = require("libs.battle.tests.session_fixture")
  local req = nil
  for _ = 1, 600 do
    rig.pump(1)
    ackNarration(rig)
    local st = rig.battle:status()
    if st.phase == "running" and st.request ~= nil then
      req = st.request
      break
    end
  end
  Assert.notNil(req, "the capture battle asks its opening decision")
  local options = rig.battle:decisionOptions(req.requestId)
  local frag = nil
  for _, actor in ipairs(options.actors) do
    for _, choice in ipairs(actor.choices or {}) do
      if
        choice.enabled == true
        and type(choice.choice) == "table"
        and type(choice.choice.payload) == "table"
        and choice.choice.payload.item == "MASTER_BALL"
      then
        frag = choice.choice
      end
    end
  end
  Assert.notNil(frag, "the opening decision offers the stocked ball")
  local thrown, throwErr = rig.battle:submit(SessionFixture.replyFor(req, { frag }))
  Assert.isTrue(thrown, "the thrown ball is accepted: " .. tostring(throwErr))
  for _ = 1, 1200 do
    rig.pump(1)
    ackNarration(rig)
    local st = rig.battle:status()
    if st.outcomeReceipt ~= nil and st.outcomeReceipt.committed == true then
      break
    end
  end
  for _ = 1, 1200 do
    rig.pump(1)
    ackNarration(rig)
    local completion = rig.screen:status().completion
    if type(completion) == "table" and completion.stage == "question" and rig.screen:_captureHandoffSettled() then
      local childView = rig.screen:_completionChildView(nil)
      if type(childView) == "table" and type(childView.rows) == "table" and #childView.rows > 0 then
        break
      end
    end
  end
  return rig
end

local function driveToNamingStage(rig)
  driveToQuestion(rig)
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  local fading = rig.screen:status().completion
  Assert.notNil(fading, "answering yes keeps the completion open")
  Assert.equal(
    fading.stage,
    "naming-fade",
    "answering yes parks behind the black fade instead of opening naming at once"
  )
  for _ = 1, 120 do
    rig.pump(1)
    local naming = rig.screen:status().completion
    if naming ~= nil and naming.stage == "naming" then
      return rig
    end
  end
  error("naming never opened after its fade")
end

-- Retail fades the battlefield to black after the nickname Yes answer
-- before the naming screen opens (battle_command.c WAIT_FOR_YESNO Yes
-- -> palette/pokepic fade -> PREPARE_NAMING_SCREEN): opening the child
-- at once skips that beat and reads as an abrupt cut.
function T.yes_fades_to_black_before_opening_naming()
  local rig = openRig()
  driveToQuestion(rig)
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  local fading = rig.screen:status().completion
  Assert.notNil(fading, "answering yes keeps the completion open")
  Assert.equal(
    fading.stage,
    "naming-fade",
    "answering yes parks behind the black fade instead of opening naming at once"
  )
  local openedAt = nil
  for tick = 1, 120 do
    rig.pump(1)
    local completion = rig.screen:status().completion
    if completion ~= nil and completion.stage == "naming" then
      openedAt = tick
      break
    end
  end
  Assert.notNil(openedAt, "the fade opens naming once it reaches black")
  Assert.isTrue(openedAt > 1, "the transition spans more than a single tick")
  Assert.equal(rig.screen._cardFade, 16, "naming opens over the fully black fade")
  rig.battle:dispose()
  rig.screen:dispose()
end

function T.yes_opens_naming_lane_with_production_pointer_mapping()
  local rig = driveToNamingStage(openRig())
  local view = rig.screen:_publishedView()
  Assert.equal(view.mode, "outcome", "the naming lane stays on the outcome specimen scene")
  local childView = assert(view.childView, "the naming lane publishes its child view")
  Assert.equal(childView.kind, "naming", "the naming lane publishes a naming child")
  local native =
    assert(childView.native, "the naming lane publishes its native naming snapshot for paint and hit-testing")
  Assert.notNil(native.grid, "the native naming snapshot carries its keyboard grid")
  -- Production pointer mapping: a tap on a glyph cell must reach the
  -- naming controller as a cell edge, never as a dialogue ack that would
  -- leave the invisible lane softlocked.
  local layout = NamingScreenLayout.compute({ x = 0, y = 0, width = 256, height = 192 })
  local cell = layout.cells[2][1]
  local target = { x = cell.x + cell.width / 2, y = 192 + cell.y + cell.height / 2 }
  local mapped = rig.screen._session:mapInput(
    { { type = "pointer_down", pointerId = "naming-tap", x = target.x, y = target.y } },
    view
  )
  Assert.isTrue(#mapped > 0, "the glyph tap maps through the production session")
  Assert.equal(mapped[1].type, "name_cell", "the glyph tap reaches the naming controller as a cell edge")
  rig.battle:dispose()
  rig.screen:dispose()
end

-- A slow first icon load must hold the nickname question instead of
-- failing the battle: the provider reports pending (false, no failure)
-- until the worker stages the page, and the retry opens naming once it
-- does. This is the production crash behind "capture naming chrome
-- failed for launch wild#2: unready".
function T.pending_naming_chrome_holds_the_question_instead_of_failing()
  local rig = openRig()
  local calls = 0
  rig.screen._namingProvider = {
    prepare = function(_subject)
      calls = calls + 1
      if calls <= 3 then
        return false, nil
      end
      return true, nil
    end,
  }
  driveToQuestion(rig)
  Assert.isTrue(calls >= 1, "opening the completion pre-warms the naming chrome")
  rig.screen:input({ { type = "confirm" } })
  rig.pump(1)
  local held = rig.screen:status()
  Assert.isTrue(held.mode ~= "failed", "pending chrome never fails the battle")
  Assert.notNil(held.completion, "pending chrome keeps the completion open")
  Assert.equal(
    held.completion.stage,
    "naming-fade",
    "pending chrome fades out instead of holding the nickname question"
  )
  -- A second confirm while fading is swallowed, never a second open.
  rig.screen:input({ { type = "confirm" } })
  for _ = 1, 120 do
    rig.pump(1)
  end
  local opened = rig.screen:status()
  Assert.isTrue(opened.mode ~= "failed", "the retry never fails the battle")
  Assert.notNil(opened.completion, "the retry keeps the completion open")
  Assert.equal(opened.completion.stage, "naming", "the retry opens naming once chrome is ready")
  rig.battle:dispose()
  rig.screen:dispose()
end

function T.pointer_taps_type_and_submit_through_the_production_session()
  local rig = driveToNamingStage(openRig())
  local layout = NamingScreenLayout.compute({ x = 0, y = 0, width = 256, height = 192 })
  local tapSeq = 0
  local function tapCanonical(cx, cy)
    tapSeq = tapSeq + 1
    local id = "tap-" .. tostring(tapSeq)
    rig.screen:input({ { type = "pointer_down", pointerId = id, x = cx, y = 192 + cy } })
    rig.screen:input({ { type = "pointer_up", pointerId = id, x = cx, y = 192 + cy } })
    rig.pump(1)
  end
  -- Tap the (2,1) glyph cell through the real host path: the staged
  -- text must gain the cell glyph instead of acking dialogue.
  local cell = layout.cells[2][1]
  tapCanonical(cell.x + cell.width / 2, cell.y + cell.height / 2)
  local staged = rig.screen:status().completion
  Assert.notNil(staged, "the glyph tap keeps the naming lane open")
  Assert.isTrue(
    type(staged.text) == "string" and staged.text ~= "",
    "the production glyph tap types through the naming lane"
  )
  -- Tap OK through the same host path: the sealed nickname resolves
  -- the completion and returns the battle to the field.
  local okControl = layout.controls.ok
  tapCanonical(okControl.x + okControl.width / 2, okControl.y + okControl.height / 2)
  for _ = 1, 600 do
    rig.pump(1)
    ackNarration(rig)
    if rig.battle:status().phase == "complete" then
      break
    end
  end
  Assert.equal(rig.battle:status().phase, "complete", "the pointer-submitted nickname returns to the field")
  Assert.isNil(rig.screen:status().completion, "the submitted nickname consumes its completion")
  Assert.equal(rig.party:partyMon(5).nickname, staged.text, "the tapped nickname reaches the committed party")
  rig.battle:dispose()
  rig.screen:dispose()
end

return { tests = T }
