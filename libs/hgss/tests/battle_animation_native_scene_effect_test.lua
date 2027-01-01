-- Owner tests for the interpreter's synchronous scene effects: every
-- source visual operation applies its concrete main/sub engine state in
-- its own quantum through the narrow scene seam instead of succeeding
-- as a journal entry. A recording double stands in for the scene seam;
-- the real BattleScene owns the sprite registry transitions.

local Assert = require("tests.support.Assert")
local BattleAnimationPlayer = require("libs.hgss.src.presentation.BattleAnimationPlayer")
local BattleScene = require("libs.hgss.src.presentation.BattleScene")

local T = {}

local function recordingScene()
  local calls = {}
  local scene = {}
  function scene.writeAnimationPlane(_self, owner, engine, plane, patch)
    calls[#calls + 1] = { method = "writeAnimationPlane", owner = owner, engine = engine, plane = plane, patch = patch }
  end
  function scene.writeAnimationCompositor(_self, owner, engine, patch)
    calls[#calls + 1] = { method = "writeAnimationCompositor", owner = owner, engine = engine, patch = patch }
  end
  function scene.writeBattlerAnimation(_self, owner, activation, patch)
    calls[#calls + 1] = { method = "writeBattlerAnimation", owner = owner, activation = activation, patch = patch }
  end
  function scene.restorePictureState(_self, activation)
    calls[#calls + 1] = { method = "restorePictureState", activation = activation }
  end
  function scene.resetBlendCoefficients(_self)
    calls[#calls + 1] = { method = "resetBlendCoefficients" }
  end
  function scene.applyTaskScalarPatch(_self, owner, patch)
    calls[#calls + 1] = { method = "applyTaskScalarPatch", owner = owner, patch = patch }
  end
  function scene.setAnimationSpriteDrawFlag(_self, slot, draw)
    calls[#calls + 1] = { method = "setAnimationSpriteDrawFlag", slot = slot, draw = draw }
  end
  function scene.setAnimationSpriteDrawPriority(_self, slot, drawPriority)
    calls[#calls + 1] = { method = "setAnimationSpriteDrawPriority", slot = slot, drawPriority = drawPriority }
  end
  function scene.startAnimationSpriteDraw(_self, loopIndex, slot)
    calls[#calls + 1] = { method = "startAnimationSpriteDraw", loopIndex = loopIndex, slot = slot }
  end
  function scene.stopAnimationSpriteDraw(_self, loopIndex)
    calls[#calls + 1] = { method = "stopAnimationSpriteDraw", loopIndex = loopIndex }
  end
  function scene.pictureState(_self, activation)
    calls[#calls + 1] = { method = "pictureState", activation = activation }
    return nil
  end
  function scene.stopAnimationSpriteFollow(_self, slot)
    calls[#calls + 1] = { method = "stopAnimationSpriteFollow", slot = slot }
  end
  function scene.setAnimationSpriteManager(_self, name, present)
    calls[#calls + 1] = { method = "setAnimationSpriteManager", name = name, present = present }
  end
  return scene, calls
end

local function collaborators(scene)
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
  function tasks.create(kind, _args, _context, _services)
    error("scene effect programs spawn no tasks for kind " .. tostring(kind), 0)
  end
  local resources = {}
  function resources.resolve(key)
    return { key = key, lease = key }
  end
  function resources.release(_lease)
    return true
  end
  return { scene = scene, audio = audio, tasks = tasks, resources = resources }
end

local function packet()
  return {
    launchId = "scene-effect-probe",
    packetId = 1,
    topology = {
      attacker = { combatant = 1, activation = 1, slot = "solo-player", sideType = 0 },
      targets = { { combatant = 3, activation = 3, slot = "solo-enemy", sideType = 1 } },
    },
  }
end

local function programOf(instructions)
  return { entry = "main", instructions = instructions, subprograms = {}, taskKinds = {} }
end

local function runToCompletion(instructions, scene, packetOverride)
  local helpers = collaborators(scene or recordingScene())
  local actualScene = helpers.scene
  local player = assert(BattleAnimationPlayer.new({
    scene = actualScene,
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(packetOverride or packet(), programOf(instructions)))
  for _ = 1, 20 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  return player, handle
end

local function planeCalls(calls)
  local found = {}
  for _, call in ipairs(calls) do
    if call.method == "writeAnimationPlane" then
      found[#found + 1] = call
    end
  end
  return found
end

local function compositorCalls(calls, engine)
  local found = {}
  for _, call in ipairs(calls) do
    if call.method == "writeAnimationCompositor" and (engine == nil or call.engine == engine) then
      found[#found + 1] = call
    end
  end
  return found
end

function T.plane_clears_apply_synchronously_on_their_quantum()
  local scene, calls = recordingScene()
  local player, handle = runToCompletion({
    { op = "interpreter-wait", values = { 1 } },
    { op = "clear-background-plane", values = { 2 } },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the plane program completes")
  local planes = planeCalls(calls)
  Assert.equal(#planes, 1, "the clear writes exactly one plane binding")
  Assert.equal(planes[1].engine, "main", "the battler plane clears on the main engine")
  Assert.equal(planes[1].plane, "bg2", "the clear names the battler plane")
  Assert.isTrue(planes[1].patch.cleared == true, "the binding records the clear")
end

function T.battler_background_copy_lives_until_the_occurrence_end_resets_backgrounds()
  -- CopyBattlerToBg binds the defender's picture to BG2 at the base
  -- priority; ClearBattlerBg blanks only BG2; EndMove resets BG2, the BG
  -- priorities, and the BG scroll registers while other compositor state
  -- (the grayscale fade buffer) stays put.
  local scene = BattleScene.new()
  local helpers = collaborators(scene)
  local player = assert(BattleAnimationPlayer.new({
    scene = helpers.scene,
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "show-pokemon-picture", values = { 1, 0 } },
      { op = "set-background-component", values = { 2, 9 } },
      { op = "grayscale-main-background-fade-buffer" },
      { op = "interpreter-wait", values = { 1 } },
      { op = "clear-background-plane", values = { 2 } },
      { op = "interpreter-wait", values = { 1 } },
      { op = "reset-blend-alpha" },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  local shown = scene:animationFrame().main
  Assert.deepEqual(
    shown.planes.bg2,
    { picture = { combatant = 3, activation = 3 }, follow = false, cleared = false },
    "the copy binds the defender picture to BG2"
  )
  Assert.deepEqual(shown.compositor.priority, { transition = 1 }, "BG2 rises to the base priority")
  local cleared = nil
  for tick = 2, 20 do
    player:stepSourceTick({ tick = tick })
    local frame = scene:animationFrame().main
    if cleared == nil and frame.planes.bg2.cleared == true then
      -- Scene frames are rewritten every tick: keep the binding by value.
      local picture = frame.planes.bg2.picture
      cleared = { combatant = picture and picture.combatant, activation = picture and picture.activation }
    end
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the copy program completes")
  cleared = assert(cleared, "the clear lands before the end")
  Assert.deepEqual(cleared, { combatant = 3, activation = 3 }, "the clear keeps the binding")
  local ended = scene:animationFrame().main
  Assert.deepEqual(ended.planes.bg2, {}, "the end resets BG2")
  Assert.isNil(ended.compositor.priority, "the end restores the BG priorities")
  Assert.isNil(ended.compositor.bgScrollX, "the end resets the BG scroll registers")
  Assert.isTrue(ended.compositor.paletteGrayscale == true, "the end leaves other compositor state alone")
end

function T.plane_clears_land_on_their_precise_source_tick()
  local scene, calls = recordingScene()
  local helpers = collaborators(scene)
  local player = assert(BattleAnimationPlayer.new({
    scene = helpers.scene,
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "interpreter-wait", values = { 2 } },
      { op = "clear-background-plane", values = { 2 } },
      { op = "reset-blend-alpha" },
    })
  ))
  -- A positive Wait(N) resumes its chain at T+N+2: the parking tick plus
  -- N decrements and one runner-only switch tick.
  for tick = 1, 4 do
    player:stepSourceTick({ tick = tick })
    Assert.equal(#planeCalls(calls), 0, "the plane stays set before its source tick: tick " .. tick)
  end
  player:stepSourceTick({ tick = 5 })
  Assert.equal(#planeCalls(calls), 1, "the plane clears on its precise source tick")
  player:stepSourceTick({ tick = 6 })
  Assert.equal(player:status(handle), "complete", "the program completes after its clear")
end

function T.sub_screen_blends_land_on_the_sub_engine()
  local scene, calls = recordingScene()
  local player, handle = runToCompletion({
    { op = "set-blend-alpha", values = { 8, 12 } },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the blend program completes")
  local sub = compositorCalls(calls, "sub")
  Assert.equal(#sub, 1, "the blend writes the sub-engine compositor once")
  -- Native SetSubScreenBlend carries absolute plane masks (first BG0,
  -- second BG1) through the same consumed blend contract the menu
  -- defaults ride, never a side channel the renderer ignores.
  Assert.deepEqual(
    sub[1].patch.blend,
    { mode = "alpha", eva = 8, evb = 12, evy = 0 },
    "the sub-engine records the native blend coefficients"
  )
  Assert.deepEqual(sub[1].patch.firstTarget, { menu = true }, "the first target names BG0")
  Assert.deepEqual(sub[1].patch.secondTarget, { window = true }, "the second target names BG1")
end

function T.background_scroll_components_select_their_register()
  local scene, calls = recordingScene()
  local player, handle = runToCompletion({
    { op = "set-background-component", values = { 0, 5 } },
    { op = "set-background-component", values = { 1, -3 } },
    { op = "set-background-component", values = { 2, 9 } },
    { op = "set-background-component", values = { 9, 9 } },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the scroll program completes")
  local main = compositorCalls(calls, "main")
  Assert.equal(#main, 3, "known components write; unknown components journal without writing")
  Assert.equal(main[1].patch.bgScrollDx, 5, "component zero drives the delta-x register")
  Assert.equal(main[2].patch.bgScrollDy, -3, "component one drives the delta-y register")
  Assert.equal(main[3].patch.bgScrollX, 9, "component two drives the position register")
end

function T.palette_operations_land_on_the_main_engine()
  local scene, calls = recordingScene()
  local player, handle = runToCompletion({
    { op = "grayscale-main-background-fade-buffer" },
    { op = "restore-main-background-from-grayscale" },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the palette program completes")
  local main = compositorCalls(calls, "main")
  -- Both source branches of BattleAnimFunc_SetBgPaletteGrayscale land
  -- on the main compositor: the nonzero apply and the zero restore.
  Assert.equal(#main, 2, "the apply and restore each write the main engine")
  Assert.isTrue(main[1].patch.paletteGrayscale == true, "the grayscale apply flags the fade buffer")
  Assert.isTrue(main[2].patch.paletteGrayscale == false, "the restore clears the grayscale flag")
end

function T.palette_grayscale_restores_the_battlefield_plane_on_restore()
  local scene = BattleScene.new()
  local helpers = collaborators(scene)
  local player = assert(BattleAnimationPlayer.new({
    scene = helpers.scene,
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "grayscale-main-background-fade-buffer" },
      { op = "interpreter-wait", values = { 1 } },
      { op = "restore-main-background-from-grayscale" },
      { op = "reset-blend-alpha" },
    })
  ))
  player:stepSourceTick({ tick = 1 })
  local grayed = scene:animationFrame().main
  Assert.isTrue(grayed.compositor.paletteGrayscale == true, "the grayscale apply flags the battlefield plane")
  for tick = 2, 20 do
    player:stepSourceTick({ tick = tick })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the palette program completes")
  local restored = scene:animationFrame().main
  Assert.isTrue(
    restored.compositor.paletteGrayscale == false,
    "the restore clears the grayscale flag on the battlefield plane"
  )
end

function T.presentation_layouts_write_and_restore_the_attacker_picture()
  local scene, calls = recordingScene()
  local player, handle = runToCompletion({
    { op = "submit-presentation-layout", values = { 2 } },
    { op = "submit-presentation-update", values = { 2 } },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the layout program completes")
  local writes = {}
  local restores = {}
  for _, call in ipairs(calls) do
    if call.method == "writeBattlerAnimation" then
      writes[#writes + 1] = call
    elseif call.method == "restorePictureState" then
      restores[#restores + 1] = call
    end
  end
  Assert.equal(#writes, 1, "the layout writes the attacker picture once")
  Assert.equal(writes[1].activation.combatant, 1, "the layout addresses the attacker")
  Assert.equal(
    writes[1].patch.portraitSelector,
    "SUBSTITUTE/f0/male/plain/back",
    "the layout binds the player-side substitute doll portrait"
  )
  Assert.isNil(writes[1].patch.layoutMode, "the doll layout writes no inert layout mode")
  Assert.equal(#restores, 1, "the update restores the attacker picture once")
  Assert.equal(restores[1].activation.combatant, 1, "the restore addresses the attacker")

  local enemyScene, enemyCalls = recordingScene()
  local enemyPacket = packet()
  enemyPacket.topology.attacker = { combatant = 1, activation = 1, slot = "solo-enemy", sideType = 1 }
  runToCompletion({
    { op = "submit-presentation-layout", values = { 2 } },
    { op = "submit-presentation-update", values = { 2 } },
    { op = "reset-blend-alpha" },
  }, enemyScene, enemyPacket)
  local enemyWrites = {}
  for _, call in ipairs(enemyCalls) do
    if call.method == "writeBattlerAnimation" then
      enemyWrites[#enemyWrites + 1] = call
    end
  end
  Assert.equal(#enemyWrites, 1, "the enemy layout writes the attacker picture once")
  Assert.equal(
    enemyWrites[1].patch.portraitSelector,
    "SUBSTITUTE/f0/male/plain",
    "the layout binds the enemy-side substitute doll portrait"
  )
end

function T.presentation_layout_zero_writes_the_other_portrait_and_fails_without_it()
  local scene, calls = recordingScene()
  local staged = packet()
  staged.topology.attacker.otherPortraitSelector = "GEODUDE/0/male/plain/back"
  staged.topology.defender = staged.topology.targets[1]
  local player, handle = runToCompletion({
    { op = "submit-presentation-layout", values = { 0 } },
    { op = "submit-presentation-update", values = { 0 } },
    { op = "reset-blend-alpha" },
  }, scene, staged)
  Assert.equal(player:status(handle), "complete", "the other-portrait layout program completes")
  local writes = {}
  for _, call in ipairs(calls) do
    if call.method == "writeBattlerAnimation" then
      writes[#writes + 1] = call
    end
  end
  Assert.equal(#writes, 1, "the zero layout writes the attacker picture once")
  Assert.equal(
    writes[1].patch.portraitSelector,
    "GEODUDE/0/male/plain/back",
    "the zero layout writes the staged other portrait"
  )
  Assert.isNil(writes[1].patch.layoutMode, "the zero layout writes no inert layout mode")
  local bareScene = recordingScene()
  local barePlayer, bareHandle = runToCompletion({
    { op = "submit-presentation-layout", values = { 0 } },
    { op = "reset-blend-alpha" },
  }, bareScene)
  Assert.equal(barePlayer:status(bareHandle), "failed", "a zero layout without a staged other portrait fails")
end

function T.vanished_pictures_resolve_their_named_sets()
  local scene, calls = recordingScene()
  local player, handle = runToCompletion({
    {
      op = "set-pokemon-picture-vanished",
      vanished = true,
      pictureSets = { "active-battler", "opposing-battler" },
    },
    {
      op = "set-pokemon-picture-vanished",
      vanished = false,
      pictureSets = { "all-battler-positions" },
    },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the vanish program completes")
  local writes = {}
  for _, call in ipairs(calls) do
    if call.method == "writeBattlerAnimation" then
      writes[#writes + 1] = call
    end
  end
  Assert.equal(#writes, 4, "each named battler receives its own vanish write")
  Assert.equal(writes[1].activation.combatant, 1, "the active set names the attacker")
  Assert.isTrue(writes[1].patch.vanished == true, "the first wave vanishes")
  Assert.equal(writes[2].activation.combatant, 3, "the opposing set names the target")
  Assert.isTrue(
    writes[3].patch.vanished == false and writes[4].patch.vanished == false,
    "the all-positions wave restores"
  )
end

-- Doubles vanish writes collect the native role sets: the defender-
-- pair set vanishes the defender's partner (never the diagonal
-- defender), and the all set vanishes attacker, partner, across,
-- and across partner in native order.
function T.doubles_vanished_pictures_resolve_partner_and_all_sets()
  local doublesPacket = {
    launchId = "scene-effect-probe",
    packetId = 1,
    topology = {
      attacker = { combatant = 1, activation = 1, slot = "player-side-slot-1", sideType = 2 },
      defender = { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 },
      targets = { { combatant = 4, activation = 4, slot = "enemy-side-slot-2", sideType = 5 } },
      sourceBattlers = {
        { combatant = 1, activation = 1, sideType = 2 },
        { combatant = 2, activation = 2, sideType = 4 },
        { combatant = 3, activation = 3, sideType = 3 },
        { combatant = 4, activation = 4, sideType = 5 },
      },
    },
  }
  local function vanishedCombatants(instructions)
    local scene, calls = recordingScene()
    local player, handle = runToCompletion(instructions, scene, doublesPacket)
    Assert.equal(player:status(handle), "complete", "the doubles vanish program completes")
    local found = {}
    for _, call in ipairs(calls) do
      if call.method == "writeBattlerAnimation" and call.patch.vanished == true then
        found[#found + 1] = call.activation.combatant
      end
    end
    return found
  end
  Assert.deepEqual(
    vanishedCombatants({
      { op = "set-pokemon-picture-vanished", vanished = true, pictureSets = { "opposing-battler-pair-when-enabled" } },
      { op = "reset-blend-alpha" },
    }),
    { 3 },
    "the defender-pair set vanishes the defender's partner only"
  )
  Assert.deepEqual(
    vanishedCombatants({
      { op = "set-pokemon-picture-vanished", vanished = true, pictureSets = { "all-battler-positions" } },
      { op = "reset-blend-alpha" },
    }),
    { 1, 2, 3, 4 },
    "the all set vanishes attacker, partner, across, and across partner"
  )
  Assert.deepEqual(
    vanishedCombatants({
      { op = "set-pokemon-picture-vanished", vanished = true, pictureSets = { "other-battler-positions" } },
      { op = "reset-blend-alpha" },
    }),
    { 2, 3, 4 },
    "the other set vanishes everyone but the attacker"
  )
end

function T.singles_vanished_partner_pictures_complete_without_a_write()
  local scene, calls = recordingScene()
  local player, handle = runToCompletion({
    {
      op = "set-pokemon-picture-vanished",
      vanished = true,
      pictureSets = { "opposing-battler-pair-when-enabled" },
    },
    {
      op = "set-pokemon-picture-vanished",
      vanished = true,
      pictureSets = { "active-battler-pair-when-enabled" },
    },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the singles partner vanish program completes")
  local writes = 0
  for _, call in ipairs(calls) do
    if call.method == "writeBattlerAnimation" then
      writes = writes + 1
    end
  end
  Assert.equal(writes, 0, "no singles picture is vanished for a partner set")
end

function T.revealing_a_semi_invulnerable_battler_writes_nothing()
  local scene, calls = recordingScene()
  local hiddenPacket = packet()
  hiddenPacket.topology.targets[1].semiInvulnerable = true
  local player, handle = runToCompletion({
    { op = "set-pokemon-picture-vanished", vanished = false, pictureSets = { "opposing-battler" } },
    { op = "reset-blend-alpha" },
  }, scene, hiddenPacket)
  Assert.equal(player:status(handle), "complete", "the reveal program completes")
  local writes = 0
  for _, call in ipairs(calls) do
    if call.method == "writeBattlerAnimation" then
      writes = writes + 1
    end
  end
  Assert.equal(writes, 0, "a semi-invulnerable battler stays vanished on a reveal")
  local scene2, calls2 = recordingScene()
  local player2, handle2 = runToCompletion({
    { op = "set-pokemon-picture-vanished", vanished = true, pictureSets = { "opposing-battler" } },
    { op = "reset-blend-alpha" },
  }, scene2, hiddenPacket)
  Assert.equal(player2:status(handle2), "complete", "the vanish program completes")
  local writes2 = 0
  for _, call in ipairs(calls2) do
    if call.method == "writeBattlerAnimation" and call.patch.vanished == true then
      writes2 = writes2 + 1
    end
  end
  Assert.equal(writes2, 1, "vanishing a semi-invulnerable battler still writes")
end

function T.sprite_draw_flags_and_follows_record_their_slots()
  local scene, calls = recordingScene()
  local player, handle = runToCompletion({
    { op = "set-managed-sprite-draw-flag", values = { 2, 0 } },
    { op = "clear-effect-slot", values = { 2 } },
    { op = "destroy-effect-slot", values = { 3 } },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the sprite program completes")
  local flags = {}
  local stops = {}
  local follows = {}
  for _, call in ipairs(calls) do
    if call.method == "setAnimationSpriteDrawFlag" then
      flags[#flags + 1] = call
    elseif call.method == "stopAnimationSpriteDraw" then
      stops[#stops + 1] = call
    elseif call.method == "stopAnimationSpriteFollow" then
      follows[#follows + 1] = call
    end
  end
  Assert.equal(#flags, 1, "the explicit visibility write records its flag")
  Assert.equal(flags[1].slot, 2, "the explicit flag names its slot")
  Assert.isTrue(flags[1].draw == false, "a zero flag hides the sprite")
  Assert.equal(#stops, 1, "the effect clear stops its draw loop")
  Assert.equal(stops[1].loopIndex, 2, "the stop names its source loop index")
  Assert.equal(#follows, 1, "the effect destroy stops its follow binding")
  Assert.equal(follows[1].slot, 3, "the destroy names its slot")
end

function T.sprite_managers_record_their_lifetime_by_name()
  local scene = BattleScene.new()
  local player, handle = runToCompletion({
    { op = "create-sprite-manager", values = { 1, 4, 0, 0, 0, 0, 0, 0 } },
    { op = "create-managed-sprite-manager" },
    { op = "dispose-sprite-manager", values = { 1 } },
    { op = "dispose-shared-sprite-manager" },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the manager program completes")
  Assert.isTrue(scene:animationSpriteManagerPresent("manager-1") == false, "the disposed indexed manager reads absent")
  Assert.isTrue(
    scene:animationSpriteManagerPresent("battler-sprite-manager") == false,
    "the disposed battler manager reads absent"
  )
end

function T.created_sprites_reach_their_callback_spawn_by_slot()
  local scene = recordingScene()
  local helpers = collaborators(scene)
  local spawns = {}
  helpers.tasks.create = function(kind, args, _context, _services)
    spawns[#spawns + 1] = { kind = kind, args = args }
    return {
      stepSourceTick = function() end,
      status = function()
        return "running"
      end,
      cancel = function() end,
      dispose = function() end,
    }
  end
  local player = assert(BattleAnimationPlayer.new({
    scene = helpers.scene,
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local playerKeys = { character = "wave0/character", palette = "wave0/palette", cell = "wave0/cell", animation = "wave0/animation" }
  local enemyKeys = { character = "wave1/character", palette = "wave1/palette", cell = "wave1/cell", animation = "wave1/animation" }
  assert(player:start(packet(), programOf({
    { op = "create-managed-sprite", values = { 0, 0 }, resourceKeys = playerKeys },
    { op = "create-managed-sprite", values = { 0, 1 }, resourceKeys = enemyKeys },
    { op = "start-visual-task", taskKind = "pokemon-picture-affine-sprite-entry-transition", values = { 0 } },
  })))
  player:stepSourceTick({ tick = 1 })
  Assert.equal(#spawns, 1, "the wave callback spawns once")
  local created = assert(spawns[1].args.createdSpriteKeys, "the spawn carries the created sprite registry")
  Assert.equal(created[0].character, "wave0/character", "slot zero keeps the first created sprite")
  Assert.equal(created[1].character, "wave1/character", "slot one keeps the second created sprite")
end

function T.brightness_transitions_cover_both_engines()
  local scene, calls = recordingScene()
  local player, handle = runToCompletion({
    { op = "start-brightness-transition", values = { 6 } },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the brightness program completes")
  Assert.equal(#compositorCalls(calls, "main"), 1, "the main engine records the flash")
  Assert.equal(#compositorCalls(calls, "sub"), 1, "the sub engine records the flash")
  Assert.equal(compositorCalls(calls, "main")[1].patch.brightnessSteps, 6, "the flash carries its step count")
end

function T.unlowered_schema_operations_fail_closed()
  -- Operations no producer route emits never run silently: malformed
  -- shapes refuse admission, and well-shaped ones fail at runtime with
  -- their identity.
  for _, op in ipairs({ "set-sprite-draw-flag", "clear-sprite-slot", "clear-pokemon-picture" }) do
    local values = nil
    if op == "set-sprite-draw-flag" then
      values = { 1, 1 }
    elseif op == "clear-sprite-slot" then
      values = { 1 }
    end
    local scene = recordingScene()
    local helpers = collaborators(scene)
    local player = assert(BattleAnimationPlayer.new({
      scene = helpers.scene,
      audio = helpers.audio,
      resources = helpers.resources,
      tasks = helpers.tasks,
      services = { onNativeFrame = function() end },
    }))
    local instructions = values ~= nil and { { op = op, values = values } } or { { op = op } }
    local handle = player:start(packet(), programOf(instructions))
    if handle == nil then
      Assert.isTrue(true, op .. " refuses admission without a producer shape")
    else
      player:stepSourceTick({ tick = 1 })
      Assert.equal(player:status(handle), "failed", op .. " fails instead of succeeding silently")
      Assert.notNil(player:failure(handle), op .. " carries its failure detail")
    end
  end
end

function T.real_scene_registry_records_draw_and_manager_lifetimes()
  local scene = BattleScene.new()
  local player, handle = runToCompletion({
    { op = "set-managed-sprite-draw-flag", values = { 2, 1 } },
    { op = "create-sprite-manager", values = { 1, 4, 0, 0, 0, 0, 0, 0 } },
    { op = "destroy-effect-slot", values = { 2 } },
    { op = "reset-blend-alpha" },
  }, scene)
  Assert.equal(player:status(handle), "complete", "the registry program completes")
  local slot = assert(scene:animationSprite(2), "the flagged slot reads back")
  Assert.isTrue(slot.draw == true, "the slot records its draw flag")
  Assert.isTrue(slot.followStopped == true, "the slot records its stopped follow")
  Assert.isTrue(scene:animationSpriteManagerPresent("manager-1") == true, "the created manager reads present")
  Assert.isNil(scene:animationSprite(9), "unnamed slots read absent")
end

-- Doubles topology with explicit source battler types: attacker,
-- defender, and their partner rows when the side owns one.
local function doublesPacket(attackerSideType, defenderSideType)
  local attacker = { combatant = 1, activation = 1, slot = "a", sideType = attackerSideType }
  local defender = { combatant = 3, activation = 3, slot = "b", sideType = defenderSideType }
  local attackerPartner = attackerSideType % 2 == 0
      and { combatant = 2, activation = 2, slot = "a2", sideType = attackerSideType == 2 and 4 or 2 }
    or { combatant = 4, activation = 4, slot = "a2", sideType = attackerSideType == 3 and 5 or 3 }
  local defenderPartner = defenderSideType % 2 == 0
      and { combatant = 5, activation = 5, slot = "b2", sideType = defenderSideType == 2 and 4 or 2 }
    or { combatant = 6, activation = 6, slot = "b2", sideType = defenderSideType == 3 and 5 or 3 }
  return {
    launchId = "sprite-draw-probe",
    packetId = 1,
    topology = {
      attacker = attacker,
      defender = defender,
      attackerPartner = attackerPartner,
      defenderPartner = defenderPartner,
      targets = { defender },
      sourceBattlers = { attacker, attackerPartner, defender, defenderPartner },
    },
  }
end

local function runSpriteDraw(scene, playback, mode, loopIndex, slot)
  local helpers = collaborators(scene)
  local player = assert(BattleAnimationPlayer.new({
    scene = helpers.scene,
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    playback,
    programOf({
      { op = "start-sprite-effect", mode = mode, values = { loopIndex, slot }, taskKind = "managed-sprite-draw-loop" },
      { op = "reset-blend-alpha" },
    })
  ))
  for _ = 1, 8 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) ~= "running" and player:status(handle) ~= "waiting" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the sprite draw program completes")
  return player
end

function T.singles_sprite_draw_keeps_the_copy_hidden()
  -- Native StartBattlerSpriteDraw clears the copy's draw flag and only
  -- the doubles branch re-shows it or creates the draw task, so a
  -- single battle's copy stays hidden.
  local scene = BattleScene.new()
  runSpriteDraw(scene, packet(), "first-battler-class-priority-gate", 0, 4)
  local slot = assert(scene:animationSprite(4), "the hidden slot reads back")
  Assert.isTrue(slot.draw == false, "the single-battle copy stays hidden")
  Assert.isNil(scene:animationSpriteDraw(0), "singles create no draw loop")
end

function T.doubles_sprite_draw_applies_the_native_role_priority_table()
  local cases = {
    {
      mode = "first-battler-class-priority-gate",
      attacker = 3,
      defender = 2,
      draw = true,
      priority = 1,
    },
    {
      mode = "first-battler-class-priority-gate",
      attacker = 4,
      defender = 2,
      draw = true,
      priority = 1,
    },
    {
      mode = "first-battler-class-priority-gate",
      attacker = 0,
      defender = 3,
      draw = false,
      priority = 255,
    },
    {
      mode = "first-battler-class-priority-alternate",
      attacker = 5,
      defender = 2,
      draw = true,
      priority = 1,
    },
    {
      mode = "first-battler-class-priority-alternate",
      attacker = 3,
      defender = 2,
      draw = false,
      priority = 255,
    },
    { mode = "second-battler-class-priority-forward", attacker = 2, defender = 2, draw = true, priority = 255 },
    { mode = "second-battler-class-priority-forward", attacker = 2, defender = 3, draw = true, priority = 1 },
    { mode = "second-battler-class-priority-forward", attacker = 2, defender = 4, draw = true, priority = 1 },
    { mode = "second-battler-class-priority-forward", attacker = 2, defender = 5, draw = true, priority = 255 },
    { mode = "second-battler-class-priority-reverse", attacker = 2, defender = 2, draw = true, priority = 1 },
    { mode = "second-battler-class-priority-reverse", attacker = 2, defender = 3, draw = true, priority = 255 },
    { mode = "second-battler-class-priority-reverse", attacker = 2, defender = 4, draw = true, priority = 255 },
    { mode = "second-battler-class-priority-reverse", attacker = 2, defender = 5, draw = true, priority = 1 },
    -- A defender type outside the source switch writes no priority at all:
    -- the slot keeps whatever it had and only the draw flag is decided.
    { mode = "second-battler-class-priority-forward", attacker = 2, defender = 0, draw = true, priority = nil },
    { mode = "second-battler-class-priority-reverse", attacker = 2, defender = 1, draw = true, priority = nil },
  }
  for _, case in ipairs(cases) do
    local scene = BattleScene.new()
    runSpriteDraw(scene, doublesPacket(case.attacker, case.defender), case.mode, 1, 4)
    local slot = assert(scene:animationSprite(4), case.mode .. " records its slot")
    Assert.equal(slot.draw, case.draw, case.mode .. " draw flag for attacker " .. case.attacker)
    Assert.equal(slot.drawPriority, case.priority, case.mode .. " draw priority for attacker " .. case.attacker)
    Assert.isNil(slot.priority, case.mode .. " keeps the template OAM priority")
    local loop = assert(scene:animationSpriteDraw(1), case.mode .. " starts its draw loop")
    Assert.equal(loop.slot, 4, case.mode .. " draws the named sprite slot")
  end
end

function T.sprite_draw_loop_draws_from_the_tick_after_it_starts()
  -- The native draw task is created on the main queue, so its first run
  -- is the tick after the opcode starts the loop; a manager window
  -- opened by another task on the starting tick still draws at once.
  local scene = BattleScene.new()
  scene:install({ combatant = 1, activation = 1, visible = true })
  scene:setAnimationSpriteManager("battler-sprite-manager", true)
  scene:setBattlerSpriteSlot("probe:1", 4, { combatant = 1, activation = 1 }, false)
  local function copyDrawn()
    for _, view in ipairs(scene:effectViews()) do
      if type(view.picture) == "table" and view.picture.spriteSlot == 4 then
        return view.draw == true
      end
    end
    return nil
  end
  scene:startAnimationSpriteDraw(1, 4)
  Assert.isFalse(copyDrawn(), "the starting tick does not draw through the new loop")
  scene:stepSourceTick()
  Assert.isTrue(copyDrawn(), "the next tick draws through the started loop")
  scene:stopAnimationSpriteDraw(1)
  Assert.isFalse(copyDrawn(), "a stopped loop draws nothing")
  local owner = {}
  scene:openAnimationSpriteDrawWindow(owner)
  Assert.isTrue(copyDrawn(), "an open manager window draws on the tick it opens")
  scene:closeAnimationSpriteDrawWindow(owner)
  Assert.isFalse(copyDrawn(), "a closed window draws nothing")
end

function T.vanished_role_pictures_hide_the_copy_but_keep_their_priority()
  local scene = BattleScene.new()
  local attacker = { combatant = 1, activation = 1 }
  scene:install(attacker)
  scene:applyPictureState(attacker, { vanished = true })
  runSpriteDraw(scene, doublesPacket(3, 2), "first-battler-class-priority-gate", 0, 4)
  local slot = assert(scene:animationSprite(4), "the vanished copy keeps its slot")
  Assert.isTrue(slot.draw == false, "a vanished role picture keeps the copy hidden")
  Assert.equal(slot.drawPriority, 1, "the role draw priority still applies to a vanished picture")
end

function T.sprite_draw_stop_deactivates_only_the_loop()
  local scene = BattleScene.new()
  local playback = doublesPacket(3, 2)
  local helpers = collaborators(scene)
  local player = assert(BattleAnimationPlayer.new({
    scene = helpers.scene,
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    playback,
    programOf({
      {
        op = "start-sprite-effect",
        mode = "first-battler-class-priority-gate",
        values = { 0, 4 },
        taskKind = "managed-sprite-draw-loop",
      },
      { op = "clear-effect-slot", values = { 0 } },
      { op = "reset-blend-alpha" },
    })
  ))
  for _ = 1, 8 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the draw program completes")
  Assert.isNil(scene:animationSpriteDraw(0), "the stop deactivates the draw loop")
  local slot = assert(scene:animationSprite(4), "the sprite slot survives the stop")
  Assert.isTrue(slot.draw == true, "the stop leaves the draw flag untouched")
end

function T.move_programs_install_and_restore_the_system_blend()
  local scene = BattleScene.new()
  local helpers = collaborators(scene)
  local player = assert(BattleAnimationPlayer.new({
    scene = helpers.scene,
    audio = helpers.audio,
    resources = helpers.resources,
    tasks = helpers.tasks,
    services = { onNativeFrame = function() end },
  }))
  local handle = assert(player:start(
    packet(),
    programOf({
      { op = "interpreter-wait", values = { 1 } },
      { op = "reset-blend-alpha" },
    })
  ))
  local frame = scene:animationFrame()
  local blend = assert(frame.main.systemBlend, "the move installs the source default blend")
  Assert.deepEqual(blend.blend, { mode = "alpha", eva = 8, evb = 8, evy = 0 }, "the default blend uses the source pair")
  Assert.deepEqual(blend.firstTarget, {}, "the default blend targets nothing first")
  Assert.deepEqual(
    blend.secondTarget,
    { world3d = true, window = true, transition = true, battlefield = true, backdrop = true },
    "every main plane joins the second target"
  )
  Assert.deepEqual(blend.objTargets, { second = true }, "OBJ joins the second target")
  for _ = 1, 8 do
    player:stepSourceTick({ tick = 1 })
    if player:status(handle) == "complete" then
      break
    end
  end
  Assert.equal(player:status(handle), "complete", "the move program completes")
  Assert.isNil(scene:animationFrame().main.systemBlend, "teardown restores the hardware default")
end

return { tests = T }
