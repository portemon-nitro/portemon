-- Occurrence lifecycle and ownership: normal completion keeps native
-- terminal writes, published frames never alias mutable scene state, and
-- aborts restore only fields their occurrence still owns. Probes run real
-- tasks through the real player against a real scene; op spellings below
-- are the current producer vocabulary.

local Assert = require("tests.support.Assert")
local BattleAnimationPlayer = require("libs.hgss.src.presentation.BattleAnimationPlayer")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local function sceneWithPair()
  local scene = BattleScene.new()
  scene:observe({
    { combatant = 1, activation = 1, visible = true },
    { combatant = 3, activation = 3, visible = true },
  })
  return scene
end

local function topology()
  return {
    attacker = { combatant = 1, activation = 1, slot = "solo-player", sideType = 0 },
    targets = { { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 } },
  }
end

local function packet()
  return {
    launchId = "native-lifecycle-probe",
    packetId = 1,
    topology = topology(),
    events = {},
    before = {},
    after = {},
  }
end

local function programOf(instructions)
  return { entry = "main", instructions = instructions, subprograms = {}, taskKinds = {} }
end

local function motionProgram()
  return programOf({
    {
      op = "invoke-battle-animation-callback",
      taskKind = "pokemon-picture-selected-position-transition",
      callback = "pokemon-picture-selected-position-transition",
      taskContext = "pokemon-picture",
      parameters = { pictureTarget = "attacker", direction = "offscreen", durationTicks = 4 },
    },
  })
end

local function blendProgram()
  return programOf({
    {
      op = "invoke-battle-animation-callback",
      taskKind = "battle-background-blend-transition",
      callback = "battle-background-position-transition",
      taskContext = "battle-display",
      parameters = {
        offsetX = 10,
        offsetY = 20,
        ticksPerStep = 4,
        steps = 5,
        pictureSets = {},
        pictureAttributeOffset = false,
        managedSpriteOffset = false,
        backgroundPositionEnabled = true,
      },
    },
  })
end

local function startLive(program)
  local scene = sceneWithPair()
  local journal = { acquired = {}, released = {} }
  local audio = {}
  function audio.play(_name) end
  function audio.stop(_name)
    return true
  end
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name)
    return true
  end
  local resources = {}
  function resources.resolve(key)
    journal.acquired[#journal.acquired + 1] = key
    return { key = key, lease = key }
  end
  function resources.release(lease)
    journal.released[#journal.released + 1] = lease
    return true
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = scene,
    audio = audio,
    resources = resources,
    tasks = BattleEffectTasks,
    services = { onNativeFrame = function() end },
  }))
  local handle, reason = player:start(packet(), program)
  Assert.notNil(handle, "the motion program admits: " .. tostring(reason))
  return player, assert(handle), scene, journal
end

local function activation()
  return { combatant = 1, activation = 1 }
end

function T.completed_work_keeps_its_terminal_writes()
  local player, handle, scene = startLive(motionProgram())
  for _ = 1, 12 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the motion occurrence drains to completion")
  local final = scene:pictureState(activation())
  Assert.notNil(final, "normal completion preserves the terminal picture write")
  Assert.equal(final.pictureXOffset, -144, "the exited battler stays on its offscreen edge")
end

function T.published_frames_are_detached_from_scene_state()
  local scene = sceneWithPair()
  Assert.isTrue(
    type(scene.animationFrame) == "function",
    "the scene publishes detached source frames for its consumers"
  )
  local frame = scene:animationFrame()
  Assert.isTrue(type(frame) == "table", "the published frame is a detached record")
  if type(frame.main) == "table" then
    frame.main = nil
  end
  local reread = scene:animationFrame()
  Assert.notNil(reread, "mutating a published frame never affects scene state")
  Assert.isTrue(type(reread.main) == "table", "the scene still publishes its own state afterwards")
end

function T.aborted_work_restores_only_owned_fields()
  local player, handle, scene, journal = startLive(blendProgram())
  local mid = scene:scroll()
  for _ = 1, 8 do
    player:stepSourceTick({ tick = 1 })
    mid = scene:scroll()
    if mid.x ~= 0 or mid.y ~= 0 then
      break
    end
  end
  Assert.isTrue(mid.x ~= 0 or mid.y ~= 0, "the running task publishes its viewport write")
  player:cancel(handle, "withdrawn")
  Assert.equal(player:status(handle), "cancelled", "the running occurrence cancels")
  local restored = scene:scroll()
  Assert.equal(restored.x, 0, "the abort restores the owned horizontal sweep")
  Assert.equal(restored.y, 0, "the abort restores the owned vertical sweep")
  Assert.equal(#journal.released, #journal.acquired, "the abort releases every staged lease exactly once")
  player:cancel(handle, "repeated")
  Assert.equal(player:status(handle), "cancelled", "repeated cancellation stays silent")
end

local function panelProgram(scriptArgs)
  local instruction = {
    op = "invoke-battle-animation-callback",
    callback = "battle-sprite-panel-slide-up",
    taskKind = "battle-sprite-panel-slide",
    taskContext = "sprite-system",
    parameters = {
      firstPanelOffsetX = 0,
      firstPanelOffsetY = -3,
      secondPanelOffsetX = 12,
      secondPanelOffsetY = 4,
      durationTicks = 37,
    },
    resourceKeys = {},
    runtimeSelection = "object-window-stripe-selection",
  }
  for graphic = 0, 3 do
    instruction.resourceKeys["stripeGraphic" .. graphic .. "Char"] = "test/char" .. graphic
    instruction.resourceKeys["stripeGraphic" .. graphic .. "Palette"] = "test/palette" .. graphic
    instruction.resourceKeys["stripeGraphic" .. graphic .. "Screen"] = "test/screen" .. graphic
  end
  if scriptArgs ~= nil then
    instruction.args = scriptArgs
  end
  return programOf({ instruction })
end

local function startPanelled(scriptArgs)
  local spawned = {}
  local stubTasks = {
    create = function(kind, args, context, services)
      spawned[#spawned + 1] = { kind = kind, args = args }
      return {
        stepSourceTick = function() end,
        status = function()
          return "complete"
        end,
        cancel = function() end,
        dispose = function() end,
      }
    end,
  }
  local scene = sceneWithPair()
  local audio = {}
  function audio.play(_name) end
  function audio.stop(_name)
    return true
  end
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name)
    return true
  end
  local resources = {}
  function resources.resolve(key)
    return { key = key, lease = key }
  end
  function resources.release(_lease)
    return true
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = scene,
    audio = audio,
    resources = resources,
    tasks = stubTasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(packet(), panelProgram(scriptArgs)))
  for _ = 1, 4 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the panel occurrence drains to completion")
  Assert.equal(#spawned, 1, "the panel occurrence spawns exactly one task")
  return spawned[1]
end

function T.panel_script_words_reach_their_task()
  local drop = startPanelled({ 1, 0 })
  Assert.equal(drop.kind, "battle-sprite-panel-slide", "the drop spawns its panel task")
  Assert.equal(drop.args.graphic, 1, "the drop script selects the lowering stripes")
  Assert.equal(drop.args.target, 0, "the drop script silhouettes the attacker slot")
  local present = startPanelled({ 2, 1 })
  Assert.equal(present.args.graphic, 2, "the script graphic reaches the task")
  Assert.equal(present.args.target, 1, "the script target reaches the task")
  local bare = startPanelled(nil)
  Assert.equal(bare.args.graphic, 0, "a wordless script defaults to the first graphic")
  Assert.equal(bare.args.target, 0, "a wordless script defaults to the attacker slot")
end

return { tests = T }
