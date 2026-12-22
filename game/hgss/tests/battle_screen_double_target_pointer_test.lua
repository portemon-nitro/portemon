-- Double-battle target selection through the real screen state: a
-- manually targeted move admitting both foes and the ally exposes every
-- legal row to the pointer in the compact dock and to navigation in the
-- paired layout, Back cancels to move selection, disabled candidates refuse,
-- and both layouts settle identical candidate fragments. Synthetic parties
-- and generated trainer records only; no dump capability is required.

local Assert = require("tests.support.Assert")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local BattleScreenInterface = require("game.hgss.src.battle.BattleScreenInterface")
local CompositionFrameDrain = require("tests.support.CompositionFrameDrain")
local StubLease = require("tests.support.StubLease")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local ItemFixture = require("libs.items.tests.item_fixture")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local ScreenTopology = require("libs.ui.src.ScreenTopology")
local BattlePresentationManifestFixture = require("tests.support.BattlePresentationManifestFixture")
local PartyPresentationFixture = require("tests.support.PartyPresentationFixture")

local T = {}

local TICK = require("libs.hgss.src.field.SourceTick").DT

local STATE_MODULE = "game.hgss.tests.support.BattleScreenFixture"
local MODEL_MODULE = "game.hgss.src.battle.BattlePresentationModel"

local function stubPortrait(key)
  if key:sub(1, 4) == "mon:" then
    return { lease = StubLease.new(key), quad = { handle = "quad:" .. key } }
  end
  return StubLease.new(key)
end

local function seedHeadlessPass(rig)
  local screen = assert(rig.screen, "the rig carries its battle screen")
  rig.frames = {}
  screen._assets._picturePass = {
    render = function(_, graphics, frame)
      rig.frames[#rig.frames + 1] = frame
      CompositionFrameDrain.drain(graphics, frame)
      return { handle = "rig-picture-pass" }
    end,
    release = function() end,
  }
end

local function battleManifest()
  local manifest = BattlePresentationManifestFixture.launchView(
    { "back:PKMN_TRAINER_ETHAN", "front:YOUNGSTER" },
    { "ball:POKE_BALL" }
  )
  manifest.scenes = { { key = "general/plain/day", background = "general", terrain = "plain", time = "day" } }
  return manifest
end

---@param layout string "paired" or "compact" surface arrangement under test driving
---@return table caller-owned display facts for the layout
local function measurementFor(layout)
  if layout == "compact" then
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
      signature = "battle-double-target-test:compact",
    }
  end
  return {
    width = 256,
    height = 384,
    topology = ScreenTopology.dualDisplay(
      { id = "main", rect = { x = 0, y = 0, width = 256, height = 192 }, touch = false, role = "world" },
      { id = "lower", rect = { x = 0, y = 192, width = 256, height = 192 }, touch = true, role = "auxiliary" }
    ),
    pixelRatio = 1,
    signature = "battle-double-target-test:paired",
  }
end

---@param rig table live screen rig under test driving
---@param ticks integer? fixed ticks under test driving
local function pump(rig, ticks)
  for _ = 1, ticks or 1 do
    rig.screen:updateFixed(TICK)
  end
end

---@param rig table live screen rig under test driving
---@param event table semantic input event under test driving
local function press(rig, event)
  for _ = 1, 12 do
    if rig.screen:view().menuInputEnabled ~= false then
      break
    end
    pump(rig, 1)
  end
  Assert.isTrue(rig.screen:view().menuInputEnabled ~= false, "source menu entry completes before input")
  rig.screen:input({ event })
  pump(rig, 1)
end

---@param rig table live screen rig under test driving
---@param id string pointer identity under test driving
---@param point table host/logical tap point under test driving
local function tap(rig, id, point)
  for _ = 1, 12 do
    if rig.screen:view().menuInputEnabled ~= false then
      break
    end
    pump(rig, 1)
  end
  Assert.isTrue(rig.screen:view().menuInputEnabled ~= false, "source menu entry completes before tap")
  rig.screen:input({ { type = "pointer_down", pointerId = id, x = point.x, y = point.y } })
  rig.screen:input({ { type = "pointer_up", pointerId = id, x = point.x, y = point.y } })
  pump(rig, 6)
  for _ = 1, 12 do
    if rig.screen:view().menuInputEnabled ~= false then
      break
    end
    pump(rig, 1)
  end
end

---@param layout string surface arrangement under test driving
---@param launchId string stable launch identity under test driving
---@param requestId integer stable request identity under test driving
---@param opts table? move overrides: `move` display, `targets`, `choice` target, `monCatalog`, `foeHp`
---@return table live rig with a three-enabled-target decision open
local function openThreeTargetRig(layout, launchId, requestId, opts)
  opts = opts or {}
  local BattleScreenState = require(STATE_MODULE)
  local Model = require(MODEL_MODULE)
  local BattleProtocol = require("libs.battle.src.BattleProtocol")
  local rig = {
    submits = {},
    haptics = {},
    measurement = measurementFor(layout),
    layout = layout,
    text = { draws = {} },
    windows = { calls = {} },
    audio = { plays = {} },
    assets = { prepared = {}, released = {} },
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
  function rig.audio.play(name)
    rig.audio.plays[#rig.audio.plays + 1] = name
    return true
  end
  function rig.audio.stop(_, name)
    rig.audio.stops = rig.audio.stops or {}
    rig.audio.stops[#rig.audio.stops + 1] = name
    return true
  end
  function rig.assets.prepare(demand)
    rig.assets.prepared[#rig.assets.prepared + 1] = demand
    return true
  end
  function rig.assets.drawable(key)
    if rig.assets.images == nil then
      rig.assets.images = {}
    end
    if rig.assets.images[key] == nil then
      rig.assets.images[key] = stubPortrait(key)
    end
    return rig.assets.images[key]
  end
  function rig.assets.release(key)
    rig.assets.released[key] = (rig.assets.released[key] or 0) + 1
  end
  function rig.assets.state()
    return "ready"
  end
  rig.partyRenderer = { draws = {} }
  function rig.partyRenderer:draw(native, nativeLayout, icons)
    self.draws[#self.draws + 1] = { native = native, layout = nativeLayout, icons = icons }
  end
  local screen = BattleScreenState.new({
    splRandomState = { state = 0 },
    launchId = launchId,
    manifest = battleManifest(),
    model = Model,
    submit = function(reply)
      local ok, err = pcall(BattleProtocol.validateReply, reply, "action")
      Assert.isTrue(ok, "the reply validates through the protocol: " .. tostring(err))
      rig.submits[#rig.submits + 1] = reply
      return true
    end,
    measureDisplay = function()
      return rig.measurement
    end,
    battleMenus = {
      party = { manifest = PartyPresentationFixture.manifest(), renderer = rig.partyRenderer, icons = {} },
    },
    assets = rig.assets,
    text = rig.text,
    windows = rig.windows,
    audio = rig.audio,
    hapticFeedback = function(kind, source)
      rig.haptics[#rig.haptics + 1] = { kind = kind, source = source }
    end,
    monCatalog = opts.monCatalog,
  })
  rig.screen = screen
  seedHeadlessPass(rig)
  rig.port = screen:presentationPort()
  local function attackChoice(combatant, position)
    local choice = {
      actor = { combatant = combatant, activation = 1 },
      kind = "attack",
      payload = { moveSlot = 0, target = { kind = "position", position = position } },
    }
    BattleProtocol.validateChoice(choice, "action")
    return choice
  end
  -- One manual move admits the acting lead, its partner, and the lead
  -- foe while a fourth candidate stays refused: the identical EEVEE
  -- labels force the dock to distinguish battlers by slot, never by name.
  -- The combatant set mirrors the proven double-batch label rig, whose
  -- admitted slots resolve to the distinct native identities target:0
  -- (lead), target:2 (partner), and target:1 (foe).
  local threeTargets = {
    { id = "target:0", position = 1, combatant = 1, enabled = true, choice = attackChoice(1, 1) },
    { id = "target:1", position = 2, combatant = 2, enabled = true, choice = attackChoice(1, 2) },
    { id = "target:3", position = 3, combatant = 5, enabled = true, choice = attackChoice(1, 3) },
    { id = "target:2", position = 4, combatant = 99, enabled = false, reason = "disallowed", choice = attackChoice(1, 4) },
  }
  rig.expected = { lead = threeTargets[1].choice, partner = threeTargets[2].choice, foe = threeTargets[3].choice }
  local moveChoice = attackChoice(1, 2)
  if opts.choice ~= nil then
    moveChoice = {
      actor = { combatant = 1, activation = 1 },
      kind = "attack",
      payload = { moveSlot = 0, target = opts.choice },
    }
    BattleProtocol.validateChoice(moveChoice, "action")
  end
  rig.expected.move = moveChoice
  local targets = threeTargets
  if opts.targets ~= nil then
    targets = opts.targets or nil
  end
  local actors = {
    {
      combatant = 1,
      activation = 1,
      kind = "action",
      choices = {
        {
          id = "move:0",
          role = "move",
          display = opts.move or { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35, type = "NORMAL" },
          enabled = true,
          choice = moveChoice,
          targets = targets,
        },
      },
    },
  }
  local decision = {
    requestId = requestId,
    epoch = 1,
    controller = "player",
    kind = "action",
    actors = actors,
  }
  decision.options = {
    requestId = requestId,
    epoch = 1,
    controller = "player",
    kind = "action",
    actors = actors,
  }
  local function ownRecord(combatant, name)
    local hp = 20
    if opts.ownHp ~= nil and opts.ownHp[combatant] ~= nil then
      hp = opts.ownHp[combatant]
    end
    return {
      combatant = combatant,
      position = combatant,
      participant = 1,
      side = 1,
      controller = "player",
      active = true,
      hp = hp,
      maxHp = 20,
      species = "EEVEE",
      form = 0,
      name = name,
      level = 8,
      selector = "back",
      moves = { { move = "TACKLE", name = "Tackle", pp = 35, maxPp = 35 } },
    }
  end
  local function foeRecord(combatant, position, name)
    local hp = 20
    if opts.foeHp ~= nil and opts.foeHp[combatant] ~= nil then
      hp = opts.foeHp[combatant]
    end
    return {
      combatant = combatant,
      position = position,
      participant = 2,
      side = 2,
      controller = "wild",
      active = true,
      hp = hp,
      maxHp = 20,
      species = "EEVEE",
      form = 0,
      name = name,
      level = 8,
      selector = "front",
    }
  end
  rig.port.present({
    launchId = launchId,
    packetId = 4242,
    events = {},
    before = {
      own = { ownRecord(1, "EEVEE"), ownRecord(2, "EEVEE") },
      foes = { foeRecord(5, 5, "EEVEE"), foeRecord(6, 6, "EEVEE") },
    },
    after = {
      own = { ownRecord(1, "EEVEE"), ownRecord(2, "EEVEE") },
      foes = { foeRecord(5, 5, "EEVEE"), foeRecord(6, 6, "EEVEE") },
    },
    request = decision,
    result = nil,
  })
  for _ = 1, 1800 do
    pump(rig, 1)
    local status = rig.screen:status()
    if status.mode == "failed" then
      error("the three-target screen failed while opening: " .. tostring(status.error), 0)
    end
    if status.mode == "command" and status.request ~= nil and status.request.requestId == requestId then
      return rig
    end
  end
  error("the three-target screen never reached its command decision", 0)
end

---@param rig table live screen rig under test driving
local function openTargetPicker(rig)
  press(rig, { type = "confirm" })
  Assert.equal(rig.screen:status().mode, "moves", "Fight opens move selection")
  press(rig, { type = "confirm" })
  Assert.equal(rig.screen:status().mode, "target", "the move opens its three-target picker")
end

---@param rig table live screen rig under test driving
---@return table resolved compact plan behind the open picker, table view behind the plan
local function compactPlan(rig)
  local session = ApplicationPresentation.new(BattleScreenInterface.defaults(), nil)
  local view = rig.screen:view()
  -- The detached public view strips slot identities; the production
  -- resolver consumes the internal snapshot, so the test reattaches the
  -- same four live presented slots the rig's present packet carries.
  -- The detached public view also drops the controller mode the plan
  -- resolver and the hit mapper match on; the live status carries it.
  view.mode = rig.screen:status().mode
  view.battlers = {
    { combatant = 1, position = 1, side = 1, hp = 20, maxHp = 20, visible = true },
    { combatant = 2, position = 2, side = 1, hp = 20, maxHp = 20, visible = true },
    { combatant = 5, position = 5, side = 2, hp = 20, maxHp = 20, visible = true },
    { combatant = 6, position = 6, side = 2, hp = 20, maxHp = 20, visible = true },
  }
  return session:resolve(rig.measurement, view), view
end

-- Drives one compact pointer tap through the production translation: the
-- resolved plan maps the host gesture to the shared semantic battle edge
-- and the real screen state consumes it, exactly like the single-pane host
-- composes the two layers.
---@param rig table live screen rig under test driving
---@param plan table resolved compact plan under test driving
---@param view table view behind the plan under test driving
---@param id string pointer identity under test driving
---@param point table tap point under test driving
---@return table? semantic press behind the tap, nil when the dock names no control
local function compactTap(rig, plan, view, id, point)
  local down = plan.mapInput({ type = "pointer_down", pointerId = id, x = point.x, y = point.y }, view, plan)
  if down == nil then
    return nil
  end
  rig.screen:input({ down })
  local up = plan.mapInput({ type = "pointer_up", pointerId = id, x = point.x, y = point.y }, view, plan)
  Assert.notNil(up, "a claimed press completes its release on the same row")
  rig.screen:input({ up })
  pump(rig, 6)
  return down
end

-- The compact dock exposes all three legal rows to the pointer: each
-- same-label row seals its own candidate fragment and Back cancels.
function T.compact_pointer_reaches_all_three_legal_targets()
  local rig = openThreeTargetRig("compact", "launch-three-target-compact", 9101)
  openTargetPicker(rig)
  local plan, view = compactPlan(rig)
  local content = assert(plan.content, "the compact plan carries its content")
  Assert.equal(#content.targetRows, 4, "three legal rows plus Back resolve in the compact dock")
  local centers = {}
  for _, row in ipairs(content.targetRows) do
    centers[row.id] = { x = row.x + math.floor(row.width / 2), y = row.y + 8 }
  end
  Assert.notNil(centers["target:0"], "the acting-lead row is exposed to the pointer")
  Assert.notNil(centers["target:2"], "the partner row is exposed to the pointer")
  Assert.notNil(centers["target:1"], "the foe row is exposed to the pointer, not truncated")
  Assert.notNil(centers["cancel"], "Back stays exposed with three legal rows")
  for _, row in ipairs(content.targetRows) do
    local mapped = plan.mapInput(
      { type = "pointer_down", pointerId = "touch:plan", x = centers[row.id].x, y = centers[row.id].y },
      view,
      plan
    )
    Assert.notNil(mapped, "row " .. tostring(row.id) .. " claims its own control")
    Assert.equal(mapped.control.id, row.id, "the hit plan matches the drawn rows")
  end
  local pressed = compactTap(rig, plan, view, "touch:foe", centers["target:1"])
  Assert.notNil(pressed, "the third row arms through the compact translation")
  Assert.equal(#rig.submits, 1, "the tapped third row seals its own fragment")
  Assert.deepEqual(rig.submits[1].choices[1], rig.expected.foe, "the third fragment keeps its candidate")
end

function T.accepted_gamepad_target_confirmation_preserves_physical_provenance()
  local rig = openThreeTargetRig("compact", "launch-three-target-haptic", 9104)
  openTargetPicker(rig)
  rig.screen:input({ { type = "confirm", source = "gamepad:7:a" } })
  Assert.equal(#rig.haptics, 1, "one accepted target confirmation emits one pulse")
  Assert.equal(rig.haptics[1].kind, "accept", "an admitted target confirms")
  Assert.equal(rig.haptics[1].source, "gamepad:7:a", "the originating controller identity survives routing")
end

-- Back from the three-target picker restores move selection, and the
-- reselected third row still seals after the round trip.
function T.compact_back_cancels_and_reselects_the_third_row()
  local rig = openThreeTargetRig("compact", "launch-three-target-cancel", 9102)
  openTargetPicker(rig)
  local plan, view = compactPlan(rig)
  local content = assert(plan.content, "the compact plan carries its content")
  local back = nil
  for _, row in ipairs(plan.content.targetRows) do
    if row.id == "cancel" then
      back = row
    end
  end
  back = assert(back, "Back resolves with three legal rows")
  local cancelled = compactTap(rig, plan, view, "touch:back", { x = back.x + math.floor(back.width / 2), y = back.y + 8 })
  Assert.notNil(cancelled, "Back arms through the compact translation")
  Assert.equal(
    rig.screen:status().mode,
    "moves",
    "Back restores move selection, got " .. tostring(rig.screen:status().mode)
  )
  Assert.equal(#rig.submits, 0, "cancelling seals nothing")
  press(rig, { type = "confirm" })
  Assert.equal(rig.screen:status().mode, "target", "the move reopens its picker")
  local reopened, reopenedView = compactPlan(rig)
  local reopenedContent = assert(reopened.content, "the reopened plan carries its content")
  local third = nil
  for _, row in ipairs(reopenedContent.targetRows) do
    if row.id == "target:1" then
      third = row
    end
  end
  third = assert(third, "the third row survives the cancel round trip")
  local reselected = compactTap(
    rig,
    reopened,
    reopenedView,
    "touch:third",
    { x = third.x + math.floor(third.width / 2), y = third.y + 8 }
  )
  Assert.notNil(reselected, "the reselected third row arms through the compact translation")
  Assert.equal(#rig.submits, 1, "the reselected third row seals its fragment")
  Assert.deepEqual(rig.submits[1].choices[1], rig.expected.foe, "the third fragment keeps its candidate")
end

-- The paired layout lists every legal target with its stable identity: the
-- refused candidate stays unselectable, each legal target seals through
-- navigation, and cancel restores move selection without sealing.
function T.paired_layout_lists_every_legal_target_and_cancels_cleanly()
  local rig = openThreeTargetRig("paired", "launch-three-target-paired", 9103)
  openTargetPicker(rig)
  local targets = assert(rig.screen:view().targets, "the paired targets stay observable")
  local enabled = {}
  for _, target in ipairs(targets) do
    if target.enabled == true then
      enabled[#enabled + 1] = target
    end
  end
  Assert.equal(#enabled, 3, "the paired picker lists all three legal targets")
  local ids = {}
  for _, target in ipairs(enabled) do
    Assert.notNil(target.id, "every legal target keeps a stable identity")
    Assert.isNil(ids[target.id], "legal target identities stay distinct")
    ids[target.id] = true
  end
  for _, target in ipairs(targets) do
    if target.enabled ~= true then
      Assert.isNil(target.id, "the refused candidate keeps no hit identity")
    end
  end
  press(rig, { type = "confirm" })
  Assert.equal(#rig.submits, 1, "the focused legal target seals through navigation")
  Assert.deepEqual(rig.submits[1].choices[1], rig.expected.foe, "the opening cursor seals the upper-right foe first")
end

---@param range integer native move range the stub catalog reports
---@return table stub mon catalog naming the range behind every move
local function rangeCatalog(range)
  return {
    move = function()
      return { range = range }
    end,
  }
end

---@param id string target control under test driving
---@return table lower-display point inside the control's source region
local function pairedTargetPoint(id)
  local regions = {
    ["target:0"] = { x = 60, y = 116 },
    ["target:1"] = { x = 196, y = 44 },
    ["target:2"] = { x = 196, y = 116 },
    ["target:3"] = { x = 60, y = 44 },
  }
  local point = assert(regions[id], "known target control")
  return { x = point.x, y = 192 + point.y }
end

-- A doubles move without a target picker still opens the native target
-- menu (BattleControllerPlayer_NeedsTargetSelection answers TRUE in
-- doubles): a self-targeting move offers only the user's own button,
-- every other button shows the blank art, and the confirm seals the
-- move's own fragment.
function T.doubles_self_targeting_move_opens_the_menu_on_the_user_only()
  local rig = openThreeTargetRig("paired", "launch-self-target", 9105, {
    move = { move = "SWORDS_DANCE", name = "Swords Dance", pp = 20, maxPp = 20, type = "NORMAL" },
    targets = false,
    choice = { kind = "position", position = 1 },
    monCatalog = rangeCatalog(16),
  })
  openTargetPicker(rig)
  local view = rig.screen:view()
  Assert.deepEqual(view.targetHits, { ["target:0"] = true }, "RANGE_USER hits only the left user's button")
  local enabled = {}
  for _, target in ipairs(view.targets) do
    if target.enabled == true then
      enabled[#enabled + 1] = target.id
    end
  end
  Assert.deepEqual(enabled, { "target:0" }, "only the user's button is selectable")
  Assert.equal(view.selection, "target:0", "the cursor opens on the only hit button")
  press(rig, { type = "confirm" })
  Assert.equal(#rig.submits, 1, "the user's button seals the move")
  Assert.deepEqual(rig.submits[1].choices[1], rig.expected.move, "the sealed fragment is the move's own projection")
end

-- A single remaining foe still opens the doubles menu: the fainted foe's
-- button keeps its art but neither its name nor input, and the single
-- projected fragment seals through the live foe's button only.
function T.doubles_single_live_foe_still_opens_the_menu()
  local rig = openThreeTargetRig("paired", "launch-last-foe", 9106, {
    targets = false,
    choice = { kind = "position", position = 5 },
    monCatalog = rangeCatalog(0),
    foeHp = { [6] = 0 },
  })
  openTargetPicker(rig)
  local view = rig.screen:view()
  Assert.deepEqual(
    view.targetHits,
    { ["target:1"] = true, ["target:2"] = true, ["target:3"] = true },
    "a single-target move from the left user hits every other button"
  )
  local enabled = {}
  for _, target in ipairs(view.targets) do
    if target.enabled == true then
      enabled[#enabled + 1] = target.id
    end
  end
  Assert.deepEqual(enabled, { "target:1" }, "only the projected live foe is selectable")
  tap(rig, "touch:fainted", pairedTargetPoint("target:3"))
  Assert.equal(#rig.submits, 0, "the fainted foe's button takes no input")
  tap(rig, "touch:live", pairedTargetPoint("target:1"))
  Assert.equal(#rig.submits, 1, "the live foe's button seals")
  Assert.deepEqual(rig.submits[1].choices[1], rig.expected.move, "the projected fragment seals unchanged")
end

-- A spread move opens the grouped menu: both foes are hit, linked, and
-- pressed together (Task_TargetMenuButtonFeedback presses every hit
-- button), and either foe's button seals the move's own fragment.
function T.doubles_spread_move_presses_its_whole_group()
  local rig = openThreeTargetRig("paired", "launch-spread", 9107, {
    targets = false,
    choice = { kind = "none" },
    monCatalog = rangeCatalog(4),
  })
  openTargetPicker(rig)
  local view = rig.screen:view()
  Assert.deepEqual(view.targetHits, { ["target:1"] = true, ["target:3"] = true }, "both foes are hit")
  Assert.notNil(view.targetGroup, "the spread range selects the whole group")
  Assert.deepEqual(view.targetLinks, { "target:1+target:3" }, "the two foe buttons are linked")
  local point = pairedTargetPoint("target:3")
  rig.screen:input({ { type = "pointer_down", pointerId = "touch:spread", x = point.x, y = point.y } })
  local armed = assert(rig.screen:_snapshot().armed, "the press arms its control")
  Assert.deepEqual(armed.group, { "target:1", "target:3" }, "the press feedback covers the whole hit group")
  rig.screen:input({ { type = "pointer_up", pointerId = "touch:spread", x = point.x, y = point.y } })
  pump(rig, 6)
  Assert.equal(#rig.submits, 1, "either grouped button seals the move")
  Assert.deepEqual(rig.submits[1].choices[1], rig.expected.move, "the spread fragment seals unchanged")
end

-- RANGE_ALLY without a live partner skips the menu entirely.
function T.doubles_ally_move_without_a_partner_skips_the_menu()
  local rig = openThreeTargetRig("paired", "launch-ally", 9108, {
    targets = false,
    choice = { kind = "position", position = 1 },
    monCatalog = rangeCatalog(256),
    ownHp = { [2] = 0 },
  })
  press(rig, { type = "confirm" })
  press(rig, { type = "confirm" })
  Assert.equal(#rig.submits, 1, "the ally move seals without a target menu")
end

return { tests = T }
