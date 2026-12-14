-- One continuous battle visual random stream per screen: draws follow
-- the shared linear-congruential recurrence, separate roots of one
-- screen never restart it, and separate screens never share it. Probes
-- read the occurrence random function the real player hands to spawned
-- tasks. Draw expectations are exact integer vectors, not a mirror
-- of the production recurrence.

local Assert = require("tests.support.Assert")
local BattleAnimationPlayer = require("libs.hgss.src.presentation.BattleAnimationPlayer")

local T = {}

-- Exact draw vector for seed 0x12345678 under
-- state = state * 1103515245 + 24691 (mod 2^32), computed with exact
-- integer arithmetic (Lua doubles cannot represent the intermediate
-- products): states 0x0B71C18B, 0x84EA22A2, 0xD98A7B6D, 0xF4E023DC,
-- 0x2684AD1F, whose upper 16 bits are the draws below.
local SEED = 0x12345678
local DRAWS = { 2929, 34026, 55690, 62688, 9860 }

local function collaborators()
  local contexts = {}
  local audio = {}
  function audio.play(_name) end
  function audio.stop(_name)
    return true
  end
  function audio.setEffectPan(_pan) end
  function audio.isFinished(_name)
    return true
  end
  local tasks = {}
  function tasks.create(_kind, _args, context, _services)
    contexts[#contexts + 1] = context
    local task = { _state = "complete" }
    function task.stepSourceTick(_tick) end
    function task.status()
      return task._state
    end
    function task.cancel(_reason) end
    function task.dispose() end
    return task
  end
  local resources = {}
  function resources.resolve(key)
    return { key = key, lease = key }
  end
  function resources.release(_lease)
    return true
  end
  return { audio = audio, tasks = tasks, resources = resources, contexts = contexts }
end

local function playback(launchId)
  return { launchId = launchId or "native-random-probe", packetId = 1, events = {}, before = {}, after = {} }
end

local function programOf(instructions)
  return { entry = "main", instructions = instructions, subprograms = {}, taskKinds = {} }
end

local function newPlayer(seed)
  local helpers = collaborators()
  local player = assert(BattleAnimationPlayer.new({
    scene = {},
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    visualSeed = seed,
    services = { onNativeFrame = function() end },
  }))
  return player, helpers
end

local INSTRUCTIONS = {
  { op = "submit-battle-action", taskKind = "battle-background-blend-transition", values = { 1 } },
}

local function spawnWithSeed(seed)
  local player, helpers = newPlayer(seed)
  assert(player:start(playback(), programOf(INSTRUCTIONS)))
  player:stepSourceTick({ tick = 1 })
  local context = assert(helpers.contexts[1], "spawns carry their occurrence context")
  return context.random
end

-- Starts two roots on one player and returns both draw functions.
local function spawnTwoRoots(seed)
  local player, helpers = newPlayer(seed)
  assert(player:start(playback(), programOf(INSTRUCTIONS)))
  assert(player:start(playback(), programOf(INSTRUCTIONS)))
  player:stepSourceTick({ tick = 1 })
  local first = assert(helpers.contexts[1], "the first root carries its occurrence context")
  local second = assert(helpers.contexts[2], "the second root carries its occurrence context")
  return first.random, second.random
end

function T.visual_draws_follow_the_shared_generator_recurrence()
  local random = assert(spawnWithSeed(SEED), "spawns expose their visual draw function")
  Assert.equal(random(65536), DRAWS[1], "the first draw advances the shared recurrence once")
  Assert.equal(random(65536), DRAWS[2], "the second draw advances the same stream again")
  local seedless = assert(spawnWithSeed(nil), "a seedless spawn still exposes its draw function")
  Assert.equal(seedless(65536), 0, "without a launch seed the stream starts from zero")
end

function T.separate_roots_never_restart_the_visual_stream()
  local first, second = spawnTwoRoots(SEED)
  Assert.equal(first(65536), DRAWS[1], "the first root draws the stream head")
  Assert.equal(first(65536), DRAWS[2], "the first root continues its own stream")
  Assert.equal(second(65536), DRAWS[3], "the second root continues the shared stream instead of restarting it")
end

function T.separate_screens_never_share_the_visual_stream()
  local first = assert(spawnWithSeed(SEED), "the first screen exposes its visual draw function")
  local second = assert(spawnWithSeed(SEED), "the second screen exposes its visual draw function")
  Assert.equal(first(65536), DRAWS[1], "the first screen draws the stream head")
  Assert.equal(second(65536), DRAWS[1], "a fresh screen with the same seed restarts its own stream")
end

-- The launch stream is owned by the player from construction: idle
-- ticks before any occurrence, direct projectile draws, and roots
-- admitted on later ticks all continue the one sequence in call
-- order -- creation direction (bound 2), spin (bound 20), then each
-- late root's draws.
function T.late_admitted_roots_continue_the_launch_stream_after_direct_draws()
  local player, helpers = newPlayer(SEED)
  player:stepSourceTick({ tick = 1 })
  player:stepSourceTick({ tick = 2 })
  Assert.equal(player:drawVisual(2), DRAWS[1] % 2, "the direct creation draw takes the stream head")
  Assert.equal(player:drawVisual(20), DRAWS[2] % 20, "the direct spin draw continues the stream")
  assert(player:start(playback(), programOf(INSTRUCTIONS)))
  player:stepSourceTick({ tick = 3 })
  local firstContext = assert(helpers.contexts[1], "the late root carries its occurrence context")
  Assert.equal(firstContext.random(65536), DRAWS[3], "a root admitted after idle ticks continues the stream")
  assert(player:start(playback(), programOf(INSTRUCTIONS)))
  player:stepSourceTick({ tick = 4 })
  local secondContext = assert(helpers.contexts[2], "the later root carries its occurrence context")
  Assert.equal(secondContext.random(65536), DRAWS[4], "a second late root continues the same stream")
  Assert.equal(player:drawVisual(65536), DRAWS[5], "direct draws after late roots continue the same stream")
end

return { tests = T }
