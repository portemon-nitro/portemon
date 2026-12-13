-- The four retail chamber picture puzzles through production
-- composition: each picture interaction fades, blocks on the live
-- puzzle child under real pointer gestures, and only a board solved
-- through those gestures publishes its native flag before the source
-- script falls into the correct underground hall variant and counts
-- the visit. Quitting through the native confirmation, cancelling,
-- and failed preparation publish nothing and leave the chamber
-- unfallen. Boots stop before GPU rendering; the per-open
-- preparation lease is bound headlessly at its production seam.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Drive = require("tests.support.AlphPuzzleDrive")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local InscriptionDrive = require("tests.support.AlphInscriptionDrive")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
      "map:312",
      "map-data:312",
      "map:314",
      "map-data:314",
      "map:315",
      "map-data:315",
      "map:316",
      "map-data:316",
      "map:318",
      "map-data:318",
      "message-bank:74",
      "message-bank:75",
      "message-bank:76",
      "message-bank:77",
      "alph-puzzle:global",
      "audio-bank:1",
    },
    tags = { "field", "alph", "acceptance" },
  },
  tests = {},
}

local FLAGS = FieldScriptSymbols.flagsByName
local VARS = FieldScriptSymbols.variablesByName

local NORTHEAST = "MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_FIRST_ROOM"
local SOUTHEAST = "MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_FIRST_ROOM"
local SOUTHWEST = "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM"
local NORTHWEST = "MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM"
local HALL = "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL"

local CHAMBERS = {
  {
    mapSymbol = NORTHEAST,
    scriptId = "vanilla.hgss.scr_seq.0039.script_000",
    puzzleId = 0,
    flag = FLAGS.FLAG_SYS_ALPH_PUZZLE_KABUTO,
    roomVar = "VAR_UNK_40DD",
    warpLocal = { 25, 6 },
  },
  {
    mapSymbol = SOUTHEAST,
    scriptId = "vanilla.hgss.scr_seq.0041.script_000",
    puzzleId = 1,
    flag = FLAGS.FLAG_SYS_ALPH_PUZZLE_AERODACTYL,
    roomVar = "VAR_UNK_40DE",
    warpLocal = { 25, 42 },
  },
  {
    mapSymbol = SOUTHWEST,
    scriptId = "vanilla.hgss.scr_seq.0043.script_000",
    puzzleId = 2,
    flag = FLAGS.FLAG_SYS_ALPH_PUZZLE_OMANYTE,
    roomVar = "VAR_UNK_40DF",
    warpLocal = { 5, 42 },
  },
  {
    mapSymbol = NORTHWEST,
    scriptId = "vanilla.hgss.scr_seq.0045.script_000",
    puzzleId = 3,
    flag = FLAGS.FLAG_SYS_ALPH_PUZZLE_HO_OH,
    roomVar = "VAR_UNK_40E0",
    warpLocal = { 5, 24 },
  },
}

local function withGame(options, fn)
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      return FinalizedGameFixture.build(versionId, {
        location = {
          mapSymbol = options.mapSymbol,
          fieldX = 10,
          fieldZ = 10,
          facing = "south",
        },
        worldState = options.worldState,
      })
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = options.mapSymbol,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.isNil(game.runtime.errorText, "the production field must remain healthy: " .. tostring(game.runtime.errorText))
    Assert.equal(game:renderAttempts(), 0, "the puzzle journey must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function standAt(game, localX, localZ, facing)
  local map = assert(game.runtime.runtimeMap, "the chamber is active")
  local fieldX, fieldZ = FieldCoordinates.localToField(map, localX, localZ)
  game.runtime.player:setScriptPosition({ fieldX = fieldX, fieldZ = fieldZ })
  game:step()
  game:face(facing)
end

local function var(game, name)
  return game.runtime.eventState:getVar(VARS[name])
end

-- Faces the chamber picture at (6, 6) from (6, 7) and starts its
-- source script with one action edge.
local function startPuzzle(game, chamber)
  standAt(game, 6, 7, "north")
  game.runtime:pressAction()
  game:step()
  game.runtime:releaseAction()
  Assert.equal(
    game:snapshot().foregroundScript,
    chamber.scriptId,
    "action at the picture starts the source puzzle script"
  )
end

function T.tests.each_chamber_solves_by_pointer_and_falls_into_its_hall_variant()
  for _, chamber in ipairs(CHAMBERS) do
    withGame({ mapSymbol = chamber.mapSymbol }, function(game)
      local binding, releases = Drive.bindHeadlessPuzzle(game.runtime)
      startPuzzle(game, chamber)
      local host = Drive.waitPuzzleOpen(game, chamber.scriptId)
      Drive.waitHostIdle(game, host)
      Assert.isNil(
        game.runtime:captureGameSave(),
        "no save captures while the puzzle blocks the field on " .. chamber.mapSymbol
      )
      Assert.isFalse(
        game.runtime.eventState:isFlagSet(chamber.flag),
        "the flag stays clear while the board is unsolved"
      )
      Assert.equal(var(game, "VAR_UNK_40EC"), 0, "no visit counts before a solve")
      Drive.hostSolve(game, host)
      Assert.isFalse(
        Drive.hostActive(game.runtime),
        "the host releases after the terminal close and publication"
      )
      local snapshot = InscriptionDrive.driveScriptToEnd(
        game,
        chamber.scriptId,
        "the solved chamber script falls into the hall"
      )
      Assert.equal(snapshot.mapSymbol, HALL, "the fall lands in the underground hall")
      Assert.deepEqual(
        { snapshot.player.fieldX, snapshot.player.fieldZ },
        chamber.warpLocal,
        "the fall lands on this chamber's hall variant"
      )
      Assert.isTrue(
        game.runtime.eventState:isFlagSet(chamber.flag),
        "the solved board publishes its native flag"
      )
      Assert.equal(var(game, chamber.roomVar), 1, "the source script marks this chamber visited")
      Assert.equal(var(game, "VAR_UNK_40EC"), 1, "the source script counts the puzzle visit once")
      Assert.equal(releases(), 1, "the per-open preparation lease releases exactly once")
      -- The warp's map entry settles a few ticks past the script's
      -- end; saving opens once the field is truly idle.
      for _ = 1, 600 do
        if game.runtime:captureGameSave() ~= nil then
          break
        end
        game:step()
      end
      Assert.notNil(game.runtime:captureGameSave(), "ordinary saving works once truly idle")
      Drive.unbindPuzzle(game.runtime, binding)
    end)
  end
end

function T.tests.quitting_publishes_nothing_and_reopening_starts_fresh()
  local chamber = CHAMBERS[1]
  local worldState = require("libs.hgss.src.field.FieldEventState").new()
  worldState:setVar(VARS.VAR_UNK_40EC, 1)
  withGame({ mapSymbol = chamber.mapSymbol, worldState = worldState }, function(game)
    local binding, releases = Drive.bindHeadlessPuzzle(game.runtime)
    startPuzzle(game, chamber)
    local host = Drive.waitPuzzleOpen(game, chamber.scriptId)
    Drive.waitHostIdle(game, host)
    local status = host:status()
    local view = Drive.viewOf(status)
    local tilesBefore = assert(view.tiles or view.board, "the puzzle publishes its board")
    local quitX, quitY = Drive.hostPoint(host, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
    game.runtime.input:pointerDown("acceptance:alph-puzzle:quit", quitX, quitY)
    game:step()
    game.runtime.input:pointerUp("acceptance:alph-puzzle:quit", quitX, quitY)
    game:step()
    Drive.answerPrompt(game, host, "no")
    Drive.waitHostIdle(game, host)
    local afterNo = assert(Drive.viewOf(host:status()).tiles, "the board still publishes after declining")
    Assert.deepEqual(afterNo, tilesBefore, "declining the quit preserves the board")
    Drive.hostPointerDown(game, host, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
    Drive.hostPointerUp(game, host, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
    Drive.answerPrompt(game, host, "yes")
    local snapshot = InscriptionDrive.driveScriptToEnd(game, chamber.scriptId, "the quit chamber script ends")
    Assert.equal(snapshot.mapSymbol, chamber.mapSymbol, "quitting leaves the player in the chamber")
    Assert.equal(var(game, "VAR_UNK_40EC"), 1, "quitting counts no visit")
    Assert.equal(var(game, chamber.roomVar), 0, "quitting marks no chamber visit")
    Assert.isFalse(
      game.runtime.eventState:isFlagSet(chamber.flag),
      "quitting sets no flag"
    )
    Assert.isFalse(Drive.hostActive(game.runtime), "the quit releases the child")
    Assert.equal(releases(), 1, "the quit visit releases its lease once")
    Drive.unbindPuzzle(game.runtime, binding)
  end)
end

function T.tests.cancelling_the_puzzle_releases_the_field_without_a_result()
  local chamber = CHAMBERS[2]
  withGame({ mapSymbol = chamber.mapSymbol }, function(game)
    local binding, releases = Drive.bindHeadlessPuzzle(game.runtime)
    startPuzzle(game, chamber)
    local host = Drive.waitPuzzleOpen(game, chamber.scriptId)
    Drive.waitHostIdle(game, host)
    Assert.isNil(game.runtime:captureGameSave(), "no save captures while the puzzle is active")
    local scheduler = assert(game.runtime.scripts.scheduler, "the field owns its script scheduler")
    local environmentId = assert(scheduler:foregroundEnvironmentId(), "the puzzle script owns the foreground")
    scheduler:cancelEnvironment(environmentId, "acceptance injected owner cancellation")
    game:advanceUntil("the cancelled puzzle releases the field", function(snapshot)
      return snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)
    Assert.isFalse(Drive.hostActive(game.runtime), "cancellation releases the puzzle child")
    Assert.isFalse(game.runtime.eventState:isFlagSet(chamber.flag), "cancellation publishes no flag")
    Assert.equal(var(game, "VAR_UNK_40EC"), 0, "cancellation counts no visit")
    Assert.equal(releases(), 1, "the cancelled lease releases exactly once")
    Assert.notNil(game.runtime:captureGameSave(), "saving works again once the puzzle is gone")
    Drive.unbindPuzzle(game.runtime, binding)
  end)
end

function T.tests.a_failed_puzzle_preparation_publishes_nothing_and_recovers()
  local chamber = CHAMBERS[3]
  withGame({ mapSymbol = chamber.mapSymbol }, function(game)
    local binding, releases = Drive.bindFailingPuzzle(game.runtime, "acceptance injected preparation failure")
    startPuzzle(game, chamber)
    for _ = 1, 720 do
      game:step()
      if #Drive.scriptFaults(game) > 0 or game.runtime.errorText ~= nil then
        break
      end
      if game:snapshot().foregroundScript == nil then
        break
      end
    end
    local faults = Drive.scriptFaults(game)
    Assert.isTrue(
      #faults > 0 or game.runtime.errorText ~= nil,
      "a failed preparation faults instead of continuing as a quit"
    )
    Assert.isFalse(Drive.hostActive(game.runtime), "the failed puzzle publishes no live child")
    Assert.isFalse(game.runtime.eventState:isFlagSet(chamber.flag), "the failed puzzle opens no fall")
    Assert.equal(var(game, "VAR_UNK_40EC"), 0, "the failed puzzle counts no visit")
    Assert.equal(releases(), 1, "the failed per-open lease releases exactly once")
    Drive.unbindPuzzle(game.runtime, binding)
  end)
end

return T
