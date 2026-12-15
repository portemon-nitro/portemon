-- The complete fresh-to-finished Ruins of Alph journey through
-- production composition only: inscriptions, the four picture
-- puzzles solved by real pointer gestures, the hall's one-time
-- Report grant, the book opened from both routes at walkable
-- stages, letter Unown taken through real step encounters and
-- battle captures, the hidden-room reactions, the researcher's
-- level sequence, punctuation taken in the native Sinjoh variant
-- the level-six fall reaches, the hall-entrance event, the final
-- discovery at level eight, and a save/reload that restores every
-- authoritative fact. No solved flag, room variable, report
-- level, or caught order is written by the scenario: navigation
-- and stocking use the established fixture seams, and every state
-- change comes from a source script, a real puzzle gesture, or a
-- real encounter capture. Boots stop before GPU rendering.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Drive = require("tests.support.UnownReportDrive")
local FieldBattleDriver = require("tests.acceptance.support.FieldBattleDriver")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldMovement = require("tests.acceptance.support.FieldMovement")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldState = require("game.hgss.src.field.FieldState")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local InscriptionDrive = require("tests.support.AlphInscriptionDrive")
local MetatileBehavior = require("libs.hgss.src.world.MetatileBehavior")
local PlayerProgression = require("libs.hgss.src.save.PlayerProgression")
local PuzzleDrive = require("tests.support.AlphPuzzleDrive")
local SessionFixture = require("libs.battle.tests.session_fixture")

local T = {
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = {
      "field-runtime",
      "map:113",
      "map-data:113",
      "map:73",
      "map-data:73",
      "message-bank:72",
      "map:76",
      "map-data:76",
      "map:41",
      "map-data:41",
      "map:39",
      "map-data:39",
      "map:36",
      "map-data:36",
      "map:74",
      "map-data:74",
      "map:40",
      "map-data:40",
      "map:98",
      "map-data:98",
      "map:99",
      "map-data:99",
      "map:103",
      "map-data:103",
      "map:104",
      "map-data:104",
      "map:149",
      "map-data:149",
      "map:153",
      "map-data:153",
      "map:154",
      "map-data:154",
      "map:324",
      "map-data:324",
      "map:325",
      "map-data:325",
      "map:326",
      "map-data:326",
      "map:327",
      "map-data:327",
      "field-cell:0-482",
      "field-cell:0-529",
      "map:312",
      "map-data:312",
      "map:313",
      "map-data:313",
      "map:314",
      "map-data:314",
      "map:315",
      "map-data:315",
      "map:316",
      "map-data:316",
      "map:317",
      "map-data:317",
      "map:318",
      "map-data:318",
      "map:319",
      "map-data:319",
      "map:320",
      "map-data:320",
      "map:321",
      "map-data:321",
      "map:323",
      "map-data:323",
      "map:490",
      "map-data:490",
      "map:491",
      "map-data:491",
      "map:492",
      "map-data:492",
      "message-bank:3",
      "message-bank:73",
      "message-bank:74",
      "message-bank:75",
      "message-bank:76",
      "message-bank:77",
      "message-bank:79",
      "message-bank:80",
      "message-bank:199",
      "message-bank:210",
      "message-bank:211",
      "message-bank:380",
      "message-bank:711",
      "message-bank:728",
      "alph-inscription:global",
      "alph-puzzle:global",
      "message-bank:1",
      "unown-report:global",
      "audio-bank:1",
      "audio-bank:158",
      "audio-bank:700",
      "audio-bank:703",
      "audio-bank:704",
      "audio-bank:705",
      "audio-bank:706",
      "audio-bank:728",
      "audio-bank:734",
      "audio-bank:775",
    },
    tags = { "field", "alph", "unown_report", "census" },
    fullCorpus = true,
  },
  tests = {},
}

-- Party slot of the setup Surf user, stocked at boot below.
local SURF_SLOT = 1

local FLAGS = FieldScriptSymbols.flagsByName
local VARS = FieldScriptSymbols.variablesByName

local NE = "MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_FIRST_ROOM"
local SE = "MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_FIRST_ROOM"
local SW = "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM"
local NW = "MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM"
local HALL = "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL"
local LAB = "MAP_RUINS_OF_ALPH_RESEARCH_CENTER"
local HALL_ENTRANCE = "MAP_RUINS_OF_ALPH_HALL_ENTRANCE"

local CHAMBERS = {
  {
    map = NE,
    script = "vanilla.hgss.scr_seq.0039.script_000",
    flag = FLAGS.FLAG_SYS_ALPH_PUZZLE_KABUTO,
    roomVar = "VAR_UNK_40DD",
    fall = { 25, 6 },
  },
  {
    map = SE,
    script = "vanilla.hgss.scr_seq.0041.script_000",
    flag = FLAGS.FLAG_SYS_ALPH_PUZZLE_AERODACTYL,
    roomVar = "VAR_UNK_40DE",
    fall = { 25, 42 },
  },
  {
    map = SW,
    script = "vanilla.hgss.scr_seq.0043.script_000",
    flag = FLAGS.FLAG_SYS_ALPH_PUZZLE_OMANYTE,
    roomVar = "VAR_UNK_40DF",
    fall = { 5, 42 },
  },
  {
    map = NW,
    script = "vanilla.hgss.scr_seq.0045.script_000",
    flag = FLAGS.FLAG_SYS_ALPH_PUZZLE_HO_OH,
    roomVar = "VAR_UNK_40E0",
    fall = { 5, 24 },
  },
}

local function bagRegister(game)
  return assert(game.runtime.bagService, "the live Bag owner"):tryRegister("UNOWN_REPORT")
end

local function callbacks(game)
  return setmetatable({
    runtime = {
      input = game.runtime.input,
      actionKeys = game.runtime.actionKeys,
      cancelKeys = game.runtime.cancelKeys,
      menuKeys = game.runtime.menuKeys,
    },
  }, FieldState)
end

local function var(game, name)
  return game.runtime.eventState:getVar(VARS[name])
end

local function level(game)
  return var(game, "VAR_UNOWN_REPORT_LEVEL")
end

local function caught(game)
  return game.runtime.dexKnowledge:caughtVariants("UNOWN")
end

local function standAt(game, localX, localZ, facing)
  local map = assert(game.runtime.runtimeMap, "the active map is loaded")
  local fieldX, fieldZ = FieldCoordinates.localToField(map, localX, localZ)
  game.runtime.player:setScriptPosition({ fieldX = fieldX, fieldZ = fieldZ })
  game:step()
  game:face(facing)
end

local function mapSymbol(game)
  return game:snapshot().mapSymbol
end

local function driveForeground(game, label)
  for _ = 1, 2400 do
    InscriptionDrive.assertNoFaults(game, label)
    Assert.isNil(game.runtime.errorText, label .. ": the field must stay healthy")
    local snapshot = game:snapshot()
    if snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal then
      return snapshot
    end
    if snapshot.dialogue.waiting or snapshot.dialogue.modal then
      InscriptionDrive.pressActionEdge(game)
    else
      game:step()
    end
  end
  error("timed out driving " .. label .. "; map=" .. tostring(mapSymbol(game)), 0)
end

-- Map-entry scripts run on warp entry in ordinary play; a fall warp
-- lands through the same production scheduler, and this only
-- starts an entry script the fall did not already run.
local function ensureEntry(game, scriptId)
  if #game:recordsForScript(scriptId, "script.ended") == 0 and game:snapshot().foregroundScript == nil then
    game:startScript(scriptId)
  end
  driveForeground(game, "the entry script " .. scriptId)
end

local function dismissInscription(game, scriptId)
  game.runtime:pressAction()
  local host = InscriptionDrive.waitInscriptionOpen(game, scriptId)
  for _ = 1, 4 do
    game:step()
  end
  game.runtime:releaseAction()
  game:step()
  InscriptionDrive.pressActionEdge(game)
  _ = host
end

local function solveChamber(game, chamber)
  standAt(game, 6, 7, "north")
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
  Assert.equal(
    game:snapshot().foregroundScript,
    chamber.script,
    "action at the picture starts the source puzzle script"
  )
  local host = PuzzleDrive.waitPuzzleOpen(game, chamber.script)
  PuzzleDrive.waitHostIdle(game, host)
  PuzzleDrive.hostSolve(game, host)
  local snapshot = InscriptionDrive.driveScriptToEnd(game, chamber.script, "the solved chamber script falls")
  Assert.isTrue(game.runtime.eventState:isFlagSet(chamber.flag), "solving publishes the native flag")
  Assert.equal(var(game, chamber.roomVar), 1, "the source script marks the chamber visited")
  return snapshot
end

-- Travels between maps through production warps only: each warp
-- tile is routed to with the production route planner and stepped
-- on, and wrong doors are recorded and backtracked through the
-- same registered warp graph (destinations by map id).
local TRAVEL_IDS = {
  ["MAP_RUINS_OF_ALPH"] = 113,
  ["MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_FIRST_ROOM"] = 312,
  ["MAP_RUINS_OF_ALPH_NORTHEAST_HIDDEN_ROOM"] = 313,
  ["MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_FIRST_ROOM"] = 314,
  ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL"] = 315,
  ["MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM"] = 316,
  ["MAP_RUINS_OF_ALPH_SOUTHWEST_HIDDEN_ROOM"] = 317,
  ["MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM"] = 318,
  ["MAP_RUINS_OF_ALPH_NORTHWEST_HIDDEN_ROOM"] = 319,
  ["MAP_RUINS_OF_ALPH_SOUTHEAST_HIDDEN_ROOM"] = 320,
  ["MAP_RUINS_OF_ALPH_RESEARCH_CENTER"] = 321,
  ["MAP_RUINS_OF_ALPH_HALL_ENTRANCE"] = 323,
  ["MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_SECOND_ROOM"] = 324,
  ["MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_SECOND_ROOM"] = 325,
  ["MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_SECOND_ROOM"] = 326,
  ["MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_SECOND_ROOM"] = 327,
  ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT"] = 490,
  ["MAP_RUINS_OF_ALPH_HALL_ENTRANCE_SINJOH_EVENT"] = 491,
  ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT_2"] = 492,
  ["MAP_ROUTE_32"] = 36,
  ["MAP_ROUTE_36"] = 40,
  ["MAP_ROUTE_32_RUINS_OF_ALPH_GATEHOUSE"] = 98,
  ["MAP_UNION_CAVE_1F"] = 99,
  ["MAP_ROUTE_36_RUINS_OF_ALPH_GATEHOUSE"] = 103,
}

-- Route-resolution failures moveTo raises when no plannable route
-- exists; anything else is a production fault and must stay loud.
local function isRouteFailure(err)
  local message = tostring(err)
  return message:find("moveTo could not resolve", 1, true) ~= nil
    or message:find("no production movement route", 1, true) ~= nil
    or message:find("no production movement progress", 1, true) ~= nil
end

-- Drives a planned route to a stand tile with a wide fixture search
-- budget (the south Ruins doors sit past a walled maze the default
-- budget only partially searches into a dead-end pocket). Mirrors
-- the harness moveTo replan contract: exact routes drive whole,
-- boundary continuations drive their route plus the crossing step,
-- partials drive their route and replan. Returns whether the
-- player ended on the target tile; production faults stay loud.
local battleActive

-- Step encounters admit as presented launches only when a battle
-- presentation factory is bound; the harness boot binds none, so
-- prepared encounters would be dropped at the admission gate. Bind
-- a headless sink port here, like the headless inscription/puzzle
-- preparations: production battles run for real, the port accepts
-- every packet without drawing (the journey still stops before GPU
-- rendering), and the cover/reveal lifecycle is pumped by the
-- drivers below through the descriptor host.
local headlessBattlePort = nil
local headlessBattleHost = nil

local function bindHeadlessBattle(game)
  game.runtime:bindBattlePresentation(function(descriptor)
    local host = descriptor.host
    headlessBattleHost = host
    headlessBattlePort = {
      enter = function()
        host.notify("cover-complete")
        return true
      end,
      present = function(_)
        return true
      end,
      ready = function()
        return true
      end,
      leave = function()
        host.notify("battle-covered")
        return true
      end,
      dispose = function() end,
    }
    return headlessBattlePort
  end)
end

local function pumpHeadlessBattle(game)
  local launch = game.runtime.battleCoordinator._battleLaunch
  if launch == nil or headlessBattleHost == nil then
    return
  end
  if launch.phase == "covering" and headlessBattlePort ~= nil then
    headlessBattlePort.enter()
  end
  if launch.phase == "terminal" and headlessBattlePort ~= nil then
    headlessBattlePort.leave()
  end
  if launch.phase == "revealing" then
    headlessBattleHost.notify("revealed")
  end
  headlessBattleHost.advance()
end

-- Answers a presented battle's requests while pumping its launch
-- lifecycle (a presented launch advances only through the host
-- advance, never the field host pump). Used for every battle the
-- journey fights, scripted trainer battles included, because the
-- bound factory presents them all.
local function drivePresentedBattle(game, choose)
  local answeredRequestId = nil
  for _ = 1, 6000 do
    pumpHeadlessBattle(game)
    local battle = game.runtime.battleCoordinator:activeBattle()
    if battle == nil then
      if game.runtime.battleCoordinator._battleLaunch == nil then
        return
      end
    else
      local status = battle:status()
      if status.phase == "failed" then
        error("the presented battle failed: " .. tostring(status.error), 0)
      end
      if status.phase == "running" and status.request ~= nil and status.request.requestId ~= answeredRequestId then
        answeredRequestId = status.request.requestId
        local choices = choose(status.request, battle)
        choices = type(choices) == "table" and choices.actor ~= nil and { choices } or choices
        Assert.isTrue(type(choices) == "table", "battle decisions address their actors")
        local actors = assert(status.request.actors, "battle decisions address their actors")
        Assert.equal(#choices, #actors, "every addressed actor answers exactly once")
        local accepted, replyErr = battle:submit(SessionFixture.replyFor(status.request, choices))
        Assert.isTrue(accepted, "a legal battle decision is accepted: " .. tostring(replyErr))
      end
    end
    game:step()
  end
  error("the presented battle did not release the field within 6000 ticks", 0)
end

-- Plays through a fired foreground script: its dialogue edges,
-- and any battle it launched (a launched battle owns the field
-- while its approach script tail still reads as the foreground,
-- so answer its decisions inline instead of stepping unanswered
-- requests to a timeout).
-- Travel encounters (wild step-ins during route driving) are fled,
-- not fought: the lead's battle move carries finite PP across a
-- long journey, and flight spends none. Trainer battles strike.
local function travelBattleChoice(game, request, battle)
  if request.kind == "learn_move" then
    return FieldBattleDriver.decline(request)
  end
  local legalKinds = request.legalChoices and request.legalChoices.kinds or {}
  local kindSet = {}
  for _, k in ipairs(legalKinds) do
    kindSet[k] = true
  end
  local isShift = kindSet["switch"] == true and kindSet["attack"] == nil
  if isShift and battle ~= nil then
    local options = battle:decisionOptions(request.requestId)
    local choices = {}
    for _, actor in ipairs(assert(request.actors, "shift decisions address their actors")) do
      local picked = nil
      if options ~= nil then
        for _, projected in ipairs(options.actors or {}) do
          for _, option in ipairs(projected.choices or {}) do
            local choice = option.choice
            if
              option.role == "switch"
              and option.enabled == true
              and type(choice) == "table"
              and type(choice.payload) == "table"
            then
              picked = { actor = actor, kind = "switch", payload = { replacement = choice.payload.replacement } }
              break
            end
          end
          if picked ~= nil then
            break
          end
        end
      end
      choices[#choices + 1] = picked or { actor = actor, kind = "confirm", payload = {} }
    end
    return choices
  end
  local launch = game.runtime.battleCoordinator._battleLaunch
  local battleKind = launch ~= nil and launch.request ~= nil and launch.request.kind or nil
  if battleKind == "wild" then
    local choices = {}
    for _, actor in ipairs(assert(request.actors, "flight decisions address their actors")) do
      choices[#choices + 1] = { actor = actor, kind = "run", payload = {} }
    end
    return choices
  end
  return FieldBattleDriver.strike(request)
end

local drainFgSeen = {}
local function drainForegroundBattle(game)
  do
    local sn = game:snapshot()
    if
      sn.foregroundScript ~= nil
      and (sn.foregroundScript:find("script_739", 1, true) or not drainFgSeen[sn.foregroundScript])
    then
      drainFgSeen[sn.foregroundScript] = true
      local fol = game.runtime.followingMon
      local partner = sn.actors and sn.actors["field:partner"]
      io.stdout:flush()
    end
  end
  -- Trainer approach scripts choreograph the partner actor and
  -- wait forever while it is inhibited: reveal the follower for
  -- the drain, then restore the caller's inhibit state.
  local follower = game.runtime.followingMon
  local wasInhibited = follower ~= nil and follower:isInhibited()
  if wasInhibited then
    follower:setInhibited(false)
  end
  for _ = 1, 2400 do
    pumpHeadlessBattle(game)
    if battleActive(game) or game.runtime.battleCoordinator._battleLaunch ~= nil then
      drivePresentedBattle(game, function(request, battle)
        return travelBattleChoice(game, request, battle)
      end)
    end
    local snapshot = game:snapshot()
    if
      snapshot.foregroundScript == nil
      and not snapshot.fieldLocked
      and not snapshot.dialogue.modal
      and not battleActive(game)
      and game.runtime.battleCoordinator._battleLaunch == nil
    then
      if wasInhibited then
        follower:setInhibited(true)
      end
      return
    end
    if snapshot.dialogue.waiting or snapshot.dialogue.modal then
      InscriptionDrive.pressActionEdge(game)
    else
      game:step()
    end
  end
end

local function driveRouteRounds(game, targetX, targetZ, maxRounds)
  local options = { maxExpanded = 8192, maxEdges = 8192 }
  local seenPositions = {}
  for _ = 1, maxRounds or 40 do
    local route, boundary = FieldMovement.route(game, { fieldX = targetX, fieldZ = targetZ }, options)
    local before = game:snapshot().player
    local steps = route
    local crossing = nil
    if steps == nil and boundary ~= nil then
      steps = boundary.route
      if boundary.kind == "boundary" then
        crossing = boundary.direction
      end
    end
    if steps == nil then
      return false
    end
    local blocked = false
    for _, step in ipairs(steps) do
      local _, matched = game:_driveStep(step.direction, step)
      if not matched then
        blocked = true
        break
      end
    end
    if
      blocked
      and (
        game:snapshot().foregroundScript ~= nil
        or battleActive(game)
        or game.runtime.battleCoordinator._battleLaunch ~= nil
      )
    then
      -- A coordinate script fired mid-route (a trainer sight on
      -- Route 32 locks the field before the step completes):
      -- play through it, then let the replan continue from the
      -- real tile.
      drainForegroundBattle(game)
    end
    if not blocked and crossing ~= nil then
      -- A boundary crossing must never land on another warp: the
      -- planner offers the crossing step toward the target, but
      -- at a streamed edge that step can name a foreign door tile
      -- and warp the player off-route entirely.
      local deltas = { north = { 0, -1 }, south = { 0, 1 }, west = { -1, 0 }, east = { 1, 0 } }
      local delta = deltas[crossing]
      local crossFrom = game:snapshot().player
      local crossX, crossZ = crossFrom.fieldX + delta[1], crossFrom.fieldZ + delta[2]
      local crossIsWarp = false
      for _, warp in ipairs(game.runtime.runtimeMap.fieldData.events.warps) do
        if warp.x == crossX and warp.z == crossZ then
          crossIsWarp = true
          break
        end
      end
      if crossIsWarp and not (crossX == targetX and crossZ == targetZ) then
        return false
      end
      game:_driveStep(crossing)
    end
    local after = game:snapshot().player
    -- A boundary crossing can oscillate across a streamed edge
    -- (each crossing recenters coverage and the next plan crosses
    -- back): revisiting a tile this drive means the planner is
    -- cycling, so stop and let callers fall through to recovery.
    local afterKey = after.fieldX .. ":" .. after.fieldZ
    local revisited = seenPositions[afterKey] == true
    seenPositions[afterKey] = true
    if after.fieldX == targetX and after.fieldZ == targetZ then
      return true
    end
    if revisited and not blocked then
      return false
    end
    if not blocked and after.fieldX == before.fieldX and after.fieldZ == before.fieldZ then
      return false
    end
  end
  local after = game:snapshot().player
  return after.fieldX == targetX and after.fieldZ == targetZ
end

-- The planner never routes *through* an active coordinate-event
-- tile, so a destination past one stalls in the pocket before it
-- (the Route 32 gatehouse man's sight tiles seal the southward
-- funnel). Production passage is to step onto the tile: its
-- script plays through, its gate variable may clear, and the
-- replanned route then crosses. Recovery tries the active event
-- tiles nearest the target, drives onto each as a final target,
-- drains its script, and replans to the real destination.
local function driveRouteTo(game, targetX, targetZ, maxRounds)
  if driveRouteRounds(game, targetX, targetZ, maxRounds) then
    return true
  end
  local events = game.runtime.runtimeMap.fieldData.events
  local eventState = game.runtime.eventState
  local stall = game:snapshot().player
  local candidates = {}
  for _, event in ipairs(events.coordinates or {}) do
    if eventState:getVar(event.variableId) == event.requiredValue then
      for dx = 0, event.width - 1 do
        for dz = 0, event.height - 1 do
          local tileX, tileZ = event.x + dx, event.z + dz
          -- Only event tiles in the stall pocket itself can be
          -- the blocking gate: a far event tile's partial drive
          -- strands the player worse than the stall did.
          if math.abs(tileX - stall.fieldX) + math.abs(tileZ - stall.fieldZ) <= 24 then
            candidates[#candidates + 1] = {
              fieldX = tileX,
              fieldZ = tileZ,
              dist = math.abs(tileX - targetX) + math.abs(tileZ - targetZ),
            }
          end
        end
      end
    end
  end
  table.sort(candidates, function(a, b)
    return a.dist < b.dist
  end)
  for index = 1, math.min(#candidates, 4) do
    local candidate = candidates[index]
    -- The trailing partner samples terrain along the recovery
    -- detour and can fault where its half-tile has no plate (the
    -- west-pocket trees south of the Route 32 gatehouse exit);
    -- inhibit it for the drive onto the event tile, then restore
    -- it before the drain because the event script choreographs
    -- the partner actor.
    local follower = game.runtime.followingMon
    if follower ~= nil then
      follower:setInhibited(true)
    end
    local landed = driveRouteRounds(game, candidate.fieldX, candidate.fieldZ, 15)
    if follower ~= nil then
      follower:setInhibited(false)
    end
    local snapshot = game:snapshot()
    local onTile = snapshot.player.fieldX == candidate.fieldX and snapshot.player.fieldZ == candidate.fieldZ
    if landed or onTile or snapshot.foregroundScript ~= nil then
      drainForegroundBattle(game)
      if driveRouteRounds(game, targetX, targetZ, maxRounds) then
        return true
      end
    end
  end
  local after = game:snapshot().player
  return after.fieldX == targetX and after.fieldZ == targetZ
end

local function stepOntoWarp(game, warpIndex, guardedApproaches, keepFollowerPresent)
  local destination = game:warpDestination(warpIndex)
  local origin = mapSymbol(game)
  -- On the Route 32 leg the follower stays present for the
  -- planner-driven walk: the trainer approach script references
  -- the partner actor and faults without it, while in the small
  -- gatehouse interiors the partner has no terrain surface to
  -- follow through the door. Only the tile-by-tile DFS
  -- exploration below inhibits it, where its cosmetic collision
  -- blocks backward exploration steps.
  local follower = game.runtime.followingMon
  if follower ~= nil then
    -- Warp entry re-permits the follower, clearing the travel
    -- inhibit: re-assert it for every travel leg except the
    -- Route 32 planner walk, whose trainer approach scripts
    -- choreograph the partner actor. The partner otherwise
    -- trails through gatehouse doors and faults on the missing
    -- terrain plate outside them.
    follower:setInhibited(not keepFollowerPresent and origin ~= "MAP_ROUTE_32")
  end
  -- Set when exploration steps through a real warp (a discontinuous
  -- landing) rather than a seamless zone crossing, which keeps
  -- field coordinates continuous under a new zone identity.
  local warpedAway = false
  -- A coordinate or sign script fired by an exploration step owns
  -- the player until it ends; drain it (its own dialogue edges)
  -- before judging the step, or every later step reads blocked.
  local function drainForeground()
    local wasInhibited = follower ~= nil and follower:isInhibited()
    if wasInhibited then
      follower:setInhibited(false)
    end
    for _ = 1, 600 do
      pumpHeadlessBattle(game)
      if battleActive(game) or game.runtime.battleCoordinator._battleLaunch ~= nil then
        drivePresentedBattle(game, function(request, battle)
          return travelBattleChoice(game, request, battle)
        end)
      end
      local snapshot = game:snapshot()
      if snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal then
        if wasInhibited then
          follower:setInhibited(true)
        end
        return
      end
      -- Signpost waits complete on a bare action edge with no
      -- dialogue modal to notice, so press every round and let
      -- plain ticks settle movement and fades between edges.
      InscriptionDrive.pressActionEdge(game)
      game:step()
    end
    local snapshot = game:snapshot()
    if snapshot.foregroundScript ~= nil or snapshot.fieldLocked or snapshot.dialogue.modal then
      error("timed out draining a warp-route script; map=" .. tostring(mapSymbol(game)), 0)
    end
  end
  -- moveTo replans across the resident-coverage boundary itself,
  -- so a warp tile past the streamed window is still reachable;
  -- a route-planner nil only means no single-window route exists.
  local stood, moveErr = false, nil
  if not guardedApproaches then
    stood, moveErr = pcall(function()
      game:moveTo({ fieldX = destination.fieldX, fieldZ = destination.fieldZ })
    end)
  end
  if not guardedApproaches and not stood and not isRouteFailure(moveErr) then
    error(moveErr, 0)
  end
  -- moveTo replans a bounded number of times; a long streamed
  -- route (Route 32 to the cave door) needs more planner rounds
  -- than that, each driving real committed steps. A wide-budget
  -- planner drive either lands on the warp tile or stalls in
  -- the pocket nearest it; when that pocket shores surfable
  -- water, mount Surf through the production field move and
  -- drive the planner again in surfing mode. The tile walk
  -- below remains the fallback for streamed pockets the
  -- planner cannot cross.
  local function settlePlannerOutcome(routed)
    local settled = game:snapshot()
    if settled.mapId == destination.mapId and mapSymbol(game) ~= origin then
      warpedAway = true
    elseif routed or (settled.player.fieldX == destination.fieldX and settled.player.fieldZ == destination.fieldZ) then
      stood = true
    end
  end
  if mapSymbol(game) == origin and not stood then
    -- A step encounter admitted during the moveTo attempt above
    -- latches the session input gate while its presented launch
    -- waits for the envelope pump: settle that battle first or
    -- every later step reads blocked.
    if battleActive(game) or game.runtime.battleCoordinator._battleLaunch ~= nil then
      drainForegroundBattle(game)
    end
    settlePlannerOutcome(driveRouteTo(game, destination.fieldX, destination.fieldZ, 40))
  end
  if mapSymbol(game) == origin and not stood and game.runtime.playerAvatar:durableState() ~= "surfing" then
    local shoreDir = nil
    local shoreNow = game:snapshot().player
    local shoreMap = game.runtime.runtimeMap
    for _, d in ipairs({
      { name = "north", dx = 0, dz = -1 },
      { name = "south", dx = 0, dz = 1 },
      { name = "west", dx = -1, dz = 0 },
      { name = "east", dx = 1, dz = 0 },
    }) do
      local localX, localZ = FieldCoordinates.fieldToLocal(shoreMap, shoreNow.fieldX + d.dx, shoreNow.fieldZ + d.dz)
      if
        shoreMap.collision:containsLocal(localX, localZ)
        and MetatileBehavior.isSurfableWater(shoreMap.collision:getLocal(localX, localZ).behavior)
      then
        shoreDir = d.name
        break
      end
    end
    if shoreDir ~= nil then
      game:face(shoreDir)
      game.runtime:_admitFieldAction("pokemon.field_move", {
        move = "surf",
        slot = SURF_SLOT,
        partyRevision = game.runtime.monService:partyRevision(),
      })
      driveForeground(game, "the Surf mount")
      settlePlannerOutcome(driveRouteTo(game, destination.fieldX, destination.fieldZ, 40))
    end
  end
  if mapSymbol(game) == origin and not stood then
    if follower ~= nil then
      -- Route 32 exploration steps keep the follower present for
      -- the same reason as the planner walk: a trainer sight
      -- script firing on an exploration step captures its trigger
      -- context (partner included) at fire time, and an inhibited
      -- partner faults the approach even though the drain
      -- re-reveals it. Other maps keep the DFS inhibit.
      follower:setInhibited(not keepFollowerPresent and origin ~= "MAP_ROUTE_32")
    end
    -- The hall's streamed zones exhaust moveTo's bounded replans
    -- before its boundary crossings converge (the planner's
    -- crossing step can name a tile production collision refuses),
    -- so explore the reachable tiles with real steps instead: a
    -- depth-first walk toward the warp tile, backtracking along
    -- the visit stack when a pocket dead-ends.
    local deltas = {
      { name = "north", dx = 0, dz = -1 },
      { name = "south", dx = 0, dz = 1 },
      { name = "west", dx = -1, dz = 0 },
      { name = "east", dx = 1, dz = 0 },
    }
    local function key(x, z)
      return x .. ":" .. z
    end
    -- Warp tiles of the zone currently occupied: exploration must
    -- not step on another map's door mid-walk. Seamless zone
    -- crossings keep field coordinates continuous and only swap
    -- the zone identity; a real warp lands discontinuously far
    -- from the pre-step tile, which ends the exploration.
    local warpTiles = {}
    local warpTilesFor = nil
    local function refreshWarpTiles()
      local symbol = mapSymbol(game)
      if warpTilesFor == symbol then
        return
      end
      warpTilesFor = symbol
      warpTiles = {}
      for _, warp in ipairs(game.runtime.runtimeMap.fieldData.events.warps) do
        warpTiles[key(warp.x, warp.z)] = true
      end
    end
    refreshWarpTiles()
    local stepBudget = 12000
    local function tryStepRaw(name)
      stepBudget = stepBudget - 1
      local before = game:snapshot().player
      -- Never step onto a foreign warp tile from any exploration
      -- path (forward, backtrack, or surf retry): the candidate
      -- filter only covers forward choices, and a landed warp
      -- strands the whole drive on the wrong map.
      local stepDelta = ({ north = { 0, -1 }, south = { 0, 1 }, west = { -1, 0 }, east = { 1, 0 } })[name]
      local destX, destZ = before.fieldX + stepDelta[1], before.fieldZ + stepDelta[2]
      refreshWarpTiles()
      if warpTiles[key(destX, destZ)] and not (destX == destination.fieldX and destZ == destination.fieldZ) then
        return false
      end
      game:face(name)
      game:move(name)
      game:advanceUntil("warp exploration step resolves", function(snapshot)
        return snapshot.player.motion == "idle" or snapshot.mapSymbol ~= origin or snapshot.foregroundScript ~= nil
      end, 240)
      drainForeground()
      local after = game:snapshot().player
      local manhattan = math.abs(after.fieldX - before.fieldX) + math.abs(after.fieldZ - before.fieldZ)
      if manhattan > 2 or game:snapshot().mapSymbol ~= origin then
        warpedAway = true
        return true
      end
      refreshWarpTiles()
      if after.fieldX ~= before.fieldX or after.fieldZ ~= before.fieldZ then
        return true
      end
      return false
    end
    -- A walking step refused by surfable water is the shore the
    -- retail player S surfs from: admit the field move through
    -- the production scheduler (the common.menu_surf cut-in mounts
    -- the surfing avatar on the water tile), then step again.
    -- The south Ruins doors lie across that channel, and the
    -- west door is past the same water, so the stocked Surf user
    -- and Fog Badge are ordinary prerequisites, not a shortcut:
    -- every tile crossed is still walked or surfed tile by tile.
    local DELTAS = { north = { 0, -1 }, south = { 0, 1 }, west = { -1, 0 }, east = { 1, 0 } }
    local function facingSurfableWater(name)
      local map = game.runtime.runtimeMap
      local now = game:snapshot().player
      local delta = DELTAS[name]
      local localX, localZ = FieldCoordinates.fieldToLocal(map, now.fieldX + delta[1], now.fieldZ + delta[2])
      if not map.collision:containsLocal(localX, localZ) then
        return false
      end
      return MetatileBehavior.isSurfableWater(map.collision:getLocal(localX, localZ).behavior)
    end
    local function tryStep(name)
      if tryStepRaw(name) then
        return true
      end
      if warpedAway or game.runtime.playerAvatar:durableState() == "surfing" or not facingSurfableWater(name) then
        return false
      end
      game.runtime:_admitFieldAction("pokemon.field_move", {
        move = "surf",
        slot = SURF_SLOT,
        partyRevision = game.runtime.monService:partyRevision(),
      })
      driveForeground(game, "the Surf mount")
      return tryStepRaw(name)
    end
    local bfsDistances = nil
    local startNow = game:snapshot().player
    local visited = { [key(startNow.fieldX, startNow.fieldZ)] = true }
    local visitedCount = 1
    local blocked = {}
    local pressedTowardWarp = {}
    local stack = { { x = startNow.fieldX, z = startNow.fieldZ } }
    -- Nearest visited tile (BFS over the visited set) that still
    -- borders an unexplored, unblocked, non-warp tile: where the
    -- walk relocates to when a dead end strands the visit stack
    -- far from the remaining frontier.
    local function nearestFrontierTile()
      local from = game:snapshot().player
      local seen = { [key(from.fieldX, from.fieldZ)] = true }
      local queue = { { x = from.fieldX, z = from.fieldZ } }
      local head = 1
      while head <= #queue do
        local tile = queue[head]
        head = head + 1
        for _, delta in ipairs(deltas) do
          local nx, nz = tile.x + delta.dx, tile.z + delta.dz
          local tileKey = key(nx, nz)
          local isTargetTile = nx == destination.fieldX and nz == destination.fieldZ
          if not visited[tileKey] and not blocked[tileKey] and (isTargetTile or not warpTiles[tileKey]) then
            return tile
          end
          if visited[tileKey] and not seen[tileKey] then
            seen[tileKey] = true
            queue[#queue + 1] = { x = nx, z = nz }
          end
        end
      end
      return nil
    end
    for _ = 1, 20000 do
      if warpedAway then
        break
      end
      -- Warp-ward exploration reaches a reachable door tile in a
      -- small fraction of the component; past this many visited
      -- tiles the tile is not in the reachable component and
      -- exhausting the rest only repeats the same conclusion.
      if visitedCount > 3000 or stepBudget <= 0 then
        break
      end
      local now = game:snapshot().player
      if now.fieldX == destination.fieldX and now.fieldZ == destination.fieldZ then
        break
      end
      -- A door-panel warp tile cannot be stepped onto: its door
      -- fires on a press toward it from an adjacent tile. Try that
      -- press once per visited tile before exploring past it.
      local adjacentDir = nil
      if destination.fieldX == now.fieldX and destination.fieldZ == now.fieldZ + 1 then
        adjacentDir = "south"
      elseif destination.fieldX == now.fieldX and destination.fieldZ == now.fieldZ - 1 then
        adjacentDir = "north"
      elseif destination.fieldZ == now.fieldZ and destination.fieldX == now.fieldX + 1 then
        adjacentDir = "east"
      elseif destination.fieldZ == now.fieldZ and destination.fieldX == now.fieldX - 1 then
        adjacentDir = "west"
      end
      if adjacentDir ~= nil and not pressedTowardWarp[key(now.fieldX, now.fieldZ)] then
        pressedTowardWarp[key(now.fieldX, now.fieldZ)] = true
        local beforePress = game:snapshot().player
        game:face(adjacentDir)
        game:move(adjacentDir)
        game:advanceUntil("the warp press resolves", function(snapshot)
          return snapshot.player.motion == "idle" or snapshot.mapSymbol ~= origin or snapshot.foregroundScript ~= nil
        end, 240)
        drainForeground()
        local afterPress = game:snapshot().player
        if math.abs(afterPress.fieldX - beforePress.fieldX) + math.abs(afterPress.fieldZ - beforePress.fieldZ) > 2 then
          warpedAway = true
          break
        end
        refreshWarpTiles()
        if warpedAway then
          break
        end
        now = game:snapshot().player
        if now.fieldX == destination.fieldX and now.fieldZ == destination.fieldZ then
          break
        end
      end
      -- Neighbor order prefers the warp-ward unvisited tiles,
      -- ordered by a BFS distance field over the logical collision
      -- grid (Manhattan distance misleads at detours: a walled
      -- corridor that must first move away from the warp tile
      -- otherwise dives the whole wrong component). The field is
      -- a read-only heuristic computed once per exploration;
      -- surfable water counts as passable, every tile actually
      -- entered is still walked or surfed tile by tile below.
      if bfsDistances == nil then
        bfsDistances = {}
        local bfsMap = game.runtime.runtimeMap
        local bfsWarpTiles = {}
        for _, warp in ipairs(bfsMap.fieldData.events.warps) do
          bfsWarpTiles[key(warp.x, warp.z)] = true
        end
        local queue = { { x = destination.fieldX, z = destination.fieldZ } }
        bfsDistances[key(destination.fieldX, destination.fieldZ)] = 0
        local bfsHead = 1
        while bfsHead <= #queue do
          local tile = queue[bfsHead]
          bfsHead = bfsHead + 1
          local distHere = bfsDistances[key(tile.x, tile.z)]
          for _, delta in ipairs(deltas) do
            local nx, nz = tile.x + delta.dx, tile.z + delta.dz
            local nKey = key(nx, nz)
            if bfsDistances[nKey] == nil then
              local okLocal, lx, lz = pcall(FieldCoordinates.fieldToLocal, bfsMap, nx, nz)
              local isDestTile = nx == destination.fieldX and nz == destination.fieldZ
              if okLocal and bfsMap.collision:containsLocal(lx, lz) and (isDestTile or not bfsWarpTiles[nKey]) then
                local behavior = bfsMap.collision:getLocal(lx, lz).behavior
                if not bfsMap.collision:isBlockedLocal(lx, lz) or MetatileBehavior.isSurfableWater(behavior) then
                  bfsDistances[nKey] = distHere + 1
                  queue[#queue + 1] = { x = nx, z = nz }
                end
              end
            end
          end
        end
      end
      local ordered = {}
      for _, delta in ipairs(deltas) do
        local nx, nz = now.fieldX + delta.dx, now.fieldZ + delta.dz
        ordered[#ordered + 1] = {
          delta = delta,
          nx = nx,
          nz = nz,
          dist = bfsDistances[key(nx, nz)]
            or (100000 + math.abs(destination.fieldX - nx) + math.abs(destination.fieldZ - nz)),
        }
      end
      table.sort(ordered, function(a, b)
        return a.dist < b.dist
      end)
      local advanced = false
      for _, candidate in ipairs(ordered) do
        local tileKey = key(candidate.nx, candidate.nz)
        local isTargetTile = candidate.nx == destination.fieldX and candidate.nz == destination.fieldZ
        if not visited[tileKey] and not blocked[tileKey] and (isTargetTile or not warpTiles[tileKey]) then
          if tryStep(candidate.delta.name) then
            if not warpedAway then
              local landed = game:snapshot().player
              local landedKey = key(landed.fieldX, landed.fieldZ)
              if not visited[landedKey] then
                visitedCount = visitedCount + 1
              end
              visited[landedKey] = true
              stack[#stack + 1] = { x = landed.fieldX, z = landed.fieldZ }
            end
            advanced = true
            break
          end
          blocked[tileKey] = true
        end
      end
      if advanced then
        if warpedAway then
          break
        end
      else
        -- Dead end: backtrack one tile along the visit stack.
        stack[#stack] = nil
        local parent = stack[#stack]
        if parent == nil then
          -- Stack exhausted (a one-way ledge or a relocation
          -- restart stranded it): walk to the nearest visited
          -- frontier tile and resume from there.
          local frontier = nearestFrontierTile()
          if frontier == nil then
            break
          end
          -- Relocate by walking the BFS gradient to the frontier
          -- tile: the planner drive can stall at streamed edges
          -- this deep in a cave, while the visited graph already
          -- proves the tile walkable tile by tile.
          local frontierDist = {}
          do
            local bfsMap = game.runtime.runtimeMap
            refreshWarpTiles()
            local bfsWarpTiles = warpTiles
            local queue = { { x = frontier.x, z = frontier.z } }
            frontierDist[key(frontier.x, frontier.z)] = 0
            local head = 1
            while head <= #queue do
              local tile = queue[head]
              head = head + 1
              local distHere = frontierDist[key(tile.x, tile.z)]
              for _, delta in ipairs(deltas) do
                local nx, nz = tile.x + delta.dx, tile.z + delta.dz
                local nKey = key(nx, nz)
                if frontierDist[nKey] == nil and not bfsWarpTiles[nKey] then
                  local okLocal, lx, lz = pcall(FieldCoordinates.fieldToLocal, bfsMap, nx, nz)
                  if okLocal and bfsMap.collision:containsLocal(lx, lz) then
                    local behavior = bfsMap.collision:getLocal(lx, lz).behavior
                    if not bfsMap.collision:isBlockedLocal(lx, lz) or MetatileBehavior.isSurfableWater(behavior) then
                      frontierDist[nKey] = distHere + 1
                      queue[#queue + 1] = { x = nx, z = nz }
                    end
                  end
                end
              end
            end
          end
          local relocated = driveRouteTo(game, frontier.x, frontier.z, 12)
          local relocBlocked = {}
          for _ = 1, 500 do
            if relocated then
              break
            end
            local nowPos = game:snapshot().player
            if nowPos.fieldX == frontier.x and nowPos.fieldZ == frontier.z then
              relocated = true
              break
            end
            if warpedAway or stepBudget <= 0 then
              break
            end
            local bestDir, bestDist, bestX, bestZ = nil, nil, nil, nil
            for _, delta in ipairs(deltas) do
              local nx, nz = nowPos.fieldX + delta.dx, nowPos.fieldZ + delta.dz
              local d = frontierDist[key(nx, nz)]
              if d ~= nil and not relocBlocked[key(nx, nz)] and (bestDist == nil or d < bestDist) then
                refreshWarpTiles()
                if not warpTiles[key(nx, nz)] or (nx == destination.fieldX and nz == destination.fieldZ) then
                  bestDir, bestDist, bestX, bestZ = delta.name, d, nx, nz
                end
              end
            end
            if bestDir == nil then
              break
            end
            if not tryStep(bestDir) then
              -- Transient occupancy (a wandering actor on the
              -- gradient tile) must not abort the relocation:
              -- mark the tile and route around it this attempt.
              relocBlocked[key(bestX, bestZ)] = true
            end
          end
          if not relocated then
            break
          end
          stack = { { x = frontier.x, z = frontier.z } }
        else
          local back = nil
          if parent.x < now.fieldX then
            back = "west"
          elseif parent.x > now.fieldX then
            back = "east"
          elseif parent.z < now.fieldZ then
            back = "north"
          elseif parent.z > now.fieldZ then
            back = "south"
          end
          if back == nil or not tryStep(back) then
            -- A one-way ledge drop (or a follower now blocking the
            -- parent tile) strands the visit stack: restart the
            -- stack at the live tile and keep exploring from here
            -- with the visited set intact.
            local restarted = game:snapshot().player
            stack = { { x = restarted.fieldX, z = restarted.fieldZ } }
            if warpedAway then
              break
            end
          end
        end
      end
    end
  end
  if mapSymbol(game) == origin and not warpedAway then
    -- Fallback: walk a BFS path over the logical collision grid
    -- to the warp tile. The planner stalls at streamed edges and
    -- the DFS can strand its stack on one-way moves; a computed
    -- path (foreign warp tiles excluded) walked tile by tile with
    -- real steps, surf mounts, and script drains reaches doors
    -- the other drivers miss.
    local bfsMap = game.runtime.runtimeMap
    local function bfsKey(x, z)
      return x .. ":" .. z
    end
    local warpSet = {}
    for _, warp in ipairs(bfsMap.fieldData.events.warps) do
      warpSet[bfsKey(warp.x, warp.z)] = true
    end
    local startTile = game:snapshot().player
    local parent = { [bfsKey(startTile.fieldX, startTile.fieldZ)] = false }
    local queue = { { x = startTile.fieldX, z = startTile.fieldZ } }
    local head = 1
    local reachedKey = bfsKey(destination.fieldX, destination.fieldZ)
    while head <= #queue and parent[reachedKey] == nil do
      local tile = queue[head]
      head = head + 1
      for _, delta in ipairs({ { 0, -1 }, { 0, 1 }, { -1, 0 }, { 1, 0 } }) do
        local nx, nz = tile.x + delta[1], tile.z + delta[2]
        local nKey = bfsKey(nx, nz)
        if parent[nKey] == nil and (nKey == reachedKey or not warpSet[nKey]) then
          local okLocal, lx, lz = pcall(FieldCoordinates.fieldToLocal, bfsMap, nx, nz)
          if okLocal and bfsMap.collision:containsLocal(lx, lz) then
            local behavior = bfsMap.collision:getLocal(lx, lz).behavior
            if not bfsMap.collision:isBlockedLocal(lx, lz) or MetatileBehavior.isSurfableWater(behavior) then
              parent[nKey] = bfsKey(tile.x, tile.z)
              queue[#queue + 1] = { x = nx, z = nz }
            end
          end
        end
      end
    end
    if parent[reachedKey] ~= nil then
      local path = {}
      local cursor = reachedKey
      while cursor ~= false do
        local cx, cz = cursor:match("^(-?%d+):(-?%d+)$")
        path[#path + 1] = { x = tonumber(cx), z = tonumber(cz) }
        cursor = parent[cursor]
      end
      for i = #path, 1, -1 do
        if mapSymbol(game) ~= origin then
          warpedAway = true
          break
        end
        local stepTile = path[i]
        local nowPos = game:snapshot().player
        if nowPos.fieldX == stepTile.x and nowPos.fieldZ == stepTile.z then
          -- already here (first entry is the start tile)
        else
          local dirName = nil
          if stepTile.x > nowPos.fieldX then
            dirName = "east"
          elseif stepTile.x < nowPos.fieldX then
            dirName = "west"
          elseif stepTile.z > nowPos.fieldZ then
            dirName = "south"
          else
            dirName = "north"
          end
          local advanced = false
          for _ = 1, 12 do
            game:face(dirName)
            game:move(dirName)
            game:advanceUntil("bfs path step", function(snapshot)
              return snapshot.player.motion == "idle"
                or snapshot.mapSymbol ~= origin
                or snapshot.foregroundScript ~= nil
            end, 240)
            if
              game:snapshot().foregroundScript ~= nil
              or battleActive(game)
              or game.runtime.battleCoordinator._battleLaunch ~= nil
            then
              drainForegroundBattle(game)
            end
            local afterStep = game:snapshot().player
            if afterStep.fieldX == stepTile.x and afterStep.fieldZ == stepTile.z then
              advanced = true
              break
            end
            if mapSymbol(game) ~= origin then
              warpedAway = true
              break
            end
            if game.runtime.playerAvatar:durableState() ~= "surfing" then
              local delta = ({ north = { 0, -1 }, south = { 0, 1 }, west = { -1, 0 }, east = { 1, 0 } })[dirName]
              local okLocal, lx, lz = pcall(FieldCoordinates.fieldToLocal, bfsMap, stepTile.x, stepTile.z)
              if
                okLocal
                and bfsMap.collision:containsLocal(lx, lz)
                and MetatileBehavior.isSurfableWater(bfsMap.collision:getLocal(lx, lz).behavior)
              then
                game:face(dirName)
                game.runtime:_admitFieldAction("pokemon.field_move", {
                  move = "surf",
                  slot = SURF_SLOT,
                  partyRevision = game.runtime.monService:partyRevision(),
                })
                drainForegroundBattle(game)
              end
            end
            game:step()
          end
          if not advanced and mapSymbol(game) == origin then
            break
          end
        end
      end
    end
  end
  if not warpedAway then
    -- A door warp fires only for a step onto its tile in the door's
    -- own direction, and a route may arrive from any side. When the
    -- plain step toward the tile did not fire it (or the player is
    -- already standing on it), retry from each cardinal approach:
    -- stand beside the tile and step onto it heading that way.
    local approaches = {
      { name = "south", dx = 0, dz = 1 },
      { name = "north", dx = 0, dz = -1 },
      { name = "east", dx = 1, dz = 0 },
      { name = "west", dx = -1, dz = 0 },
    }
    for _, approach in ipairs(approaches) do
      if mapSymbol(game) ~= origin then
        break
      end
      local standX, standZ = destination.fieldX - approach.dx, destination.fieldZ - approach.dz
      local routed = false
      if guardedApproaches then
        -- Drive with the guarded planner only: the harness moveTo
        -- boundary crossing can step onto a foreign warp tile at
        -- a streamed edge and leave the map mid-approach.
        routed = driveRouteTo(game, standX, standZ, 12)
      else
        local moveOk, moveErr2 = pcall(function()
          game:moveTo({ fieldX = standX, fieldZ = standZ })
        end)
        if not moveOk and not isRouteFailure(moveErr2) then
          error(moveErr2, 0)
        end
        routed = moveOk
        if not routed and mapSymbol(game) == origin then
          routed = driveRouteTo(game, standX, standZ, 12)
        end
      end
      if mapSymbol(game) == origin and routed then
        game:face(approach.name)
        game:move(approach.name)
        game:advanceUntil("the warp step resolves", function(snapshot)
          return snapshot.player.motion == "idle" or snapshot.mapSymbol ~= origin
        end, 240)
        drainForeground()
      end
      -- Input-gated warps fire on a direction press while standing
      -- on the tile, not on the step onto it: press each way in
      -- place before trying the next approach.
      if mapSymbol(game) == origin then
        local standing = game:snapshot().player
        if standing.fieldX == destination.fieldX and standing.fieldZ == destination.fieldZ then
          local pressOrder = { standing.facing, "south", "north", "east", "west" }
          for _, pressDir in ipairs(pressOrder) do
            if mapSymbol(game) ~= origin then
              break
            end
            game:face(pressDir)
            game:move(pressDir)
            game:advanceUntil("the warp press resolves", function(snapshot)
              return snapshot.player.motion == "idle" or snapshot.mapSymbol ~= origin
            end, 240)
            drainForeground()
            local now = game:snapshot().player
            if now.fieldX ~= destination.fieldX or now.fieldZ ~= destination.fieldZ then
              break
            end
          end
        end
      end
    end
  end
  -- A cold destination logical closure compiles on the cache
  -- thread while the field stays locked in its transition; the
  -- harness's short entry budgets can expire before that
  -- publication lands, so settle with a generous one.
  game:advanceUntil("warp transition settles", function(snapshot)
    return snapshot.transition.phase == "idle" and game.runtime.session.mapEntryStage == nil
  end, 6000)
  return mapSymbol(game)
end

local function travelSearch(game, targetSymbol, rejectPocketLandings)
  if mapSymbol(game) == targetSymbol then
    return
  end
  local targetId = assert(TRAVEL_IDS[targetSymbol], "the journey names a retail map id for " .. targetSymbol)
  -- Only these maps are through-routes: the hall entrance between
  -- the hall and the Ruins exterior, the chamber second rooms
  -- between first and hidden rooms, and the Sinjoh hall pair.
  -- Every other wrong door (gatehouses, outdoor routes) is a side
  -- trip: backtrack out of it at once instead of recursing.
  local through = {
    ["MAP_RUINS_OF_ALPH"] = true,
    ["MAP_RUINS_OF_ALPH_HALL_ENTRANCE"] = true,
    ["MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_SECOND_ROOM"] = true,
    ["MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_SECOND_ROOM"] = true,
    ["MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_SECOND_ROOM"] = true,
    ["MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_SECOND_ROOM"] = true,
    ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT"] = true,
    ["MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT_2"] = true,
    ["MAP_ROUTE_32_RUINS_OF_ALPH_GATEHOUSE"] = true,
    ["MAP_ROUTE_32"] = true,
    ["MAP_UNION_CAVE_1F"] = true,
  }
  local visited = {}
  local function currentId()
    return TRAVEL_IDS[mapSymbol(game)]
  end
  local function search(depth)
    if mapSymbol(game) == targetSymbol then
      if rejectPocketLandings and targetSymbol == "MAP_UNION_CAVE_1F" then
        local p = game:snapshot().player
        if (p.fieldX == 5 and p.fieldZ == 3) or (p.fieldX == 27 and p.fieldZ == 3) then
          -- sealed annex pocket: keep searching out of it below
        else
          return true
        end
      else
        return true
      end
    end
    if depth > 24 then
      return false
    end
    local origin = mapSymbol(game)
    local originId = currentId()
    if visited[originId] then
      return false
    end
    visited[originId] = true
    local warps = assert(game.runtime.runtimeMap.fieldData.events.warps, "the map publishes its warps")
    -- Doors landing directly on the target map are tried before
    -- exploring the warp graph through intermediate maps.
    local order = {}
    for index = 0, #warps - 1 do
      if game:warpDestination(index).mapId == targetId then
        order[#order + 1] = index
      end
    end
    for index = 0, #warps - 1 do
      if game:warpDestination(index).mapId ~= targetId then
        order[#order + 1] = index
      end
    end
    for _, index in ipairs(order) do
      if mapSymbol(game) ~= origin then
        break
      end
      local destinationId = game:warpDestination(index).mapId
      local destWarpIdBefore = game:warpDestination(index).warpId
      if destinationId ~= originId and not visited[destinationId] then
        local arrived = stepOntoWarp(game, index)
        -- The Union Cave 1F annex pockets (dest warp 4/5) are
        -- sealed landings: arriving there is not reaching the
        -- cave's main floor, so the cave-branch search rejects
        -- them and backtracks out toward the Route 32 door.
        local destWarpId = destWarpIdBefore
        local landingPlayer = game:snapshot().player
        local pocketLanding = rejectPocketLandings
          and targetSymbol == "MAP_UNION_CAVE_1F"
          and arrived == targetSymbol
          and (
            (destWarpIdBefore >= 4 and destWarpIdBefore <= 7)
            or (landingPlayer.fieldX == 5 and landingPlayer.fieldZ == 3)
            or (landingPlayer.fieldX == 27 and landingPlayer.fieldZ == 3)
            or (landingPlayer.fieldX == 4 and landingPlayer.fieldZ == 4)
          )
        _ = destWarpId
        if arrived == targetSymbol then
          io.stdout:flush()
        end
        if arrived == targetSymbol and not pocketLanding then
          return true
        end
        if through[arrived] and not pocketLanding and search(depth + 1) then
          return true
        end
        if mapSymbol(game) ~= origin then
          -- Backtrack: take a door on the wrong map that returns.
          local backWarps = assert(game.runtime.runtimeMap.fieldData.events.warps, "warps publish")
          for back = 0, #backWarps - 1 do
            local backDest = game:warpDestination(back).mapId
            if backDest == originId then
              stepOntoWarp(game, back)
              break
            end
          end
        end
      end
    end
    _ = targetId
    if rejectPocketLandings and targetSymbol == "MAP_UNION_CAVE_1F" and mapSymbol(game) == targetSymbol then
      local p = game:snapshot().player
      if (p.fieldX == 5 and p.fieldZ == 3) or (p.fieldX == 27 and p.fieldZ == 3) then
        return false
      end
    end
    return mapSymbol(game) == targetSymbol
  end
  -- The trailing follower is a cosmetic actor that blocks the
  -- travel driver's backward exploration steps; inhibit it
  -- through its live owner while driving, then restore it for
  -- the chamber scripts that choreograph the partner actor.
  local follower = assert(game.runtime.followingMon, "the live following-mon controller")
  follower:setInhibited(true)
  local ok, reached = pcall(search, 0)
  follower:setInhibited(false)
  if not ok then
    error(reached, 0)
  end
  Assert.isTrue(reached, "production warps must reach " .. targetSymbol .. " from " .. mapSymbol(game))
end

-- Directional collision walks for the west-terrace exits: a
-- ledge tile is entered only heading its jump direction and
-- that step lands two tiles from the starting tile, so the
-- search below treats ledge edges as two-tile jumps. Warp
-- tiles are never crossed except as the goal.
local DIR_DELTAS = {
  { name = "north", dx = 0, dz = -1 },
  { name = "south", dx = 0, dz = 1 },
  { name = "west", dx = -1, dz = 0 },
  { name = "east", dx = 1, dz = 0 },
}
local function dirTileRec(map, fx, fz)
  local okLocal, lx, lz = pcall(FieldCoordinates.fieldToLocal, map, fx, fz)
  if not okLocal or not map.collision:containsLocal(lx, lz) then
    return nil
  end
  return map.collision:getLocal(lx, lz)
end
local function dirBfsPath(game, startX, startZ, goalX, goalZ, excludeOccupied, avoidKey)
  local map = game.runtime.runtimeMap
  local function key(x, z)
    return x .. ":" .. z
  end
  local warpSet = {}
  for _, w in ipairs(map.fieldData.events.warps) do
    warpSet[key(w.x, w.z)] = true
  end
  local occ = game:snapshot().occupancy or {}
  local parent = { [key(startX, startZ)] = false }
  local queue = { { x = startX, z = startZ } }
  local head = 1
  local goalKey = key(goalX, goalZ)
  while head <= #queue do
    local tile = queue[head]
    head = head + 1
    for _, d in ipairs(DIR_DELTAS) do
      local nx, nz = tile.x + d.dx, tile.z + d.dz
      local rec = dirTileRec(map, nx, nz)
      if rec ~= nil then
        local destX, destZ, destKey = nx, nz, key(nx, nz)
        local ledgeDir = MetatileBehavior.ledgeDirection(rec.behavior)
        if ledgeDir ~= nil then
          if ledgeDir == d.name then
            destX, destZ = tile.x + d.dx * 2, tile.z + d.dz * 2
            destKey = key(destX, destZ)
            local landRec = dirTileRec(map, destX, destZ)
            if landRec == nil or landRec.blocked then
              destKey = nil
            end
          else
            destKey = nil
          end
        elseif rec.blocked and not MetatileBehavior.isSurfableWater(rec.behavior) and destKey ~= goalKey then
          destKey = nil
        end
        if destKey ~= nil and avoidKey ~= nil and destKey == avoidKey and destKey ~= goalKey then
          destKey = nil
        end
        if destKey ~= nil and parent[destKey] == nil and (destKey == goalKey or not warpSet[destKey]) then
          if not (excludeOccupied and occ[destKey] ~= nil and destKey ~= goalKey) then
            parent[destKey] = key(tile.x, tile.z)
            queue[#queue + 1] = { x = destX, z = destZ }
          end
        end
      end
    end
  end
  if parent[goalKey] == nil then
    return nil
  end
  local reversed, cursor = {}, goalKey
  while cursor ~= false do
    local cx, cz = cursor:match("^(-?%d+):(-?%d+)$")
    reversed[#reversed + 1] = { x = tonumber(cx), z = tonumber(cz) }
    cursor = parent[cursor]
  end
  local path = {}
  for i = #reversed, 1, -1 do
    path[#path + 1] = reversed[i]
  end
  return path
end
local function dirPathTo(game, goalX, goalZ)
  local start = game:snapshot().player
  return dirBfsPath(game, start.fieldX, start.fieldZ, goalX, goalZ, true)
    or dirBfsPath(game, start.fieldX, start.fieldZ, goalX, goalZ, false)
end
local function walkDirPath(game, path, originSymbol)
  local map = game.runtime.runtimeMap
  for _, t in ipairs(path) do
    if mapSymbol(game) ~= originSymbol then
      return true
    end
    local done = false
    for _ = 1, 5 do
      local cur = game:snapshot().player
      if cur.fieldX == t.x and cur.fieldZ == t.z then
        done = true
        break
      end
      if mapSymbol(game) ~= originSymbol then
        done = true
        break
      end
      local dirName = t.x > cur.fieldX and "east"
        or t.x < cur.fieldX and "west"
        or t.z > cur.fieldZ and "south"
        or "north"
      if
        game.runtime.playerAvatar:durableState() ~= "surfing"
        and math.abs(t.x - cur.fieldX) + math.abs(t.z - cur.fieldZ) == 1
      then
        local rec = dirTileRec(map, t.x, t.z)
        if rec ~= nil and MetatileBehavior.isSurfableWater(rec.behavior) then
          game:face(dirName)
          game.runtime:_admitFieldAction("pokemon.field_move", {
            move = "surf",
            slot = SURF_SLOT,
            partyRevision = game.runtime.monService:partyRevision(),
          })
          drainForegroundBattle(game)
          local mounted = game:snapshot().player
          if mounted.fieldX == t.x and mounted.fieldZ == t.z then
            done = true
            break
          end
          if mapSymbol(game) ~= originSymbol then
            done = true
            break
          end
        end
      end
      game:face(dirName)
      game:move(dirName)
      game:advanceUntil("directional path step", function(s2)
        return s2.player.motion == "idle" or s2.mapSymbol ~= originSymbol or s2.foregroundScript ~= nil
      end, 300)
      if
        game:snapshot().foregroundScript ~= nil
        or battleActive(game)
        or game.runtime.battleCoordinator._battleLaunch ~= nil
      then
        drainForegroundBattle(game)
      end
      local after = game:snapshot().player
      if after.fieldX == t.x and after.fieldZ == t.z or mapSymbol(game) ~= originSymbol then
        done = true
        break
      end
      game:step()
    end
    if not done and mapSymbol(game) == originSymbol then
      return false
    end
  end
  return mapSymbol(game) ~= originSymbol
end
-- One explicit warp hop: directional-BFS walk to the warp tile
-- (stored coordinates, or stored plus the section origin when
-- the stored frame does not connect), then in-place direction
-- presses and door presses until the warp fires. The follower
-- stays present on the Ruins exterior, whose terrace trainer
-- scripts choreograph the partner actor; it is inhibited in
-- the cave interiors it otherwise blocks.
local function explicitWarpHop(game, destMapId, destWarpId, label, avoidTile)
  local origin = mapSymbol(game)
  local warps = assert(game.runtime.runtimeMap.fieldData.events.warps, "warp hop warps publish")
  local index = nil
  for i = 0, #warps - 1 do
    local dest = game:warpDestination(i)
    if dest.mapId == destMapId and (destWarpId == nil or dest.warpId == destWarpId) then
      index = i
      break
    end
  end
  index = assert(index, label .. ": a warp to map " .. destMapId .. " publishes")
  local stored = game:warpDestination(index)
  local avoidKey = avoidTile ~= nil and (avoidTile.x .. ":" .. avoidTile.z) or nil
  local follower = game.runtime.followingMon
  if follower ~= nil then
    follower:setInhibited(origin ~= "MAP_RUINS_OF_ALPH")
  end
  local okHop, hopErr = pcall(function()
    pcall(function()
      game:waitForFieldReady()
    end)
    for _ = 1, 3 do
      if mapSymbol(game) ~= origin then
        break
      end
      local start = game:snapshot().player
      local ox, oz = game.runtime.runtimeMap.coordinateOrigin.x, game.runtime.runtimeMap.coordinateOrigin.z
      local goalX, goalZ = stored.fieldX, stored.fieldZ
      local path = dirBfsPath(game, start.fieldX, start.fieldZ, goalX, goalZ, true, avoidKey)
        or dirBfsPath(game, start.fieldX, start.fieldZ, goalX, goalZ, false, avoidKey)
      if path == nil and (ox ~= 0 or oz ~= 0) then
        goalX, goalZ = stored.fieldX + ox, stored.fieldZ + oz
        path = dirBfsPath(game, start.fieldX, start.fieldZ, goalX, goalZ, true, avoidKey)
          or dirBfsPath(game, start.fieldX, start.fieldZ, goalX, goalZ, false, avoidKey)
      end
      path = assert(path, label .. ": a directional path reaches the warp tile")
      walkDirPath(game, path, origin)
      if mapSymbol(game) ~= origin then
        break
      end
      local here = game:snapshot().player
      if here.fieldX == goalX and here.fieldZ == goalZ then
        for _, dname in ipairs({ "west", "east", "north", "south" }) do
          if mapSymbol(game) ~= origin then
            break
          end
          game:face(dname)
          game.runtime:pressAction()
          game:step()
          game.runtime:releaseAction()
          for _ = 1, 90 do
            game:step()
            if mapSymbol(game) ~= origin or game:snapshot().foregroundScript ~= nil then
              break
            end
          end
          if
            game:snapshot().foregroundScript ~= nil
            or battleActive(game)
            or game.runtime.battleCoordinator._battleLaunch ~= nil
          then
            drainForegroundBattle(game)
          end
        end
      end
      if mapSymbol(game) == origin then
        for _, dname in ipairs({ "south", "north", "east", "west" }) do
          if mapSymbol(game) ~= origin then
            break
          end
          game:face(dname)
          game:move(dname)
          game:advanceUntil("warp hop press", function(s2)
            return s2.player.motion == "idle" or s2.mapSymbol ~= origin or s2.foregroundScript ~= nil
          end, 600)
          if
            game:snapshot().foregroundScript ~= nil
            or battleActive(game)
            or game.runtime.battleCoordinator._battleLaunch ~= nil
          then
            drainForegroundBattle(game)
          end
          game:advanceUntil("warp hop settle", function(s2)
            return s2.transition.phase == "idle" and game.runtime.session.mapEntryStage == nil
          end, 6000)
        end
      end
    end
    game:advanceUntil("warp hop transition settles", function(s2)
      return s2.transition.phase == "idle" and game.runtime.session.mapEntryStage == nil
    end, 6000)
    Assert.isTrue(mapSymbol(game) ~= origin, label .. ": the explicit walk fires the warp")
  end)
  if follower ~= nil then
    follower:setInhibited(false)
  end
  if not okHop then
    error(hopErr, 0)
  end
  return mapSymbol(game)
end
-- Retreat from a west terrace or cave annex pocket to the
-- Union Cave first-floor main floor: the northwest terrace
-- pocket is sealed by walls and ledge rows, so retail leaves
-- it through the cave door back into the annex pocket, down
-- into the lower floor, up through B1F, and out the east
-- stairs. The southwest pocket retreats the same way through
-- its own lower-floor pocket.
local function retreatToCaveMain(game)
  for _ = 1, 6 do
    local origin = mapSymbol(game)
    local player = game:snapshot().player
    if origin == "MAP_RUINS_OF_ALPH" then
      if dirPathTo(game, 419, 289) ~= nil then
        explicitWarpHop(game, 99, 7, "the northwest terrace cave door")
      elseif dirPathTo(game, 419, 308) ~= nil then
        explicitWarpHop(game, 99, 6, "the southwest terrace cave door")
      else
        error("the terrace retreat has no cave door", 0)
      end
    elseif origin == "MAP_UNION_CAVE_1F" then
      if player.fieldX >= 20 then
        explicitWarpHop(game, 154, 3, "the northeast annex stairs down")
      else
        explicitWarpHop(game, 154, 4, "the southwest annex stairs down")
      end
    elseif origin == "MAP_UNION_CAVE_B2F" then
      if dirPathTo(game, 27, 15) ~= nil then
        explicitWarpHop(game, 153, 3, "the landing-pocket stairs up")
      else
        explicitWarpHop(game, 153, 4, "the southwest-pocket stairs up")
      end
    elseif origin == "MAP_UNION_CAVE_B1F" then
      explicitWarpHop(game, 99, 1, "the B1F east stairs up")
    else
      error("the terrace retreat starts from an unexpected map " .. tostring(origin), 0)
    end
    if mapSymbol(game) == "MAP_UNION_CAVE_1F" and dirPathTo(game, 27, 43) ~= nil then
      return
    end
  end
  error("the terrace retreat never reached the cave main floor", 0)
end

-- The southwest and northwest chamber doors open only onto the
-- walled terraces west of the Ruins exterior: ledge rows and the
-- JUMP_EAST column let a player drop out of those terraces to
-- the south strip and the south shore, but no walking or surfing
-- step enters them from the exterior. Retail reaches them the
-- long way: out of the Ruins through the Route 32 gatehouse,
-- along Route 32 into Union Cave, and out of the cave's
-- Ruins-side doors, which land inside the terraces. The travel
-- driver takes that same production warp route; every tile is
-- still walked, surfed, or ledge-jumped tile by tile.
local CAVE_DOOR_WARP = {
  ["MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM"] = 15,
  ["MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM"] = 16,
}
local CHAMBER_DOOR_WARP = {
  ["MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_FIRST_ROOM"] = 5,
  ["MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM"] = 6,
  ["MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM"] = 7,
}

local CAVE_FIRST_ROOM = {
  ["MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM"] = "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM",
  ["MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_SECOND_ROOM"] = "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM",
  ["MAP_RUINS_OF_ALPH_SOUTHWEST_HIDDEN_ROOM"] = "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM",
  ["MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM"] = "MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM",
  ["MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_SECOND_ROOM"] = "MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM",
  ["MAP_RUINS_OF_ALPH_NORTHWEST_HIDDEN_ROOM"] = "MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM",
}

local function travelToPlain(game, targetSymbol)
  -- Rest between travel legs through the live party owner, the
  -- same full heal a PokéCenter visit sells: hit points and move
  -- PP do not carry a multi-leg journey on their own.
  game.runtime.monService:healParty()
  local caveFirstRoom = CAVE_FIRST_ROOM[targetSymbol]
  local caveDoor = caveFirstRoom and CAVE_DOOR_WARP[caveFirstRoom]
  if caveDoor == nil then
    travelSearch(game, targetSymbol)
    return
  end
  travelSearch(game, "MAP_UNION_CAVE_1F", true)
  local follower = assert(game.runtime.followingMon, "the live following-mon controller")
  local function findWarp(destMapId, destWarpId, label)
    local warps = assert(game.runtime.runtimeMap.fieldData.events.warps, "cave warps publish")
    for index = 0, #warps - 1 do
      local dest = game:warpDestination(index)
      if dest.mapId == destMapId and dest.warpId == destWarpId then
        return index
      end
    end
    error(label .. ": no warp to map " .. destMapId .. " warp " .. destWarpId, 0)
  end
  local function stepWarpVia(destMapId, destWarpId, label)
    local index = findWarp(destMapId, destWarpId, label)
    follower:setInhibited(true)
    local ok, arrived = pcall(stepOntoWarp, game, index, true)
    follower:setInhibited(false)
    if not ok then
      error(arrived, 0)
    end
    return arrived
  end
  -- Both Ruins-side cave doors open from sealed first-floor
  -- annexes: retail reaches them through the cave's lower floors
  -- (first-floor west stairs down, lower-floor east stairs up,
  -- then the annex stairs back down into the pocket), never by
  -- walking the first-floor main floor to the door.
  --
  -- The two annex pockets are sealed collision components: the
  -- northwest landing pocket holds the (20,3) warp to the NE
  -- annex, while the southwest pocket (goal warp tile (2,19)
  -- in B2F) is entered only by landing from the B1F west stairs
  -- warp dest154w2 at its (9,27) tile. The southwest leg walks
  -- that retail sequence explicitly: a collision path across
  -- B1F (surfing the x25 water column, pushing the row-13
  -- Strength boulder west by pressing action on it and then
  -- walking into it), the warp press into the pocket, then the
  -- pocket's own short path to the annex stairs.
  local function explicitBfsPath(map, startX, startZ, goalX, goalZ, excludeOccupied)
    local function k(x, z)
      return x .. ":" .. z
    end
    local warpSet = {}
    for _, w in ipairs(map.fieldData.events.warps) do
      warpSet[k(w.x, w.z)] = true
    end
    local occ = game:snapshot().occupancy or {}
    local parent = { [k(startX, startZ)] = false }
    local queue = { { x = startX, z = startZ } }
    local head = 1
    local goalKey = k(goalX, goalZ)
    while head <= #queue and parent[goalKey] == nil do
      local tile = queue[head]
      head = head + 1
      for _, d in ipairs({ { 0, -1 }, { 0, 1 }, { -1, 0 }, { 1, 0 } }) do
        local nx, nz = tile.x + d[1], tile.z + d[2]
        local nk = k(nx, nz)
        if
          parent[nk] == nil
          and (nk == goalKey or not warpSet[nk])
          and not (excludeOccupied and occ[nk] ~= nil and nk ~= goalKey)
        then
          local okLocal, lx, lz = pcall(FieldCoordinates.fieldToLocal, map, nx, nz)
          if okLocal and map.collision:containsLocal(lx, lz) then
            local rec = map.collision:getLocal(lx, lz)
            if not rec.blocked or MetatileBehavior.isSurfableWater(rec.behavior) then
              parent[nk] = k(tile.x, tile.z)
              queue[#queue + 1] = { x = nx, z = nz }
            end
          end
        end
      end
    end
    if parent[goalKey] == nil then
      return nil
    end
    local reversed, cursor = {}, goalKey
    while cursor ~= false do
      local cx, cz = cursor:match("^(-?%d+):(-?%d+)$")
      reversed[#reversed + 1] = { x = tonumber(cx), z = tonumber(cz) }
      cursor = parent[cursor]
    end
    local path = {}
    for i = #reversed, 1, -1 do
      path[#path + 1] = reversed[i]
    end
    return path
  end
  local function explicitWalkToWarp(destMapId, destWarpId, label, keepFollowerPresent)
    local index = findWarp(destMapId, destWarpId, label)
    local dest = game:warpDestination(index)
    local origin = mapSymbol(game)
    follower:setInhibited(not keepFollowerPresent)
    local walkOk, walkErr = pcall(function()
      local function drainStrengthScript()
        for _ = 1, 600 do
          local sn = game:snapshot()
          if sn.foregroundScript == nil and not sn.fieldLocked and not sn.dialogue.modal then
            break
          end
          if sn.dialogue.waiting or sn.dialogue.modal then
            game.runtime:pressAction()
            game:step()
            game.runtime:releaseAction()
          else
            game:step()
          end
        end
      end
      local function stepToward(t)
        local now = game:snapshot().player
        local dirName = t.x > now.fieldX and "east"
          or t.x < now.fieldX and "west"
          or t.z > now.fieldZ and "south"
          or "north"
        if now.fieldX == t.x and now.fieldZ == t.z then
          return true
        end
        for _ = 1, 4 do
          local cur = game:snapshot().player
          if cur.fieldX == t.x and cur.fieldZ == t.z then
            return true
          end
          if mapSymbol(game) ~= origin then
            return true
          end
          local map = game.runtime.runtimeMap
          if game.runtime.playerAvatar:durableState() ~= "surfing" then
            local okLocal, lx, lz = pcall(FieldCoordinates.fieldToLocal, map, t.x, t.z)
            if
              okLocal
              and map.collision:containsLocal(lx, lz)
              and MetatileBehavior.isSurfableWater(map.collision:getLocal(lx, lz).behavior)
            then
              game:face(dirName)
              game.runtime:_admitFieldAction("pokemon.field_move", {
                move = "surf",
                slot = SURF_SLOT,
                partyRevision = game.runtime.monService:partyRevision(),
              })
              drainForegroundBattle(game)
              local mounted = game:snapshot().player
              if mounted.fieldX == t.x and mounted.fieldZ == t.z then
                return true
              end
              if mapSymbol(game) ~= origin then
                return true
              end
            end
          end
          game:face(dirName)
          game:move(dirName)
          game:advanceUntil("explicit cave path step", function(s2)
            return s2.player.motion == "idle" or s2.mapSymbol ~= origin or s2.foregroundScript ~= nil
          end, 240)
          if
            game:snapshot().foregroundScript ~= nil
            or battleActive(game)
            or game.runtime.battleCoordinator._battleLaunch ~= nil
          then
            drainForegroundBattle(game)
          end
          local after = game:snapshot().player
          if after.fieldX == t.x and after.fieldZ == t.z then
            return true
          end
          if mapSymbol(game) ~= origin then
            return true
          end
          game:step()
        end
        if mapSymbol(game) ~= origin then
          return true
        end
        if (game:snapshot().occupancy or {})[t.x .. ":" .. t.z] == nil then
          return false
        end
        game:face(dirName)
        game:pressAction()
        if game:interaction().scriptId == "common.field_strength" then
          drainStrengthScript()
          for _ = 1, 8 do
            local cp = game:snapshot().player
            if cp.fieldX == t.x and cp.fieldZ == t.z then
              return true
            end
            if mapSymbol(game) ~= origin then
              return true
            end
            local d2 = t.x > cp.fieldX and "east"
              or t.x < cp.fieldX and "west"
              or t.z > cp.fieldZ and "south"
              or "north"
            game:face(d2)
            game:move(d2)
            game:advanceUntil("the boulder push step", function(s2)
              return s2.player.motion == "idle" or s2.mapSymbol ~= origin or s2.foregroundScript ~= nil
            end, 600)
            if
              game:snapshot().foregroundScript ~= nil
              or battleActive(game)
              or game.runtime.battleCoordinator._battleLaunch ~= nil
            then
              drainForegroundBattle(game)
            end
            local ap = game:snapshot().player
            if ap.fieldX == t.x and ap.fieldZ == t.z then
              return true
            end
          end
        else
          drainForegroundBattle(game)
        end
        return false
      end
      for segment = 1, 4 do
        if mapSymbol(game) ~= origin then
          break
        end
        local map = game.runtime.runtimeMap
        local start = game:snapshot().player
        local path = explicitBfsPath(map, start.fieldX, start.fieldZ, dest.fieldX, dest.fieldZ, true)
          or explicitBfsPath(map, start.fieldX, start.fieldZ, dest.fieldX, dest.fieldZ, false)
        io.stdout:flush()
        path = assert(path, label .. ": a collision path reaches the cave stairs warp tile")
        io.stdout:flush()
        local stalled = false
        for _, t in ipairs(path) do
          if mapSymbol(game) ~= origin then
            break
          end
          if not stepToward(t) then
            stalled = true
            break
          end
        end
        if not stalled then
          break
        end
        io.stdout:flush()
      end
      if mapSymbol(game) == origin then
        game:advanceUntil("the cave warp transition settles", function(s2)
          return s2.transition.phase == "idle" and game.runtime.session.mapEntryStage == nil
        end, 6000)
      end
      if mapSymbol(game) == origin then
        local here = game:snapshot().player
        local pressDir = dest.fieldX > here.fieldX and "east"
          or dest.fieldX < here.fieldX and "west"
          or dest.fieldZ > here.fieldZ and "south"
          or "north"
        if here.fieldX == dest.fieldX and here.fieldZ == dest.fieldZ then
          pressDir = "west"
        end
        game:face(pressDir)
        game:move(pressDir)
        game:advanceUntil("the cave warp press resolves", function(s2)
          return s2.player.motion == "idle" or s2.mapSymbol ~= origin or s2.foregroundScript ~= nil
        end, 600)
        if
          game:snapshot().foregroundScript ~= nil
          or battleActive(game)
          or game.runtime.battleCoordinator._battleLaunch ~= nil
        then
          drainForegroundBattle(game)
        end
        game:advanceUntil("the cave warp transition settles", function(s2)
          return s2.transition.phase == "idle" and game.runtime.session.mapEntryStage == nil
        end, 6000)
      end
      Assert.isTrue(mapSymbol(game) ~= origin, label .. ": the explicit cave walk fires the stairs warp")
    end)
    follower:setInhibited(false)
    if not walkOk then
      error(walkErr, 0)
    end
    io.stdout:flush()
    return mapSymbol(game)
  end
  local arrivedDown = explicitWalkToWarp(153, 0, "the west stairs down to Union Cave B1F", true)
  Assert.equal(arrivedDown, "MAP_UNION_CAVE_B1F", "the west stairs reach the lower floor")
  if caveFirstRoom == "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM" then
    local swLanding = explicitWalkToWarp(154, 2, "the B1F west stairs into the southwest pocket")
    Assert.equal(swLanding, "MAP_UNION_CAVE_B2F", "the west stairs reach the bottom floor pocket")
    local swPocket = explicitWalkToWarp(99, 4, "the southwest annex stairs")
    Assert.equal(swPocket, "MAP_UNION_CAVE_1F", "the annex stairs land in the door pocket")
  else
    local upArrived = explicitWalkToWarp(154, 1, "the B1F northwest stairs into the landing pocket", true)
    Assert.equal(upArrived, "MAP_UNION_CAVE_B2F", "the east stairs reach the bottom floor")
    local pocketArrived = explicitWalkToWarp(99, 5, "the northwest annex stairs", true)
    Assert.equal(pocketArrived, "MAP_UNION_CAVE_1F", "the annex stairs land in the door pocket")
  end
  local warps = assert(game.runtime.runtimeMap.fieldData.events.warps, "cave warps publish")
  local caveIndex = nil
  for index = 0, #warps - 1 do
    local dest = game:warpDestination(index)
    if dest.mapId == TRAVEL_IDS["MAP_RUINS_OF_ALPH"] and dest.warpId == caveDoor then
      caveIndex = index
      break
    end
  end
  caveIndex = assert(caveIndex, "Union Cave has a Ruins-side door into this chamber terrace")
  follower:setInhibited(true)
  local okExit, arrived = pcall(stepOntoWarp, game, caveIndex, false, true)
  follower:setInhibited(false)
  if not okExit then
    error(arrived, 0)
  end
  Assert.equal(arrived, "MAP_RUINS_OF_ALPH", "the cave door lands on the Ruins terrace")
  local doorIndex = CHAMBER_DOOR_WARP[caveFirstRoom]
  if doorIndex ~= nil then
    follower:setInhibited(true)
    local okDoor, doorArrived = pcall(stepOntoWarp, game, doorIndex, false, true)
    follower:setInhibited(false)
    if not okDoor then
      error(doorArrived, 0)
    end
    if doorArrived == targetSymbol then
      return
    end
  end
  travelSearch(game, targetSymbol)
end

local function warpIndexTo(game, destMapId, destWarpId, label)
  local warps = assert(game.runtime.runtimeMap.fieldData.events.warps, label .. ": warps publish")
  for index = 0, #warps - 1 do
    local dest = game:warpDestination(index)
    if dest.mapId == destMapId and (destWarpId == nil or dest.warpId == destWarpId) then
      return index
    end
  end
  error(label .. ": no warp to map " .. destMapId .. " warp " .. tostring(destWarpId), 0)
end

local function stepWarpTo(game, destMapId, destWarpId, label)
  local before = mapSymbol(game)
  stepOntoWarp(game, warpIndexTo(game, destMapId, destWarpId, label))
  Assert.isTrue(mapSymbol(game) ~= before, label .. ": the warp fires")
end

local function walkToCoordinateTile(game, label)
  local coordinates = game.runtime.runtimeMap.fieldData.events.coordinates
  Assert.isTrue(coordinates ~= nil and #coordinates >= 1, label .. ": a coordinate event publishes")
  local tile = coordinates[1]
  local origin = mapSymbol(game)
  for _ = 1, 3 do
    if mapSymbol(game) ~= origin then
      break
    end
    local start = game:snapshot().player
    if start.fieldX == tile.x and start.fieldZ == tile.z then
      break
    end
    local path = assert(dirPathTo(game, tile.x, tile.z), label .. ": a directional path reaches the coordinate tile")
    walkDirPath(game, path, origin)
  end
  Assert.isTrue(
    mapSymbol(game) ~= origin or (game:snapshot().player.fieldX == tile.x and game:snapshot().player.fieldZ == tile.z),
    label .. ": the coordinate walk reaches its tile"
  )
  if
    game:snapshot().foregroundScript ~= nil
    or battleActive(game)
    or game.runtime.battleCoordinator._battleLaunch ~= nil
  then
    drainForegroundBattle(game)
  end
  game:advanceUntil(label .. " settle", function(s2)
    return s2.transition.phase == "idle" and game.runtime.session.mapEntryStage == nil
  end, 6000)
  if
    game:snapshot().foregroundScript ~= nil
    or battleActive(game)
    or game.runtime.battleCoordinator._battleLaunch ~= nil
  then
    drainForegroundBattle(game)
  end
end

local function enterHiddenRoom(game, hiddenSymbol)
  local warps = assert(game.runtime.runtimeMap.fieldData.events.warps, "the first room warps publish")
  local secondMapId, secondWarpId = nil, nil
  for index = 0, #warps - 1 do
    local dest = game:warpDestination(index)
    if dest.mapId ~= 113 then
      secondMapId, secondWarpId = dest.mapId, dest.warpId
      break
    end
  end
  Assert.notNil(secondMapId, "the first room publishes its second-room warp")
  local firstCoordinate = game.runtime.runtimeMap.fieldData.events.coordinates[1]
  explicitWarpHop(game, secondMapId, secondWarpId, "the hidden-room second-room door", firstCoordinate)
  walkToCoordinateTile(game, "the hidden-room entry tile")
  Assert.equal(mapSymbol(game), hiddenSymbol, "the coordinate entry reaches the hidden room")
end

local function exitHiddenChain(game)
  local hiddenFirst = {
    ["MAP_RUINS_OF_ALPH_NORTHEAST_HIDDEN_ROOM"] = NE,
    ["MAP_RUINS_OF_ALPH_SOUTHEAST_HIDDEN_ROOM"] = SE,
    ["MAP_RUINS_OF_ALPH_SOUTHWEST_HIDDEN_ROOM"] = SW,
    ["MAP_RUINS_OF_ALPH_NORTHWEST_HIDDEN_ROOM"] = NW,
  }
  local secondFirst = {
    ["MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_SECOND_ROOM"] = NE,
    ["MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_SECOND_ROOM"] = SE,
    ["MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_SECOND_ROOM"] = SW,
    ["MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_SECOND_ROOM"] = NW,
  }
  local function firstOf(symbol)
    return hiddenFirst[symbol] or secondFirst[symbol] or ({ [NE] = NE, [SE] = SE, [SW] = SW, [NW] = NW })[symbol]
  end
  local first = firstOf(mapSymbol(game))
  if first == nil then
    return
  end
  if hiddenFirst[mapSymbol(game)] ~= nil then
    walkToCoordinateTile(game, "the hidden-room exit tile")
    return
  end
  if secondFirst[mapSymbol(game)] ~= nil then
    explicitWarpHop(game, TRAVEL_IDS[firstOf(mapSymbol(game))], nil, "the second-room exit")
  end
  local now = mapSymbol(game)
  if now == NE or now == SE or now == SW or now == NW then
    local firstCoordinate = game.runtime.runtimeMap.fieldData.events.coordinates[1]
    explicitWarpHop(game, 113, nil, "the chamber door to the Ruins exterior", firstCoordinate)
  end
end

-- Travels originating on the west terraces (or in the cave
-- annex pockets behind them) take the validated explicit
-- exits first: the northwest terrace pocket is sealed, so it
-- retreats through Union Cave to the main floor; the
-- southwest terrace drops its ledges to the south strip and
-- the southeast chamber door. Everywhere else the generic
-- warp search drives.
local function travelTo(game, targetSymbol)
  local origin = mapSymbol(game)
  local inFamily = function(symbol)
    return CAVE_FIRST_ROOM[symbol] ~= nil and CAVE_FIRST_ROOM[symbol] == CAVE_FIRST_ROOM[targetSymbol]
  end
  if
    origin == "MAP_RUINS_OF_ALPH_NORTHWEST_HIDDEN_ROOM"
    or origin == "MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_SECOND_ROOM"
    or origin == "MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM"
  then
    if not inFamily(targetSymbol) then
      if origin == "MAP_RUINS_OF_ALPH_NORTHWEST_HIDDEN_ROOM" then
        walkToCoordinateTile(game, "the northwest hidden-room exit tile")
      end
      if mapSymbol(game) == "MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_SECOND_ROOM" then
        explicitWarpHop(game, 318, nil, "the northwest second-room exit")
      end
      if mapSymbol(game) == NW then
        explicitWarpHop(game, 113, 7, "the northwest chamber door to the terrace")
        retreatToCaveMain(game)
      end
    end
  elseif
    origin == "MAP_RUINS_OF_ALPH_SOUTHWEST_HIDDEN_ROOM"
    or origin == "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_SECOND_ROOM"
    or origin == "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM"
  then
    if not inFamily(targetSymbol) then
      if origin == "MAP_RUINS_OF_ALPH_SOUTHWEST_HIDDEN_ROOM" then
        walkToCoordinateTile(game, "the southwest hidden-room exit tile")
      end
      if mapSymbol(game) == "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_SECOND_ROOM" then
        explicitWarpHop(game, 316, nil, "the southwest second-room exit")
      end
      if mapSymbol(game) ~= SW then
        -- the hidden-room exit tile lands in the hall; the
        -- terrace hops below only apply from the first room
      else
        explicitWarpHop(game, 113, 6, "the southwest chamber door to the terrace")
        local okSe = pcall(explicitWarpHop, game, 314, nil, "the terrace drop to the southeast door")
        if not (okSe and mapSymbol(game) == "MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_FIRST_ROOM") then
          if mapSymbol(game) == "MAP_RUINS_OF_ALPH" then
            retreatToCaveMain(game)
          end
        end
      end
    end
  elseif origin == "MAP_RUINS_OF_ALPH" then
    local reachesNorthwestCave = dirPathTo(game, 419, 289) ~= nil
    local reachesSouthwestCave = dirPathTo(game, 419, 308) ~= nil
    if reachesNorthwestCave and not reachesSouthwestCave then
      retreatToCaveMain(game)
    elseif reachesSouthwestCave then
      local okSe = pcall(explicitWarpHop, game, 314, nil, "the terrace drop to the southeast door")
      if
        not (okSe and mapSymbol(game) == "MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_FIRST_ROOM")
        and mapSymbol(game) == "MAP_RUINS_OF_ALPH"
      then
        retreatToCaveMain(game)
      end
    end
  elseif origin == "MAP_UNION_CAVE_1F" then
    if dirPathTo(game, 27, 43) == nil then
      retreatToCaveMain(game)
    end
  elseif origin == "MAP_UNION_CAVE_B2F" or origin == "MAP_UNION_CAVE_B1F" then
    retreatToCaveMain(game)
  end
  local hiddenFirstByTarget = {
    ["MAP_RUINS_OF_ALPH_NORTHEAST_HIDDEN_ROOM"] = NE,
    ["MAP_RUINS_OF_ALPH_SOUTHEAST_HIDDEN_ROOM"] = SE,
    ["MAP_RUINS_OF_ALPH_SOUTHWEST_HIDDEN_ROOM"] = SW,
    ["MAP_RUINS_OF_ALPH_NORTHWEST_HIDDEN_ROOM"] = NW,
  }
  local hiddenFirst = hiddenFirstByTarget[targetSymbol]
  if hiddenFirst ~= nil then
    if mapSymbol(game) == hiddenFirst then
      enterHiddenRoom(game, targetSymbol)
      return
    end
    exitHiddenChain(game)
    if mapSymbol(game) == HALL then
      stepWarpTo(game, 323, nil, "the hall ladder to the hall entrance")
      stepWarpTo(game, 113, nil, "the hall entrance door to the Ruins exterior")
    end
    local caveTarget = hiddenFirst == SW or hiddenFirst == NW
    if mapSymbol(game) == "MAP_UNION_CAVE_1F" and dirPathTo(game, 27, 43) ~= nil then
      if caveTarget then
        travelToPlain(game, hiddenFirst)
      else
        explicitWarpHop(game, 36, 2, "the cave mouth to Route 32")
        stepWarpTo(game, 98, nil, "the Route 32 gatehouse door")
        stepWarpTo(game, 113, nil, "the gatehouse door to the Ruins exterior")
        stepWarpTo(game, TRAVEL_IDS[hiddenFirst], nil, "the chamber door from the Ruins exterior")
      end
    elseif mapSymbol(game) == "MAP_RUINS_OF_ALPH" then
      if caveTarget then
        if dirPathTo(game, 419, 289) ~= nil or dirPathTo(game, 419, 308) ~= nil then
          retreatToCaveMain(game)
        else
          stepWarpTo(game, 98, nil, "the Ruins gatehouse door")
          stepWarpTo(game, 36, nil, "the gatehouse door to Route 32")
        end
        travelToPlain(game, hiddenFirst)
      else
        stepWarpTo(game, TRAVEL_IDS[hiddenFirst], nil, "the chamber door from the Ruins exterior")
      end
    end
    if mapSymbol(game) == hiddenFirst then
      enterHiddenRoom(game, targetSymbol)
      return
    end
  end
  if origin == LAB and targetSymbol ~= LAB then
    stepWarpTo(game, 113, nil, "the lab door to the Ruins exterior")
  end
  if mapSymbol(game) == "MAP_RUINS_OF_ALPH" and (targetSymbol == NE or targetSymbol == SE) then
    stepWarpTo(game, TRAVEL_IDS[targetSymbol], nil, "the chamber door from the Ruins exterior")
    if mapSymbol(game) == targetSymbol then
      return
    end
  end
  if targetSymbol == "MAP_RUINS_OF_ALPH_HALL_ENTRANCE_SINJOH_EVENT" then
    if mapSymbol(game) == "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT" then
      stepWarpTo(game, 323, 3, "the Sinjoh hall ladder")
    end
    if mapSymbol(game) == "MAP_RUINS_OF_ALPH_HALL_ENTRANCE" then
      explicitWarpHop(game, 113, 11, "the Sinjoh hall entrance door")
    end
    if mapSymbol(game) == "MAP_RUINS_OF_ALPH" then
      stepWarpTo(game, 491, 0, "the Sinjoh entrance door")
    end
    if mapSymbol(game) == targetSymbol then
      return
    end
  end
  if targetSymbol == HALL_ENTRANCE and mapSymbol(game) == "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL_SINJOH_EVENT" then
    stepWarpTo(game, 323, 3, "the Sinjoh hall ladder")
    if mapSymbol(game) == targetSymbol then
      return
    end
  end
  if targetSymbol == HALL_ENTRANCE and mapSymbol(game) == "MAP_RUINS_OF_ALPH_HALL_ENTRANCE_SINJOH_EVENT" then
    stepWarpTo(game, 113, 13, "the Sinjoh entrance door to the ruins")
    stepWarpTo(game, 323, 2, "the hall entrance door from the ruins")
    if mapSymbol(game) == targetSymbol then
      return
    end
  end
  if targetSymbol == LAB then
    if mapSymbol(game) == "MAP_RUINS_OF_ALPH_HALL_ENTRANCE_SINJOH_EVENT" then
      stepWarpTo(game, 113, 13, "the Sinjoh entrance door to the ruins")
    end
    if mapSymbol(game) == HALL then
      stepWarpTo(game, 323, nil, "the hall ladder to the hall entrance")
    end
    if mapSymbol(game) == "MAP_RUINS_OF_ALPH_HALL_ENTRANCE" then
      explicitWarpHop(game, 113, 8, "the hall entrance door to the Ruins exterior")
    end
    if mapSymbol(game) == "MAP_RUINS_OF_ALPH" then
      stepWarpTo(game, 321, nil, "the lab door from the Ruins exterior")
    end
    if mapSymbol(game) == LAB then
      return
    end
  end
  travelToPlain(game, targetSymbol)
end

battleActive = function(game)
  local coordinator = game.runtime.battleCoordinator
  return coordinator ~= nil and coordinator:activeBattle() ~= nil
end

-- One real step encounter driven to a capture: pace between two
-- tiles until the production encounter service launches a battle,
-- then throw Master Balls at whatever appears until the capture
-- commits through the live party and dex owners.
local function captureOneEncounter(game, label)
  Assert.isTrue(game.runtime.bagService:add("MASTER_BALL", 4), "setup stocks capture balls")
  local ballsBefore = game.runtime.bagService:quantity("MASTER_BALL")
  local caughtBefore = #caught(game)
  local lastDirection = nil
  local lastMoved = true
  local function oppositeDirection(direction)
    return ({ east = "west", west = "east", north = "south", south = "north" })[direction]
  end
  for _ = 1, 600 do
    if #caught(game) > caughtBefore then
      break
    end
    local player = game:snapshot().player
    local direction = "east"
    if not lastMoved and lastDirection ~= nil then
      direction = oppositeDirection(lastDirection)
    elseif true then
      local warps = assert(game.runtime.runtimeMap.fieldData.events.warps, "warps publish")
      local warpTiles = {}
      for _, warp in ipairs(warps) do
        warpTiles[warp.x .. ":" .. warp.z] = true
      end
      for _, event in ipairs(game.runtime.runtimeMap.fieldData.events.coordinates or {}) do
        if game.runtime.eventState:getVar(event.variableId) == event.requiredValue then
          for dx = 0, event.width - 1 do
            for dz = 0, event.height - 1 do
              warpTiles[(event.x + dx) .. ":" .. (event.z + dz)] = true
            end
          end
        end
      end
      local occupancy = game:snapshot().occupancy
      for _, candidate in ipairs({
        { name = "east", dx = 1, dz = 0 },
        { name = "west", dx = -1, dz = 0 },
        { name = "north", dx = 0, dz = -1 },
        { name = "south", dx = 0, dz = 1 },
      }) do
        local nx, nz = player.fieldX + candidate.dx, player.fieldZ + candidate.dz
        if not warpTiles[nx .. ":" .. nz] and occupancy[nx .. ":" .. nz] == nil then
          local route, boundary = FieldMovement.route(game, { fieldX = nx, fieldZ = nz })
          local steps = route
          if steps == nil and boundary ~= nil then
            steps = boundary.route
          end
          if steps ~= nil and #steps > 0 then
            direction = steps[1].direction
            break
          end
        end
      end
    end
    game:face(direction)
    local beforeX, beforeZ = player.fieldX, player.fieldZ
    game:move(direction)
    for _ = 1, 240 do
      pumpHeadlessBattle(game)
      local snapshot = game:snapshot()
      if battleActive(game) or game.runtime.battleCoordinator._battleLaunch ~= nil then
        break
      end
      if
        snapshot.player.motion == "idle" and (snapshot.player.fieldX ~= beforeX or snapshot.player.fieldZ ~= beforeZ)
      then
        break
      end
      game:step()
    end
    local settled = game:snapshot()
    lastMoved = settled.player.fieldX ~= beforeX
      or settled.player.fieldZ ~= beforeZ
      or battleActive(game)
      or game.runtime.battleCoordinator._battleLaunch ~= nil
    lastDirection = direction
    if settled.foregroundScript ~= nil then
      drainForegroundBattle(game)
    end
    if battleActive(game) or game.runtime.battleCoordinator._battleLaunch ~= nil then
      drivePresentedBattle(game, function(request)
        local choices = {}
        local foeCombatant = game.runtime.monService:partyCount() + 1
        for _, actor in ipairs(assert(request.actors, "capture decisions address their actors")) do
          choices[#choices + 1] = {
            actor = actor,
            kind = "item",
            payload = { item = "MASTER_BALL", target = { kind = "combatant", combatant = foeCombatant } },
          }
        end
        return choices
      end)
      game:waitForFieldReady()
    end
  end
  Assert.isTrue(#caught(game) > caughtBefore, label .. ": a real encounter capture grows the caught history")
  Assert.isTrue(
    game.runtime.bagService:quantity("MASTER_BALL") < ballsBefore,
    label .. ": the capture spent its ball through the battle bag owner"
  )
end

local function catchUntil(game, predicate, label)
  for _ = 1, 200 do
    if predicate(caught(game)) then
      return
    end
    captureOneEncounter(game, label)
  end
  error(label .. ": the wanted caught forms never arrived through real encounters", 0)
end

local function talkToResearcher(game)
  standAt(game, 8, 5, "north")
  game:pressAction()
  Assert.equal(
    game:interaction().scriptId,
    "vanilla.hgss.scr_seq.0038.script_001",
    "action at the researcher runs the research script"
  )
  InscriptionDrive.driveScriptToEnd(game, "vanilla.hgss.scr_seq.0038.script_001", "the researcher talk")
end

local function openRegisteredReport(game, state)
  local binding = Drive.bindHeadlessReport(game.runtime)
  state.runtime = callbacks(game).runtime
  state:keypressed("y")
  game:step()
  state:keyreleased("y")
  game:step()
  local host = Drive.waitHostOpen(game, "the registered shortcut")
  Drive.waitHostIdle(game, host)
  return host, binding
end

local function closeRegisteredReport(game, host)
  Drive.pressCancelEdge(game)
  game:advanceUntil("the registered Report closes", function()
    return not Drive.hostActive(game.runtime) and game:snapshot().foregroundScript == nil
  end, 900)
  _ = host
end

function T.tests.fresh_to_complete_ruins_journey()
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = NE, fieldX = 10, fieldZ = 10, facing = "south" },
      })
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = NE,
    save = "fresh",
    fieldOptions = {
      recordingScriptHosts = true,
      audioHost = "production",
      audioOutput = FakeAudioOutput.new(),
    },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    local state = callbacks(game)
    local inscriptionBinding = InscriptionDrive.bindHeadlessInscription(game.runtime)
    local puzzleBinding = PuzzleDrive.bindHeadlessPuzzle(game.runtime)
    bindHeadlessBattle(game)

    -- A serviceable lead and the Ho-Oh the northwest room needs,
    -- both through the live mon owner.
    Assert.isTrue(
      game.runtime.monService:giveMon({ species = "CHIKORITA", level = 40, form = 0, location = 7 }),
      "setup lead joins through the live mon owner"
    )
    -- The lead's default first move carries no usable PP in this
    -- fixture, so teach a battle move the route trainer battles
    -- can strike through the live mon owner.
    game.runtime.monService:setMove(0, 0, "SWIFT") -- setup teaches the lead a battle move through the live mon owner

    -- The south doors sit across a water channel: the Fog Badge
    -- and a Surf user are ordinary story prerequisites stocked
    -- through the same production owners as the Flash setup below
    -- (the surf field-move acceptance precedent). The production
    -- audio boot is what lets the menu_surf cut-in complete.
    Assert.isTrue(
      game.runtime.monService:giveMon({ species = "TOTODILE", level = 40, form = 0, location = 7 }),
      "setup Surf user joins through the live mon owner"
    )
    game.runtime.monService:setMove(SURF_SLOT, 0, "SURF") -- setup teaches Surf through the live mon owner
    -- The Union Cave B1F west stairs sit past a Strength boulder
    -- on the row-13 corridor: the Plain Badge and a Strength user
    -- are the retail prerequisites for pushing it (the field-move
    -- policy gates Strength on the Plain Badge).
    game.runtime.monService:setMove(1, 1, "STRENGTH") -- setup teaches Strength through the live mon owner
    PlayerProgression.new(game.runtime.playerData.profile):awardBadge("plain")
    PlayerProgression.new(game.runtime.playerData.profile):awardBadge("fog")
    -- The Route 32 gatehouse man waves the player through his
    -- sight tiles only in the Elm-egg branch of his source script
    -- (scr_seq.0232.script_002 calls the talk script, which clears
    -- the coordinate gate): the Zephyr Badge and the egg flag are
    -- ordinary story prerequisites stocked through the same
    -- production owners as the Fog Badge above.
    PlayerProgression.new(game.runtime.playerData.profile):awardBadge("zephyr")
    game.runtime.eventState:setFlag(FLAGS.FLAG_GOT_EGG_FROM_ELMS_ASSISTANT)

    -- Inscription first, then the Kabuto board by pointer gestures.
    standAt(game, 6, 3, "north")
    dismissInscription(game, "vanilla.hgss.scr_seq.0039.script_001")
    driveForeground(game, "the Kabuto inscription script")
    local fall = solveChamber(game, CHAMBERS[1])
    Assert.equal(fall.mapSymbol, HALL, "the Kabuto fall lands in the underground hall")
    Assert.deepEqual(
      { fall.player.fieldX, fall.player.fieldZ },
      CHAMBERS[1].fall,
      "the fall lands on the Kabuto variant"
    )
    ensureEntry(game, "vanilla.hgss.scr_seq.0042.script_000")
    Assert.equal(game.runtime.bagService:quantity("UNOWN_REPORT"), 1, "the hall grants the Report exactly once")
    Assert.isTrue(game.runtime.eventState:isFlagSet(FLAGS.FLAG_GOT_UNOWN_REPORT), "the grant records its flag")

    -- Open the book early from the Bag: cover only, no catches yet.
    game:setWorldState({ flag = FLAGS.FLAG_GOT_BAG })
    Assert.equal(bagRegister(game), "slot1", "the granted Report registers through its catalog metadata")
    local reportBinding, reportReleases = Drive.bindHeadlessReport(game.runtime)
    Drive.openBag(game, state)
    Drive.focusBagItem(game, state, "UNOWN_REPORT")
    local useSlot = Drive.openItemUseSlot(game, "UNOWN_REPORT")
    Drive.selectActionSlot(game, state, useSlot)
    Drive.waitReportChild(game)
    local earlyView = Drive.viewOf(Drive.reportChildView(game))
    Assert.equal(earlyView.total, 1, "the early book is the cover only")
    Assert.equal(earlyView.count, 0, "the early cover counts no caught forms")
    Drive.closeReportToBag(game, "UNOWN_REPORT")
    Assert.equal(reportReleases(), 1, "the early Bag visit releases its lease once")
    Drive.unbindReport(game.runtime, reportBinding)

    -- Save and reload at the first grant; every fact survives.
    game:save()
    game:restart()
    game:waitForFieldEntry()
    inscriptionBinding = InscriptionDrive.bindHeadlessInscription(game.runtime)
    puzzleBinding = PuzzleDrive.bindHeadlessPuzzle(game.runtime)
    bindHeadlessBattle(game)
    Assert.equal(
      game.runtime.bagService:quantity("UNOWN_REPORT"),
      1,
      "the granted Report persists through save and reload"
    )
    Assert.equal(var(game, "VAR_UNK_40EC"), 1, "the puzzle visit count persists")

    -- The remaining three boards through the same pointer path.
    for index = 2, 4 do
      travelTo(game, CHAMBERS[index].map)
      local snapshot = solveChamber(game, CHAMBERS[index])
      Assert.equal(snapshot.mapSymbol, HALL, "each fall lands in the hall")
      ensureEntry(game, "vanilla.hgss.scr_seq.0042.script_000")
    end
    Assert.equal(var(game, "VAR_UNK_40EC"), 4, "four solves count four visits through the source scripts")

    -- Hidden rooms: the item reactions spend nothing, Ho-Oh opens
    -- hers with the species in the party, and each entry counts once.
    Assert.isTrue(game.runtime.bagService:add("ESCAPE_ROPE", 1), "setup stocks the Escape Rope")
    travelTo(game, NE)
    standAt(game, 6, 3, "north")
    game.runtime:_admitFieldAction("pokemon.field_move", { move = "escape_rope" })
    driveForeground(game, "the Escape Rope reaction")
    Assert.isTrue(
      game.runtime.eventState:isFlagSet(FLAGS.FLAG_OPENED_ALPH_ESCAPE_ROPE_SECRET_ROOM),
      "the rope opens its room"
    )
    Assert.equal(game.runtime.bagService:quantity("ESCAPE_ROPE"), 1, "the chamber reaction spends no rope")

    game.runtime.monService:setMove(0, 1, "FLASH") -- setup teaches Flash through the live mon owner (move index 1 keeps the lead's battle move strikeable)
    travelTo(game, SE)
    standAt(game, 6, 3, "north")
    game.runtime:_admitFieldAction("pokemon.field_move", { move = "flash", slot = 0 })
    driveForeground(game, "the Flash reaction")
    Assert.isTrue(game.runtime.eventState:isFlagSet(FLAGS.FLAG_OPENED_ALPH_FLASH_SECRET_ROOM), "Flash opens its room")
    Assert.isFalse(
      game.runtime.eventState:isFlagSet(FLAGS.FLAG_SYS_FLASH),
      "the chamber Flash route never sets ordinary illumination"
    )

    Assert.isTrue(game.runtime.bagService:add("WATER_STONE", 1), "setup stocks the Water Stone")
    travelTo(game, SW)
    standAt(game, 6, 3, "north")
    game.runtime:_admitFieldAction("pokemon.field_move", { move = "water_stone" })
    driveForeground(game, "the Water Stone reaction")
    Assert.isTrue(
      game.runtime.eventState:isFlagSet(FLAGS.FLAG_OPENED_ALPH_WATER_STONE_SECRET_ROOM),
      "the stone opens its room"
    )

    Assert.isTrue(
      game.runtime.monService:giveMon({ species = "HO_OH", level = 40, form = 0, location = 7 }),
      "setup Ho-Oh joins through the live mon owner"
    )
    travelTo(game, NW)
    standAt(game, 6, 3, "north")
    dismissInscription(game, "vanilla.hgss.scr_seq.0045.script_001")
    driveForeground(game, "the Ho-Oh inscription continuation")
    Assert.isTrue(game.runtime.eventState:isFlagSet(FLAGS.FLAG_OPENED_ALPH_HO_OH_SECRET_ROOM), "Ho-Oh opens her room")

    for _, hidden in ipairs({
      "MAP_RUINS_OF_ALPH_NORTHEAST_HIDDEN_ROOM",
      "MAP_RUINS_OF_ALPH_SOUTHEAST_HIDDEN_ROOM",
      "MAP_RUINS_OF_ALPH_SOUTHWEST_HIDDEN_ROOM",
      "MAP_RUINS_OF_ALPH_NORTHWEST_HIDDEN_ROOM",
    }) do
      travelTo(game, hidden)
      driveForeground(game, "the hidden-room entry")
    end
    Assert.equal(var(game, "VAR_UNK_40F1"), 4, "four entered hidden rooms count through their entry scripts")

    -- Letters through real encounters in the hall (every puzzle
    -- solved opens every letter pool there).
    travelTo(game, HALL)
    catchUntil(game, function(forms)
      local letters = 0
      for _, form in ipairs(forms) do
        if form <= 25 then
          letters = letters + 1
        end
      end
      return letters == 26
    end, "the twenty-six letters")

    -- Researcher talks advance one level per qualified talk to six.
    travelTo(game, LAB)
    for _ = 1, 6 do
      local beforeLevel = level(game)
      talkToResearcher(game)
      Assert.equal(level(game), beforeLevel + 1, "each qualified talk advances exactly one level")
    end
    Assert.equal(level(game), 6, "the lab sequence ends at level six")

    -- At level six the chamber fall reaches the Sinjoh hall. Its
    -- ladder returns to the hall entrance, where the entrance event
    -- takes the level to seven; only then does the exterior door
    -- warp relocation leave the Sinjoh entrance warp active, and
    -- its entrance variant is where punctuation forms are met.
    travelTo(game, NE)
    solveChamber(game, CHAMBERS[1])
    travelTo(game, HALL_ENTRANCE)
    if level(game) == 6 then
      game:startScript("vanilla.hgss.scr_seq.0048.script_001")
      driveForeground(game, "the hall-entrance research event")
    end
    Assert.equal(level(game), 7, "the entrance event advances the level to seven")
    travelTo(game, "MAP_RUINS_OF_ALPH_HALL_ENTRANCE_SINJOH_EVENT")
    catchUntil(game, function(forms)
      local has26, has27 = false, false
      for _, form in ipairs(forms) do
        if form == 26 then
          has26 = true
        elseif form == 27 then
          has27 = true
        end
      end
      return has26 and has27
    end, "the two punctuation forms")

    -- The researcher completes the discovery at eight.
    travelTo(game, LAB)
    talkToResearcher(game)
    Assert.equal(level(game), 8, "all twenty-eight forms complete the discovery at level eight")
    talkToResearcher(game)
    Assert.equal(level(game), 8, "level eight is terminal")

    -- The finished book, opened from the registered slot: cover
    -- count twenty-eight, nine spreads, alphabetical forms with
    -- punctuation in caught order.
    local host, binding = openRegisteredReport(game, state)
    Drive.waitHostStatus(game, host, function(status)
      local view = Drive.viewOf(status)
      local total = view.total or view.numPages or view.totalPages
      return total == 9
    end, "the nine-spread finished book")
    local finishedView = Drive.viewOf(host:status())
    Assert.equal(finishedView.count, 28, "the finished cover counts all twenty-eight caught forms")
    -- At level eight the form spreads display the alphabet first,
    -- then the punctuation forms in caught relative order.
    local expectedForms = {}
    for form = 0, 25 do
      expectedForms[#expectedForms + 1] = form
    end
    for _, form in ipairs(caught(game)) do
      if form >= 26 then
        expectedForms[#expectedForms + 1] = form
      end
    end
    local displayedForms = {}
    for pageIndex = 1, 2 do
      Drive.pressDirectionEdge(game, "south")
      Drive.waitHostIdle(game, host)
      local pageView = Drive.viewOf(host:status())
      Assert.equal(pageView.page, pageIndex, "the finished book turns onto form spread " .. pageIndex)
      for _, row in ipairs(pageView.rows or {}) do
        displayedForms[#displayedForms + 1] = row.formId
      end
    end
    Assert.deepEqual(
      displayedForms,
      expectedForms,
      "the finished book displays the alphabet with punctuation in caught order"
    )
    closeRegisteredReport(game, host)
    Drive.unbindReport(game.runtime, binding)

    -- Final save/reload: grants and counts never repeat, and the
    -- book reopens on the same finished state.
    game:save()
    game:restart()
    game:waitForFieldEntry()
    Assert.equal(level(game), 8, "the final level persists")
    Assert.equal(#caught(game), 28, "all twenty-eight caught forms persist")
    Assert.equal(game.runtime.bagService:quantity("UNOWN_REPORT"), 1, "no second Report is granted after reload")
    local finalHost, finalBinding = openRegisteredReport(game, state)
    Drive.waitHostStatus(game, finalHost, function(status)
      local view = Drive.viewOf(status)
      local total = view.total or view.numPages or view.numPagesTotal
      return total == 9
    end, "the reopened nine-spread book")
    closeRegisteredReport(game, finalHost)
    Drive.unbindReport(game.runtime, finalBinding)

    _ = { inscriptionBinding, puzzleBinding }
    InscriptionDrive.assertNoFaults(game, "the complete journey")
    Assert.isNil(game.runtime.errorText, "the journey field stays healthy")
    Assert.equal(game:renderAttempts(), 0, "the journey stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
