-- The playable contest journey through the retail reception gates:
-- weekday and consent gating, registration into the live hunt, the
-- hunt menu mask and declined retirement, a real prepared contest
-- encounter caught and kept on the live park tile, the clock-driven
-- time-up judging of the retained catch (nickname, prize, and party
-- restoration), custody through the save gate, same-day refusal, and
-- next-eligible-day re-entry. Boots stop before GPU rendering.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldBattleDriver = require("tests.acceptance.support.FieldBattleDriver")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldState = require("game.hgss.src.field.FieldState")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local LocalClock = require("game.src.LocalClock")
local StartMenuFacts = require("tests.acceptance.support.StartMenuFacts")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map:96",
      "map-data:96",
      "map:102",
      "map-data:102",
      "map:104",
      "map-data:104",
      "map:487",
      "map-data:487",
      "script-member:25",
      "script-member:26",
      "script-member:151",
      "script-member:242",
      "script-member:245",
      "message-bank:62",
      "message-bank:63",
      "message-bank:199",
      "message-bank:246",
      "message-bank:389",
      "message-bank:392",
    },
    tags = { "field", "bug-contest", "acceptance" },
  },
  tests = {},
}

local FLAGS = FieldScriptSymbols.flagsByName
local VARS = FieldScriptSymbols.variablesByName
local CONTEST_MAP = "MAP_NATIONAL_PARK_BUG_CATCHING_CONTEST"

-- 2000-01-01 was a Saturday; the contest runs Tuesday (2), Thursday
-- (4), and Saturday (6) under the Sunday-based weekday numbering.
local MONDAY = { year = 2000, month = 1, day = 3, hour = 12, minute = 0, second = 0 }
local TUESDAY = { year = 2000, month = 1, day = 4, hour = 12, minute = 0, second = 0 }
local THURSDAY = { year = 2000, month = 1, day = 6, hour = 12, minute = 0, second = 0 }

local function withGame(options, fn)
  local now = MONDAY
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = {
          mapSymbol = options.map,
          fieldX = options.fieldX,
          fieldZ = options.fieldZ,
          facing = "north",
        },
        profile = { money = 3000, nationalDex = false, trainerId = 0 },
      })
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = options.map,
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      localClock = LocalClock.new(function()
        return now
      end),
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game, function(moment)
      now = moment
    end)
    Assert.isNil(game.runtime.errorText, "the production field must remain healthy: " .. tostring(game.runtime.errorText))
    Assert.equal(game:renderAttempts(), 0, "the contest journey must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function scriptFaults(game)
  local faults = {}
  for _, record in ipairs(game:recordsNamed("script.error")) do
    local payload = record.payload or {}
    faults[#faults + 1] = tostring(payload.scriptId) .. ": " .. tostring(payload.message)
  end
  return faults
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

-- Drives the running retail script state machine until the caller's
-- semantic predicate holds: confirm presses dismiss modal dialogue,
-- the context choice is walked to the wanted row and confirmed, and
-- plain ticks let movements, fades, and warps settle.
local PRIZE_KEYS = {
  "SUN_STONE",
  "MOON_STONE",
  "FIRE_STONE",
  "THUNDERSTONE",
  "WATER_STONE",
  "LEAF_STONE",
  "SHINY_STONE",
  "DUSK_STONE",
  "DAWN_STONE",
  "OVAL_STONE",
  "EVERSTONE",
  "SITRUS_BERRY",
  "SHED_SHELL",
}

local function prizeTotal(game)
  local total = 0
  for _, item in ipairs(PRIZE_KEYS) do
    total = total + game.runtime.bagService:quantity(item)
  end
  return total
end

-- Submits the naming screen at its OK control, the keyboard path a
-- player takes (the egg-hatch/mon-naming acceptance pattern).
local function submitNaming(game)
  for _ = 1, 6 do
    local status = assert(game.runtime.monNaming:status(), "the naming screen remains active")
    if status.snapshot.cursor.row == 1 then
      break
    end
    game:move("north")
  end
  for _ = 1, 6 do
    local status = assert(game.runtime.monNaming:status(), "the naming screen remains active")
    if status.snapshot.cursor.controlId == "ok" then
      break
    end
    game:move("east")
  end
  local status = assert(game.runtime.monNaming:status(), "the naming screen remains active")
  Assert.equal(status.snapshot.cursor.controlId, "ok", "the naming cursor reaches the OK control")
  game:pressAction()
end

local function driveUntil(game, label, desiredChoice, predicate)
  local named = false
  for _ = 1, 2400 do
    local snapshot = game:snapshot()
    local faults = scriptFaults(game)
    if #faults > 0 then
      error(label .. ": the retail script faulted: " .. faults[1], 0)
    end
    if game.runtime.errorText ~= nil then
      error(label .. ": the field faulted: " .. tostring(game.runtime.errorText), 0)
    end
    if predicate(snapshot) then
      return snapshot
    end
    local choice = game:contextChoiceStatus()
    if game.runtime.monNaming ~= nil and game.runtime.monNaming:isActive() then
      if not named then
        named = true
        -- Type one real glyph (south of the keyboard's A cell is K),
        -- then submit at OK so the retained catch is renamed.
        game:move("south")
        game:pressAction()
      end
      submitNaming(game)
    elseif choice ~= nil and choice.state == "active" then
      if choice.selected ~= desiredChoice then
        pressDirectionKey(game, (choice.selected or 0) < desiredChoice and "south" or "north")
      else
        pressActionKey(game)
      end
    elseif snapshot.dialogue.modal then
      pressActionKey(game)
    else
      game:step()
    end
  end
  local snapshot = game:snapshot()
  error(
    "timed out driving "
      .. label
      .. "; map="
      .. tostring(snapshot.mapSymbol)
      .. " dialogue="
      .. tostring(snapshot.dialogue.modal)
      .. " locked="
      .. tostring(snapshot.fieldLocked)
      .. " foreground="
      .. tostring(snapshot.foregroundScript)
      .. " error="
      .. tostring(game.runtime.errorText),
    0
  )
end

local function fieldReady(game, snapshot)
  return not snapshot.fieldLocked
    and not snapshot.dialogue.modal
    and snapshot.transition.phase == "idle"
    and snapshot.mapEntryStage == nil
end

-- Talks to the reception guard: approaches each object actor in the
-- gatehouse from a neighboring tile and talks until the guard start
-- script is the running foreground and the caller's predicate holds.
-- Other actors' short dialogues settle without the guard foreground
-- and the search moves on to the next candidate.
local function actorKeys(game)
  local keys = {}
  for key in pairs(game:snapshot().actors) do
    keys[#keys + 1] = key
  end
  table.sort(keys)
  return keys
end

local function talkToGuard(game, label, choice, predicate)
  local map = assert(game.runtime.runtimeMap, "the gatehouse map is loaded")
  local mapId = assert(map.mapId, "the gatehouse has a loaded map identity")
  local objects = assert(map.fieldData.events.objects, "the gatehouse exposes its object events")
  local tried = {}
  local lastApproachErr = nil
  for _, event in ipairs(objects) do
    if event.scriptId ~= 0 then
      local actor = game.runtime.actors:getById("map:" .. mapId .. ":object:" .. event.objectEventId)
      if actor ~= nil then
        local position = actor:getFieldPosition()
        local approaches = {
          { fieldX = position.fieldX, fieldZ = position.fieldZ + 1, facing = "north" },
          { fieldX = position.fieldX - 1, fieldZ = position.fieldZ, facing = "east" },
          { fieldX = position.fieldX + 1, fieldZ = position.fieldZ, facing = "west" },
          { fieldX = position.fieldX, fieldZ = position.fieldZ - 1, facing = "south" },
        }
        for _, approach in ipairs(approaches) do
          -- A previous candidate's script may still own the field
          -- between phases; press through it to a fully settled
          -- field before routing, or every approach reads blocked.
          driveUntil(game, label .. " settles before approach", choice, function(current)
            return fieldReady(game, current) and current.foregroundScript == nil
          end)
          local approached, approachErr = pcall(function()
            game:moveTo({ fieldX = approach.fieldX, fieldZ = approach.fieldZ })
          end)
          lastApproachErr = approachErr
          if not approached then
            tried[#tried + 1] = "obj"
              .. tostring(event.objectEventId)
              .. "@"
              .. tostring(event.x)
              .. ","
              .. tostring(event.z)
              .. " -> "
              .. tostring(approach.fieldX)
              .. ","
              .. tostring(approach.fieldZ)
              .. " blocked"
          end
          if approached then
            game:face(approach.facing)
            game:pressAction()
            local sawGuard = false
            local sawScript = false
            local polls = 0
            local foregrounds = {}
            local snapshot = driveUntil(game, label, choice, function(current)
              polls = polls + 1
              local foreground = tostring(current.foregroundScript)
              if current.foregroundScript ~= nil then
                foregrounds[foreground] = true
              end
              if foreground:find("script_001", 1, true) ~= nil or foreground:find("bug_contest_guard", 1, true) ~= nil then
                sawGuard = true
              end
              if current.fieldLocked or current.dialogue.modal or game:contextChoiceStatus() ~= nil then
                sawScript = true
              end
              if sawGuard and predicate(current) then
                return true
              end
              -- A settled non-guard dialogue ends this candidate, as
              -- does a long quiet stretch with no script at all (the
              -- faced actor wandered off the approach tile). Settled
              -- requires the candidate script to have ended: a
              -- transient ready moment between its movements must not
              -- abandon it at its dialogue, trapping the player.
              return fieldReady(game, current)
                and current.foregroundScript == nil
                and ((sawScript and not sawGuard) or polls > 240)
            end)
            local seenNames = {}
            for name in pairs(foregrounds) do
              seenNames[#seenNames + 1] = name
            end
            tried[#tried + 1] = "obj"
              .. tostring(event.objectEventId)
              .. "@"
              .. tostring(approach.fieldX)
              .. ","
              .. tostring(approach.fieldZ)
              .. " fg=["
              .. table.concat(seenNames, "|")
              .. "]"
            if sawGuard then
              return snapshot
            end
          end
        end
      end
    end
  end
  error(
    label
      .. ": no reception guard script ran; tried=["
      .. table.concat(tried, ", ")
      .. "] player=("
      .. tostring(game:snapshot().player.fieldX)
      .. ","
      .. tostring(game:snapshot().player.fieldZ)
      .. ") last approach error="
      .. tostring(lastApproachErr)
      .. " actors="
      .. table.concat(actorKeys(game), ","),
    0
  )
end

local function giveParty(game)
  local mons = game.runtime.monService
  Assert.isTrue(mons:giveMon({ species = "CHIKORITA", level = 9 }), "the first party mon joins")
  Assert.isTrue(mons:giveMon({ species = "TOTODILE", level = 11 }), "the second party mon joins")
  return mons:partyMon(0).personality, mons:partyMon(1).personality
end

local function settled(game)
  return function(snapshot)
    return fieldReady(game, snapshot)
  end
end

local function menuHostPhase(game)
  return game.runtime.applicationHost:status().phase
end

local function openMenu(game)
  game.runtime:pressMenu()
  game:step()
  game.runtime:releaseMenu()
  game:advanceUntil("the field menu opens", function()
    return menuHostPhase(game) == FieldApplicationHost.PHASES.menu
  end, 240)
  local status = game.runtime.applicationHost:status()
  return assert(status.menu, "the open field menu exposes its controller status")
end

local function closeMenu(game)
  game.runtime:pressMenu()
  game:step()
  game.runtime:releaseMenu()
  game:advanceUntil("the field menu closes", function(snapshot)
    return menuHostPhase(game) == FieldApplicationHost.PHASES.closed and fieldReady(game, snapshot)
  end, 240)
end

local function menuAction(status, id)
  for _, action in ipairs(status.actions) do
    if action.id == id then
      return action
    end
  end
  return nil
end

local function cursorActionId(game)
  local status = assert(game.runtime.applicationHost:status().menu)
  for _, action in ipairs(status.actions) do
    if action.position == status.selectedPosition then
      return action.id
    end
  end
  error("the menu cursor resolves to no drawn action", 0)
end

local function activateRetire(game, choice, label)
  local status = openMenu(game)
  local retire = assert(menuAction(status, "vanilla.retire"), "Retire is drawn during the hunt")
  Assert.isTrue(retire.enabled, "Retire is usable during the hunt")
  Assert.isNil(menuAction(status, "vanilla.save"), "Save is absent during the hunt")
  Assert.isNil(menuAction(status, "vanilla.bag"), "Bag is absent during the hunt")
  local state = setmetatable({
    runtime = {
      input = game.runtime.input,
      actionKeys = game.runtime.actionKeys,
      cancelKeys = game.runtime.cancelKeys,
      menuKeys = game.runtime.menuKeys,
    },
  }, FieldState)
  for _ = 1, #status.actions + 1 do
    if cursorActionId(game) == "vanilla.retire" then
      break
    end
    state:keypressed("s")
    game:step()
    state:keyreleased("s")
  end
  Assert.equal(cursorActionId(game), "vanilla.retire", "the menu cursor reaches Retire")
  game.runtime.input:pressAction("key:return")
  game:step()
  game.runtime.input:releaseAction("key:return")
  game:advanceUntil("confirming Retire closes the menu into its script", function()
    return menuHostPhase(game) ~= FieldApplicationHost.PHASES.menu
  end, 240)
  local seenScript = false
  return driveUntil(game, label, choice, function(snapshot)
    if snapshot.fieldLocked or snapshot.dialogue.modal or game:contextChoiceStatus() ~= nil then
      seenScript = true
    end
    -- Settled means the retire/judging script has ended, not merely
    -- a transient ready moment between its phases.
    return seenScript and fieldReady(game, snapshot) and snapshot.foregroundScript == nil
  end)
end

local function contestOwner(game)
  return game.runtime.bugContest
end

local function warpBackToGatehouse(game, gateMapId)
  local warps = assert(
    game.runtime.runtimeMap.fieldData.events.warps,
    "the park map exposes its source warps"
  )
  for _, warp in ipairs(warps) do
    if warp.destinationMapId == gateMapId then
      local warpX = warp.x or warp.fieldX
      local warpZ = warp.z or warp.fieldZ
      local sourceMapId = game:snapshot().mapId
      -- A door warp fires on pressing a gate direction while standing
      -- on its tile; a wrong press steps off and the tile is retaken.
      local function onWarpTile()
        local player = game:snapshot().player
        return player.fieldX == warpX and player.fieldZ == warpZ
      end
      local function reachWarpTile()
        for _ = 1, 3 do
          local reached = pcall(function()
            game:moveTo({ fieldX = warpX, fieldZ = warpZ })
          end)
          if reached and onWarpTile() then
            return true
          end
          -- Wandering park actors can seal the planned route for a
          -- stretch; let them drift and blind-step axis-aligned
          -- toward the tile between route attempts.
          for _ = 1, 40 do
            if onWarpTile() then
              return true
            end
            local player = game:snapshot().player
            if player.fieldX ~= warpX then
              game:move(player.fieldX < warpX and "east" or "west")
            elseif player.fieldZ ~= warpZ then
              game:move(player.fieldZ < warpZ and "south" or "north")
            else
              return true
            end
            local settled = pcall(function()
              game:advanceUntil("the blind step resolves", function(current)
                return current.player.motion == "idle"
              end, 120)
            end)
            if not settled then
              return onWarpTile()
            end
          end
        end
        return onWarpTile()
      end
      for _, direction in ipairs({ "south", "north", "west", "east" }) do
        if game:snapshot().mapId ~= sourceMapId then
          return
        end
        if not onWarpTile() then
          reachWarpTile()
        end
        game:move(direction)
        local crossed = pcall(function()
          game:advanceUntil("the gatehouse warp starts", function(snapshot)
            return snapshot.mapId ~= sourceMapId
          end, 480)
        end)
        if crossed or game:snapshot().mapId ~= sourceMapId then
          return
        end
      end
      error("no gatehouse door direction crossed into the gatehouse", 0)
    end
  end
  error("no warp back to the reception gatehouse exists on this map", 0)
end

-- Picks one real prepared contest encounter through the runtime's
-- own forced-attempt entry, rerolling (releasing each pending
-- record) until the prepared species is in `wanted`, then accepting
-- any prepared species. The caller fixtures the species class; the
-- attempt, pending, and launch admission stay production-owned.
---@param game table
---@param owner table contest session owner
---@param wanted table<string, boolean>? species keys to accept immediately
---@return table? encounter, string? species
local function pickContestEncounter(game, owner, wanted)
  local rt = game.runtime
  -- A prior launch may still own its restoring tail when this hunt
  -- starts (the field-ready snapshot does not wait for its publish);
  -- let it settle so encounter attempts are not guarded off.
  if rt.battleCoordinator:hasBattleWork() then
    game:advanceUntil("prior battle work settles", function()
      return not rt.battleCoordinator:hasBattleWork()
    end, 2400)
  end
  local lastAttempt = "none"
  local function attempt()
    if rt.pendingEncounter ~= nil then
      lastAttempt = "pending:" .. tostring(rt.pendingEncounter.mons[1].mon.species)
      return rt.pendingEncounter
    end
    local result = rt:attemptFieldMoveEncounter("bug_contest", {
      sweetScent = true,
      radio = "none",
      swarm = false,
      bugContest = { slots = owner:encounterSlots() },
    })
    lastAttempt = result ~= nil and (tostring(result.kind) .. "/" .. tostring(result.reason)) or "nil"
    if result ~= nil and result.kind == "prepared" then
      return result.encounter
    end
    return nil
  end
  for _ = 1, 64 do
    local encounter = attempt()
    if encounter ~= nil then
      local species = encounter.mons[1].mon.species
      if wanted == nil or wanted[species] == true then
        return encounter, species
      end
      rt:cancelPendingEncounter()
    end
  end
  for _ = 1, 32 do
    local encounter = attempt()
    if encounter ~= nil then
      return encounter, encounter.mons[1].mon.species
    end
  end
  return nil, nil, lastAttempt
end

-- Hunts one real prepared contest encounter on the live park tile
-- through the runtime's own forced-attempt entry, launches it over
-- the prepared record (the runtime admits the contest context from
-- the pending prepared encounter), throws sport balls through the
-- production battle until the catch pendings its comparison, then
-- completes the stamped choice the presented comparison child would
-- resolve. The comparison art itself is witnessed in the graphics
-- journey; here the retained catch must reach the session.
---@param game table
---@param owner table contest session owner
---@return string caughtSpecies, integer throws sport balls thrown
local function huntContestCatch(game, owner)
  local rt = game.runtime
  -- Deterministic boundary fixture: reroll prepared encounters
  -- (releasing each pending record) until a high-catch-rate species
  -- is prepared, so the leg never hinges on a Pinsir-grade shake
  -- sequence or a fainted lead. Every candidate still comes from
  -- the runtime's own forced-attempt entry.
  local catchable = { CATERPIE = true, WEEDLE = true, PARAS = true, VENONAT = true }
  local totalThrows = 0
  for _ = 1, 3 do
    local encounter = pickContestEncounter(game, owner, catchable)
    Assert.notNil(encounter, "a prepared contest encounter is produced on the live park tile")
    local species = assert(encounter.mons[1].mon.species, "the prepared contest encounter names its species")
    local details = rt:wildLaunchDetails(encounter)
    local launchId = rt:launchBattle({ kind = "wild", details = details })
    FieldBattleDriver.waitForLaunch(game, "the contest battle opens", 900)
    local throws = 0
    FieldBattleDriver.drive(game, function(request)
      local actor = assert(request.actors[1], "the decision addresses its lead")
      if actor.combatant ~= 1 then
        return { actor = actor, kind = "confirm", payload = { action = "watch" } }
      end
      throws = throws + 1
      return {
        actor = actor,
        kind = "item",
        payload = {
          item = "SPORT_BALL",
          target = { kind = "combatant", combatant = FieldBattleDriver.FOE_POSITION },
        },
      }
    end, 9000)
    totalThrows = totalThrows + throws
    Assert.isTrue(throws >= 1, "at least one sport ball was thrown")
    local status = assert(rt:battleStatus(launchId), "the contest launch still owns its status after the battle")
    if status.phase == "contest_choice" then
      local choice = assert(status.contestChoice, "the choice phase exposes its stamped comparison request")
      rt.battleCoordinator:completeContestChoice(launchId, {
        sessionId = choice.sessionId,
        choiceId = choice.choiceId,
        choice = "keep_new",
      })
      game:advanceUntil("the kept catch restores the hunt field", function(snapshot)
        return owner:heldMon() ~= nil and fieldReady(game, snapshot)
      end, 2400)
      return species, totalThrows
    end
    Assert.isTrue(
      owner:canHunt(),
      "a non-catching battle leaves the hunt live to retry (phase="
        .. tostring(status.phase)
        .. ", throws="
        .. tostring(throws)
        .. ")"
    )
    game:advanceUntil("the field settles after the non-catching battle", function(snapshot)
      return fieldReady(game, snapshot)
    end, 2400)
  end
  error("no contest catch pended within three prepared encounters", 0)
end

-- Drives contest battles by throwing sport balls at strong prepared
-- encounters until the session terminates: the lead faints (loss),
-- the final ball misses (balls-up warp), or the final ball catches
-- (balls-up script). Intermediate catches keep the new mon and the
-- hunt continues while balls remain, so termination is certain;
-- the terminal route itself is whichever the throws produce. The
-- covered judging warp and the authored ceremony run from there.
---@param game table
---@param owner table contest session owner
---@return string? keptSpecies the last kept catch, if any
local function huntContestTerminal(game, owner)
  local rt = game.runtime
  local strong = { SCYTHER = true, PINSIR = true }
  local kept = nil
  for _ = 1, 24 do
    Assert.isTrue(owner:isActive() and owner:sportBalls() > 0, "the terminal hunt still owns a live session")
    local encounter, species, pickDetail = pickContestEncounter(game, owner, strong)
    Assert.notNil(
      encounter,
      "a prepared strong contest encounter is produced for the terminal battle (last attempt="
        .. tostring(pickDetail)
        .. ", pendingId="
        .. tostring(rt.pendingEncounterId)
        .. ", battleWork="
        .. tostring(rt.battleCoordinator:hasBattleWork())
        .. ", launch="
        .. tostring(rt.battleCoordinator._battleLaunch and rt.battleCoordinator._battleLaunch.launchId)
        .. "/"
        .. tostring(rt.battleCoordinator._battleLaunch and rt.battleCoordinator._battleLaunch.phase)
        .. ", runtime="
        .. tostring(rt.battleCoordinator.battleRuntime ~= nil)
        .. ")"
    )
    local details = rt:wildLaunchDetails(encounter)
    local launchId = rt:launchBattle({ kind = "wild", details = details })
    FieldBattleDriver.waitForLaunch(game, "the terminal contest battle opens", 900)
    FieldBattleDriver.drive(game, function(request)
      local actor = assert(request.actors[1], "the decision addresses its lead")
      if actor.combatant ~= 1 then
        return { actor = actor, kind = "confirm", payload = { action = "watch" } }
      end
      return {
        actor = actor,
        kind = "item",
        payload = {
          item = "SPORT_BALL",
          target = { kind = "combatant", combatant = FieldBattleDriver.FOE_POSITION },
        },
      }
    end, 9000)
    local status = assert(rt:battleStatus(launchId), "the terminal launch still owns its status")
    if status.phase == "contest_choice" then
      local choice = assert(status.contestChoice, "the choice phase exposes its stamped comparison request")
      local resolved = rt.battleCoordinator:completeContestChoice(launchId, {
        sessionId = choice.sessionId,
        choiceId = choice.choiceId,
        choice = "keep_new",
      })
      kept = species
      if resolved.kind == "ended" then
        return kept
      end
      game:advanceUntil("the kept catch restores the hunt field", function(snapshot)
        return fieldReady(game, snapshot)
      end, 2400)
    else
      return kept
    end
  end
  return kept
end

-- One full gate journey: non-contest weekday refusal, declined consent,
-- accepted registration, the hunt menu and declined retirement, a
-- retained catch judged at time-up with its prize, same-day refusal,
-- and next-day re-entry finished through a confirmed retirement.
local function gateJourney(options)
  withGame(options, function(game, setNow)
    local firstPersonality, secondPersonality = giveParty(game)
    local money = game.runtime.playerData.profile.money
    Assert.isNil(contestOwner(game), "no contest owner exists before registration")
    Assert.notNil(game.runtime:captureGameSave(), "ordinary saving works before any contest")

    talkToGuard(game, "a non-contest weekday ends at the guard", 0, settled(game))
    Assert.isNil(contestOwner(game), "a non-contest weekday admits no session")
    Assert.equal(game.runtime.monService:partyCount(), 2, "a weekday refusal changes no party")

    setNow(TUESDAY)
    talkToGuard(game, "declined consent ends at the guard", 1, settled(game))
    Assert.isNil(contestOwner(game), "declined consent admits no session")
    Assert.equal(game.runtime.monService:partyCount(), 2, "declined consent changes no party")
    Assert.equal(game.runtime.playerData.profile.money, money, "the gate charges nothing")

    talkToGuard(game, "accepted consent registers the hunt", 0, function(snapshot)
      return snapshot.mapSymbol == CONTEST_MAP and contestOwner(game) ~= nil and fieldReady(game, snapshot)
    end)
    local owner = assert(contestOwner(game), "registration publishes the session owner")
    Assert.isTrue(owner:isActive(), "registration opens custody")
    Assert.equal(game.runtime.monService:partyCount(), 1, "registration reduces the live party to the lead")
    Assert.equal(
      game.runtime.monService:partyMon(0).personality,
      firstPersonality,
      "the live lead is the first able party mon"
    )
    Assert.isTrue(game.runtime.eventState:isFlagSet(FLAGS.FLAG_BUG_CONTEST_ACTIVE), "registration raises the contest flag")
    Assert.isTrue(game.runtime.eventState:isFlagSet(FLAGS.FLAG_UNK_996), "registration raises the live-hunt flag")
    Assert.equal(game.runtime.eventState:getVar(VARS.VAR_UNK_4118), 1, "registration marks the live phase")
    Assert.isNil(game.runtime:captureGameSave(), "no save captures during custody")

    -- The contest header and the ordinary park header share one matrix:
    -- walking the hunt must never admit the ordinary header's actors
    -- over the contest field, where they would draw with no collision
    -- or interaction on this map.
    game:move(options.gateMapId == 102 and "north" or "west")
    game:move(options.gateMapId == 102 and "north" or "west")
    game:move(options.gateMapId == 102 and "north" or "west")
    for _ = 1, 240 do
      game:step()
    end
    Assert.isFalse(game.runtime.actors:holdsMap(96), "the ordinary park header never holds actors over the contest field")
    for _, record in ipairs(game.runtime.actors:drawRecords(0)) do
      Assert.isTrue(
        record.actorId:sub(1, 7) ~= "map:96:",
        "no ordinary-park actor draws over the contest field: " .. record.actorId
      )
    end

    StartMenuFacts.grant(game, {
      "FLAG_GOT_POKEDEX",
      "FLAG_GOT_STARTER",
      "FLAG_GOT_BAG",
      "FLAG_GOT_POKEGEAR",
      "FLAG_GOT_TRAINER_CARD",
      "FLAG_GOT_SAVE_BUTTON",
      "FLAG_GOT_OPTIONS_BUTTON",
    })
    activateRetire(game, 1, "declined retirement keeps the hunt")
    Assert.notNil(contestOwner(game), "declined retirement keeps custody")
    Assert.equal(game:snapshot().mapSymbol, CONTEST_MAP, "declined retirement stays in the hunt")

    local caughtSpecies, throws = huntContestCatch(game, owner)
    Assert.equal(owner:sportBalls(), 20 - throws, "each throw spends exactly one sport ball")
    Assert.equal(assert(owner:heldMon()).species, caughtSpecies, "the session retains the caught mon")
    Assert.equal(game.runtime.monService:partyCount(), 1, "the kept catch stays out of the live party during custody")
    Assert.isNil(game.runtime:captureGameSave(), "custody still blocks saving with the kept catch")
    Assert.equal(game:snapshot().mapSymbol, CONTEST_MAP, "the kept catch restores the hunt field")
    local prizesBeforeJudging = prizeTotal(game)

    setNow({ year = 2000, month = 1, day = 4, hour = 12, minute = 19, second = 0 })
    game:step()
    game:step()
    Assert.equal(owner:timeLeft(), 1, "nineteen elapsed minutes leave the final minute")
    setNow({ year = 2000, month = 1, day = 4, hour = 12, minute = 20, second = 0 })
    game:step()
    driveUntil(game, "time-up judging settles the day", 0, function(snapshot)
      return contestOwner(game) == nil and fieldReady(game, snapshot)
    end)
    Assert.isTrue(
      game.runtime.eventState:isFlagSet(FLAGS.FLAG_DAILY_DID_BUG_CONTEST),
      "judging records the contest for the day"
    )
    Assert.isFalse(game.runtime.eventState:isFlagSet(FLAGS.FLAG_UNK_996), "judging clears the live-hunt flag")
    Assert.equal(game.runtime.monService:partyCount(), 3, "finishing restores the party and places the kept catch")
    Assert.equal(game.runtime.monService:partyMon(0).personality, firstPersonality, "the lead row restores")
    Assert.equal(game.runtime.monService:partyMon(1).personality, secondPersonality, "the partner row restores")
    local placed = game.runtime.monService:partyMon(2)
    Assert.equal(placed.species, caughtSpecies, "the retained catch is placed after the restored party")
    Assert.notNil(placed.nickname, "the judging naming screen renamed the retained catch")
    Assert.equal(prizeTotal(game), prizesBeforeJudging + 1, "judging grants exactly one prize")
    local prizesAfterFirstJudging = prizeTotal(game)
    Assert.notNil(game.runtime:captureGameSave(), "saving works again after restoration")

    -- Freeze autonomous park actors so the walk back to the
    -- reception door routes deterministically.
    for mapId in pairs(game.runtime.actors.maps) do
      for _, actor in ipairs(game.runtime.actors:actorsOf(mapId)) do
        game.runtime.actors:setMovementType(actor.actorId, "stationary")
      end
    end
    warpBackToGatehouse(game, options.gateMapId)
    game:waitForFieldEntry()
    talkToGuard(game, "a same-day return is refused", 0, settled(game))
    Assert.isNil(contestOwner(game), "the daily flag blocks a second same-day contest")

    setNow(THURSDAY)
    for _ = 1, 10 do
      game:step()
    end
    talkToGuard(game, "the next eligible day registers again", 0, function(snapshot)
      return snapshot.mapSymbol == CONTEST_MAP and contestOwner(game) ~= nil and fieldReady(game, snapshot)
    end)
    Assert.notNil(contestOwner(game), "the next eligible day admits a fresh contest")
    if options.terminalLoss == true then
      -- Terminal route: contest battles fought to a loss, spent
      -- final ball, or final-ball catch warp covered to the
      -- authored judging ceremony and leave the field usable.
      local keptSpecies = huntContestTerminal(game, assert(contestOwner(game)))
      driveUntil(game, "the terminal judging settles the day", 0, function(snapshot)
        return contestOwner(game) == nil and fieldReady(game, snapshot)
      end)
      Assert.isTrue(
        game.runtime.eventState:isFlagSet(FLAGS.FLAG_DAILY_DID_BUG_CONTEST),
        "the terminal contest records its day"
      )
      local expectedCount = keptSpecies ~= nil and 4 or 3
      Assert.equal(
        game.runtime.monService:partyCount(),
        expectedCount,
        "terminal judging restores the party and any kept catch"
      )
      Assert.equal(game.runtime.monService:partyMon(0).personality, firstPersonality, "the lead row restores")
      Assert.equal(game.runtime.monService:partyMon(1).personality, secondPersonality, "the partner row restores")
      if keptSpecies ~= nil then
        Assert.equal(
          game.runtime.monService:partyMon(3).species,
          keptSpecies,
          "the terminal route keeps its last catch beside the restored party"
        )
      end
      Assert.equal(prizeTotal(game), prizesAfterFirstJudging + 1, "the terminal finish grants its prize once")
      Assert.notNil(game.runtime:captureGameSave(), "saving works again after the terminal judging")
    else
      activateRetire(game, 0, "confirmed retirement judges through the native script")
      Assert.isNil(contestOwner(game), "confirmed retirement closes custody through judging")
      Assert.isTrue(
        game.runtime.eventState:isFlagSet(FLAGS.FLAG_DAILY_DID_BUG_CONTEST),
        "the retired contest records its day"
      )
      Assert.equal(
        game.runtime.monService:partyCount(),
        3,
        "retirement restores the original party including the retained catch"
      )
      Assert.equal(prizeTotal(game), prizesAfterFirstJudging + 1, "the second finish grants its prize once")
    end
  end)
end

function T.tests.route_35_gate_registers_and_the_full_day_closes_through_native_judging()
  gateJourney({
    map = "MAP_ROUTE_35_NATIONAL_PARK_POKEATHALON_GATEHOUSE",
    fieldX = 21,
    fieldZ = 5,
    gateMapId = 102,
  })
end

function T.tests.route_36_gate_registers_and_the_full_day_closes_through_native_judging()
  gateJourney({
    map = "MAP_ROUTE_36_NATIONAL_PARK_GATEHOUSE",
    fieldX = 5,
    fieldZ = 5,
    gateMapId = 104,
    terminalLoss = true,
  })
end

return T
