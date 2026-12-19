-- Native effect failure containment at the production task boundary:
-- truncated streams, out-of-table words, and jumps into operand bytes
-- fail lowering with their own program and byte detail, while a
-- mid-run texture or voice failure reports its occurrence and
-- instruction detail, releases its partial acquisitions exactly once,
-- leaves the host scene live, and never completes as an invisible
-- animation. Setup below holds today through the real producer and
-- scene paths; the runtime gate drives the battle-private program
-- player together with the battle-private effect task factory once both
-- exist.
-- Native mechanism: the overlay-7 resource-opening teardown live-state
-- check and the animation word framing rules
-- (pret/pokeheartgold@9d8b7591f09b65804da2fb2dfd56f320633e0d36).
-- Headless: synthetic command streams use the real producer lowering and
-- the shared program shape; the failing doubles record only.

local Assert = require("tests.support.Assert")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local FieldBattlePresentation = require("game.hgss.src.field.FieldBattlePresentation")
local BattleAnimationCompiler = require("romdump.src.digest.battle.BattleAnimationCompiler")
local BattleAnimationSchema = require("libs.assets.src.battle.BattleAnimationSchema")
local BattlePresentationModel = require("game.hgss.src.battle.BattlePresentationModel")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local function u32(value)
  return string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  )
end

local function streamOf(list)
  local parts = {}
  for _, word in ipairs(list) do
    parts[#parts + 1] = u32(word)
  end
  return table.concat(parts)
end

local function lowered(key, list)
  local program = assert(BattleAnimationCompiler.compile({ key = key, stream = streamOf(list) }))
  Assert.isTrue(
    BattleAnimationSchema.assertProgram({
      entry = program.entry,
      instructions = program.instructions,
      subprograms = program.subprograms,
      taskKinds = program.taskKinds,
    }),
    "the lowered program validates against the shared program shape"
  )
  return program
end

local function sceneWithSolo()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
  })
  return scene
end

local function playbackPacket()
  local packet = BattlePresentationModel.packet({}, { events = {} }, {}, {
    launchId = "failure-containment-probe",
    packetId = 1,
  })
  Assert.equal(packet.launchId, "failure-containment-probe", "the playback input carries its launch identity")
  return packet
end

local function playerModule()
  local ok, Player = pcall(require, "libs.hgss.src.presentation.BattleAnimationPlayer")
  Assert.isTrue(ok, "the battle-private animation player resolves through the presentation boundary")
  Assert.equal(type(Player.new), "function", "the player exposes its construction entry point")
  return Player
end

local function effectFactoryModule()
  local ok, Factory = pcall(require, "libs.hgss.src.presentation.BattleEffectTasks")
  Assert.isTrue(ok, "the battle-private effect task factory resolves through the presentation boundary")
  Assert.equal(type(Factory.create), "function", "the factory exposes its task construction entry point")
  return Factory
end

function T.truncated_and_out_of_table_streams_fail_with_native_detail()
  local truncated = Assert.throws(function()
    BattleAnimationCompiler.compile({ key = "truncated-probe", stream = "abc" })
  end, "a partial word never lowers")
  Assert.isTrue(
    string.find(tostring(truncated), "truncated-probe", 1, true) ~= nil,
    "the truncation names the program under lowering"
  )
  local outOfTable = Assert.throws(function()
    BattleAnimationCompiler.compile({ key = "past-the-table", stream = streamOf({ 88 }) })
  end, "a word past the table end never lowers")
  Assert.isTrue(
    string.find(tostring(outOfTable), "unknown dispatch opcode", 1, true) ~= nil,
    "the rejection names the out-of-table word"
  )
  local overrun = Assert.throws(function()
    BattleAnimationCompiler.compile({ key = "skip-past-the-end", stream = streamOf({ 15, 5 }) })
  end, "a word-count skip past the program end never lowers")
  Assert.isTrue(
    string.find(tostring(overrun), "skip-past-the-end", 1, true) ~= nil,
    "the overrun names the program under lowering"
  )
end

function T.jumps_into_operand_bytes_never_lower()
  local err = Assert.throws(function()
    BattleAnimationCompiler.compile({ key = "into-operands", stream = streamOf({ 30, 1, 5, 6, 9 }) })
  end, "a branch target inside operand bytes never lowers")
  Assert.isTrue(
    string.find(tostring(err), "into-operands", 1, true) ~= nil,
    "the operand-byte jump names the program under lowering"
  )
end

function T.mid_run_resource_and_voice_failures_fail_loudly_and_stay_live()
  -- Particle tasks are the only family staging dependency leases now
  -- that visual, blend, and picture bodies run imageless, so the
  -- mid-run resource failure is proven through the particle staging
  -- path: the first acquisition attempt fails and rolls back exactly
  -- once instead of completing silently.
  local program = lowered("run-failing-effect", { 51, 0, 27, 50, 4 })
  Assert.equal(program.instructions[1].op, "create-battler-effect", "the failing run stages its work first")
  Assert.equal(program.instructions[2].op, "wait-for-battler-effects", "an effects wait follows the staged work")
  local Player = playerModule()
  local Factory = effectFactoryModule()
  Assert.isTrue(Factory ~= nil, "the production factory joins the failing run")
  local scene = sceneWithSolo()
  local journal = { acquired = {}, released = {}, played = {}, stopped = {} }
  local audio = { stuck = true }
  function audio.play(name)
    journal.played[#journal.played + 1] = name
  end
  function audio.stop(name)
    journal.stopped[#journal.stopped + 1] = name
  end
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name)
    return not audio.stuck
  end
  local resources = {}
  function resources.resolve(key)
    journal.acquired[#journal.acquired + 1] = key
    if key == "battle/particle/asleep" then
      local params = {}
      for index = 1, 42 do
        params[index] = 0
      end
      params[29], params[30], params[24], params[32] = 12, 12, 0, 1
      return {
        key = key,
        kind = "particle",
        payloadPath = "probe/particle-asleep",
        data = {
          emitters = {
            { features = { "alpha" }, params = params, textureKey = "battle/particle/texture/missing" },
          },
        },
      }
    end
    error({ code = "TEXTURE_MISSING", key = key }, 0)
  end
  function resources.release(lease)
    journal.released[#journal.released + 1] = lease
    return true
  end
  local player = assert(Player.new({
    scene = scene,
    audio = audio,
    resources = resources,
    tasks = Factory,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(playbackPacket(), program))
  local failure = nil
  for _ = 1, 30 do
    local ok, err = pcall(player.stepSourceTick, player, { tick = 1 })
    if not ok then
      failure = err
      break
    end
    if player:status(handle) == "failed" then
      failure = player:status(handle)
      break
    end
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.notNil(failure, "the mid-run failure surfaces instead of completing silently")
  Assert.isTrue(
    player:status(handle) ~= "complete",
    "the failed effect never counts as a completed invisible animation"
  )
  Assert.equal(#journal.released, #journal.acquired, "partial acquisitions release exactly once")
  local live = scene:observe({ { combatant = 1, activation = 1, visible = true } })
  Assert.isNil(live, "the host scene stays live after the failure")
  scene:stepSourceTick()
  Assert.equal(#scene:effectViews(), 0, "no failed effect record lingers in the live scene")
end

-- Live-screen failure containment for selected native effects: a
-- terminal worker/producer failure and a mid-closure image upload failure
-- each fail the screen with launch/effect/packet provenance, apply no
-- health early, expose no new decision, leave no orphaned scene record,
-- and stay failed across disposal and stale deliveries.
-- Native mechanism: the overlay-7 resource-opening teardown live-state
-- check stays terminal through the screen envelope, and partial
-- acquisitions release exactly once.
-- Headless: the real screen, timeline, holder, and scene over a failing
-- staged-effect double; no dump capability is needed.

---@param launchId string owning launch identity under test preparation
---@return table preparation services serving portraits plus the fixture services
local function failingScreenServices(staging)
  local portraits = {
    images = {},
  }
  function portraits.prepare(_demand)
    return true
  end
  function portraits.drawable(key)
    if portraits.images[key] == nil then
      portraits.images[key] = {
        handle = key,
        width = 80,
        height = 80,
        getWidth = function()
          return 80
        end,
        getHeight = function()
          return 80
        end,
        getDimensions = function()
          return 80, 80
        end,
        setFilter = function() end,
      }
    end
    return portraits.images[key]
  end
  function portraits.release(_key) end
  local services = {}
  function services.prepare(demand)
    return portraits.prepare(demand)
  end
  function services.drawable(key)
    local staged = staging.services.drawable(key)
    if staged ~= nil then
      return staged
    end
    return portraits.drawable(key)
  end
  function services.release(key)
    portraits.release(key)
    return staging.services.release(key)
  end
  function services.requestEffect(key)
    return staging.services.requestEffect(key)
  end
  function services.loadEffect(key)
    return staging.services.loadEffect(key)
  end
  function services.resolveEffectResource(effect, resourceKey)
    return staging.services.resolveEffectResource(effect, resourceKey)
  end
  function services.releaseEffectResource(lease)
    return staging.services.releaseEffectResource(lease)
  end
  services.effectSoundBanks = staging.services.effectSoundBanks
  services.requireEffectBank = staging.services.requireEffectBank
  services.releaseEffectBank = staging.services.releaseEffectBank
  return services
end

---@param hp integer foe health under test driving
---@return table detached foe record under test driving
local function failingFoeRecord(hp)
  return {
    combatant = 3,
    participant = 3,
    side = 2,
    controller = "wild",
    active = true,
    hp = hp,
    maxHp = 57,
    species = "EEVEE",
    form = 0,
    name = "FOE",
    level = 20,
    selector = "front",
  }
end

---@return table detached own lead record under test driving
local function failingOwnRecord()
  return {
    combatant = 1,
    participant = 1,
    side = 1,
    controller = "player",
    active = true,
    hp = 52,
    maxHp = 52,
    species = "EEVEE",
    form = 0,
    name = "LEAD",
    level = 20,
    selector = "back",
    moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
  }
end

---@param foeHp integer foe health after the view under test driving
---@return table detached dynamic view under test driving
local function failingView(foeHp)
  return { own = { failingOwnRecord() }, foes = { failingFoeRecord(foeHp) } }
end

---@param launchId string owning launch identity under test driving
---@param staging table staged-effect fixture under test driving
---@param audioOverride table? screen audio double under test driving, healthy by default
---@return table live screen behind the failing effect services plus its port
local function openFailingScreen(launchId, staging, audioOverride)
  local BattleScreenState = require("game.hgss.tests.support.BattleScreenFixture")
  local Model = require("game.hgss.src.battle.BattlePresentationModel")
  local ManifestFixture = require("tests.support.BattlePresentationManifestFixture")
  local ScreenTopology = require("libs.ui.src.ScreenTopology")
  local manifest = ManifestFixture.launchView({ "back:PKMN_TRAINER_ETHAN", "front:YOUNGSTER" }, { "ball:POKE_BALL" })
  manifest.scenes = { { key = "general/plain/day" } }
  local measurement = {
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
    ),
    pixelRatio = 1,
    signature = "failure-containment:dual",
  }
  local text = {}
  function text.measure(content)
    return { width = 8 * #tostring(content), height = 16 }
  end
  function text.drawText(_content, _x, _y) end
  local windows = { calls = {} }
  function windows.drawWindow(box, frameKey, background)
    windows.calls[#windows.calls + 1] = { box = box, frame = frameKey, background = background }
  end
  local audio = audioOverride or { plays = {} }
  if audioOverride == nil then
    function audio.play(name)
      audio.plays[#audio.plays + 1] = name
      return true
    end
    -- Healthy voices park one query, then complete (BattleVoiceDouble):
    -- only effect voices gate sound-task arming here.
    local completeVoice = require("tests.support.BattleVoiceDouble").healthyWait()
    function audio.isEffectWaitComplete(_, symbol)
      return completeVoice(symbol)
    end
    function audio.isCryFinished()
      return true
    end
    function audio.isFanfarePlaying(_symbol)
      return false
    end
  end
  local screen = BattleScreenState.new({
    splRandomState = { state = 0 },
    launchId = launchId,
    manifest = manifest,
    model = Model,
    submit = function(_reply)
      return true
    end,
    measureDisplay = function()
      return measurement
    end,
    assets = failingScreenServices(staging),
    text = text,
    windows = windows,
    audio = audio,
  })
  return screen
end

---@param screen table live screen under test driving
---@param launchId string owning launch identity under test driving
local function presentFailingStrike(screen, launchId)
  local port = screen:presentationPort()
  port.present({
    launchId = launchId,
    packetId = 1,
    events = {},
    before = failingView(57),
    after = failingView(57),
  })
  port.present({
    launchId = launchId,
    packetId = 2,
    events = {
      {
        sequence = 1,
        kind = "struck",
        cause = { key = "TACKLE" },
        audience = "public",
        actors = { { combatant = 1 } },
        targets = { { combatant = 3 } },
        move = { executed = "TACKLE" },
        actionId = 61,
        hitIndex = 1,
        effectKey = "TACKLE",
        payload = { target = 3, damage = 14, hitIndex = 1 },
        after = { hp = { [1] = 52, [3] = 43 } },
        -- The strike carries its producer execution moment so the
        -- selector admits the selected effect instead of omitting an
        -- unfactored hit; the staged failure then fails the screen.
        presentation = {
          context = {},
          execution = {
            selectedMove = "TACKLE",
            executedMove = "TACKLE",
            moment = "use",
            branch = "default",
            attacker = { combatant = 1, activation = 1 },
            defender = { combatant = 3, activation = 3 },
            targets = { { combatant = 3, activation = 3 } },
            damage = -14,
            power = 0,
            friendship = 0,
            hitOrdinal = 1,
            hitCount = 1,
            hitCycle = 1,
          },
        },
      },
    },
    before = failingView(57),
    after = failingView(43),
  })
  if not screen._disposed then
    for _, battler in ipairs(screen:view().battlers) do
      if battler.side == 2 then
        Assert.equal(battler.hp, 57, "accepting a strike never applies its checkpoint immediately")
      end
    end
  end
end

---@param view table displayed screen view under inspection
---@return integer displayed foe health
local function failingDisplayedFoeHp(view)
  for _, entry in ipairs(view.battlers or {}) do
    if entry.side == 2 then
      return entry.hp
    end
  end
  error("the displayed view names its foe", 0)
end

---@param screen table failing screen under timed inspection
---@param ticks integer accepted update count under inspection
local function updateFailingScreen(screen, ticks)
  for tick = 1, ticks do
    screen:updateFixed(1 / 30)
    local hp = failingDisplayedFoeHp(screen:view())
    if hp ~= 57 then
      error(
        "the failing screen changed checkpoint HP at tick " .. tick .. " while " .. tostring(screen:status().mode),
        0
      )
    end
  end
end

-- A terminal worker failure for the selected effect fails the live
-- screen with provenance instead of settling a generic hit: the failed
-- state names the launch and effect, applies no health early, exposes
-- no new decision, and stays failed across disposal and stale
-- deliveries.
function T.missing_native_effect_request_fails_the_live_screen_with_provenance()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local launchId = "launch-effect-worker-failure"
  local staging = EffectStagingFixture.new({ launchId = launchId })
  staging:failEffect("TACKLE", "worker exploded")
  local screen = openFailingScreen(launchId, staging)
  presentFailingStrike(screen, launchId)
  updateFailingScreen(screen, 600)
  local status = screen:status()
  Assert.equal(status.mode, "failed", "the missing native dependency fails the screen, never a silent hit")
  Assert.isTrue(
    tostring(status.error):find("TACKLE", 1, true) ~= nil,
    "the failure names its selected effect: " .. tostring(status.error)
  )
  Assert.isTrue(
    tostring(status.error):find(launchId, 1, true) ~= nil,
    "the failure names its launch: " .. tostring(status.error)
  )
  local displayedHp = failingDisplayedFoeHp(screen:view())
  Assert.equal(
    displayedHp,
    57,
    "the failed cue applies no health early ("
      .. displayedHp
      .. "; mode="
      .. status.mode
      .. "; error="
      .. tostring(status.error)
      .. "; timeline="
      .. table.concat(screen._timeline:diagnostics(), "; ")
      .. ")"
  )
  Assert.isNil(status.request, "the failed screen exposes no new decision")
  Assert.isFalse(status.ready, "the failed screen reports unready, never settled")
  Assert.equal(#screen:view().effectInstances, 0, "no failed effect record lingers in the live scene")
  screen:dispose()
  Assert.equal(screen:status().mode, "failed", "disposal keeps the diagnosed failure")
  local ok, failure = pcall(presentFailingStrike, screen, launchId)
  Assert.isTrue(ok, "a stale delivery after disposal raises nothing: " .. tostring(failure))
  Assert.equal(screen:status().mode, "failed", "a stale delivery never revives the failed screen")
end

-- A program staging a key its live effect closure never declared fails
-- the live screen at admission with instruction and resource provenance:
-- the schema closure check rejects undeclared references before anything
-- stages, so the screen adapter never needs to mint a synthetic journal
-- token for them. A particle creation names the undeclared semantic
-- resource so the failure below names it.
function T.undeclared_program_resources_fail_the_live_screen_with_provenance()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local launchId = "launch-undeclared-resource"
  local staging = EffectStagingFixture.new({ launchId = launchId })
  local program = lowered("undeclared-lease-probe", { 51, 1, 64, 50, 4 })
  Assert.equal(
    program.instructions[1].resource,
    "battle/particle/tackle",
    "the probe stages its semantic particle resource"
  )
  local record = EffectStagingFixture.effectRecord("TACKLE", {})
  record.program = {
    entry = program.entry,
    instructions = program.instructions,
    subprograms = program.subprograms,
    taskKinds = program.taskKinds,
  }
  staging:stageEffect("TACKLE", record, {})
  local screen = openFailingScreen(launchId, staging)
  presentFailingStrike(screen, launchId)
  for _ = 1, 600 do
    screen:updateFixed(1 / 30)
  end
  local status = screen:status()
  Assert.equal(status.mode, "failed", "the undeclared reference fails the screen, never a silent hit")
  Assert.isTrue(
    tostring(status.error):find("references an unstaged resource", 1, true) ~= nil,
    "the failure names the closure violation: " .. tostring(status.error)
  )
  Assert.isTrue(
    tostring(status.error):find("battle/particle/tackle", 1, true) ~= nil,
    "the failure names its undeclared resource: " .. tostring(status.error)
  )
  Assert.isTrue(
    tostring(status.error):find(launchId, 1, true) ~= nil,
    "the failure names its launch: " .. tostring(status.error)
  )
  screen:dispose()
  Assert.equal(screen:status().mode, "failed", "disposal keeps the diagnosed failure")
end

-- A terminal image upload inside the selected effect closure fails the
-- live screen without orphans: partial acquisitions release exactly
-- once, no failed picture lingers, and no health is applied early.
function T.failed_effect_image_upload_releases_partial_leases_without_orphans()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local Hashing = require("romdump.src.digest.Hashing")
  local launchId = "launch-effect-upload-failure"
  local staging = EffectStagingFixture.new({ launchId = launchId })
  local textureBytes = EffectStagingFixture.rgba(4, 4)
  staging:stageEffect(
    "TACKLE",
    EffectStagingFixture.effectRecord("TACKLE", {
      {
        key = "probe-spark",
        kind = "texture",
        payload = "effects/probe-spark.lua",
        contentIdentity = Hashing.sha1hex(textureBytes),
      },
    }),
    { ["effects/probe-spark.lua"] = { width = 4, height = 4, rgba8888 = textureBytes } }
  )
  staging:failUploadFor("probe-spark", "gpu exploded")
  local screen = openFailingScreen(launchId, staging)
  presentFailingStrike(screen, launchId)
  for _ = 1, 600 do
    screen:updateFixed(1 / 30)
  end
  local status = screen:status()
  Assert.equal(status.mode, "failed", "the upload failure fails the screen, never a silent hit")
  Assert.isTrue(
    tostring(status.error):find("probe-spark", 1, true) ~= nil,
    "the failure names its resource: " .. tostring(status.error)
  )
  local displayedHp = failingDisplayedFoeHp(screen:view())
  Assert.equal(displayedHp, 57, "the failed closure applies no health early (" .. displayedHp .. ")")
  Assert.isNil(status.request, "the failed screen exposes no new decision")
  Assert.equal(#screen:view().effectInstances, 0, "no failed effect record lingers in the live scene")
  screen:dispose()
  Assert.equal(screen:status().mode, "failed", "disposal keeps the diagnosed failure")
end

-- A program naming a task kind without a real factory body never
-- starts: the live screen fails with launch, effect, and kind
-- provenance instead of admitting an unrunnable occurrence.
function T.unknown_program_task_kind_fails_the_live_screen_with_provenance()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local launchId = "launch-effect-unknown-kind"
  local staging = EffectStagingFixture.new({ launchId = launchId })
  local record = EffectStagingFixture.effectRecord("TACKLE", {})
  local probe = lowered("TACKLE", { 34, 1, 2, 3, 29, 50, 4 })
  record.program = {
    entry = probe.entry,
    instructions = probe.instructions,
    subprograms = probe.subprograms,
    taskKinds = { "bogus-kind" },
  }
  staging:stageEffect("TACKLE", record, {})
  local screen = openFailingScreen(launchId, staging)
  presentFailingStrike(screen, launchId)
  for _ = 1, 600 do
    screen:updateFixed(1 / 30)
  end
  local status = screen:status()
  Assert.equal(status.mode, "failed", "the unrunnable program fails the screen, never a silent hit")
  Assert.isTrue(
    tostring(status.error):find("bogus-kind", 1, true) ~= nil,
    "the failure names its task kind: " .. tostring(status.error)
  )
  Assert.isTrue(
    tostring(status.error):find("TACKLE", 1, true) ~= nil,
    "the failure names its selected effect: " .. tostring(status.error)
  )
  Assert.isTrue(
    tostring(status.error):find(launchId, 1, true) ~= nil,
    "the failure names its launch: " .. tostring(status.error)
  )
  local displayedHp = failingDisplayedFoeHp(screen:view())
  Assert.equal(displayedHp, 57, "the rejected program applies no health early (" .. displayedHp .. ")")
  Assert.isNil(status.request, "the failed screen exposes no new decision")
  Assert.isFalse(status.ready, "the failed screen reports unready, never settled")
  Assert.equal(#screen:view().effectInstances, 0, "no rejected effect record lingers in the live scene")
  screen:dispose()
  Assert.equal(screen:status().mode, "failed", "disposal keeps the diagnosed failure")
end

-- A selected effect declaring resolved move power refuses admission
-- while the cue carries no usable value: a missing, fractional, or
-- out-of-range fact each fail the screen with launch, effect, and power
-- provenance before anything starts, while a matching resolved value
-- admits and runs to its checkpoint with no failure.
---@param screen table live screen under test driving
---@param launchId string owning launch identity under test driving
---@param move table<string, unknown> playback move fact under test driving
local function presentStrikeCarryingMove(screen, launchId, move)
  local port = screen:presentationPort()
  port.present({
    launchId = launchId,
    packetId = 1,
    events = {},
    before = failingView(57),
    after = failingView(57),
  })
  port.present({
    launchId = launchId,
    packetId = 2,
    events = {
      {
        sequence = 1,
        kind = "struck",
        cause = { key = "MAGNITUDE" },
        audience = "public",
        actors = { { combatant = 1 } },
        targets = { { combatant = 3 } },
        move = move,
        actionId = 61,
        hitIndex = 1,
        effectKey = "MAGNITUDE",
        payload = { target = 3, damage = 14, hitIndex = 1 },
        after = { hp = { [1] = 52, [3] = 43 } },
        -- The cue carries its producer execution moment with the
        -- playback move fact resolved into power: missing, fractional,
        -- and out-of-range values refuse admission, a matching value
        -- admits.
        presentation = {
          context = {},
          execution = {
            selectedMove = "MAGNITUDE",
            executedMove = "MAGNITUDE",
            moment = "use",
            branch = "default",
            attacker = { combatant = 1, activation = 1 },
            defender = { combatant = 3, activation = 3 },
            targets = { { combatant = 3, activation = 3 } },
            damage = -14,
            power = move.power,
            friendship = 0,
            hitOrdinal = 1,
            hitCount = 1,
            hitCycle = 1,
          },
        },
      },
    },
    before = failingView(57),
    after = failingView(43),
  })
end

---@return table staged-effect fixture demanding resolved move power
local function powerDemandingStaging(launchId)
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local staging = EffectStagingFixture.new({ launchId = launchId })
  local program = lowered("MAGNITUDE", { 29, 50, 4 })
  local record = EffectStagingFixture.effectRecord("MAGNITUDE", {})
  record.program = {
    entry = program.entry,
    instructions = program.instructions,
    subprograms = program.subprograms,
    taskKinds = program.taskKinds,
  }
  record.requiredContext = { movePower = { type = "battle-animation-move-power-u16" } }
  staging:stageEffect("MAGNITUDE", record, {})
  return staging
end

function T.missing_or_malformed_move_power_refuses_admission_before_playback()
  for _, move in ipairs({
    { selected = "MAGNITUDE", executed = "MAGNITUDE", phase = "direct" },
    { selected = "MAGNITUDE", executed = "MAGNITUDE", phase = "direct", power = 90.5 },
    { selected = "MAGNITUDE", executed = "MAGNITUDE", phase = "direct", power = 70000 },
  }) do
    local launchId = "launch-move-power-refused-" .. tostring(move.power)
    local screen = openFailingScreen(launchId, powerDemandingStaging(launchId))
    presentStrikeCarryingMove(screen, launchId, move)
    for _ = 1, 600 do
      screen:updateFixed(1 / 30)
    end
    local status = screen:status()
    Assert.equal(status.mode, "failed", "the missing value fails admission, never a silent hit")
    Assert.isTrue(
      tostring(status.error):find("MAGNITUDE", 1, true) ~= nil,
      "the failure names its selected effect: " .. tostring(status.error)
    )
    Assert.isTrue(
      tostring(status.error):find(launchId, 1, true) ~= nil,
      "the failure names its launch: " .. tostring(status.error)
    )
    Assert.isTrue(
      tostring(status.error):find("movePower", 1, true) ~= nil,
      "the failure names the missing context: " .. tostring(status.error)
    )
    local displayedHp = failingDisplayedFoeHp(screen:view())
    Assert.equal(displayedHp, 57, "the refused cue applies no health early (" .. displayedHp .. ")")
    Assert.isNil(status.request, "the failed screen exposes no new decision")
    Assert.equal(#screen:view().effectInstances, 0, "no refused effect record lingers in the live scene")
    screen:dispose()
    Assert.equal(screen:status().mode, "failed", "disposal keeps the diagnosed failure")
  end
end

function T.matching_resolved_move_power_admits_and_runs_to_its_checkpoint()
  local launchId = "launch-move-power-admitted"
  local screen = openFailingScreen(launchId, powerDemandingStaging(launchId))
  presentStrikeCarryingMove(screen, launchId, {
    selected = "MAGNITUDE",
    executed = "MAGNITUDE",
    phase = "direct",
    power = 90,
  })
  local settledHp = nil
  for _ = 1, 1200 do
    screen:updateFixed(1 / 30)
    if screen:status().mode == "failed" then
      break
    end
    if failingDisplayedFoeHp(screen:view()) == 43 and screen:status().ready then
      settledHp = 43
      break
    end
  end
  Assert.equal(screen:status().mode ~= "failed", true, "the matching value passes admission")
  Assert.equal(settledHp, 43, "the admitted effect runs to its checkpoint")
  screen:dispose()
end

-- A faulted occurrence keeps its provenance until the owner releases it:
-- the real cue player holds the failed cue without retiring it, the
-- failure names its launch, packet, program, and instruction, and only
-- the explicit owner release drops the record, after which the handle
-- answers nothing, late cancellation stays silent, and disposal performs
-- no recurrent task work. The live screen reports the same failure with
-- provenance, applies no health early, and keeps the diagnosis through
-- disposal with no live work left.
function T.faulted_occurrences_keep_provenance_until_the_owner_releases_them()
  local BattleTimeline = require("game.hgss.tests.support.BattleTimelineFixture")
  local BattleAnimationPlayer = require("libs.hgss.src.presentation.BattleAnimationPlayer")
  local audio = { played = {}, stopped = {} }
  function audio.play(name)
    audio.played[#audio.played + 1] = name
  end
  function audio.stop(name)
    audio.stopped[#audio.stopped + 1] = name
  end
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name)
    return true
  end
  local constructions = 0
  local tasks = {}
  function tasks.create(_kind, _args, _context, _services)
    constructions = constructions + 1
    return {}
  end
  local resources = {}
  function resources.resolve(key)
    return { key = key, lease = key }
  end
  function resources.release(_lease)
    return true
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = audio,
    resources = resources,
    tasks = tasks,
    services = { onNativeFrame = function() end },
  }))
  local retired = {}
  local admitted = nil
  local effects = {
    start = function(cue)
      admitted = player:start({
        launchId = cue.launchId,
        packetId = cue.packetId,
        event = cue.event,
        visualSeed = cue.visualSeed,
      }, {
        entry = "main",
        instructions = {
          {
            op = "schedule-battle-task",
            taskKind = "battle-background-blend-transition",
            taskInputRule = "raw-rule",
            values = { 1 },
          },
          { op = "interpreter-wait", values = { 5 } },
        },
        subprograms = {},
        taskKinds = {},
      })
      return admitted
    end,
    status = function(handle)
      return player:status(handle)
    end,
    cancel = function(handle, reason)
      player:cancel(handle, reason)
    end,
    retire = function(handle)
      retired[#retired + 1] = handle
      if type(player.retire) == "function" then
        return player:retire(handle)
      end
      return true
    end,
  }
  local timeline = BattleTimeline.new({ effects = effects })
  local view = failingView(57)
  timeline:reset(view)
  local packet = BattlePresentationModel.packet(view, {
    events = {
      {
        sequence = 1,
        kind = "struck",
        cause = { key = "TACKLE", kind = "move" },
        audience = "public",
        actors = { { combatant = 1 } },
        targets = { { combatant = 3 } },
        move = { selected = "TACKLE", executed = "TACKLE", phase = "direct" },
        actionId = 61,
        hitIndex = 1,
        effectKey = "TACKLE",
        payload = { target = 3, damage = 14, hitIndex = 1 },
        after = { hp = { [1] = 52, [3] = 43 } },
        visualSeed = 4,
        -- The faulted strike carries its producer execution moment
        -- so the selector admits the selected effect.
        presentation = {
          context = {},
          execution = {
            selectedMove = "TACKLE",
            executedMove = "TACKLE",
            moment = "use",
            branch = "default",
            attacker = { combatant = 1, activation = 1 },
            defender = { combatant = 3, activation = 3 },
            targets = { { combatant = 3, activation = 3 } },
            damage = -14,
            power = 0,
            friendship = 0,
            hitOrdinal = 1,
            hitCount = 1,
            hitCycle = 1,
          },
        },
      },
    },
  }, failingView(43), { launchId = "failure-containment-probe", packetId = 2 })
  Assert.isTrue(timeline:present(packet), "the faulted strike is accepted")
  for _ = 1, 6000 do
    timeline:update(1 / 30, function(_)
      return true
    end)
    player:stepSourceTick({ tick = 1 })
    if admitted ~= nil and player:status(admitted) == "failed" then
      break
    end
    if timeline:settled() then
      break
    end
  end
  local handle = admitted
  Assert.notNil(handle, "the faulted cue admits its handle")
  Assert.isTrue(player:status(handle) == "failed", "the faulted occurrence reports failed")
  local fault = player:failure(handle)
  Assert.notNil(fault, "the failure carries its provenance before any cleanup")
  Assert.equal(fault.launchId, "failure-containment-probe", "the fault names its launch")
  Assert.equal(fault.packetId, 2, "the fault names its packet")
  Assert.equal(fault.op, "schedule-battle-task", "the fault names its instruction")
  Assert.isFalse(timeline:settled(), "the failed cue never counts as a completed visual")
  for _ = 1, 120 do
    timeline:update(1 / 30, function(_)
      return true
    end)
    player:stepSourceTick({ tick = 1 })
  end
  Assert.isFalse(timeline:settled(), "the failed cue holds instead of settling silently")
  Assert.equal(#retired, 0, "the cue player never retires a failed occurrence")
  local function diagnosticsMentionFailure()
    for _, line in ipairs(timeline:diagnostics()) do
      if tostring(line):find("TACKLE", 1, true) ~= nil then
        return true
      end
    end
    return false
  end
  Assert.isTrue(diagnosticsMentionFailure(), "the held cue records its failure diagnosis")
  Assert.notNil(player:failure(handle), "provenance survives until the owner releases it")
  local released = nil
  if type(player.retire) == "function" then
    released = player:retire(handle)
  end
  Assert.isTrue(released == true, "the owner release drops the faulted record")
  Assert.isNil(player:status(handle), "the released handle answers nothing")
  Assert.isNil(player:failure(handle), "the released handle carries no lingering fault")
  Assert.equal(#player._occurrences, 0, "the released fault leaves no occurrence record")
  player:cancel(handle, "late")
  Assert.isNil(player:status(handle), "late cancellation stays silent")
  Assert.equal(constructions, 1, "the faulted run constructs exactly once")
  player:dispose()
  player:dispose()
  player:stepSourceTick({ tick = 1 })
  Assert.equal(constructions, 1, "disposal performs no recurrent construction work")
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local launchId = "launch-fault-probe-screen"
  local staging = EffectStagingFixture.new({ launchId = launchId })
  staging:failEffect("TACKLE", "worker exploded")
  local screen = openFailingScreen(launchId, staging)
  presentFailingStrike(screen, launchId)
  for _ = 1, 600 do
    screen:updateFixed(1 / 30)
  end
  local status = screen:status()
  Assert.equal(status.mode, "failed", "the missing dependency fails the screen, never a silent hit")
  Assert.isTrue(
    tostring(status.error):find("TACKLE", 1, true) ~= nil,
    "the failure names its selected effect: " .. tostring(status.error)
  )
  Assert.isTrue(
    tostring(status.error):find(launchId, 1, true) ~= nil,
    "the failure names its launch: " .. tostring(status.error)
  )
  local displayedHp = failingDisplayedFoeHp(screen:view())
  Assert.equal(displayedHp, 57, "the failed cue applies no health early (" .. displayedHp .. ")")
  local live = 0
  for _, occurrence in ipairs(screen._player._occurrences) do
    if occurrence.phase == "preparing" or occurrence.phase == "running" or occurrence.phase == "waiting" then
      live = live + 1
    end
  end
  Assert.equal(live, 0, "the failed screen holds no live occurrence work")
  screen:dispose()
  Assert.equal(screen:status().mode, "failed", "disposal keeps the diagnosed failure")
end

-- A still-staging effect parks instead of failing or settling: once the
-- worker closure validates, the same cue admits and runs its program
-- to the exact checkpoint with no new decision sealed.
function T.pending_effect_stages_and_runs_once_ready_without_new_demands()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local launchId = "launch-effect-pending-promotion"
  local staging = EffectStagingFixture.new({ launchId = launchId })
  local screen = openFailingScreen(launchId, staging)
  presentFailingStrike(screen, launchId)
  for _ = 1, 30 do
    screen:updateFixed(1 / 30)
  end
  Assert.isTrue(screen:status().mode ~= "failed", "pending staging never fails fast")
  Assert.equal(failingDisplayedFoeHp(screen:view()), 57, "the parked cue applies no health early")
  Assert.isFalse(screen:status().ready, "the parked cue reports unready, never settled")
  local program = lowered("TACKLE", { 29, 50, 4 })
  local record = EffectStagingFixture.effectRecord("TACKLE", {})
  record.program = {
    entry = program.entry,
    instructions = program.instructions,
    subprograms = program.subprograms,
    taskKinds = program.taskKinds,
  }
  staging:stageEffect("TACKLE", record, {})
  local settledHp = nil
  for _ = 1, 1200 do
    screen:updateFixed(1 / 30)
    if failingDisplayedFoeHp(screen:view()) == 43 and screen:status().ready then
      settledHp = 43
      break
    end
  end
  Assert.equal(settledHp, 43, "the staged effect runs to its checkpoint once ready")
  Assert.isTrue(#staging:playedRequests() >= 1, "the selected effect is demanded")
  for _, key in ipairs(staging:playedRequests()) do
    Assert.equal(key, "TACKLE", "promotion demands nothing beyond the selected effect")
  end
  local demanded = #staging.requests
  screen:dispose()
  Assert.equal(#staging.requests, demanded, "disposal starts no late effect work")
end

-- An unanswerable voice completion query fails the live screen with
-- provenance instead of parking behind a wait the audio sink can never
-- release: a sink that stages voices but answers no completion query is
-- a bug, never a silent hold.
function T.unanswerable_voice_query_fails_the_live_screen_with_provenance()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local launchId = "launch-effect-unanswerable-voice"
  local staging = EffectStagingFixture.new({ launchId = launchId })
  -- A sink without completion-query ports: legacy-shaped and
  -- deliberately incomplete, so the staged voice can never complete.
  local portless = { plays = {} }
  function portless.play(name)
    portless.plays[#portless.plays + 1] = name
    return true
  end
  local screen = openFailingScreen(launchId, staging, portless)
  -- The play stages a real source-timed voice; the wait then parks on
  -- it until the missing query port fails the occurrence.
  local program = lowered("TACKLE", { 5, 1918, 29, 50, 4 })
  local record = EffectStagingFixture.effectRecord("TACKLE", {})
  record.program = {
    entry = program.entry,
    instructions = program.instructions,
    subprograms = program.subprograms,
    taskKinds = program.taskKinds,
  }
  staging:stageEffect("TACKLE", record, {})
  presentFailingStrike(screen, launchId)
  for _ = 1, 600 do
    screen:updateFixed(1 / 30)
    if screen:status().mode == "failed" then
      break
    end
  end
  Assert.equal(
    screen:status().mode,
    "failed",
    "a voice the sink stages but never completes fails the screen, never parks silently"
  )
  Assert.isTrue(
    tostring(screen:status().error):find(launchId, 1, true) ~= nil,
    "the failure names its launch: " .. tostring(screen:status().error)
  )
  Assert.isTrue(
    tostring(screen:status().error):find("completion query", 1, true) ~= nil,
    "the failure names the unanswerable query: " .. tostring(screen:status().error)
  )
  screen:dispose()
end

-- Polling an occurrence the player no longer tracks fails the live
-- screen with provenance instead of parking behind a pending that can
-- never clear: an unknown or retired handle is a bug, never a stall.
function T.unknown_player_handle_fails_the_live_screen_with_provenance()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local launchId = "launch-effect-unknown-handle"
  local staging = EffectStagingFixture.new({ launchId = launchId })
  local screen = openFailingScreen(launchId, staging)
  local program = lowered("TACKLE", { 29, 50, 4 })
  local record = EffectStagingFixture.effectRecord("TACKLE", {})
  record.program = {
    entry = program.entry,
    instructions = program.instructions,
    subprograms = program.subprograms,
    taskKinds = program.taskKinds,
  }
  staging:stageEffect("TACKLE", record, {})
  presentFailingStrike(screen, launchId)
  local handle = nil
  for _ = 1, 600 do
    screen:updateFixed(1 / 30)
    if screen._liveEffectHandle ~= nil then
      handle = screen._liveEffectHandle
      break
    end
    if screen:status().mode == "failed" then
      break
    end
  end
  Assert.notNil(handle, "the effect admits its occurrence handle")
  Assert.isTrue(screen:status().mode ~= "failed", "admission itself never fails the screen")
  screen._player:cancel(handle, "probe-retire")
  Assert.isTrue(screen._player:retire(handle), "the cancelled occurrence retires from the player")
  for _ = 1, 30 do
    screen:updateFixed(1 / 30)
  end
  Assert.equal(
    screen:status().mode,
    "failed",
    "polling a handle the player no longer tracks fails the screen, never pends silently"
  )
  Assert.isTrue(
    tostring(screen:status().error):find("TACKLE", 1, true) ~= nil,
    "the failure names its effect: " .. tostring(screen:status().error)
  )
  screen:dispose()
end

function T.worker_ready_effect_demands_without_preloading_its_payload()
  local touched = {}
  local record = {
    key = "probe-effect",
    dependencies = { "probe-tex" },
    resources = {
      ["probe-tex"] = { kind = "data", payload = "effects/probe-tex.lua" },
    },
  }
  local cacheFs = { versionId = "effect-demand-probe" }
  function cacheFs:loadLua(path)
    touched[#touched + 1] = "lua:" .. path
    if path == BattlePresentationCache.effectPath("probe-effect") then
      return record
    end
    return nil
  end
  function cacheFs:read(path)
    touched[#touched + 1] = "read:" .. path
    return nil
  end
  function cacheFs:exists(path, _)
    touched[#touched + 1] = "exists:" .. path
    return false
  end
  local host = {
    requestBattleEffect = function()
      return true
    end,
  }
  local envelope = FieldBattlePresentation.new({
    splRandomState = { state = 0 },
    cacheFs = cacheFs,
    windows = {},
    text = {},
    measureDisplay = function()
      return {}
    end,
    graphics = {},
    derivedAssets = host,
  })
  local ready, failure = envelope._services.requestEffect("probe-effect")
  Assert.isTrue(ready, "a worker-ready effect is demandable without preloading its payload: " .. tostring(failure))
  for _, touch in ipairs(touched) do
    Assert.isNil(touch:find("probe-tex", 1, true), "effect entrance never probes the requested payload: " .. touch)
  end
  local loaded, loadFailure = envelope._services.loadEffect("probe-effect")
  Assert.isNil(loadFailure, "the staged effect record loads on execution")
  Assert.isTrue(loaded == record, "execution reads the staged effect record")
  local lease, leaseFailure = envelope._services.resolveEffectResource(loaded, "probe-tex")
  Assert.isNil(lease, "the missing payload never resolves into a lease")
  Assert.isTrue(
    type(leaseFailure) == "string"
      and leaseFailure:find("probe-tex", 1, true) ~= nil
      and leaseFailure:find("probe-effect", 1, true) ~= nil,
    "the on-use failure names its resource and effect: " .. tostring(leaseFailure)
  )
  envelope:dispose()
end

-- An admitted effect keeps its staged record and texture holds through
-- playback: admission loads the validated record once, the admitted texture
-- survives admission without an immediate probe release, an unexpected
-- called root stays pending instead of failing, and the admission hold
-- returns exactly once when the occurrence retires.
function T.admitted_effects_retain_staged_resources_through_playback()
  local EffectStagingFixture = require("tests.support.EffectStagingFixture")
  local Hashing = require("romdump.src.digest.Hashing")
  local launchId = "launch-effect-admission-retention"
  local staging = EffectStagingFixture.new({ launchId = launchId })
  local textureBytes = EffectStagingFixture.rgba(4, 4)
  local record = EffectStagingFixture.effectRecord("TACKLE", {
    {
      key = "probe-spark",
      kind = "texture",
      payload = "effects/probe-spark.lua",
      contentIdentity = Hashing.sha1hex(textureBytes),
    },
  })
  local program = lowered("TACKLE", { 29, 50, 4 })
  record.program = {
    entry = program.entry,
    instructions = program.instructions,
    subprograms = program.subprograms,
    taskKinds = program.taskKinds,
  }
  staging:stageEffect("TACKLE", record, {
    ["effects/probe-spark.lua"] = { width = 4, height = 4, rgba8888 = textureBytes },
  })
  local serviceLoads = 0
  local serviceLoad = staging.services.loadEffect
  staging.services.loadEffect = function(key)
    serviceLoads = serviceLoads + 1
    return serviceLoad(key)
  end
  local screen = openFailingScreen(launchId, staging)
  local pending, pendingFailure = screen._assets:demandEffect("SNARL")
  Assert.equal(pending, false, "an unexpected called root stays pending instead of failing")
  Assert.isNil(pendingFailure, "pending carries no terminal cause")
  presentFailingStrike(screen, launchId)
  local admitted = false
  for _ = 1, 600 do
    screen:updateFixed(1 / 30)
    if screen._liveEffectHandle ~= nil then
      admitted = true
      break
    end
    if screen:status().mode == "failed" then
      break
    end
  end
  Assert.isTrue(admitted, "the known direct root admits its occurrence")
  Assert.equal(serviceLoads, 1, "admission loads the validated record once, never reacquiring it")
  Assert.isNil(staging.drops["probe-spark"], "the admitted texture survives admission without a probe release")
  Assert.equal(staging.uploads, 1, "admission stages the texture exactly once")
  local reloaded, reloadFailure = screen._assets:loadEffect("TACKLE")
  Assert.isNil(reloadFailure, "the retained record answers while admitted")
  Assert.notNil(reloaded, "a second load hands back the validated record")
  Assert.equal(serviceLoads, 1, "a second load reuses the validated record instead of reacquiring it")
  local settled = false
  for _ = 1, 1200 do
    screen:updateFixed(1 / 30)
    if failingDisplayedFoeHp(screen:view()) == 43 then
      settled = true
      break
    end
    if screen:status().mode == "failed" then
      break
    end
  end
  Assert.isTrue(settled, "the admitted occurrence runs to its checkpoint")
  Assert.equal(serviceLoads, 1, "playback never reacquires the staged record")
  local retired = false
  for _ = 1, 1200 do
    if staging.refcounts["probe-spark"] == 0 then
      retired = true
      break
    end
    screen:updateFixed(1 / 30)
    if screen:status().mode == "failed" then
      break
    end
  end
  Assert.isTrue(retired, "retiring the occurrence returns its admission hold instead of keeping it for the launch")
  Assert.equal(staging.drops["probe-spark"], 1, "the occurrence's texture frees at its last return")
  screen:dispose()
  Assert.equal(staging.drops["probe-spark"], 1, "disposal returns nothing a second time")
  Assert.equal(staging.refcounts["probe-spark"], 0, "no admitted reference lingers after disposal")
end

return { tests = T }
