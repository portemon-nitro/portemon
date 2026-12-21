-- Production field integration for the solo blend workshop: the ordinary Bag
-- route and registered shortcut open the same workshop composition, closing
-- resumes the right host, field steps and civil days drive the existing
-- mixer owners, saved records survive reload, and Kurt keeps his legacy
-- selector.

local Assert = require("tests.support.Assert")
local Aprijuice = require("libs.hgss.src.items.Aprijuice")
local AcceptanceHarness = require("tests.acceptance.support.AcceptanceHarness")
local BagSave = require("libs.hgss.src.save.BagSave")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local Drive = require("tests.support.UnownReportDrive")
local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
local FieldMovement = require("tests.acceptance.support.FieldMovement")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldState = require("game.hgss.src.field.FieldState")
local Friendship = require("libs.mons.src.gen4.Friendship")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local LocalClock = require("game.src.LocalClock")
local MartSave = require("libs.hgss.src.save.MartSave")
local MenuSurface = require("libs.ui.src.MenuSurface")
local BlendWorkshopInterface = require("game.hgss.src.apricorn.BlendWorkshopInterface")
local BlendWorkshopMenuSurface = require("libs.hgss.src.ui.BlendWorkshopMenuSurface")
local FieldMenuCompositionCoordinator = require("game.hgss.src.field.FieldMenuCompositionCoordinator")
local SummaryCache = require("libs.assets.src.SummaryCache")
local SummaryModel = require("libs.hgss.src.ui.SummaryModel")
local PokegearJourneyFixture = require("tests.support.PokegearJourneyFixture")

local T = {
  metadata = {
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = {
      "field-runtime",
      "map-data:31",
      "map-data:33",
      "map-data:34",
      "map-data:47",
      "map-data:48",
      "map-data:60",
      "map-data:61",
      "map-data:67",
      "map:33",
      "map:34",
      "map:60",
      "map:61",
      "map:67",
      "apricorn-box:global",
      "summary:global",
    },
    tags = { "field", "bag", "apricorn", "blend_workshop" },
  },
  tests = {},
}

local MAP = "MAP_NEW_BARK"
local BOX_KEY = "APRICORN_BOX"
local APRICORN_KEYS = {
  "RED_APRICORN",
  "YLW_APRICORN",
  "BLU_APRICORN",
  "GRN_APRICORN",
  "PNK_APRICORN",
  "WHT_APRICORN",
  "BLK_APRICORN",
}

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

local function viewOf(status)
  return type(status.view) == "table" and status.view or status
end

local function actionIs(kind, fields)
  return function(action)
    if action.kind ~= kind then
      return false
    end
    if fields == nil then
      return true
    end
    for field, expected in pairs(fields) do
      if action[field] ~= expected then
        return false
      end
    end
    return true
  end
end

local function planOf(status)
  return assert(status.presentation or viewOf(status).presentation, "the workshop status carries its plan")
end

local function planToken(status)
  local plan = planOf(status)
  return plan.content ~= nil and plan.content.menuSurface or nil, plan
end

local function kindsOf(status)
  local token = assert(planToken(status), "the workshop plan carries a genuine menu surface")
  local kinds = {}
  for _, target in ipairs(MenuSurface.targets(token)) do
    kinds[target.action.kind] = true
  end
  return kinds
end

local function findTarget(status, predicate)
  local token = assert(planToken(status), "the workshop plan carries a genuine menu surface")
  for _, target in ipairs(MenuSurface.targets(token)) do
    if predicate(target.action, target) then
      return target, token, planOf(status)
    end
  end
  return nil, token, planOf(status)
end

local function requireTarget(status, predicate, label)
  local target, token, plan = findTarget(status, predicate)
  Assert.notNil(target, "the workshop plan exposes " .. label)
  return target, --[[@as table]]
    token,
    plan
end

local function interactivePane(plan)
  for _, pane in ipairs(assert(plan.panes, "the workshop plan publishes panes")) do
    if pane.interactive then
      return pane
    end
  end
  error("the workshop plan has no interactive pane", 0)
end

local function hostPoint(plan, target)
  local rect = assert(target.hitRect, "workshop target carries a press rectangle")
  local pane = interactivePane(plan)
  local hostX, hostY = LayoutGeometry.logicalToHost(pane.placement, rect.x + rect.width / 2, rect.y + rect.height / 2)
  Assert.isTrue(hostX ~= nil and hostY ~= nil, "the workshop target center inverts inside its pane")
  return hostX, hostY
end

local function bagBoxStatus(game)
  local flow = Drive.bagFlow(game)
  if flow.page ~= "apricorn_box" then
    return nil
  end
  return flow.child
end

local function boxStatusOf(game)
  local registered = game.runtime.kurtBoxHost
  if registered ~= nil and registered:status() ~= nil then
    return registered:status()
  end
  return bagBoxStatus(game)
end

local function waitForStatus(game, predicate, label, maxTicks)
  local status
  for _ = 1, maxTicks or 240 do
    status = boxStatusOf(game)
    if status ~= nil and predicate(status) then
      return status
    end
    game:step()
  end
  error(label .. " (status=" .. tostring(status ~= nil) .. ")", 0)
end

local function clickTarget(game, predicate, label)
  local status = assert(boxStatusOf(game), "the workshop is open before tapping " .. label)
  local target, _, plan = requireTarget(status, predicate, label)
  local hostX, hostY = hostPoint(plan, target)
  local source = "acceptance:blend-workshop:" .. label
  game.runtime.input:pointerDown(source, hostX, hostY)
  game:step()
  game.runtime.input:pointerUp(source, hostX, hostY)
  game:step()
  return target
end

local function assertWorkshopPlan(status)
  local plan = assert(status.presentation, "the workshop screen publishes its plan")
  Assert.equal(
    plan.inputKey,
    "blend-workshop",
    "the production entry publishes the blend workshop plan instead of the legacy Box presentation"
  )
  local token = assert(plan.content and plan.content.menuSurface, "the workshop plan carries a genuine menu surface")
  Assert.isTrue(MenuSurface.isPlan(token), "the accepted workshop plan is a genuine MenuSurface token")
  Assert.equal(#MenuSurface.hitConflicts(token), 0, "the workshop plan has no conflicting press rectangles")
  return token, plan
end

local function assertStage(status, expectedStage)
  assertWorkshopPlan(status)
  Assert.equal(viewOf(status).stage, expectedStage, "the workshop reaches its " .. expectedStage .. " stage")
  return assertWorkshopPlan(status)
end

local function martBucket(options)
  local bucket = MartSave.empty()
  for key, quantity in pairs(options.apricorns or {}) do
    bucket.apricorns[key] = quantity
  end
  if options.juice ~= nil then
    bucket.aprijuice = {
      queue = options.juice.queue or {},
      flavors = options.juice.flavors or { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = options.juice.mildness or 0,
      servings = options.juice.servings or 0,
      mixState = options.juice.mixState or 0,
      mixProgress = options.juice.mixProgress or 0,
      ageRemainder = options.juice.ageRemainder or 0,
    }
  end
  return bucket
end

local function bootFixture(options)
  options = options or {}
  local harness = AcceptanceHarness.new({
    gameFactory = function(versionId)
      local gameState = FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = MAP, fieldX = 10, fieldZ = 10, facing = "south" },
        bag = options.bag or BagSave.empty(),
        mart = options.mart or martBucket({}),
      })
      local bag = assert(gameState.bag, "the finalized fixture carries a Bag")
      bag.pockets.key_items = {
        { item = BOX_KEY, quantity = 1 },
        { item = "BICYCLE", quantity = 1 },
      }
      return gameState
    end,
  })
  local game = harness:boot({
    versionId = AcceptanceHarness.defaultVersion(),
    map = MAP,
    save = "fresh",
    fieldOptions = options.fieldOptions or { recordingScriptHosts = true },
  })
  game:waitForFieldEntry()
  local runtime = assert(game.runtime, "the boot owns a field runtime")
  game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_GOT_BAG })
  game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_GOT_SAVE_BUTTON })
  game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_GOT_OPTIONS_BUTTON })
  if options.mons == true then
    Assert.isTrue(
      runtime.monService:giveMon({ species = "CHIKORITA", level = 5, heldItem = "NONE", form = 0, location = 7 }),
      "the fixture lead mon joins through the live mon service"
    )
  end
  return game
end

local function openBagBox(game)
  local state = callbacks(game)
  Drive.openBag(game, state)
  Drive.focusBagItem(game, state, BOX_KEY)
  local useSlot = Drive.openItemUseSlot(game, BOX_KEY)
  Drive.selectActionSlot(game, state, useSlot)
  game:advanceUntil("the Bag opens the blend workshop", function()
    local status = Drive.bagHostStatus(game)
    local flow = status.phase == FieldApplicationHost.PHASES.application and status.application or nil
    return flow ~= nil and flow.page == "apricorn_box" and flow.child ~= nil
  end, 240)
  return assert(bagBoxStatus(game), "the Bag route publishes the workshop child status")
end

local function closeBagBoxToBag(game)
  game.runtime:pressCancel()
  game:step()
  game.runtime:releaseCancel()
  game:advanceUntil("closing the Box returns to the Bag", function()
    local flow = Drive.bagFlow(game)
    return flow.transition == nil
      and flow.page == "bag_browse"
      and flow.child ~= nil
      and flow.child.selected ~= nil
      and flow.child.selected.item == BOX_KEY
  end, 240)
end

local function leaveBagToField(game)
  for _ = 1, 6 do
    local status = game.runtime.applicationHost:status()
    if status.phase == FieldApplicationHost.PHASES.closed and not game:snapshot().fieldLocked then
      return
    end
    local beforePhase = status.phase
    -- Returning from a nested Box replaces the Bag leaf, whose opening
    -- gate consumes early cancel edges until its opening settles.
    if status.phase == FieldApplicationHost.PHASES.application then
      game:advanceUntil("the resumed Bag finishes opening", function()
        local current = game.runtime.applicationHost:status()
        if current.phase ~= FieldApplicationHost.PHASES.application then
          return true
        end
        local flow = current.application
        if flow == nil or flow.transition ~= nil then
          return false
        end
        return flow.child == nil or flow.child.phase ~= "opening"
      end, 240)
      beforePhase = game.runtime.applicationHost:status().phase
    end
    game.runtime:pressCancel()
    game:step()
    game.runtime:releaseCancel()
    game:advanceUntil("the Bag application advances toward the field", function()
      local current = game.runtime.applicationHost:status()
      if current.phase == FieldApplicationHost.PHASES.closed and not game:snapshot().fieldLocked then
        return true
      end
      return current.phase ~= beforePhase
    end, 240)
  end
  error("the Bag application never returned to the field", 0)
end

local function openRegisteredBox(game)
  local bag = assert(game.runtime.bagService, "the field runtime owns the Bag")
  if bag:registeredItems()[1] ~= BOX_KEY then
    Assert.equal(bag:tryRegister(BOX_KEY), "slot1", "the Box occupies the first registered slot")
  end
  local state = callbacks(game)
  state:keypressed("y")
  game:step()
  state:keyreleased("y")
  game:advanceUntil("the registered shortcut opens the workshop", function()
    return game.runtime.kurtBoxHost:status() ~= nil
  end, 180)
  local host = assert(game.runtime.kurtBoxHost, "the field runtime owns the Box host")
  local handle = assert(host:activeHandle(), "the open host publishes its handle")
  host:setPresentationReady(handle, true)
  game:step()
  return assert(host:status(), "the registered Box publishes its status")
end

local function closeRegisteredBox(game)
  game.runtime:pressCancel()
  game:step()
  game.runtime:releaseCancel()
  game:advanceUntil("closing the registered workshop returns to the field", function()
    return game.runtime.kurtBoxHost:status() == nil and not game:snapshot().fieldLocked
  end, 240)
  Assert.equal(
    game.runtime.applicationHost:status().phase,
    FieldApplicationHost.PHASES.closed,
    "the registered workshop fabricates no Bag or Start Menu parent"
  )
end

local function stepOnce(game)
  local player = game:snapshot().player
  local targets = {
    { fieldX = player.fieldX + 1, fieldZ = player.fieldZ },
    { fieldX = player.fieldX - 1, fieldZ = player.fieldZ },
    { fieldX = player.fieldX, fieldZ = player.fieldZ + 1 },
    { fieldX = player.fieldX, fieldZ = player.fieldZ - 1 },
  }
  for _, target in ipairs(targets) do
    local route = FieldMovement.route(game, target)
    if route ~= nil and #route == 1 then
      game:moveTo(target)
      return
    end
  end
  error("the fixture map has no adjacent walkable tile", 0)
end

function T.tests.bag_and_registered_routes_share_the_workshop_close_resume_and_reload()
  local game = bootFixture({
    mart = martBucket({ apricorns = { RED_APRICORN = 3, YLW_APRICORN = 1 } }),
  })
  local ok, err = xpcall(function()
    local mart = assert(game.runtime.martService, "the field runtime owns the Apricorn ledger")
    local bag = assert(game.runtime.bagService, "the field runtime owns the Bag")
    local boxStatus = openBagBox(game)
    assertStage(boxStatus, "dashboard")
    local status = boxStatus
    local redRow
    for _, row in ipairs(viewOf(status).stock) do
      if row.key == "RED_APRICORN" then
        redRow = row
      end
    end
    Assert.notNil(redRow, "the dashboard lists the Red Apricorn stock")
    Assert.equal(redRow.quantity, 3, "the dashboard reads the persisted Red Apricorn stock")
    Assert.equal(mart:apricornQuantity("RED_APRICORN"), 3)

    local bagUseRevision = bag:revision()
    clickTarget(game, function(action)
      return action.kind == "add" and action.ingredientKey == "RED_APRICORN"
    end, "Red add")
    local afterAdd = waitForStatus(game, function(candidate)
      return mart:apricornQuantity("RED_APRICORN") == 2 and #mart:aprijuiceState().queue == 1
    end, "the real field pointer queues one Red Apricorn")
    assertStage(afterAdd, "dashboard")
    Assert.equal(mart:aprijuiceState().queue[1], "RED_APRICORN")
    Assert.equal(bag:revision(), bagUseRevision, "working the Box never changes Bag inventory")

    closeBagBoxToBag(game)
    Assert.equal(Drive.bagFlow(game).page, "bag_browse", "closing the Box returns to the Bag browser")
    Assert.isNil(game.runtime.kurtBoxHost:status(), "the Bag route never opens the registered host")
    Assert.equal(game:renderAttempts(), 0, "the field journey stops before GPU rendering")
    leaveBagToField(game)
    Assert.notNil(game.runtime:captureGameSave(), "the field accepts saves again once the Bag closes")

    -- The encoded stock and pending mix persist through the real save path.
    PokegearJourneyFixture.saveAndReload(game)
    local reloadedMart = assert(game.runtime.martService, "the reloaded runtime owns the Apricorn ledger")
    local reloadedBag = assert(game.runtime.bagService, "the reloaded runtime owns the Bag")
    Assert.equal(reloadedMart:apricornQuantity("RED_APRICORN"), 2, "the saved record keeps the committed stock")
    Assert.deepEqual(
      reloadedMart:aprijuiceState().queue,
      { "RED_APRICORN" },
      "the saved record keeps the pending queue"
    )

    local registered = openRegisteredBox(game)
    assertStage(registered, "dashboard")
    local enabled = assert(viewOf(registered).stock, "the registered workshop exposes live stock")
    local redAfterReload
    for _, row in ipairs(enabled) do
      if row.key == "RED_APRICORN" then
        redAfterReload = row
      end
    end
    Assert.equal(assert(redAfterReload).quantity, 2, "the registered route opens the same workshop stock")
    closeRegisteredBox(game)
    Assert.notNil(game.runtime:captureGameSave(), "the field resumes after the registered workshop closes")

    -- A different registered item in the requested slot refuses the Box.
    local currentBag = assert(game.runtime.bagService, "the field runtime owns the Bag")
    if currentBag:registeredItems()[1] == BOX_KEY then
      Assert.isTrue(currentBag:unregister(BOX_KEY), "unregistering the Box frees the slot")
    end
    if currentBag:registeredItems()[1] ~= "BICYCLE" then
      Assert.equal(currentBag:tryRegister("BICYCLE"), "slot1", "a different registered item occupies the first slot")
    end
    Assert.isFalse(
      game.runtime.kurtBoxHost:openRegisteredBrowse(1),
      "the registered shortcut refuses a different registered item"
    )
    Assert.isNil(game.runtime.kurtBoxHost:status(), "the refused registration opens no Box")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

function T.tests.field_steps_and_days_drive_the_mixer_and_carry_the_ready_notice_across_reload()
  local date = { year = 2000, month = 1, day = 1, hour = 12, minute = 0, second = 0 }
  local penalized = false
  local clock = LocalClock.new(function()
    return date
  end)
  local weatherClock = {
    today = function()
      return { month = date.month, day = date.day }
    end,
    hasPenalty = function()
      return penalized
    end,
  }
  local game = bootFixture({
    mart = martBucket({
      apricorns = { BLU_APRICORN = 1 },
      juice = {
        queue = { "RED_APRICORN" },
        flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
        mildness = 0,
        servings = 0,
        mixState = 0,
        mixProgress = 99,
        ageRemainder = 0,
      },
    }),
    fieldOptions = { recordingScriptHosts = true, localClock = clock, weatherClock = weatherClock },
  })
  local ok, err = xpcall(function()
    local mart = assert(game.runtime.martService, "the field runtime owns the Apricorn ledger")
    local boxStatus = openBagBox(game)
    assertStage(boxStatus, "dashboard")
    Assert.equal(viewOf(boxStatus).mixer.mixProgress, 99, "the dashboard reads admitted pending progress")
    Assert.equal(#viewOf(boxStatus).mixer.queue, 1, "the dashboard shows the pending ingredient")
    Assert.equal(viewOf(boxStatus).mixer.servings, 0, "an unfinished mix shows no servings")
    closeBagBoxToBag(game)
    leaveBagToField(game)

    -- The opening idle tick establishes the calendar checkpoint.
    game:step()
    stepOnce(game)
    local blended = mart:aprijuiceState()
    Assert.equal(blended.servings, 3, "one committed field step completes the hundred-step blend")
    Assert.equal(#blended.queue, 0, "blending clears the pending queue")
    Assert.equal(blended.mixState, 2, "the completed blend publishes the fresh notice discriminator")

    local registered = openRegisteredBox(game)
    assertStage(registered, "readyNotice")
    Assert.equal(viewOf(registered).mixer.notice, "fresh", "the reopened workshop shows the ready notice")
    closeRegisteredBox(game)
    Assert.equal(mart:aprijuiceState().mixState, 2, "closing early never acknowledges the notice")

    game:save()
    PokegearJourneyFixture.saveAndReload(game)
    mart = assert(game.runtime.martService, "the reloaded runtime owns the Apricorn ledger")
    Assert.equal(mart:aprijuiceState().mixState, 2, "the saved record keeps the unacknowledged notice")

    local afterReload = openRegisteredBox(game)
    assertStage(afterReload, "readyNotice")
    Assert.equal(viewOf(afterReload).mixer.notice, "fresh", "the reloaded workshop still shows the notice")
    clickTarget(game, actionIs("acknowledge"), "acknowledge")
    local acknowledged = waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "dashboard"
    end, "the deliberate acknowledgment returns to the dashboard")
    assertStage(acknowledged, "dashboard")
    Assert.equal(mart:aprijuiceState().mixState, 1, "the explicit acknowledgment clears the notice")
    Assert.equal(mart:aprijuiceState().servings, 3, "acknowledging keeps the finished servings")
    closeRegisteredBox(game)

    -- An admitted unpenalized civil day ages the finished juice once.
    game:step()
    date.day = 2
    game:step()
    Assert.equal(mart:aprijuiceState().mildness, 10, "one admitted day adds the daily mildness aging")
    local agedStatus = openRegisteredBox(game)
    assertStage(agedStatus, "dashboard")
    Assert.equal(viewOf(agedStatus).mixer.mildness, 10, "the workshop shows the aged mildness")
    closeRegisteredBox(game)

    -- A penalized clock never ages the finished juice.
    penalized = true
    date.day = 3
    game:step()
    Assert.equal(mart:aprijuiceState().mildness, 10, "a penalized day applies no juice aging")
    local penalizedStatus = openRegisteredBox(game)
    assertStage(penalizedStatus, "dashboard")
    Assert.equal(viewOf(penalizedStatus).mixer.mildness, 10, "the workshop preserves the penalized mildness")
    closeRegisteredBox(game)
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

local function productionPerformanceModifiers(game)
  local runtime = assert(game.runtime, "the booted game owns its field runtime")
  local manifest = SummaryCache.loadManifest(assert(runtime.cacheFs, "the runtime owns its generated cache"))
  local provide = FieldMenuCompositionCoordinator.summaryContextProvider(runtime, manifest)
  local facts = SummaryModel.build(assert(runtime.monService, "the runtime owns its mon service"), 0, provide(), manifest)
  local modifiers = {}
  for _, row in ipairs(assert(facts.performance, "the production Summary projection carries performance rows")) do
    modifiers[row.stat] = row.modifier
  end
  return modifiers
end

function T.tests.registered_workshop_serves_and_purchases_against_live_party_and_performance()
  local game = bootFixture({
    mons = true,
    mart = martBucket({
      apricorns = { RED_APRICORN = 1 },
      juice = {
        flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 10 },
        mildness = 30,
        servings = 3,
        mixState = 1,
      },
    }),
  })
  local ok, err = xpcall(function()
    game:setWorldState({ flag = FieldScriptSymbols.flagsByName.FLAG_UNK_982 })
    local mart = assert(game.runtime.martService, "the field runtime owns the Apricorn ledger")
    local mons = assert(game.runtime.monService, "the field runtime owns the party service")
    local profile = assert(game.runtime.playerData and game.runtime.playerData.profile, "the runtime owns the profile")
    local opened = openRegisteredBox(game)
    assertStage(opened, "dashboard")

    local inspected = clickTarget(game, actionIs("inspect"), "inspect")
    local inspectStatus = waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "inspect"
    end, "inspection opens on the registered route")
    _ = inspected
    Assert.notNil(viewOf(inspectStatus).inspect, "the field workshop exposes the inspection view")
    clickTarget(game, actionIs("back"), "inspect back")
    waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "dashboard"
    end, "inspection returns to the dashboard")

    -- Own serving: one serving consumed, no wallet debit, custody and mood staged.
    local ownOffer = assert(mart:aprijuiceOffer(Aprijuice.OWN_INDEX), "the fixture own juice is offerable")
    local ownModifiers = Aprijuice.modifiers(ownOffer)
    local moneyBefore = profile.money
    local moodBefore = mons:partyMon(0).mood
    clickTarget(game, actionIs("ownServe"), "own serve")
    waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "recipient"
    end, "the own serving opens the recipient picker")
    clickTarget(game, function(action)
      return action.kind == "selectRecipient" and action.slot == 0
    end, "recipient slot 0")
    waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "confirm"
    end, "the recipient choice opens the review")
    clickTarget(game, actionIs("commit"), "confirm serve")
    local serveResult = waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "result"
    end, "the own serving reaches its committed result")
    assertStage(serveResult, "result")
    Assert.deepEqual(mons:partyAprijuice(0), ownModifiers, "the consumed own serving writes the party custody row")
    Assert.equal(mons:partyMon(0).mood, Friendship.applyMood(moodBefore, 20), "the recipient mood rises once")
    Assert.equal(mart:aprijuiceState().servings, 2, "one of the three own servings is consumed")
    Assert.equal(profile.money, moneyBefore, "the own serving costs nothing")
    local ownPerformance = productionPerformanceModifiers(game)
    for _, stat in ipairs({ "power", "stamina", "skill", "jump", "speed" }) do
      Assert.equal(
        ownPerformance[stat],
        ownModifiers[stat],
        "the production summary performance projection reads the committed own modifier for " .. stat
      )
    end
    clickTarget(game, actionIs("continue"), "serve continue")
    waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "dashboard"
    end, "the own serving result returns to the dashboard")

    -- Paid preset: exact charge, recipient effect, own mixer unchanged.
    clickTarget(game, actionIs("openSupply"), "supply")
    waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "supply"
    end, "the supply stage opens")
    clickTarget(game, function(action)
      return action.kind == "selectPreset" and action.offerIndex == 0
    end, "preset 0")
    waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "recipient"
    end, "the preset opens the recipient picker")
    clickTarget(game, function(action)
      return action.kind == "selectRecipient" and action.slot == 0
    end, "recipient slot 0")
    waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "confirm"
    end, "the preset review opens")
    local presetModifiers = Aprijuice.modifiers(assert(mart:aprijuiceOffer(0)))
    local moodBeforePreset = mons:partyMon(0).mood
    clickTarget(game, actionIs("commit"), "confirm preset")
    local presetResult = waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "result"
    end, "the paid purchase reaches its committed result")
    assertStage(presetResult, "result")
    local resultView = assert(viewOf(presetResult).result, "the purchase result publishes its committed facts")
    Assert.equal(resultView.charged, 250, "the purchase result reports the exact charge")
    Assert.equal(profile.money, moneyBefore - 250, "the wallet is debited exactly once")
    Assert.deepEqual(mons:partyAprijuice(0), presetModifiers, "the preset writes the party custody row")
    Assert.equal(mons:partyMon(0).mood, Friendship.applyMood(moodBeforePreset, 20), "the preset mood rises once")
    Assert.equal(mart:aprijuiceState().servings, 2, "the paid purchase leaves the own servings intact")
    local presetPerformance = productionPerformanceModifiers(game)
    for _, stat in ipairs({ "power", "stamina", "skill", "jump", "speed" }) do
      Assert.equal(
        presetPerformance[stat],
        presetModifiers[stat],
        "the production summary performance projection reads the committed preset modifier for " .. stat
      )
    end
    clickTarget(game, actionIs("continue"), "preset continue")
    waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "supply"
    end, "the purchase result returns to the supplier")
    clickTarget(game, actionIs("back"), "supply back")
    waitForStatus(game, function(candidate)
      return viewOf(candidate).stage == "dashboard"
    end, "backing out of the supplier returns to the dashboard")
    clickTarget(game, actionIs("add", { ingredientKey = "RED_APRICORN" }), "queue the remaining Red Apricorn")
    waitForStatus(game, function(candidate)
      return #viewOf(candidate).mixer.queue == 1 and viewOf(candidate).mixer.queue[1] == "RED_APRICORN"
    end, "the workshop queues the remaining Red Apricorn")
    mart:noteAprijuiceSteps(40)
    local moodAfterPreset = mons:partyMon(0).mood
    closeRegisteredBox(game)
    Assert.equal(game:renderAttempts(), 0, "the registered field journey stops before GPU rendering")

    PokegearJourneyFixture.saveAndReload(game)
    local reloadedMart = assert(game.runtime.martService, "the reloaded runtime owns the Apricorn ledger")
    local reloadedMons = assert(game.runtime.monService, "the reloaded runtime owns the party service")
    local reloadedProfile = assert(
      game.runtime.playerData and game.runtime.playerData.profile,
      "the reloaded runtime owns the player profile"
    )
    Assert.equal(reloadedProfile.money, moneyBefore - 250, "the saved wallet keeps the exact paid charge")
    Assert.deepEqual(reloadedMons:partyAprijuice(0), presetModifiers, "the saved party keeps the committed custody row")
    Assert.equal(reloadedMons:partyMon(0).mood, moodAfterPreset, "the saved recipient keeps the raised mood")
    local reloadedMixer = reloadedMart:aprijuiceState()
    Assert.equal(reloadedMixer.servings, 2, "the saved mixer keeps the consumed own serving count")
    Assert.deepEqual(reloadedMixer.queue, { "RED_APRICORN" }, "the saved mixer keeps the pending queue")
    Assert.equal(reloadedMixer.mixProgress, 40, "the saved mixer keeps its admitted blend progression")
    Assert.equal(reloadedMart:apricornQuantity("RED_APRICORN"), 0, "the queued stock debit persisted")
    Assert.equal(game:renderAttempts(), 0, "the reloaded field journey stops before GPU rendering")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

function T.tests.registered_workshop_consumes_blend_workshop_override_from_root_composition()
  local stubCommands = BlendWorkshopMenuSurface.commandSpecs({
    add = function() end,
    inspect = function() end,
    ownServe = function() end,
    openSupply = function() end,
    close = function() end,
    acknowledge = function() end,
    back = function() end,
    selectPreset = function() end,
    selectRecipient = function() end,
    commit = function() end,
    continue = function() end,
  })
  local defaultSet = BlendWorkshopInterface.defaults(stubCommands)
  local function custom(context, view)
    local plan = defaultSet[assert(context.configuration)](context, view)
    local content = plan.content
    if type(content) == "table" and content.menuSurface ~= nil then
      content = { menuSurface = content.menuSurface, source = "root-override" }
    end
    return {
      panes = plan.panes,
      frames = plan.frames,
      content = content,
      inputKey = plan.inputKey,
      render = plan.render,
      mapInput = plan.mapInput,
    }
  end
  local game = bootFixture({
    fieldOptions = {
      recordingScriptHosts = true,
      presentationOverrides = { blend_workshop = { nativeLike = custom } },
    },
  })
  local ok, err = xpcall(function()
    local status = openRegisteredBox(game)
    assertStage(status, "dashboard")
    Assert.equal(
      assert(status.presentation, "the overridden workshop publishes its plan").content.source,
      "root-override",
      "the root composition passes the blend_workshop override to the workshop"
    )
    closeRegisteredBox(game)
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

function T.tests.kurt_selector_keeps_its_legacy_mode_and_submits_once()
  local game = bootFixture({
    mart = martBucket({ apricorns = { WHT_APRICORN = 1 } }),
  })
  local ok, err = xpcall(function()
    local mart = assert(game.runtime.martService, "the field runtime owns the Apricorn ledger")
    local host = assert(game.runtime.kurtBoxHost, "the field runtime owns the Kurt Box host")
    local handle = host:open()
    host:setPresentationReady(handle, true)
    local status = assert(host:status(), "the legacy Kurt selector publishes its status")
    Assert.equal(status.hostMode, "kurt_select", "Kurt keeps his select mode")
    Assert.equal(status.presentation.inputKey, "apricorn-box", "Kurt keeps the legacy Box plan identity")
    Assert.notNil(status.rows, "the legacy selector lists its Apricorn rows")

    host:step(handle, { { type = "navigate", direction = "right" } })
    host:step(handle, { { type = "navigate", direction = "down" } })
    host:step(handle, { { type = "navigate", direction = "down" } })
    Assert.equal(host:status().selectedIndex, 6, "the legacy selector reaches the White Apricorn row")
    host:step(handle, { { type = "confirm" } })
    for _ = 1, 8 do
      host:step(handle, {})
    end
    Assert.equal(host:status().phase, "quantity", "the legacy selector enters its quantity panel")
    host:step(handle, { { type = "confirm" } })
    for _ = 1, 8 do
      host:step(handle, {})
    end
    Assert.equal(host:status().phase, "confirm", "the legacy selector enters its confirmation prompt")
    host:step(handle, { { type = "confirm" } })
    local result
    for _ = 1, 40 do
      host:step(handle, {})
      result = host:result(handle)
      if result ~= nil then
        break
      end
    end
    Assert.notNil(result, "the legacy Kurt selector publishes its selection result")
    Assert.deepEqual(result.selected, { apricornKey = "WHT_APRICORN", quantity = 1 }, "Kurt submits the chosen order")
    Assert.deepEqual(
      mart:pendingKurt(),
      { apricornKey = "WHT_APRICORN", quantity = 1 },
      "Kurt's order reaches the ledger"
    )
    Assert.equal(mart:apricornQuantity("WHT_APRICORN"), 0, "the chosen stock is spent once")
    host:close(handle)
    Assert.isFalse(host:isActive(), "closing releases the legacy selector")
  end, debug.traceback)
  game:close()
  if not ok then
    error(err, 0)
  end
end

return T
