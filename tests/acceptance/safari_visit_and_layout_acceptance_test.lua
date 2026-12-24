-- Paid Safari visits through the retail reception script: admission
-- charges and gates on money and storage, the visit menu masks Save
-- behind Retire, spent-ball and retire exits close through the native
-- scripts exactly once, and the saved layout picks the physical chunk
-- each slot streams. Boots stop before GPU rendering.

local Assert = require("tests.support.Assert")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
local FieldEventState = require("libs.hgss.src.field.FieldEventState")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldState = require("game.hgss.src.field.FieldState")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local StartMenuFacts = require("tests.acceptance.support.StartMenuFacts")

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
    tags = { "field", "safari", "acceptance" },
  },
  tests = {},
}

-- The visit streams the saved layout's immutable variant cells on
-- demand; the harness host answers demand as ready, so the runner
-- preparation builds every variant cell job up front (matrix 212 is
-- 5x4, so variant indices reserve 20..91 past the canonical cells).
for index = 20, 91 do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "field-cell:212-" .. index
end
-- The canonical perimeter cells of the same matrix stream in
-- beside the variants; the map job only builds the entrance cell.
for _, index in ipairs({ 0, 1, 2, 3, 4, 5, 9, 10, 14, 15, 16, 17, 18, 19 }) do
  T.metadata.derivedAssets[#T.metadata.derivedAssets + 1] = "field-cell:212-" .. index
end

local INTERIOR = "MAP_SAFARI_ZONE_ENTRANCE_INTERIOR"
local EXTERIOR = "MAP_SAFARI_ZONE_ENTRANCE_EXTERIOR"
local SAFARI_FLAG = FieldScriptSymbols.flagsByName.FLAG_SYS_SAFARI

local function withGame(options, fn)
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      local game = FinalizedGameFixture.build(versionId, {
        location = {
          mapSymbol = options.map or INTERIOR,
          fieldX = options.fieldX or 4,
          fieldZ = options.fieldZ or 5,
          facing = options.facing or "north",
        },
        profile = {
          money = options.money or 3000,
          nationalDex = options.nationalDex or false,
          trainerId = 0,
        },
        worldState = FieldEventState.new(),
      })
      if options.safariTypes ~= nil then
        for index, areaType in ipairs(options.safariTypes) do
          game.safari.sets[1].areas[index].areaType = areaType
        end
      end
      return game
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = options.map or INTERIOR,
    save = "fresh",
    fieldOptions = { recordingScriptHosts = true },
  })
  local ok, err = xpcall(function()
    game:waitForFieldEntry()
    fn(game)
    Assert.isNil(game.runtime.errorText, "the production field must remain healthy: " .. tostring(game.runtime.errorText))
    Assert.equal(game:renderAttempts(), 0, "the safari visit journey must stop before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function giveLead(game)
  if game.runtime.monService:partyCount() == 0 then
    Assert.isTrue(
      game.runtime.monService:giveMon({ species = "CHIKORITA", level = 5 }),
      "setup lead joins through the live mon owner"
    )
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

-- Drives the running retail script state machine: confirm presses
-- dismiss modal dialogue, the context choice is walked to the wanted
-- row and confirmed, and plain ticks let movements, fades and warps
-- settle. Finishes only at the caller's semantic predicate.
local function scriptFaults(game)
  local faults = {}
  for _, record in ipairs(game:recordsNamed("script.error")) do
    local payload = record.payload or {}
    faults[#faults + 1] = tostring(payload.scriptId) .. ": " .. tostring(payload.message)
  end
  return faults
end

local function driveUntil(game, label, desiredChoice, predicate)
  for _ = 1, 1200 do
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
    if choice ~= nil and choice.state == "active" then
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
    and snapshot.foregroundScript == nil
end

local function enterZone(game)
  giveLead(game)
  game:pressAction()
  return driveUntil(game, "paid reception admission", 0, function(snapshot)
    return snapshot.mapSymbol == EXTERIOR and game.runtime.safariZone:isActive() and fieldReady(game, snapshot)
  end)
end

local function moneyOf(game)
  return game.runtime.playerData.profile.money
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
  end, 120)
  local status = game.runtime.applicationHost:status()
  return assert(status.menu, "the open field menu exposes its controller status")
end

local function closeMenu(game)
  game.runtime:pressMenu()
  game:step()
  game.runtime:releaseMenu()
  game:advanceUntil("the field menu closes", function(snapshot)
    return menuHostPhase(game) == FieldApplicationHost.PHASES.closed and fieldReady(game, snapshot)
  end, 120)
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

local function focusAction(game, id)
  local state = setmetatable({
    runtime = {
      input = game.runtime.input,
      actionKeys = game.runtime.actionKeys,
      cancelKeys = game.runtime.cancelKeys,
      menuKeys = game.runtime.menuKeys,
    },
  }, FieldState)
  local status = assert(game.runtime.applicationHost:status().menu)
  for _ = 1, #status.actions + 1 do
    if cursorActionId(game) == id then
      return
    end
    state:keypressed("s")
    game:step()
    state:keyreleased("s")
  end
  error("the menu never focuses " .. id, 0)
end

local function confirmFocused(game)
  game.runtime.input:pressAction("key:return")
  game:step()
  game.runtime.input:releaseAction("key:return")
end

local function tapAction(game, id)
  local status = assert(game.runtime.applicationHost:status().menu)
  local action = assert(menuAction(status, id), id .. " is drawn for touch")
  local rect = assert(
    game.runtime.uiManifest.startMenu.interactive.positions[action.position],
    "the tapped action owns a source hit rect"
  ).hitRect
  -- Pointer input arrives in host coordinates; the hit rect is in
  -- canonical logical space, so convert through the open menu's
  -- interactive placement like every other acceptance tap.
  local plan = assert(status.presentation, "the open menu publishes its presentation plan")
  local placement = nil
  for _, pane in ipairs(assert(plan.panes, "the plan carries its panes")) do
    if pane.interactive then
      placement = assert(pane.placement, "the interactive pane carries its placement")
    end
  end
  placement = assert(placement, "the plan carries an interactive pane")
  local x, y = LayoutGeometry.logicalToHost(placement, rect.x + rect.width / 2, rect.y + rect.height / 2)
  game.runtime.input:pointerDown("acceptance:safari-visit", x, y)
  game:step()
  game.runtime.input:pointerUp("acceptance:safari-visit", x, y)
  game:step()
end

local function retire(game, choice, activation)
  local status = openMenu(game)
  local retireAction = assert(menuAction(status, "vanilla.retire"), "Retire is drawn inside the visit")
  Assert.isTrue(retireAction.enabled, "Retire is usable inside the visit")
  Assert.isNil(menuAction(status, "vanilla.save"), "Save is absent inside the visit")
  if activation == "touch" then
    tapAction(game, "vanilla.retire")
  else
    focusAction(game, "vanilla.retire")
    confirmFocused(game)
  end
  game:advanceUntil("confirming Retire closes the menu into its script", function()
    return menuHostPhase(game) ~= FieldApplicationHost.PHASES.menu
  end, 240)
  -- The retire script is admitted on the next tick, so a bare
  -- readiness predicate would settle vacuously before it starts;
  -- require the script to be observed (locked, in dialogue, or at
  -- its choice) before readiness counts as settled. The scripted
  -- warp can also expose a transient ready moment after the landing
  -- while the exit script still owns the walk to the counter, so
  -- settled additionally requires no foreground script.
  local seenRetireScript = false
  return driveUntil(game, "the retire script settles", choice, function(snapshot)
    if snapshot.fieldLocked or snapshot.dialogue.modal or game:contextChoiceStatus() ~= nil then
      seenRetireScript = true
    end
    return seenRetireScript and fieldReady(game, snapshot) and snapshot.foregroundScript == nil
  end)
end

function T.tests.paid_reception_admits_with_the_exact_fee_and_opens_the_visit()
  withGame({ money = 500 }, function(game)
    enterZone(game)
    Assert.equal(moneyOf(game), 0, "admission debits the exact 500 fee once")
    Assert.isTrue(game.runtime.safariZone:isActive(), "admission opens the live visit")
    Assert.equal(game.runtime.safariZone:safariBalls(), 30, "admission counts thirty safari balls")
    Assert.equal(game.runtime.safariZone:visitSteps(), 0, "admission zeroes the visit step counter")
    Assert.isTrue(game.runtime.eventState:isFlagSet(SAFARI_FLAG), "admission raises the native safari system flag")
    Assert.equal(game:snapshot().mapSymbol, EXTERIOR, "admission warps to the zone exterior")
  end)
end

function T.tests.reception_denies_without_the_fee_and_a_declined_offer_charges_nothing()
  withGame({ money = 499 }, function(game)
    giveLead(game)
    game:pressAction()
    driveUntil(game, "an underfunded reception offer ends", 0, function(snapshot)
      return snapshot.mapSymbol == INTERIOR and fieldReady(game, snapshot)
      and not game.runtime.safariZone:isActive()
    end)
    Assert.equal(moneyOf(game), 499, "an underfunded offer debits nothing")
    Assert.isFalse(game.runtime.safariZone:isActive(), "an underfunded offer opens no visit")
    Assert.isFalse(game.runtime.eventState:isFlagSet(SAFARI_FLAG), "a denied offer raises no safari flag")
  end)

  withGame({ money = 500 }, function(game)
    giveLead(game)
    game:pressAction()
    driveUntil(game, "a declined reception offer ends", 1, function(snapshot)
      return snapshot.mapSymbol == INTERIOR and fieldReady(game, snapshot)
      and not game.runtime.safariZone:isActive()
    end)
    Assert.equal(moneyOf(game), 500, "declining the offer debits nothing")
    Assert.isFalse(game.runtime.safariZone:isActive(), "declining the offer opens no visit")
  end)
end

function T.tests.the_visit_menu_hides_save_behind_retire_and_exit_restores_saving()
  withGame({ money = 1000 }, function(game)
    enterZone(game)
    StartMenuFacts.grant(game, {
      "FLAG_GOT_POKEDEX",
      "FLAG_GOT_STARTER",
      "FLAG_GOT_BAG",
      "FLAG_GOT_POKEGEAR",
      "FLAG_GOT_TRAINER_CARD",
      "FLAG_GOT_SAVE_BUTTON",
      "FLAG_GOT_OPTIONS_BUTTON",
    })
    Assert.isNil(game.runtime:captureGameSave(), "no save record captures during a live visit")

    local status = openMenu(game)
    Assert.isNil(menuAction(status, "vanilla.save"), "Save is absent from the visit menu")
    local retireAction = assert(menuAction(status, "vanilla.retire"), "Retire is drawn in the visit menu")
    Assert.isTrue(retireAction.enabled, "Retire is enabled in the visit menu")
    Assert.notNil(menuAction(status, "vanilla.bag"), "Bag remains drawn during the visit")
    closeMenu(game)
    Assert.isTrue(game.runtime.safariZone:isActive(), "closing the menu keeps the visit live")

    retire(game, 1, "touch")
    Assert.isTrue(game.runtime.safariZone:isActive(), "declining Retire keeps the visit live")
    Assert.isTrue(game.runtime.eventState:isFlagSet(SAFARI_FLAG), "declining Retire keeps the safari flag")

    retire(game, 0, "button")
    Assert.equal(game:snapshot().mapSymbol, INTERIOR, "confirming Retire returns to the reception hall")
    Assert.isFalse(game.runtime.safariZone:isActive(), "confirming Retire closes the visit")
    Assert.isFalse(game.runtime.eventState:isFlagSet(SAFARI_FLAG), "confirming Retire clears the safari flag")
    Assert.equal(game.runtime.safariZone:safariBalls(), 0, "confirming Retire clears the ball counter")
    Assert.notNil(game.runtime:captureGameSave(), "ordinary saving works again after the visit")

    game.runtime.saveCoordinator:save()
    local stored = assert(game.runtime.saveStore:load(game.runtime.saveId), "the post-visit save publishes")
    Assert.equal(stored.playerData.profile.money, 500, "the persisted wallet carries the single admission debit")
    local types = {}
    for index, area in ipairs(stored.safari.sets[1].areas) do
      types[index] = area.areaType
    end
    Assert.deepEqual(types, { 0, 7, 1, 5, 3, 6 }, "the persisted personal layout survives the visit")
  end)
end

function T.tests.a_spent_final_ball_reached_in_the_field_closes_through_the_balls_out_script()
  withGame({ money = 1000 }, function(game)
    enterZone(game)
    local zone = game.runtime.safariZone
    local admission = zone:admitBattle()
    local decision = zone:acceptBattleReceipt({
      sessionId = admission.sessionId,
      mode = "safari",
      outcomeId = "acceptance-final-ball",
      ballsRemaining = 0,
      placements = { { destination = "party", species = "EEVEE" } },
    })
    Assert.equal(decision.script, "safari_balls_out", "the final catch names the balls-out closing script")
    Assert.equal(zone:safariBalls(), 0, "the final ball is spent at the native receipt boundary")
    game:move("north")
    driveUntil(game, "the balls-out fallback closes the visit", 0, function(snapshot)
      return snapshot.mapSymbol == INTERIOR and not zone:isActive() and fieldReady(game, snapshot)
    end)
    Assert.isFalse(game.runtime.eventState:isFlagSet(SAFARI_FLAG), "the balls-out close clears the safari flag")
    Assert.notNil(game.runtime:captureGameSave(), "saving works after the balls-out close")
  end)
end

function T.tests.the_saved_layout_selects_the_physical_chunks_and_encounters_together()
  withGame({ money = 1500, safariTypes = { 6, 7, 1, 5, 3, 0 } }, function(game)
    enterZone(game)
    local zone = game.runtime.safariZone
    local coverage = assert(
      game.runtime.physicalCoverage or (game.runtime.runtimeMap and game.runtime.runtimeMap.coverage),
      "the zone exterior owns physical coverage"
    )
    local matrix = nil
    for _, record in ipairs(coverage.index.matrices) do
      if record.matrixMemberId == 212 then
        matrix = record
      end
    end
    matrix = assert(matrix, "the selected index carries the safari matrix")
    local baseCount = matrix.width * matrix.height
    local layout = zone:activeLayout()
    for slot = 0, 5 do
      local x = 1 + slot % 3
      local z = 1 + math.floor(slot / 3)
      local areaType = layout.areas[slot + 1].areaType
      local selectedCell = assert(
        FieldCellCache.find(coverage.index, 212, x, z),
        "slot " .. slot .. " resolves in the selected index"
      )
      Assert.equal(selectedCell.landDataMemberId, 652 + areaType, "slot " .. slot .. " streams its saved chunk")
      Assert.equal(
        selectedCell.index,
        baseCount + slot * 12 + areaType,
        "slot " .. slot .. " streams its reserved variant identity"
      )
      Assert.equal(selectedCell.x, x, "slot " .. slot .. " keeps its matrix column")
      Assert.equal(selectedCell.z, z, "slot " .. slot .. " keeps its matrix row")
    end
    local firstSlots = zone:encounterSlots(0, "land", "day")
    local lastSlots = zone:encounterSlots(5, "land", "day")
    Assert.isTrue(
      not rawequal(firstSlots, lastSlots),
      "the swapped slots resolve their own encounter tables"
    )

    game:moveTo({ fieldX = 79, fieldZ = 90 })
    game:moveTo({ fieldX = 50, fieldZ = 90 })
    local west = assert(coverage.cells["1:2"], "the western boundary cell commits after streaming")
    Assert.equal(west.descriptor.landDataMemberId, 657, "the western slot streams the forest chunk (652 + 5)")
    local east = assert(coverage.cells["2:2"], "the eastern boundary cell stays committed after streaming")
    Assert.equal(east.descriptor.landDataMemberId, 655, "the eastern slot streams the wetland chunk (652 + 3)")
    local status = coverage:status()
    Assert.equal(status.synchronousPhysicalFallbackLoads, 0, "streaming never falls back to a synchronous load")
    Assert.isTrue(status.residentCount < 72, "only the demanded window resides, never every variant")

    retire(game, 0, "button")
    local candidate = zone:personalSet()
    candidate.areas[1], candidate.areas[6] = candidate.areas[6], candidate.areas[1]
    zone:commitPersonalSet(candidate)
    -- The reception counter tile itself is collision-blocked; the
    -- talk spot is the walkable tile south of it, reaching the
    -- receptionist across the counter.
    game:moveTo({ fieldX = 4, fieldZ = 6 })
    game:face("north")
    enterZone(game)
    local revisited = assert(
      game.runtime.physicalCoverage or (game.runtime.runtimeMap and game.runtime.runtimeMap.coverage)
    )
    local cell = assert(
      FieldCellCache.find(revisited.index, 212, 1, 1),
      "the first slot resolves after re-entry"
    )
    Assert.equal(cell.landDataMemberId, 652, "a committed layout change streams on the next visit, not the live one")
  end)
end

function T.tests.the_linked_desk_refuses_without_charge_or_admission()
  withGame({ money = 1000, nationalDex = true, fieldX = 18 }, function(game)
    giveLead(game)
    game:pressAction()
    driveUntil(game, "the linked desk refusal ends", 0, function(snapshot)
      return snapshot.mapSymbol == INTERIOR and fieldReady(game, snapshot)
    end)
    Assert.equal(moneyOf(game), 1000, "the linked desk debits nothing")
    Assert.isFalse(game.runtime.safariZone:isActive(), "the linked desk opens no visit")
    Assert.isFalse(game.runtime.eventState:isFlagSet(SAFARI_FLAG), "the linked desk raises no safari flag")
    Assert.equal(game.runtime.safariZone:capture().sets[2].areas[1].areaType, 0, "no guest layout is fabricated")
  end)
end

return T
