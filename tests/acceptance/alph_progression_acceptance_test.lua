-- The retail Ruins of Alph field loop apart from the picture-puzzle
-- application, through production composition: the four chamber
-- inscriptions block over the live field until a fresh action edge,
-- the Ho-Oh inscription opens its room only with Ho-Oh in the party,
-- the escape/flash/stone room reactions run their source scripts
-- without spending items or setting ordinary illumination, hidden-room
-- entries count once, the hall grants the research report once, and
-- the researcher advances one research level per qualified talk up to
-- the hall-entrance event and the final all-forms discovery. Solved
-- puzzle facts are seeded directly where the downstream graph needs
-- them; no script outcome is fabricated. Boots stop before GPU
-- rendering; the inscription preparation lease is bound headlessly at
-- its production seam.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local Drive = require("tests.support.AlphInscriptionDrive")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = {
      "field-runtime",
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
      "map:324",
      "map-data:324",
      "message-bank:3",
      "message-bank:73",
      "message-bank:74",
      "message-bank:75",
      "message-bank:76",
      "message-bank:77",
      "message-bank:79",
      "message-bank:80",
      "message-bank:199",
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
local NORTHEAST_HIDDEN = "MAP_RUINS_OF_ALPH_NORTHEAST_HIDDEN_ROOM"
local NORTHEAST_SECOND = "MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_SECOND_ROOM"
local HALL = "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL"
local RESEARCH_CENTER = "MAP_RUINS_OF_ALPH_RESEARCH_CENTER"
local HALL_ENTRANCE = "MAP_RUINS_OF_ALPH_HALL_ENTRANCE"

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
    Assert.equal(game:renderAttempts(), 0, "the Alph journey must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function standAt(game, localX, localZ, facing)
  local map = assert(game.runtime.runtimeMap, "the Alph room is active")
  local fieldX, fieldZ = FieldCoordinates.localToField(map, localX, localZ)
  game.runtime.player:setScriptPosition({ fieldX = fieldX, fieldZ = fieldZ })
  game:step()
  game:face(facing)
end

local function giveLead(game, species)
  Assert.isTrue(
    game.runtime.monService:giveMon({ species = species, level = 5, form = 0, location = 7 }),
    "setup party member joins through the live mon owner"
  )
end

-- Map-entry scripts run on warp entry in ordinary play; a fixture boot
-- placed directly on the map starts them through the same production
-- scheduler when boot placement did not already run them.
local function ensureEntryScript(game, scriptId)
  if #game:recordsForScript(scriptId, "script.ended") == 0 and game:snapshot().foregroundScript == nil then
    game:startScript(scriptId)
  end
end

local function var(game, name)
  return game.runtime.eventState:getVar(VARS[name])
end

local function setVar(game, name, value)
  game.runtime.eventState:setVar(VARS[name], value)
end

-- Opens after arrange() placed the player facing the chamber clue
-- object, holding action through the opening edge: the held edge and a
-- cancel edge must not dismiss, one fresh action edge must.
local function openInscription(game, scriptId)
  local cuesBefore = Drive.selectCueCount(game)
  game.runtime:pressAction()
  local host = Drive.waitInscriptionOpen(game, scriptId)
  for _ = 1, 4 do
    game:step()
  end
  Assert.isTrue(Drive.hostActive(game.runtime), "the held opening action edge must not dismiss the inscription")
  Assert.equal(
    #game:recordsForScript(scriptId, "script.ended"),
    0,
    "the inscription script stays foreground while held"
  )
  game.runtime:releaseAction()
  game:step()
  Assert.isTrue(Drive.hostActive(game.runtime), "releasing action alone must not dismiss the inscription")
  Drive.pressCancelEdge(game)
  Assert.isTrue(Drive.hostActive(game.runtime), "cancel must not dismiss the inscription")
  Assert.equal(game:snapshot().foregroundScript, scriptId, "the source script still owns the foreground")
  Assert.equal(Drive.selectCueCount(game), cuesBefore + 1, "showing the inscription voices the select cue once")
  Drive.pressActionEdge(game)
  return host, cuesBefore
end

local CHAMBERS = {
  {
    mapSymbol = NORTHEAST,
    scriptId = "vanilla.hgss.scr_seq.0039.script_001",
    openedFlag = FLAGS.FLAG_OPENED_ALPH_ESCAPE_ROPE_SECRET_ROOM,
  },
  {
    mapSymbol = SOUTHEAST,
    scriptId = "vanilla.hgss.scr_seq.0041.script_001",
    openedFlag = FLAGS.FLAG_OPENED_ALPH_FLASH_SECRET_ROOM,
  },
  {
    mapSymbol = SOUTHWEST,
    scriptId = "vanilla.hgss.scr_seq.0043.script_001",
    openedFlag = FLAGS.FLAG_OPENED_ALPH_WATER_STONE_SECRET_ROOM,
  },
  {
    mapSymbol = NORTHWEST,
    scriptId = "vanilla.hgss.scr_seq.0045.script_001",
    openedFlag = FLAGS.FLAG_OPENED_ALPH_HO_OH_SECRET_ROOM,
  },
}

function T.tests.each_chamber_inscription_blocks_until_a_fresh_action_edge()
  for _, chamber in ipairs(CHAMBERS) do
    withGame({ mapSymbol = chamber.mapSymbol }, function(game)
      local binding, releases = Drive.bindHeadlessInscription(game.runtime)
      standAt(game, 6, 3, "north")
      local _, cuesBefore = openInscription(game, chamber.scriptId)
      Assert.isNil(
        game.runtime:captureGameSave(),
        "no save captures while the inscription blocks the field on " .. chamber.mapSymbol
      )
      local snapshot = Drive.driveScriptToEnd(game, chamber.scriptId, "the inscription script ends after dismissal")
      Assert.equal(snapshot.mapSymbol, chamber.mapSymbol, "dismissing the inscription leaves the player in the chamber")
      Assert.isFalse(
        game.runtime.eventState:isFlagSet(chamber.openedFlag),
        "the inscription alone opens no room on " .. chamber.mapSymbol
      )
      Assert.isFalse(Drive.hostActive(game.runtime), "the inscription host releases after dismissal")
      Assert.equal(Drive.selectCueCount(game), cuesBefore + 2, "dismissing voices the select cue once more")
      Assert.equal(releases(), 1, "the per-open preparation lease releases exactly once")
      Assert.notNil(game.runtime:captureGameSave(), "ordinary saving works again once truly idle")
      Drive.unbindInscription(game.runtime, binding)
    end)
  end
end

function T.tests.the_ho_oh_inscription_opens_only_with_ho_oh_in_the_party()
  local chamber = CHAMBERS[4]
  withGame({ mapSymbol = NORTHWEST }, function(game)
    giveLead(game, "CHIKORITA")
    local binding = Drive.bindHeadlessInscription(game.runtime)
    standAt(game, 6, 3, "north")
    openInscription(game, chamber.scriptId)
    Drive.driveScriptToEnd(game, chamber.scriptId, "the Ho-Oh inscription ends without the species")
    Assert.isFalse(
      game.runtime.eventState:isFlagSet(chamber.openedFlag),
      "without Ho-Oh the source script releases without opening the room"
    )
    Drive.unbindInscription(game.runtime, binding)
  end)
  withGame({ mapSymbol = NORTHWEST }, function(game)
    giveLead(game, "CHIKORITA")
    giveLead(game, "HO_OH")
    local binding = Drive.bindHeadlessInscription(game.runtime)
    standAt(game, 6, 3, "north")
    openInscription(game, chamber.scriptId)
    local snapshot = Drive.driveScriptToEnd(game, chamber.scriptId, "the Ho-Oh inscription continuation opens the room")
    Assert.equal(snapshot.mapSymbol, NORTHWEST, "opening the Ho-Oh room leaves the player in the chamber")
    Assert.isTrue(
      game.runtime.eventState:isFlagSet(chamber.openedFlag),
      "with Ho-Oh anywhere in the party the source continuation opens the room"
    )
    Assert.isFalse(
      game.runtime.eventState:isFlagSet(FLAGS.FLAG_SYS_FLASH),
      "the Ho-Oh route never sets the ordinary illumination flag"
    )
    Drive.unbindInscription(game.runtime, binding)
  end)
end

function T.tests.room_reactions_open_without_spending_the_item_and_repeat_cleanly()
  withGame({ mapSymbol = NORTHEAST }, function(game)
    Assert.isTrue(game.runtime.bagService:add("ESCAPE_ROPE", 1), "setup stocks the Escape Rope")
    standAt(game, 6, 3, "north")
    game.runtime:_admitFieldAction("pokemon.field_move", { move = "escape_rope" })
    local scriptId = "vanilla.hgss.scr_seq.0039.script_002"
    local snapshot = Drive.driveScriptToEnd(game, scriptId, "the Escape Rope reaction")
    Assert.equal(snapshot.mapSymbol, NORTHEAST, "the reaction does not warp the player")
    Assert.isTrue(
      game.runtime.eventState:isFlagSet(FLAGS.FLAG_OPENED_ALPH_ESCAPE_ROPE_SECRET_ROOM),
      "the reaction script commits the opened-room flag"
    )
    Assert.equal(game.runtime.bagService:quantity("ESCAPE_ROPE"), 1, "the chamber route spends no Escape Rope")
    game.runtime:_admitFieldAction("pokemon.field_move", { move = "escape_rope" })
    Drive.driveScriptToEnd(game, scriptId, "the repeated Escape Rope reaction answers with the source message")
    Assert.equal(game.runtime.bagService:quantity("ESCAPE_ROPE"), 1, "the already-open branch spends no Escape Rope")
    Assert.equal(
      var(game, "VAR_UNK_40EC"),
      0,
      "the reaction alone never increments the solved-puzzle visit count"
    )
  end)
  withGame({ mapSymbol = SOUTHWEST }, function(game)
    Assert.isTrue(game.runtime.bagService:add("WATER_STONE", 1), "setup stocks the Water Stone")
    standAt(game, 6, 3, "north")
    game.runtime:_admitFieldAction("pokemon.field_move", { move = "water_stone" })
    local scriptId = "vanilla.hgss.scr_seq.0043.script_002"
    local snapshot = Drive.driveScriptToEnd(game, scriptId, "the Water Stone reaction")
    Assert.equal(snapshot.mapSymbol, SOUTHWEST, "the reaction does not warp the player")
    Assert.isTrue(
      game.runtime.eventState:isFlagSet(FLAGS.FLAG_OPENED_ALPH_WATER_STONE_SECRET_ROOM),
      "the reaction script commits the opened-room flag"
    )
    Assert.equal(game.runtime.bagService:quantity("WATER_STONE"), 1, "the chamber route spends no Water Stone")
  end)
end

function T.tests.cancelling_the_inscription_releases_the_field_without_a_result()
  local chamber = CHAMBERS[1]
  withGame({ mapSymbol = NORTHEAST }, function(game)
    local binding, releases = Drive.bindHeadlessInscription(game.runtime)
    standAt(game, 6, 3, "north")
    local cuesBefore = Drive.selectCueCount(game)
    game.runtime:pressAction()
    Drive.waitInscriptionOpen(game, chamber.scriptId)
    for _ = 1, 4 do
      game:step()
    end
    game.runtime:releaseAction()
    game:step()
    Assert.isTrue(Drive.hostActive(game.runtime), "the inscription is open before cancellation")
    Assert.isNil(game.runtime:captureGameSave(), "no save captures while the inscription is active")
    local scheduler = assert(game.runtime.scripts.scheduler, "the field owns its script scheduler")
    local environmentId = assert(scheduler:foregroundEnvironmentId(), "the inscription owns the foreground")
    scheduler:cancelEnvironment(environmentId, "acceptance injected owner cancellation")
    game:advanceUntil("the cancelled inscription releases the field", function(snapshot)
      return snapshot.foregroundScript == nil and not snapshot.fieldLocked and not snapshot.dialogue.modal
    end, 480)
    Assert.isFalse(Drive.hostActive(game.runtime), "cancellation releases the inscription child")
    local normalCompletions = 0
    for _, record in ipairs(game:recordsForScript(chamber.scriptId, "script.ended")) do
      if record.payload and record.payload.completed == true then
        normalCompletions = normalCompletions + 1
      end
    end
    Assert.equal(normalCompletions, 0, "cancellation publishes no normal completion")
    Assert.isFalse(
      game.runtime.eventState:isFlagSet(chamber.openedFlag),
      "cancellation opens no room"
    )
    Assert.equal(
      Drive.selectCueCount(game),
      cuesBefore + 1,
      "cancellation voices no dismissal cue"
    )
    Assert.equal(releases(), 1, "the per-open preparation lease releases exactly once on cancellation")
    Assert.notNil(game.runtime:captureGameSave(), "saving works again once the inscription is gone")
    Drive.unbindInscription(game.runtime, binding)
  end)
end

function T.tests.a_failed_inscription_preparation_publishes_nothing_and_recovers()
  local chamber = CHAMBERS[1]
  withGame({ mapSymbol = NORTHEAST }, function(game)
    local binding, releases = Drive.bindFailingInscription(game.runtime, "acceptance injected preparation failure")
    standAt(game, 6, 3, "north")
    game.runtime:pressAction()
    for _ = 1, 480 do
      game:step()
      local faults = Drive.scriptFaults(game)
      if #faults > 0 or game.runtime.errorText ~= nil then
        break
      end
      if game:snapshot().foregroundScript == nil then
        break
      end
    end
    game.runtime:releaseAction()
    local faults = Drive.scriptFaults(game)
    Assert.isTrue(
      #faults > 0 or game.runtime.errorText ~= nil,
      "a failed preparation faults instead of continuing as a dismissal"
    )
    Assert.isFalse(Drive.hostActive(game.runtime), "the failed inscription publishes no live overlay")
    Assert.isFalse(
      game.runtime.eventState:isFlagSet(chamber.openedFlag),
      "the failed inscription opens no room"
    )
    Assert.equal(releases(), 1, "the failed per-open lease releases exactly once")
    Drive.unbindInscription(game.runtime, binding)
  end)
end

function T.tests.entering_a_hidden_room_counts_the_visit_once()
  withGame({ mapSymbol = NORTHEAST_HIDDEN }, function(game)
    ensureEntryScript(game, "vanilla.hgss.scr_seq.0040.script_000")
    Drive.driveScriptToEnd(
      game,
      "vanilla.hgss.scr_seq.0040.script_000",
      "the hidden-room entry script"
    )
    Assert.equal(var(game, "VAR_UNK_40ED"), 1, "the first entry marks this hidden room visited")
    Assert.equal(var(game, "VAR_UNK_40F1"), 1, "the first entry adds one to the hidden-room visit count")
    game:restart()
    game:waitForFieldEntry()
    ensureEntryScript(game, "vanilla.hgss.scr_seq.0040.script_000")
    Drive.driveScriptToEnd(
      game,
      "vanilla.hgss.scr_seq.0040.script_000",
      "the repeated hidden-room entry script"
    )
    Assert.equal(var(game, "VAR_UNK_40ED"), 1, "the repeated entry keeps the visit mark")
    Assert.equal(var(game, "VAR_UNK_40F1"), 1, "the repeated entry never increments the count again")
  end)
end

function T.tests.the_second_room_item_ball_grants_once()
  withGame({ mapSymbol = NORTHEAST_SECOND }, function(game)
    standAt(game, 4, 9, "north")
    local before = game.runtime.bagService:quantity("HEAL_POWDER")
    game:pressAction()
    local scriptId = assert(game:interaction().scriptId, "the item ball answers action")
    Drive.driveScriptToEnd(game, scriptId, "the item ball script")
    Assert.equal(game.runtime.bagService:quantity("HEAL_POWDER"), before + 1, "the ball grants its item once")
    standAt(game, 4, 9, "north")
    game:pressAction()
    local againId = game:interaction().scriptId
    if againId ~= nil then
      Drive.driveScriptToEnd(game, againId, "the emptied item ball answers without a grant")
    else
      game:waitForFieldReady()
    end
    Assert.equal(game.runtime.bagService:quantity("HEAL_POWDER"), before + 1, "the emptied ball grants nothing more")
  end)
end

function T.tests.the_first_hall_visit_grants_the_report_once()
  withGame({ mapSymbol = HALL }, function(game)
    ensureEntryScript(game, "vanilla.hgss.scr_seq.0042.script_000")
    Drive.driveScriptToEnd(game, "vanilla.hgss.scr_seq.0042.script_000", "the hall entry grant")
    Assert.equal(game.runtime.bagService:quantity("UNOWN_REPORT"), 1, "the first hall visit grants the report item")
    Assert.isTrue(
      game.runtime.eventState:isFlagSet(FLAGS.FLAG_GOT_UNOWN_REPORT),
      "the grant records the report flag"
    )
    Assert.isTrue(
      game.runtime.eventState:isFlagSet(FLAGS.FLAG_HIDE_RUINS_OF_ALPH_ASSISTANTS),
      "the grant hides the assistants"
    )
    Assert.isTrue(
      game.runtime.eventState:isFlagSet(FLAGS.FLAG_HIDE_RUINS_OF_ALPH_TOURISTS),
      "the grant hides the tourists"
    )
    Assert.equal(var(game, "VAR_UNK_40CE"), 0, "the grant clears the hall progress variable")
    game:restart()
    game:waitForFieldEntry()
    ensureEntryScript(game, "vanilla.hgss.scr_seq.0042.script_000")
    Drive.driveScriptToEnd(game, "vanilla.hgss.scr_seq.0042.script_000", "the repeated hall entry")
    Assert.equal(game.runtime.bagService:quantity("UNOWN_REPORT"), 1, "re-entering the hall never grants a second report")
  end)
end

-- Records caught Unown forms through the live dex owner: the first form
-- arrives as a party gift, later forms as caught observations of the
-- same registered specimen shape production captures use.
local function catchUnownForms(game, forms)
  local mons = assert(game.runtime.monService, "live mon service required")
  local dex = assert(game.runtime.dexKnowledge, "live dex knowledge required")
  for _, form in ipairs(forms) do
    if mons:partyCount() == 0 then
      Assert.isTrue(
        mons:giveMon({ species = "UNOWN", level = 5, form = form, location = 7 }),
        "setup Unown joins through the live mon owner"
      )
    else
      local specimen = {}
      for key, value in pairs(mons:partyMon(0)) do
        specimen[key] = value
      end
      specimen.form = form
      dex:prepareChanges({
        observations = { { kind = "caught", specimen = dex:describe(specimen) } },
      }):publish()
    end
  end
end

local function talkToResearcher(game)
  standAt(game, 8, 5, "north")
  game:pressAction()
  Assert.equal(
    game:interaction().scriptId,
    "vanilla.hgss.scr_seq.0038.script_001",
    "action at the researcher runs the research script"
  )
  Drive.driveScriptToEnd(game, "vanilla.hgss.scr_seq.0038.script_001", "the researcher talk")
end

local function formRange(first, last)
  local forms = {}
  for form = first, last do
    forms[#forms + 1] = form
  end
  return forms
end

function T.tests.the_researcher_advances_one_level_per_qualified_talk()
  withGame({ mapSymbol = RESEARCH_CENTER }, function(game)
    local level = function()
      return var(game, "VAR_UNOWN_REPORT_LEVEL")
    end
    talkToResearcher(game)
    Assert.equal(level(), 0, "with no caught forms the researcher never advances")
    catchUnownForms(game, { 0 })
    talkToResearcher(game)
    Assert.equal(level(), 0, "a caught form with no solved visits never advances")
    setVar(game, "VAR_UNK_40EC", 2)
    talkToResearcher(game)
    Assert.equal(level(), 1, "one caught form and two solved visits advance to level one")
    talkToResearcher(game)
    Assert.equal(level(), 1, "a second talk at the same facts never advances twice")
    setVar(game, "VAR_UNK_40EC", 3)
    talkToResearcher(game)
    Assert.equal(level(), 2, "three solved visits advance to level two")
    setVar(game, "VAR_UNK_40EC", 4)
    talkToResearcher(game)
    Assert.equal(level(), 3, "four solved visits advance to level three")
    catchUnownForms(game, formRange(1, 25))
    talkToResearcher(game)
    Assert.equal(level(), 4, "all letters with at least two solved visits advance to level four")
    talkToResearcher(game)
    Assert.equal(level(), 4, "level four needs a hidden-room visit to advance")
    setVar(game, "VAR_UNK_40F1", 1)
    talkToResearcher(game)
    Assert.equal(level(), 5, "one hidden-room visit advances level four to five")
    talkToResearcher(game)
    Assert.equal(level(), 5, "level five needs all four hidden-room visits to advance")
    setVar(game, "VAR_UNK_40F1", 4)
    talkToResearcher(game)
    Assert.equal(level(), 6, "four hidden-room visits advance level five to six")
    talkToResearcher(game)
    Assert.equal(level(), 6, "the lab talk never advances past level six")
    Assert.notNil(game.runtime:captureGameSave(), "the research facts capture through the ordinary save")
    game:restart()
    game:waitForFieldEntry()
    Assert.equal(var(game, "VAR_UNOWN_REPORT_LEVEL"), 6, "the research level persists through save and reload")
    Assert.deepEqual(
      game.runtime.dexKnowledge:caughtVariants("UNOWN"),
      formRange(0, 25),
      "the caught letters persist in acquisition order"
    )
  end)
end

function T.tests.the_hall_entrance_event_advances_the_research_level_to_seven()
  local worldState = require("libs.hgss.src.field.FieldEventState").new()
  worldState:setVar(VARS.VAR_UNOWN_REPORT_LEVEL, 6)
  withGame({ mapSymbol = HALL_ENTRANCE, worldState = worldState }, function(game)
    standAt(game, 6, 8, "north")
    game:startScript("vanilla.hgss.scr_seq.0048.script_001")
    local snapshot = Drive.driveScriptToEnd(
      game,
      "vanilla.hgss.scr_seq.0048.script_001",
      "the hall entrance research event"
    )
    Assert.equal(var(game, "VAR_UNOWN_REPORT_LEVEL"), 7, "the entrance event advances the research level to seven")
    Assert.equal(snapshot.mapSymbol, RESEARCH_CENTER, "the event brings the player into the research center")
  end)
end

function T.tests.level_seven_advances_only_with_all_twenty_eight_forms()
  local worldState = require("libs.hgss.src.field.FieldEventState").new()
  worldState:setVar(VARS.VAR_UNOWN_REPORT_LEVEL, 7)
  withGame({ mapSymbol = RESEARCH_CENTER, worldState = worldState }, function(game)
    catchUnownForms(game, formRange(0, 26))
    talkToResearcher(game)
    Assert.equal(
      var(game, "VAR_UNOWN_REPORT_LEVEL"),
      7,
      "twenty-seven caught forms never advance level seven"
    )
    catchUnownForms(game, { 27 })
    talkToResearcher(game)
    Assert.equal(
      var(game, "VAR_UNOWN_REPORT_LEVEL"),
      8,
      "all twenty-eight caught forms advance level seven to eight"
    )
    talkToResearcher(game)
    Assert.equal(var(game, "VAR_UNOWN_REPORT_LEVEL"), 8, "level eight is terminal")
  end)
end

return T
