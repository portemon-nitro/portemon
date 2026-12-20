-- Safari battles through the production field composition: pacing the
-- zone grass launches a real encounter battle whose offered actions
-- are the safari set, bait and rock move the native stage state
-- without spending balls, ball throws spend the visit counter exactly
-- once per throw, a plain run ends the battle with every ball
-- unspent, and every published packet view carries that same counter
-- from the opening through a throw. The render trap stays active
-- throughout.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldBattleDriver = require("tests.acceptance.support.FieldBattleDriver")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map:173",
      "map-data:173",
      "map:357",
      "map-data:357",
      "script-member:119",
      "script-member:120",
      "script-member:262",
      "message-bank:135",
      "message-bank:435",
      "message-bank:427",
      "message-bank:3",
    },
    tags = { "field", "safari", "battle", "acceptance" },
  },
  tests = {},
}

for index = 20, 91 do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "field-cell:212-" .. index
end
for _, index in ipairs({ 0, 1, 2, 3, 4, 5, 9, 10, 14, 15, 16, 17, 18, 19 }) do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "field-cell:212-" .. index
end

local INTERIOR = "MAP_SAFARI_ZONE_ENTRANCE_INTERIOR"
local EXTERIOR = "MAP_SAFARI_ZONE_ENTRANCE_EXTERIOR"

---@param fn fun(game: table)
local function withGame(fn)
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = INTERIOR, fieldX = 4, fieldZ = 5, facing = "north" },
        profile = { money = 3000, trainerId = 0 },
        worldState = FieldEventState.new(),
      })
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = INTERIOR,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.isNil(
      game.runtime.errorText,
      "the production field must remain healthy: " .. tostring(game.runtime.errorText)
    )
    Assert.equal(game:renderAttempts(), 0, "the safari battle journey must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function pressActionKey(game)
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
end

local function pressDirectionKey(game, direction)
  game.runtime:press(direction)
  game:step()
  game.runtime:release(direction)
end

local function fieldReady(game, snapshot)
  return not snapshot.fieldLocked
    and not snapshot.dialogue.modal
    and snapshot.transition.phase == "idle"
    and snapshot.mapEntryStage == nil
end

local function enterZone(game)
  if game.runtime.monService:partyCount() == 0 then
    Assert.isTrue(
      game.runtime.monService:giveMon({ species = "CHIKORITA", level = 5 }),
      "setup lead joins through the live mon owner"
    )
  end
  game:pressAction()
  for _ = 1, 1200 do
    local snapshot = game:snapshot()
    if snapshot.mapSymbol == EXTERIOR and game.runtime.safariZone:isActive() and fieldReady(game, snapshot) then
      return
    end
    local choice = game:contextChoiceStatus()
    if choice ~= nil and choice.state == "active" then
      if choice.selected ~= 0 then
        pressDirectionKey(game, (choice.selected or 0) < 0 and "south" or "north")
      else
        pressActionKey(game)
      end
    elseif snapshot.dialogue.modal then
      pressActionKey(game)
    else
      game:step()
    end
  end
  error("timed out entering the safari zone", 0)
end

local function activeBattle(game)
  local coordinator = game.runtime.battleCoordinator
  return coordinator ~= nil and coordinator:activeBattle() or nil
end

-- Launches a safari battle through the runtime's own encounter
-- attempt entry (the same call the committed-step hook makes with
-- the visit's slots for the player's area cell and time band), then
-- admits it through the coordinator's headless launch route with
-- the step-admit safari capture context. The harness boots the
-- runtime without the application host's presented-battle factory,
-- so the presented step-admit route cannot launch here; walking
-- the small grass patches also commits too few grass steps in
-- bounded ticks. The tile rolling itself is covered at the
-- encounter-service layer.
---@param game table
---@return table battle the launched battle application lifetime
local function huntEncounter(game)
  local rt = game.runtime
  game:moveTo({ fieldX = 40, fieldZ = 70 })
  local zone = rt.safariZone
  for _ = 1, 900 do
    if not rt.battleCoordinator:hasBattleWork() then
      break
    end
    game:step()
  end
  local prepared = nil
  local debugCounts = {}
  local debugErr = nil
  for attempt = 1, 4000 do
    if attempt % 100 == 0 then
      game:step()
    end
    if rt.errorText ~= nil then
      error("the field faulted while hunting: " .. tostring(rt.errorText), 0)
    end
    if rt.battleCoordinator:hasBattleWork() or rt.pendingEncounterId ~= nil then
      game:step()
    end
    local leadFacts = rt:_encounterLeadFacts()
    local timeOfDay = rt:_encounterTimeOfDay()
    local okAttempt, result = pcall(function()
      return rt:attemptEncounter({
        eventId = 9100 + attempt,
        mapId = 91,
        method = "safari",
        movement = "step",
        modifiers = {
          radio = "none",
          swarm = false,
          locomotion = "walk",
          veryTallGrass = false,
          facing = rt.player.facing,
          repel = false,
          repelSteps = 0,
          leadAbility = leadFacts.leadAbility,
          leadNature = leadFacts.leadNature,
          leadGender = leadFacts.leadGender,
          followActive = false,
          safari = {
            slots = zone:encounterSlots(zone:areaIndexAt(rt.player.fieldX, rt.player.fieldZ), "land", timeOfDay),
            tileMethod = "grass",
          },
        },
        lead = leadFacts.lead,
        firstAlive = leadFacts.firstAlive,
        environment = { weather = "none" },
        timeOfDay = timeOfDay,
        playerProfile = rt.playerData.profile,
      })
    end)
    if not okAttempt then
      debugErr = debugErr or tostring(result)
    elseif type(result) == "table" then
      local key = tostring(result.kind) .. "/" .. tostring(result.reason)
      debugCounts[key] = (debugCounts[key] or 0) + 1
    end
    if okAttempt and type(result) == "table" and result.kind == "prepared" then
      prepared = result
      break
    end
    -- Stepping between attempts can itself commit a grass step that
    -- prepares through the same runtime entry; the headless harness has
    -- no presented factory to admit it, so consume it here instead of
    -- letting the pending record block every later direct attempt.
    if rt.pendingEncounterId ~= nil then
      prepared = { encounter = rt:consumePendingEncounter() }
      break
    end
  end
  if not prepared then
    local parts = {}
    for k, v in pairs(debugCounts) do
      parts[#parts + 1] = k .. "=" .. v
    end
    error(
      "setup: no safari encounter prepared through the runtime attempt entry ("
        .. table.concat(parts, " ")
        .. ", firstErr: "
        .. tostring(debugErr)
        .. ")",
      0
    )
  end
  local details = rt:wildLaunchDetails(prepared.encounter)
  details.captureContext = zone:admitBattle()
  local coordinator = rt.battleCoordinator
  coordinator:clearReceipt()
  coordinator:launchBattle({ kind = "wild", details = details })
  for _ = 1, 900 do
    local battle = activeBattle(game)
    if battle ~= nil then
      return battle
    end
    if rt.errorText ~= nil then
      error("the field faulted while launching: " .. tostring(rt.errorText), 0)
    end
    game:step()
  end
  error("setup: the prepared safari encounter never launched a battle", 0)
end

---@param battle table
---@param requestId string
---@return table<string, boolean> offered enabled option ids
local function offeredOptions(battle, requestId)
  local options = assert(battle:decisionOptions(requestId), "the opening decision projects its options")
  local offered = {}
  for _, option in ipairs(options.actors[1].choices) do
    offered[option.id] = option.enabled == true
  end
  return offered
end

function T.tests.safari_battle_offers_bait_rock_and_ball_and_spends_only_balls_thrown()
  withGame(function(game)
    enterZone(game)
    local zone = game.runtime.safariZone
    local partyBefore = game.runtime.monService:partyCount()
    local battle = huntEncounter(game)
    Assert.equal(zone:safariBalls(), 30, "the encounter itself spends no ball")

    local opening = FieldBattleDriver.waitForLaunch(game, "the safari battle opens", 600)
    game:advanceUntil("the safari decision opens", function()
      local status = opening:status()
      return status.phase == "running" and status.request ~= nil
    end, 900)
    local status = opening:status()
    local offered = offeredOptions(opening, status.request.requestId)
    Assert.isTrue(offered["safari:throw_bait"] == true, "bait is offered as an enabled safari action")
    Assert.isTrue(offered["safari:throw_rock"] == true, "rock is offered as an enabled safari action")
    Assert.isTrue(offered["item:SAFARI_BALL:2"] == true, "the safari ball is offered at the opposing foe, never the own lead")
    Assert.isNil(offered["item:SAFARI_BALL:1"], "the own lead is never a safari ball target")
    Assert.isTrue(offered["safari:watch"] ~= true, "watch is the foe-side selection, never a player offer")
    for id, enabled in pairs(offered) do
      Assert.isFalse(
        enabled and tostring(id):find("attack", 1, true) ~= nil,
        "no strike is offered enabled in a safari battle"
      )
      Assert.isFalse(
        enabled and tostring(id):find("POTION", 1, true) ~= nil,
        "no bag serving is offered enabled in a safari battle"
      )
    end

    -- The foe may flee after bait or rock before a ball is thrown;
    -- hunt again and continue the same action sequence until rock,
    -- bait, and at least one ball have all been submitted.
    local ballThrows = 0
    local sequence = { "throw_rock", "throw_bait", "throw_ball" }
    local sequenceIndex = 1
    local battles = 0
    while sequenceIndex <= #sequence and battles < 4 do
      battles = battles + 1
      if battles > 1 then
        huntEncounter(game)
      end
      FieldBattleDriver.drive(game, function(request)
        local actor = assert(request.actors[1], "the decision addresses its lead")
        if actor.combatant ~= 1 then
          return { actor = actor, kind = "confirm", payload = { action = "watch" } }
        end
        local action = sequence[sequenceIndex] or "throw_ball"
        sequenceIndex = sequenceIndex + 1
        if action == "throw_ball" then
          ballThrows = ballThrows + 1
          return {
            actor = actor,
            kind = "item",
            payload = {
              item = "SAFARI_BALL",
              target = { kind = "combatant", combatant = FieldBattleDriver.FOE_POSITION },
            },
          }
        end
        return { actor = actor, kind = "confirm", payload = { action = action } }
      end)
    end
    Assert.isTrue(sequenceIndex > #sequence, "rock, bait, and a ball were all submitted across the battles")
    Assert.isTrue(ballThrows >= 1, "at least one ball was thrown before the field was released")
    Assert.equal(zone:safariBalls(), 30 - ballThrows, "the visit counter spends exactly once per submitted ball throw")
    local partyAfter = game.runtime.monService:partyCount()
    Assert.isTrue(
      partyAfter >= partyBefore and partyAfter <= partyBefore + battles,
      "each battle settles with at most one joined catch"
    )
    for slot = partyBefore, partyAfter - 1 do
      local caught = game.runtime.monService:partyMon(slot)
      Assert.equal(
        caught.origin.trainerId,
        game.runtime.playerData.profile.trainerId,
        "every caught mon carries this trainer's provenance"
      )
    end
    Assert.isTrue(zone:isActive(), "the visit continues after the battle unless the last ball settled it")
  end)
end

-- Records every packet the production battle publishes at the
-- presentation port: the port is a true host boundary, so recording
-- it changes nothing the kernel, zone, or session ever compute.
local function recordingPresentation(packets)
  return {
    enter = function()
      return true
    end,
    present = function(packet)
      packets[#packets + 1] = packet
    end,
    ready = function()
      return true
    end,
    leave = function()
      return true
    end,
    dispose = function() end,
  }
end

function T.tests.a_plain_run_ends_the_safari_battle_with_every_ball_unspent()
  withGame(function(game)
    enterZone(game)
    local zone = game.runtime.safariZone
    huntEncounter(game)
    local partyBefore = game.runtime.monService:partyCount()
    FieldBattleDriver.drive(game, function(request)
      local actor = assert(request.actors[1], "the decision addresses its lead")
      if actor.combatant ~= 1 then
        return { actor = actor, kind = "confirm", payload = { action = "watch" } }
      end
      return { actor = actor, kind = "run", payload = {} }
    end)
    Assert.equal(zone:safariBalls(), 30, "running spends no ball")
    Assert.equal(game.runtime.monService:partyCount(), partyBefore, "running joins no catch")
    Assert.isTrue(zone:isActive(), "the visit continues after a plain run")
  end)
end

-- The published presentation views carry the visit counter at event
-- time: the opening packets already name the full stock, bait and mud
-- packets keep it, and the ball throw moves the presented count by
-- exactly one, landing on the same counter the zone settles.
function T.tests.safari_battle_packets_carry_the_ball_counter_from_opening_through_a_throw()
  withGame(function(game)
    enterZone(game)
    local zone = game.runtime.safariZone
    local packets = {}
    game.runtime.battleCoordinator:attachBattlePresentation(recordingPresentation(packets))
    huntEncounter(game)
    game:advanceUntil("the opening safari packets publish", function()
      return #packets > 0
    end, 600)
    Assert.equal(packets[1].after.safariBalls, 30, "the opening packet view carries the full ball counter")
    Assert.equal(packets[1].before.safariBalls, 30, "the opening before view carries the full ball counter")

    local sequence = { "throw_bait", "throw_rock", "throw_ball" }
    local sequenceIndex = 1
    local battles = 0
    while sequenceIndex <= #sequence and battles < 4 do
      battles = battles + 1
      if battles > 1 then
        huntEncounter(game)
      end
      FieldBattleDriver.drive(game, function(request)
        local actor = assert(request.actors[1], "the decision addresses its lead")
        if actor.combatant ~= 1 then
          return { actor = actor, kind = "confirm", payload = { action = "watch" } }
        end
        local action = sequence[sequenceIndex]
        sequenceIndex = sequenceIndex + 1
        if action == nil then
          return { actor = actor, kind = "run", payload = {} }
        end
        if action == "throw_ball" then
          return {
            actor = actor,
            kind = "item",
            payload = {
              item = "SAFARI_BALL",
              target = { kind = "combatant", combatant = FieldBattleDriver.FOE_POSITION },
            },
          }
        end
        return { actor = actor, kind = "confirm", payload = { action = action } }
      end)
    end
    Assert.isTrue(sequenceIndex > #sequence, "bait, mud, and a ball were all submitted across the battles")

    local presented = {}
    for _, packet in ipairs(packets) do
      Assert.isTrue(
        type(packet.before.safariBalls) == "number" and packet.before.safariBalls % 1 == 0,
        "every published before view carries an integer ball counter"
      )
      Assert.isTrue(
        type(packet.after.safariBalls) == "number" and packet.after.safariBalls % 1 == 0,
        "every published after view carries an integer ball counter"
      )
      if presented[#presented] ~= packet.after.safariBalls then
        presented[#presented + 1] = packet.after.safariBalls
      end
    end
    Assert.equal(presented[1], 30, "the presented counter opens at the full stock")
    for index = 2, #presented do
      Assert.equal(
        presented[index],
        presented[index - 1] - 1,
        "the presented counter drops by exactly one per spent ball, never on bait or mud"
      )
    end
    Assert.equal(
      presented[#presented],
      zone:safariBalls(),
      "the last presented counter lands on the settled visit counter"
    )
  end)
end

return T
