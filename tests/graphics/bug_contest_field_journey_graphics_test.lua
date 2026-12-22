-- The caught-candidate comparison inside the real battle envelope:
-- a presented contest catch retires the battle screen under cover,
-- opens the comparison child in the same launch before the field
-- returns, keeps envelope input ownership through the handoff, and
-- draws the child art on the presented panes. The envelope, runtime,
-- coordinator, and session are the production composition; only the
-- display measurement and text/window recorders are test doubles.

local Assert = require("tests.support.Assert")
local BugContest = require("libs.hgss.src.field.BugContest")
local FieldBattlePresentation = require("game.hgss.src.field.FieldBattlePresentation")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local GameVersion = require("romdump.src.source.GameVersion")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local RomImporter = require("romdump.src.source.RomImporter")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {}
local TICK = 1 / 30

local function readyVersionIds(context)
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  if #versions == 0 then
    context:skip("the presented contest journey needs a ready user-owned dump")
  end
  return versions
end

local function dualMeasurement(signature)
  return {
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" },
      signature
    ),
    pixelRatio = 1,
    signature = signature,
  }
end

local function recordingText()
  local text = { draws = {} }
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  function text.drawText(content, x, y)
    text.draws[#text.draws + 1] = { content = tostring(content), x = x, y = y }
  end
  return text
end

local function recordingWindows()
  local windows = { calls = {} }
  function windows.drawWindow(box, frameKey, background)
    windows.calls[#windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  function windows.drawApplicationFrame(box, frameKey)
    windows.calls[#windows.calls + 1] = { box = box, frame = frameKey }
  end
  return windows
end

local function readyLeafHost()
  local derived = {}
  local function ready(_, _)
    return true, nil
  end
  derived.requestBattleTrainerPicture = ready
  derived.requestBattleBall = ready
  derived.requestBattleEvolution = ready
  derived.requestAudioBank = ready
  derived.requestBugContestSwap = ready
  return { derivedAssets = derived }
end

local function bootRuntime(versionId)
  local Fixture = require("tests.support.FieldStatePresentationFixture")
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local runtime = FieldRuntime.new(
    FinalizedGameFixture.build(versionId, {
      location = {
        mapSymbol = "MAP_NEW_BARK_PLAYER_HOUSE_2F",
        fieldX = 6,
        fieldZ = 6,
        facing = "south",
      },
      textSpeed = "mid",
    }),
    {
      presentation = false,
      derivedAssets = Fixture.iconHost().derivedAssets,
      cacheFs = cacheFs,
      assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs),
    }
  )
  Assert.isTrue(runtime.monService:giveMon({ species = "CHIKORITA", level = 9 }), "the lead joins")
  Assert.isTrue(runtime.monService:giveMon({ species = "TOTODILE", level = 11 }), "the reserve joins")
  return runtime, cacheFs
end

local function cueAudio()
  local audio = {}
  function audio:play(_)
    return true
  end
  function audio:playPanned(_, _, _, _)
    return true
  end
  function audio:setEffectPan(_) end
  function audio:stop(_)
    return true
  end
  function audio:playFanfare(_)
    return true
  end
  -- The capture line's printer WAIT holds on the fanfare voice.
  function audio:isFanfarePlaying()
    return false
  end
  function audio:isCryFinished()
    return true
  end
  function audio:isEffectWaitComplete(_)
    return true
  end
  function audio:playCry(_, _, _, _, _, _)
    return true
  end
  return audio
end

local function bindEnvelope(runtime, versionId, cacheFs)
  local measureDisplay = function()
    return dualMeasurement("contest-envelope-" .. versionId)
  end
  -- The comparison child factory over the real staged cache and the
  -- runtime's shared image owner, exactly as the presented field
  -- composes it; only the battle text/window recorders above stay
  -- test doubles.
  local sharedPool = nil
  local function contestChildFactory(request)
    local BugContestSwapPresentationResources = require("game.hgss.src.bugcontest.BugContestSwapPresentationResources")
    local BugContestSwapScreenState = require("game.hgss.src.bugcontest.BugContestSwapScreenState")
    local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
    local FieldWindowRenderer = require("libs.hgss.src.ui.FieldWindowRenderer")
    local ImageAssetPool = require("libs.hgss.src.presentation.ImageAssetPool")
    local Personality = require("libs.mons.src.gen4.Personality")
    if sharedPool == nil then
      sharedPool = ImageAssetPool.new(cacheFs, { queue = runtime.assetPreparation, decoded = runtime.decoded })
    end
    local text0 = FieldTextRenderer.new({ cacheFs = cacheFs, imagePool = sharedPool, fontId = 0 })
    local text1 = FieldTextRenderer.new({ cacheFs = cacheFs, imagePool = sharedPool, fontId = 1 })
    local window = FieldWindowRenderer.new({
      cacheFs = cacheFs,
      manifest = runtime.uiManifest,
      imagePool = sharedPool,
    })
    local resources = BugContestSwapPresentationResources.new({
      cacheFs = cacheFs,
      graphics = love.graphics,
      imagePool = sharedPool,
      derivedAssets = readyLeafHost().derivedAssets,
      uiManifest = runtime.uiManifest,
      text0 = text0,
      text1 = text1,
      window = window,
    })
    local lease = resources:acquire(request)
    local monCatalog = assert(runtime.monCatalog, "the comparison factory borrows the mon catalog")
    local okChild, child = pcall(function()
      return BugContestSwapScreenState.new({
        request = request,
        lease = lease,
        monCatalog = monCatalog,
        deriveMon = function(mon)
          local derived = runtime.monService:derive(mon)
          local species = monCatalog:species(mon.species)
          return {
            species = mon.species,
            speciesName = species.name,
            name = species.name,
            form = mon.form,
            level = derived.level,
            maxHp = derived.maxHp,
            currentHp = mon.condition.currentHp,
            hp = mon.condition.currentHp,
            gender = Personality.gender(species.genderRatio, mon.personality),
            iconKey = monCatalog:iconSelection(mon),
          }
        end,
        measureDisplay = measureDisplay,
        text = text1,
        text0 = text0,
        text1 = text1,
        windows = window,
        window = window,
        options = { textFrame = 0, textSpeed = "mid" },
      })
    end)
    if not okChild then
      lease:release()
      error(child, 0)
    end
    return child
  end
  local envelope = FieldBattlePresentation.new({
    contestChildFactory = contestChildFactory,
    splRandomState = { state = 0 },
    cacheFs = cacheFs,
    windows = recordingWindows(),
    text = recordingText(),
    audio = cueAudio(),
    itemCatalog = runtime.itemCatalog,
    monCatalog = runtime.monCatalog,
    derivedAssets = readyLeafHost().derivedAssets,
    measureDisplay = measureDisplay,
  })
  local factory = envelope:factory()
  runtime:bindBattlePresentation(function(descriptor)
    return factory(descriptor)
  end)
  return envelope
end

local function opaquePixels(data)
  local count = 0
  for y = 0, data:getHeight() - 1 do
    for x = 0, data:getWidth() - 1 do
      local _, _, _, alpha = data:getPixel(x, y)
      if alpha > 0 then
        count = count + 1
      end
    end
  end
  return count
end

local function runVersion(versionId)
  local runtime, cacheFs = bootRuntime(versionId)
  local envelope = bindEnvelope(runtime, versionId, cacheFs)
  local mons = runtime.monService
  local contestData = runtime._encounterCatalog:bugContestData()
  local rawRng = runtime.scripts.worldState.rng
  local stream = {
    nextU16 = function()
      return rawRng:nextRaw() % 65536
    end,
  }
  local session = BugContest.new({
    mons = mons,
    encounterData = contestData,
    opponentData = contestData,
    stream = stream,
    weekday = 2,
    nationalDex = false,
  })
  session:begin(mons:partyRevision(), mons:boxRevision())
  runtime.bugContest = session

  local launchId = runtime:launchBattle({
    kind = "wild",
    details = {
      species = "CATERPIE",
      level = 3,
      captureContext = session:admitBattle(),
      contestHeldMon = session:heldMon(),
    },
  })

  local sawChoice = false
  for _ = 1, 30000 do
    local status = runtime:battleStatus(launchId)
    if status ~= nil and status.phase == "contest_choice" then
      sawChoice = true
      break
    end
    local battle = runtime.battleCoordinator:activeBattle()
    if battle ~= nil then
      local current = battle:status()
      if current.phase == "failed" then
        error("the presented contest battle failed: " .. tostring(current.error), 0)
      end
      if current.phase == "running" and current.request ~= nil then
        local actor = assert(current.request.actors[1], "every decision addresses its lead")
        local accepted, replyErr = battle:submit(SessionFixture.replyFor(current.request, {
          {
            actor = actor,
            kind = "item",
            payload = { item = "SPORT_BALL", target = { kind = "combatant", combatant = 2 } },
          },
        }))
        Assert.isTrue(accepted, "a sport ball throw is accepted: " .. tostring(replyErr))
      end
    elseif runtime:lastBattleResult() ~= nil then
      break
    end
    local screen = envelope:liveScreen()
    if screen ~= nil then
      local shown = screen:status()
      if shown.mode == "intro" or shown.mode == "narration" or shown.mode == "outcome" then
        envelope:input({ { type = "confirm" } })
      end
    end
    runtime:update(1 / 30)
    envelope:updateFixed(TICK)
  end
  Assert.isTrue(
    sawChoice,
    versionId .. " a contest catch opens the comparison child inside the battle envelope before the field returns"
  )

  local status = runtime:battleStatus(launchId)
  Assert.notNil(status.contestChoice, versionId .. " the choice phase exposes its stamped comparison request")
  Assert.isTrue(envelope:ownsInput(), versionId .. " the envelope keeps input ownership through the handoff")

  local text = recordingText()
  local windows = recordingWindows()
  local canvas = love.graphics.newCanvas(256, 384, { format = "rgba8", readable = true })
  local drawnPixels = 0
  for _ = 1, 900 do
    runtime:update(1 / 30)
    envelope:updateFixed(TICK)
    love.graphics.setCanvas(canvas)
    love.graphics.clear(0, 0, 0, 0)
    local drawn = envelope:drawBattle({ graphics = love.graphics, text = text, windows = windows })
    love.graphics.setCanvas()
    if drawn then
      drawnPixels = opaquePixels(canvas:newImageData())
    end
    if drawnPixels > 500 then
      break
    end
  end
  Assert.isTrue(drawnPixels > 500, versionId .. " the comparison child draws its source art inside the envelope")

  -- Complete the comparison through the envelope's own input lane:
  -- confirm hurries the caught message, acknowledges keep-new, and
  -- the launch restores, reveals, and publishes its receipt. The
  -- session then holds the caught mon with one ball spent.
  local completed = false
  for _ = 1, 30000 do
    local current = runtime:battleStatus(launchId)
    if current ~= nil and current.phase == "complete" then
      completed = true
      break
    end
    if runtime.errorText ~= nil then
      error(versionId .. " the contest journey faulted: " .. tostring(runtime.errorText), 0)
    end
    envelope:input({ { type = "confirm" } })
    runtime:update(1 / 30)
    envelope:updateFixed(TICK)
  end
  Assert.isTrue(completed, versionId .. " the completed comparison publishes the contest launch")
  local held = session:heldMon()
  Assert.notNil(held, versionId .. " the session holds the kept catch after the comparison")
  Assert.equal(assert(held).species, "CATERPIE", versionId .. " the kept catch is the battled mon")
  Assert.equal(session:sportBalls(), 19, versionId .. " exactly one sport ball was spent")
  Assert.isNil(runtime:captureGameSave(), versionId .. " custody still blocks saving after the kept catch")
  Assert.isNil(envelope._contestChild, versionId .. " the comparison child released with the launch")
end

function T.contest_catch_draws_the_comparison_child_inside_the_battle_envelope(context)
  for _, versionId in ipairs(readyVersionIds(context)) do
    runVersion(versionId)
  end
end

local suite = GraphicsSmoke.suite(T, {
  capabilities = { "graphics", "rom_dump" },
  tags = { "bug-contest" },
})
suite.metadata.derivedAssets = {
  "field-runtime",
  "map:63",
  "map-data:63",
  "map:64",
  "map-data:64",
  "trainers:global",
  "encounters:global",
  "battle-presentation:global",
  "battle-scene:building_1/building/day",
  "battle-scene:general/grass/day",
  "battle-scene:general/plain/day",
  "battle-trainer-picture:back-PKMN_TRAINER_ETHAN",
  "battle-ball:POKE_BALL",
  "battle-ball:SPORT_BALL",
  "battle-effect:TACKLE",
  "battle-effect:STRING_SHOT",
  "battle-effect:GROWL",
  "battle-effect:BATTLE_ANIMATION_STAT_DROP",
  "audio-bank:10",
  "audio-bank:152",
  "audio-bank:702",
  "audio-bank:720",
  "audio-bank:721",
  "audio-bank:727",
  "audio-bank:751",
  "mon-portrait-page:30",
  "mon-portrait-page:34",
  "mon-icon-page:0",
  "mon-icon-page:4",
  "mon-icon-page:7",
  "mon-icon-page:24",
  "bug-contest-swap:global",
}

return suite
