-- The solo blend workshop over the live mart/mon services and the shared
-- menu framework: stock and pending/serving state, read-only inspection,
-- explicit completion acknowledgment, own and paid recipient workflows,
-- pointer/focus admission, measurement changes and coherent publication.

local Assert = require("tests.support.Assert")
local Aprijuice = require("libs.hgss.src.items.Aprijuice")
local BlendWorkshopComposition = require("game.hgss.src.apricorn.BlendWorkshopComposition")
local BlendWorkshopMenuSurface = require("libs.hgss.src.ui.BlendWorkshopMenuSurface")
local BlendWorkshopInterface = require("game.hgss.src.apricorn.BlendWorkshopInterface")
local BagSave = require("libs.hgss.src.save.BagSave")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FieldDialogueFixture = require("tests.support.FieldDialogueFixture")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local Friendship = require("libs.mons.src.gen4.Friendship")
local HgssBagService = require("libs.hgss.src.items.HgssBagService")
local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
local ItemCatalog = require("libs.items.src.ItemCatalog")
local ItemFixture = require("libs.items.tests.item_fixture")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local Lcrng = require("libs.mons.src.gen4.Lcrng")
local MartSave = require("libs.hgss.src.save.MartSave")
local MartService = require("libs.hgss.src.items.MartService")
local MenuSurface = require("libs.ui.src.MenuSurface")
local MonsSave = require("libs.mons.src.MonsSave")
local Party = require("libs.mons.src.Party")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local APRICORN_KEYS = {
  "RED_APRICORN",
  "YLW_APRICORN",
  "BLU_APRICORN",
  "GRN_APRICORN",
  "PNK_APRICORN",
  "WHT_APRICORN",
  "BLK_APRICORN",
}

local function zeroRow()
  return { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 }
end

local function measurement(width, height, signature, occupied)
  return {
    width = width,
    height = height,
    pixelRatio = 1,
    signature = signature or ("workshop:" .. width .. "x" .. height),
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      role = "world",
      touch = true,
      occupiedRegions = occupied and { { x = 0, y = 0, width = width, height = height } } or nil,
    }),
  }
end

---@param options table?
---@return table
local function fixture(options)
  options = options or {}
  local root = ItemFixture.buildAssetRoot()
  local itemCatalog = ItemCatalog.new(root)
  local bag = HgssBagService.new({ catalog = itemCatalog, bag = BagSave.empty() })
  local apricorns = {}
  for _, key in ipairs(APRICORN_KEYS) do
    apricorns[key] = true
  end
  local catalog = { cards = {}, apricorns = apricorns, seals = {}, decorations = {} }
  local profile = { money = options.money or 1000, badges = {}, nationalDex = false }
  local bucket = MartSave.empty()
  for key, quantity in pairs(options.apricorns or {}) do
    bucket.apricorns[key] = quantity
  end
  if options.juice ~= nil then
    bucket.aprijuice = {
      queue = options.juice.queue or {},
      flavors = options.juice.flavors or zeroRow(),
      mildness = options.juice.mildness or 0,
      servings = options.juice.servings or 0,
      mixState = options.juice.mixState or 0,
      mixProgress = options.juice.mixProgress or 0,
      ageRemainder = options.juice.ageRemainder or 0,
    }
  end
  local service = MartService.new({
    profile = profile,
    bag = bag,
    itemCatalog = itemCatalog,
    catalog = catalog,
    bucket = bucket,
  })

  local monCatalog = CatalogFixture.makeCatalog()
  local mons = HgssMonService.new({
    catalog = monCatalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(options.seed or 0xB1E0D001):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xB1E0D002, monCatalog)
  for index = 1, options.monCount or 0 do
    local species = options.identicalMons and "EEVEE" or (index == 1 and "CHIKORITA" or "EEVEE")
    local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 5 }))
    if options.nickname ~= nil then
      mon.nickname = options.nickname
    end
    Assert.isTrue(mons:addMon(mon), "the fixture mon joins the party")
  end
  local eggSlot = nil
  if options.withEgg then
    local egg = factory:createScriptEgg({
      species = "PICHU",
      profile = CatalogFixture.profile(),
      location = 2014,
      date = { year = 2009, month = 9, day = 13 },
    })
    Assert.isTrue(mons:addMon(egg), "the fixture egg joins the party")
    eggSlot = mons:partyCount() - 1
  end

  local state = {
    service = service,
    mons = mons,
    profile = profile,
    monCatalog = monCatalog,
    eggSlot = eggSlot,
    sounds = {},
    display = options.display or measurement(256, 192),
  }
  local runtime = {
    martService = service,
    monService = mons,
    playerData = { profile = profile, options = { textSpeed = "fastest", textFrame = 0 } },
    uiManifest = FieldUiFixture.manifest(),
    fontDef = FieldDialogueFixture.fontDef(),
    cacheFs = FieldUiFixture.cacheWithFontAndFrames(),
    presentationDisplay = state.display,
  }
  local opts = {
    measureDisplay = function()
      return state.display
    end,
    effect = function(sequence)
      state.sounds[#state.sounds + 1] = sequence
    end,
  }
  function state.setDisplay(nextDisplay)
    state.display = nextDisplay
    runtime.presentationDisplay = nextDisplay
  end
  state.runtime = runtime
  state.opts = opts
  return state
end

local function openWorkshop(state)
  local child = BlendWorkshopComposition.open(state.runtime, state.opts)
  Assert.isTrue(type(child) == "table", "the workshop composition returns a child screen state")
  for _, method in ipairs({
    "updateFixed",
    "step",
    "status",
    "takeResult",
    "takeIntent",
    "cancelPointerCapture",
    "dispose",
  }) do
    Assert.isTrue(type(child[method]) == "function", "the workshop child screen supports " .. method)
  end
  return child
end

local function viewOf(status)
  if type(status.view) == "table" then
    return status.view
  end
  return status
end

local function planOf(status)
  return assert(status.presentation or viewOf(status).presentation, "the workshop status carries its accepted plan")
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
  return kinds, token
end

local function assertStageAdmission(status, expectedStage)
  local stage = viewOf(status).stage
  Assert.equal(stage, expectedStage, "the published workshop plan reaches the expected stage")
  local allowedKinds = BlendWorkshopMenuSurface.stageKinds(expectedStage)
  local allowed = {}
  for _, kind in ipairs(allowedKinds) do
    allowed[kind] = true
  end
  local token = assert(planToken(status), "the workshop plan carries a genuine menu surface")
  Assert.isTrue(MenuSurface.isPlan(token), "the accepted plan is a genuine MenuSurface token")
  Assert.equal(#MenuSurface.hitConflicts(token), 0, "no two workshop controls share a conflicting press rectangle")
  for _, target in ipairs(MenuSurface.targets(token)) do
    local kind = assert(target.action.kind, "workshop controls carry a semantic action kind")
    Assert.isTrue(
      allowed[kind] == true,
      expectedStage .. " admits no " .. tostring(kind) .. " command through the published plan"
    )
  end
  return status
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
  local rect = assert(target.hitRect, "workshop target " .. target.id .. " carries a press rectangle")
  local pane = interactivePane(plan)
  local logicalX = rect.x + rect.width / 2
  local logicalY = rect.y + rect.height / 2
  local hostX, hostY = LayoutGeometry.logicalToHost(pane.placement, logicalX, logicalY)
  Assert.isTrue(hostX ~= nil and hostY ~= nil, "the target center inverts inside its interactive pane")
  return hostX, hostY, logicalX, logicalY
end

local function pointerDown(child, pointerId, x, y)
  child:updateFixed({ { type = "pointer_down", pointerId = pointerId, x = x, y = y } })
end

local function pointerUp(child, pointerId, x, y)
  child:updateFixed({ { type = "pointer_up", pointerId = pointerId, x = x, y = y } })
end

local function clickTargetCoordinates(child, target, plan, pointerId)
  local hostX, hostY, logicalX, logicalY = hostPoint(plan, target)
  local token = assert(planToken(child:status()), "the workshop plan carries a genuine menu surface")
  local hit = MenuSurface.hitTest(token, logicalX, logicalY)
  Assert.isTrue(
    hit ~= nil and hit.id == target.id,
    "the drawn control owns the hit test at its own center for " .. tostring(target.id)
  )
  pointerDown(child, pointerId, hostX, hostY)
  pointerUp(child, pointerId, hostX, hostY)
  return hostX, hostY
end

local function waitFor(child, predicate, label, maxTicks)
  local last = child:status()
  for _ = 1, maxTicks or 180 do
    if predicate(last) then
      return last
    end
    child:updateFixed({})
    last = child:status()
  end
  local kinds = kindsOf(last)
  local names = {}
  for kind in pairs(kinds) do
    names[#names + 1] = kind
  end
  table.sort(names)
  error(label .. " (stage=" .. tostring(viewOf(last).stage) .. " kinds=[" .. table.concat(names, ",") .. "])", 0)
end

local function waitForStage(child, stage, label)
  local status = waitFor(child, function(candidate)
    return viewOf(candidate).stage == stage
  end, label or ("the workshop reaches " .. stage))
  assertStageAdmission(status, stage)
  return status
end

local function activateTarget(child, predicate, label, expectedStage)
  local status = child:status()
  local target, _, plan = requireTarget(status, predicate, label)
  clickTargetCoordinates(child, target, plan, "touch:workshop")
  if expectedStage ~= nil then
    return waitForStage(child, expectedStage, label)
  end
  return waitFor(child, function(candidate)
    return planToken(candidate) ~= planToken(status) or viewOf(candidate).stage ~= viewOf(status).stage
  end, label .. " updates the workshop")
end

local function clickPoint(child, hostX, hostY, pointerId)
  pointerDown(child, pointerId or "touch:stale", hostX, hostY)
  pointerUp(child, pointerId or "touch:stale", hostX, hostY)
end

local function stockRow(status, key)
  local view = viewOf(status)
  local stock = assert(view.stock, "the workshop view carries ingredient stock")
  for _, row in ipairs(stock) do
    if row.key == key then
      return row
    end
  end
  return nil
end

local function stockQuantity(status, key)
  local row = assert(stockRow(status, key), "the workshop stock lists " .. key)
  return assert(row.quantity, "the workshop stock row carries its quantity")
end

local function mixerOf(status)
  local view = viewOf(status)
  return assert(view.mixer, "the workshop view carries the detached mixer projection")
end

local function walletOf(status)
  return assert(viewOf(status).wallet, "the workshop view carries the live wallet balance")
end

local function confirmationOf(status)
  return assert(viewOf(status).confirmation, "the workshop confirmation view carries its review")
end

local function quoteAt(view, offerIndex)
  for _, offer in ipairs(assert(view.offers, "the supplier view carries preset quotes")) do
    if offer.index == offerIndex then
      return offer
    end
  end
  return nil
end

local function recipientRows(status)
  local recipients = viewOf(status).recipients
  Assert.isTrue(type(recipients) == "table", "the recipient view lists party recipients")
  return recipients
end

local function recipientRow(status, slot0)
  for _, row in ipairs(recipientRows(status)) do
    if row.slot == slot0 then
      return row
    end
  end
  return nil
end

local function reachConfirm(child, source, offerIndex, slot0)
  for _ = 1, 24 do
    local status = child:status()
    local stage = viewOf(status).stage
    if stage == "confirm" then
      local confirmation = confirmationOf(status)
      Assert.equal(confirmation.offerIndex, offerIndex, "the review keeps its selected domain offer identity")
      Assert.equal(confirmation.slot, slot0, "the review keeps its selected recipient slot")
      return status
    end
    if stage == "dashboard" then
      if source == "own" then
        activateTarget(child, actionIs("ownServe"), "the own serving control", "recipient")
      else
        activateTarget(child, actionIs("openSupply"), "the supply control", "supply")
      end
    elseif stage == "supply" then
      activateTarget(child, function(action)
        return action.kind == "selectPreset" and action.offerIndex == offerIndex
      end, "the preset " .. tostring(offerIndex) .. " offer", "recipient")
    elseif stage == "recipient" then
      activateTarget(child, function(action)
        return action.kind == "selectRecipient" and action.slot == slot0
      end, "recipient slot " .. tostring(slot0), "confirm")
    else
      error("cannot reach confirmation from workshop stage " .. tostring(stage), 0)
    end
  end
  error("the workshop confirmation flow did not settle", 0)
end

local function focusPathTo(token, startFocusId, predicate)
  local targets = MenuSurface.targets(token)
  local byId = {}
  for _, target in ipairs(targets) do
    byId[target.id] = target
  end
  local startTarget = assert(byId[startFocusId], "the current focus names a published focusable target")
  if predicate(startTarget.action, startTarget) then
    return {}, startTarget
  end
  local graph = MenuSurface.focusGraph(token)
  local directions = { "up", "down", "left", "right" }
  local queue = { { id = startFocusId, path = {} } }
  local seen = { [startFocusId] = true }
  local head = 1
  while head <= #queue do
    local current = queue[head]
    head = head + 1
    for _, direction in ipairs(directions) do
      local links = assert(graph[current.id], "focus node exists in the graph")
      for _, nextNode in ipairs(assert(links[direction], "focus direction exists in the graph")) do
        if not seen[nextNode] then
          local path = {}
          for index, step in ipairs(current.path) do
            path[index] = step
          end
          path[#path + 1] = direction
          local nextTarget = assert(byId[nextNode], "the focus graph names a published control")
          if predicate(nextTarget.action, nextTarget) then
            local events = {}
            for _, step in ipairs(path) do
              events[#events + 1] = { type = "navigate", direction = step }
            end
            return events, nextTarget
          end
          seen[nextNode] = true
          queue[#queue + 1] = { id = nextNode, path = path }
        end
      end
    end
  end
  error("the workshop focus graph never reaches the requested control", 0)
end

local function activateFocused(child, predicate, label)
  local status = child:status()
  local token = assert(planToken(status), "the workshop plan carries a genuine menu surface")
  local startFocusId = assert(viewOf(status).focusId, "the workshop has an enabled initial focus")
  local events, target = focusPathTo(token, startFocusId, predicate)
  for _, event in ipairs(events) do
    child:updateFixed({ event })
  end
  Assert.equal(viewOf(child:status()).focusId, target.id, label .. " is visibly focused before confirmation")
  child:updateFixed({ { type = "confirm" } })
  return waitFor(child, function(candidate)
    return planToken(candidate) ~= token or viewOf(candidate).stage ~= viewOf(status).stage
  end, label .. " updates the workshop")
end

local function openAt(options)
  local state = fixture(options)
  local child = openWorkshop(state)
  return child, state
end

function T.dashboard_adds_once_for_pointer_and_focus_and_refuses_full_or_empty_stock()
  local child, state = openAt({ apricorns = { RED_APRICORN = 4, YLW_APRICORN = 2 } })
  local opened = child:status()
  Assert.isTrue(opened.open == true, "the workshop opens")
  Assert.equal(planOf(opened).inputKey, "blend-workshop", "the workshop publishes its own plan identity")
  assertStageAdmission(opened, "dashboard")
  Assert.isNil(child:takeIntent(), "the workshop has no field-script intent")
  Assert.equal(stockQuantity(opened, "RED_APRICORN"), 4, "the dashboard reads the live Red stock")
  Assert.equal(stockQuantity(opened, "YLW_APRICORN"), 2, "the dashboard reads the live Yellow stock")
  Assert.equal(stockQuantity(opened, "BLU_APRICORN"), 0, "an empty stack is shown as zero")
  Assert.isNil(
    findTarget(opened, function(action)
      return action.kind == "add" and action.ingredientKey == "BLU_APRICORN"
    end),
    "a zero-quantity ingredient cannot be added"
  )
  local ylwBefore, ylwToken = requireTarget(opened, function(action)
    return action.kind == "add" and action.ingredientKey == "YLW_APRICORN"
  end, "the Yellow add control")
  _ = ylwToken

  activateTarget(child, function(action)
    return action.kind == "add" and action.ingredientKey == "RED_APRICORN"
  end, "the Red add control")
  local afterPointer = waitFor(child, function(status)
    return stockQuantity(status, "RED_APRICORN") == 3 and #mixerOf(status).queue == 1
  end, "the pointer add debits Red stock once")
  Assert.equal(mixerOf(afterPointer).queue[1], "RED_APRICORN", "the queued ingredient is the Red Apricorn")
  Assert.equal(mixerOf(afterPointer).mixProgress, 0, "a fresh queue starts at zero progress")
  Assert.equal(mixerOf(afterPointer).servings, 0, "an unblended queue yields no servings")
  Assert.equal(state.service:apricornQuantity("RED_APRICORN"), 3, "the committed stock matches the service")
  assert(MenuSurface.isPlan(assert(planToken(afterPointer), "the accepted plan remains a genuine token")))
  local ylwAfterPointer = requireTarget(afterPointer, function(action)
    return action.kind == "add" and action.ingredientKey == "YLW_APRICORN"
  end, "the Yellow add control")
  Assert.equal(ylwAfterPointer.id, ylwBefore.id, "the ingredient control keeps its stable id across a revision")
  Assert.isTrue(
    ylwAfterPointer.identity ~= ylwBefore.identity,
    "the ingredient action identity advances with the mixer revision"
  )
  assertStageAdmission(afterPointer, "dashboard")

  activateFocused(child, function(action)
    return action.kind == "add" and action.ingredientKey == "YLW_APRICORN"
  end, "the Yellow add control")
  local afterFocus = waitFor(child, function(status)
    return stockQuantity(status, "YLW_APRICORN") == 1 and #mixerOf(status).queue == 2
  end, "the focused add debits Yellow stock once")
  Assert.deepEqual(mixerOf(afterFocus).queue, { "RED_APRICORN", "YLW_APRICORN" }, "focus activation adds one Apricorn")

  for _ = 1, 3 do
    activateTarget(child, function(action)
      return action.kind == "add" and action.ingredientKey == "RED_APRICORN"
    end, "the Red add control")
    waitFor(child, function(status)
      return #mixerOf(status).queue == 2 + _
    end, "the queue grows to " .. tostring(2 + _))
  end
  local full = child:status()
  Assert.equal(#mixerOf(full).queue, 5, "five queued ingredients fill the mixer queue")
  Assert.equal(stockQuantity(full, "RED_APRICORN"), 0, "five adds spend five Red Apricorns")
  Assert.equal(stockQuantity(full, "YLW_APRICORN"), 1, "a stocked ingredient remains visible while the queue is full")
  Assert.isNil(
    findTarget(full, function(action)
      return action.kind == "add"
    end),
    "the full queue disables every ingredient add control"
  )
  local fullPlan = planOf(full)
  local ylwRow = stockRow(full, "YLW_APRICORN")
  _ = ylwRow
  local oldYlwTarget = assert(ylwBefore, "the earlier Yellow control was captured")
  local oldX, oldY = hostPoint(fullPlan, oldYlwTarget)
  local beforeFullClick = state.service:capture()
  clickPoint(child, oldX, oldY)
  Assert.deepEqual(
    state.service:capture(),
    beforeFullClick,
    "a tap where the full-queue add control stood changes nothing"
  )
  child:dispose()
end

function T.add_press_survives_no_stale_revision_and_validates_with_fresh_projection()
  local child, state = openAt({ apricorns = { RED_APRICORN = 2 } })
  local status = assertStageAdmission(child:status(), "dashboard")
  local target, _, plan = requireTarget(status, function(action)
    return action.kind == "add" and action.ingredientKey == "RED_APRICORN"
  end, "the Red add control")
  local hostX, hostY = hostPoint(plan, target)
  pointerDown(child, "touch:held", hostX, hostY)
  Assert.isTrue(state.service:tryGiveApricorn("BLU_APRICORN", 1), "an external stock change advances the revision")
  pointerUp(child, "touch:held", hostX, hostY)
  Assert.equal(state.service:apricornQuantity("RED_APRICORN"), 2, "a held press across a revision cannot add")
  Assert.equal(#state.service:aprijuiceState().queue, 0, "a stale add press leaves the queue empty")
  local refreshed = child:status()
  Assert.equal(stockQuantity(refreshed, "BLU_APRICORN"), 1, "the refreshed view carries the external stock change")
  assertStageAdmission(refreshed, "dashboard")
  child:dispose()
end

function T.pending_progress_and_servings_stay_distinct_and_inspection_is_read_only()
  local child, state = openAt({
    apricorns = { RED_APRICORN = 1 },
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 10 },
      mildness = 40,
      servings = 3,
      mixState = 1,
    },
  })
  local opened = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(mixerOf(opened).servings, 3, "existing servings are visible on the dashboard")
  Assert.equal(mixerOf(opened).mixProgress, 0, "the empty pending queue has no progress")
  Assert.deepEqual(mixerOf(opened).flavors, { power = 20, stamina = 0, skill = 0, jump = 0, speed = 10 })

  activateTarget(child, function(action)
    return action.kind == "add" and action.ingredientKey == "RED_APRICORN"
  end, "the Red add control")
  local pending = waitFor(child, function(status)
    return #mixerOf(status).queue == 1 and stockQuantity(status, "RED_APRICORN") == 0
  end, "the add queues the pending ingredient")
  Assert.equal(mixerOf(pending).servings, 3, "pending ingredients coexist with existing servings")
  Assert.equal(mixerOf(pending).mixProgress, 0, "a newly queued mix starts at zero progress")

  state.service:noteAprijuiceSteps(40)
  child:updateFixed({})
  local progressed = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(mixerOf(progressed).mixProgress, 40, "the view refreshes admitted step progress")
  Assert.equal(mixerOf(progressed).servings, 3, "pending progress keeps the existing servings")
  Assert.equal(mixerOf(progressed).mixState, 1, "an unfinished mix keeps the truthful persisted completion state")

  local beforeInspect = state.service:capture()
  local partyBefore = state.mons:capture()
  local inspected = activateTarget(child, actionIs("inspect"), "the inspect control", "inspect")
  local view = viewOf(inspected)
  local expected = state.service:aprijuiceState()
  local inspectView = assert(view.inspect, "the inspect stage exposes the juice values")
  Assert.deepEqual(inspectView.flavors, expected.flavors, "inspection reports the live flavors")
  Assert.equal(inspectView.mildness, expected.mildness, "inspection reports the live mildness")
  local ranking = assert(inspectView.rank, "inspection carries the project's qualitative ranking")
  local expectedRanking = Aprijuice.rank(expected)
  Assert.deepEqual(ranking.entries, expectedRanking.entries, "inspection ranks through the shared pure helper")
  Assert.deepEqual(ranking.order, expectedRanking.order, "inspection ranks the flavor order through the shared helper")
  Assert.deepEqual(state.service:capture(), beforeInspect, "inspection never mutates the mart owner")
  Assert.deepEqual(state.mons:capture(), partyBefore, "inspection never mutates the party owner")

  local returned = activateTarget(child, actionIs("back"), "the inspect back control", "dashboard")
  Assert.equal(mixerOf(returned).mixProgress, 40, "returning keeps the read-only state intact")
  Assert.deepEqual(state.service:capture(), beforeInspect, "back from inspection changes nothing")
  child:dispose()
end

local function openNoticeFixture(mixState)
  return openAt({
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 30,
      servings = 3,
      mixState = mixState,
    },
  })
end

local function closeFromNotice(child)
  local status = child:status()
  local target, _, plan = requireTarget(status, actionIs("close"), "the ready-notice close control")
  clickTargetCoordinates(child, target, plan, "touch:close")
  local closedStatus = waitFor(child, function(candidate)
    return candidate.open == false
  end, "the ready notice closes explicitly")
  _ = closedStatus
  local result = child:takeResult()
  Assert.deepEqual(result, { kind = "closed" }, "closing publishes the ordinary closed result")
  Assert.isNil(child:takeResult(), "the close result is taken once")
  Assert.isNil(child:takeIntent(), "closing publishes no field-script intent")
  child:dispose()
end

local function assertReadyNoticeAndAcknowledge(mixState, noticeKind)
  local child, state = openNoticeFixture(mixState)
  local opened = assertStageAdmission(child:status(), "readyNotice")
  Assert.equal(mixerOf(opened).notice, noticeKind, "the notice reports the persisted completion discriminator")
  Assert.equal(mixerOf(opened).servings, 3, "the completion keeps its finished servings")
  closeFromNotice(child)

  local reopened = openWorkshop(state)
  local again = assertStageAdmission(reopened:status(), "readyNotice")
  Assert.equal(mixerOf(again).notice, noticeKind, "an unacknowledged notice survives an early close")
  Assert.equal(state.service:aprijuiceState().mixState, mixState, "closing early never acknowledges the notice")

  local token = assert(planToken(again), "the ready notice carries a genuine menu surface")
  local acknowledge, _, plan = requireTarget(again, actionIs("acknowledge"), "the acknowledge control")
  local hostX, hostY = hostPoint(plan, acknowledge)
  pointerDown(reopened, "touch:ack", hostX, hostY)
  Assert.isTrue(
    state.service:tryGiveApricorn("BLU_APRICORN", 1),
    "an external stock change advances the mixer revision while the press is held"
  )
  pointerUp(reopened, "touch:ack", hostX, hostY)
  Assert.equal(state.service:aprijuiceState().mixState, mixState, "a held stale acknowledgment never clears the notice")
  Assert.equal(state.service:aprijuiceState().notice, noticeKind, "the notice remains pending after a stale dismissal")
  local refreshed = reopened:status()
  assertStageAdmission(refreshed, "readyNotice")
  Assert.isTrue(planToken(refreshed) ~= token, "a stale dismissal refreshes the accepted plan")
  Assert.isTrue(mixerOf(refreshed).revision > mixerOf(again).revision, "the refreshed view carries the new revision")

  local acknowledged = activateTarget(reopened, actionIs("acknowledge"), "the acknowledge control", "dashboard")
  Assert.equal(mixerOf(acknowledged).notice, nil, "the acknowledged view publishes no pending notice")
  Assert.equal(mixerOf(acknowledged).servings, 3, "acknowledging keeps the finished servings")
  local stateAfterAck = state.service:aprijuiceState()
  Assert.equal(stateAfterAck.mixState, 1, "acknowledging moves the completion to its consumed state")
  Assert.isNil(stateAfterAck.notice, "acknowledging clears the persisted notice")
  reopened:dispose()

  local third = openWorkshop(state)
  local plain = assertStageAdmission(third:status(), "dashboard")
  Assert.equal(mixerOf(plain).servings, 3, "reopening after acknowledgment shows the ordinary dashboard")
  third:dispose()
end

function T.ready_notice_survives_close_and_clears_only_on_a_current_deliberate_acknowledgment()
  assertReadyNoticeAndAcknowledge(2, "fresh")
  assertReadyNoticeAndAcknowledge(3, "revised")
end

local function ownModifiers(state)
  local offer = assert(state.service:aprijuiceOffer(Aprijuice.OWN_INDEX), "the fixture has an own offer")
  return Aprijuice.modifiers(offer)
end

function T.own_serving_recipient_review_commit_cancel_and_result_flow()
  local child, state = openAt({
    money = 1000,
    monCount = 2,
    withEgg = true,
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 0,
      servings = 3,
      mixState = 1,
    },
  })
  local dashboard = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(mixerOf(dashboard).servings, 3, "the own serving flow starts with three servings")
  requireTarget(dashboard, actionIs("ownServe"), "the own serving control")

  local recipientStage = activateTarget(child, actionIs("ownServe"), "the own serving control", "recipient")
  local eggSlot = assert(state.eggSlot, "the fixture carries an egg slot")
  local eggRow = recipientRow(recipientStage, eggSlot)
  Assert.notNil(eggRow, "the recipient list names the egg slot")
  Assert.isFalse(eggRow.eligible == true, "the egg recipient is unavailable")
  Assert.equal(recipientRow(recipientStage, 0).eligible, true, "the first party mon is eligible")
  Assert.isNil(
    findTarget(recipientStage, function(action)
      return action.kind == "selectRecipient" and action.slot == eggSlot
    end),
    "an egg has no selectable recipient control"
  )
  Assert.equal(state.mons:partyAprijuice(0).power, 0, "entering the recipient picker mutates nothing")
  Assert.equal(state.profile.money, 1000, "the own flow never enters a wallet transaction")

  local backToDashboard = activateTarget(child, actionIs("back"), "the recipient back control", "dashboard")
  Assert.equal(mixerOf(backToDashboard).servings, 3, "backing out of the picker keeps every serving")

  requireTarget(backToDashboard, actionIs("ownServe"), "the own serving control")
  activateTarget(child, actionIs("ownServe"), "the own serving control", "recipient")
  local confirmStatus = activateTarget(child, function(action)
    return action.kind == "selectRecipient" and action.slot == 0
  end, "recipient slot 0", "confirm")
  local review = confirmationOf(confirmStatus)
  Assert.equal(review.offerIndex, Aprijuice.OWN_INDEX, "the review uses the domain own offer identity")
  Assert.equal(review.slot, 0, "the review names the selected party slot")
  Assert.equal(state.mons:partyAprijuice(0).power, 0, "reviewing consumes nothing")
  Assert.equal(state.profile.money, 1000, "reviewing an own serving costs nothing")

  local recipientAgain = activateTarget(child, actionIs("back"), "the confirm back control", "recipient")
  _ = recipientAgain
  activateTarget(child, function(action)
    return action.kind == "selectRecipient" and action.slot == 0
  end, "recipient slot 0", "confirm")

  local commitTarget, _, commitPlan = requireTarget(child:status(), actionIs("commit"), "the commit control")
  local commitX, commitY = hostPoint(commitPlan, commitTarget)
  local moodBefore = state.mons:partyMon(0).mood
  pointerDown(child, "touch:commit", commitX, commitY)
  pointerUp(child, "touch:commit", commitX, commitY)
  -- Replayed releases of the same press must not commit twice.
  pointerUp(child, "touch:commit", commitX, commitY)
  local resultStatus = waitForStage(child, "result", "the own serving presents its committed result")
  local expectedModifiers = ownModifiers(state)
  Assert.deepEqual(state.mons:partyAprijuice(0), expectedModifiers, "the committed own serving writes its modifiers")
  Assert.equal(state.mons:partyMon(0).mood, Friendship.applyMood(moodBefore, 20), "the recipient mood rises once")
  Assert.equal(state.mons:partyAprijuice(1).power, 0, "the other party member keeps its zero row")
  Assert.equal(state.service:aprijuiceState().servings, 2, "one own serving is consumed once")
  Assert.equal(state.profile.money, 1000, "serving the player's own juice costs nothing")
  local result = assert(viewOf(resultStatus).result, "the result stage exposes the committed result")
  Assert.equal(result.offerIndex, Aprijuice.OWN_INDEX, "the result names the own offer")
  Assert.equal(result.slot, 0, "the result names the served slot")
  Assert.equal(result.servings, 2, "the result reports the remaining own servings")
  Assert.deepEqual(result.aprijuice, expectedModifiers, "the result reports the committed modifiers")
  Assert.isTrue(result.charged == nil or result.charged == 0, "the own result reports no charge")

  local continued = activateTarget(child, actionIs("continue"), "the result continue control", "dashboard")
  Assert.equal(mixerOf(continued).servings, 2, "continuing returns to the refreshed dashboard")
  Assert.isNil(viewOf(continued).result, "the dashboard carries no stale result")
  child:dispose()
end

function T.own_serving_and_recipient_controls_disable_when_unavailable()
  local emptyChild = openAt({ apricorns = {} })
  local emptyStatus = assertStageAdmission(emptyChild:status(), "dashboard")
  Assert.isNil(findTarget(emptyStatus, actionIs("ownServe")), "an empty mixer offers no own serving control")
  emptyChild:dispose()

  local child, state = openAt({
    monCount = 0,
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 0,
      servings = 3,
      mixState = 1,
    },
  })
  local opened = assertStageAdmission(child:status(), "dashboard")
  requireTarget(opened, actionIs("ownServe"), "the own serving control")
  local emptyParty = activateTarget(child, actionIs("ownServe"), "the own serving control", "recipient")
  local rows = recipientRows(emptyParty)
  for _, row in ipairs(rows) do
    Assert.isFalse(row.eligible == true, "an empty party offers no eligible recipient")
  end
  Assert.isNil(
    findTarget(emptyParty, function(action)
      return action.kind == "selectRecipient"
    end),
    "an empty party has no selectable recipient control"
  )
  local returned = activateTarget(child, actionIs("back"), "the recipient back control", "dashboard")
  Assert.equal(mixerOf(returned).servings, 3, "backing out of an empty picker keeps every serving")
  Assert.equal(state.service:aprijuiceState().servings, 3, "an empty recipient stage never consumes a serving")
  child:dispose()
end

function T.supplier_requires_exact_funds_and_commits_the_quoted_preset_without_touching_own_mix()
  local child, state = openAt({
    money = 249,
    monCount = 2,
    apricorns = { YLW_APRICORN = 1 },
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 30,
      servings = 3,
      mixState = 1,
    },
  })
  assertStageAdmission(child:status(), "dashboard")
  local supply = activateTarget(child, actionIs("openSupply"), "the supply control", "supply")
  local view = viewOf(supply)
  Assert.equal(walletOf(supply), 249, "the supplier shows the live wallet")
  local revision = mixerOf(supply).revision
  for index = 0, Aprijuice.PRESET_COUNT - 1 do
    local quote = assert(quoteAt(view, index), "the supplier lists preset " .. index)
    Assert.equal(quote.price, 250, "solo preset " .. index .. " carries its flat price")
    Assert.equal(quote.revision, revision, "the quote captures the current mixer revision")
    Assert.deepEqual(quote.offer, state.service:aprijuiceOffer(index), "the quote carries the domain offer record")
  end
  Assert.isNil(quoteAt(view, Aprijuice.OWN_INDEX), "the supplier never offers the own blend")

  local dashboard = activateTarget(child, actionIs("back"), "the supply back control", "dashboard")
  Assert.equal(walletOf(dashboard), 249, "browsing and leaving the supplier never charges")
  activateTarget(child, actionIs("openSupply"), "the supply control", "supply")

  local beforeOwn = state.service:aprijuiceState()
  local beforeParty = state.mons:capture()
  local confirmStatus = reachConfirm(child, "preset", 2, 0)
  local confirmation = confirmationOf(confirmStatus)
  Assert.equal(confirmation.offerIndex, 2, "the review names the quoted preset")
  Assert.equal(confirmation.slot, 0, "the review names the selected recipient")
  local reason = confirmation.reason
    or confirmation.blockedReason
    or confirmation.message
    or viewOf(confirmStatus).reason
    or viewOf(confirmStatus).refusal
  Assert.isTrue(
    type(reason) == "string" and reason ~= "",
    "an unaffordable review explains why confirmation is unavailable"
  )
  Assert.isNil(findTarget(confirmStatus, actionIs("commit")), "insufficient funds disable the confirmation control")
  Assert.equal(state.profile.money, 249, "reviewing an unaffordable preset charges nothing")
  Assert.deepEqual(state.service:aprijuiceState(), beforeOwn, "reviewing leaves the own mixer intact")
  Assert.deepEqual(state.mons:capture(), beforeParty, "reviewing leaves the party intact")

  local recipientStage = activateTarget(child, actionIs("back"), "the confirm back control", "recipient")
  Assert.isNil(findTarget(recipientStage, actionIs("commit")), "leaving the review cannot charge")
  local supplyAgain = activateTarget(child, actionIs("back"), "the recipient back control", "supply")
  Assert.equal(walletOf(supplyAgain), 249, "backing out of the unaffordable review charges nothing")

  state.profile.money = 250
  child:updateFixed({})
  local freshSupply = assertStageAdmission(child:status(), "supply")
  Assert.equal(walletOf(freshSupply), 250, "the refreshed supplier shows the exact balance")
  local readyConfirm = reachConfirm(child, "preset", 2, 0)
  requireTarget(readyConfirm, actionIs("commit"), "the affordable commit control")
  local moodBefore = state.mons:partyMon(0).mood
  local ownBefore = state.service:aprijuiceState()
  local resultStatus = activateTarget(child, actionIs("commit"), "the commit control", "result")
  local expectedModifiers = Aprijuice.modifiers(state.service:aprijuiceOffer(2))
  Assert.equal(state.profile.money, 0, "a successful purchase charges exactly the quoted price")
  Assert.deepEqual(state.mons:partyAprijuice(0), expectedModifiers, "the paid serving writes its modifiers")
  Assert.equal(state.mons:partyMon(0).mood, Friendship.applyMood(moodBefore, 20), "the recipient mood rises once")
  local ownAfter = state.service:aprijuiceState()
  Assert.deepEqual(ownAfter.flavors, ownBefore.flavors, "a paid preset never changes the own flavors")
  Assert.deepEqual(ownAfter.queue, ownBefore.queue, "a paid preset never touches the own queue")
  Assert.equal(ownAfter.servings, ownBefore.servings, "a paid preset never consumes an own serving")
  Assert.equal(ownAfter.mildness, ownBefore.mildness, "a paid preset never ages the own juice")
  local result = assert(viewOf(resultStatus).result, "the result stage exposes the committed purchase")
  Assert.equal(result.offerIndex, 2, "the result names the purchased preset")
  Assert.equal(result.slot, 0)
  Assert.equal(result.charged, 250, "the result reports the exact committed charge")
  Assert.equal(result.servings, 3, "the result reports the unchanged own servings")
  Assert.deepEqual(result.aprijuice, expectedModifiers, "the result reports the committed modifiers")

  local backAtSupply = activateTarget(child, actionIs("continue"), "the result continue control", "supply")
  Assert.equal(walletOf(backAtSupply), 0, "continuing returns to the refreshed supplier")
  Assert.isTrue(
    mixerOf(backAtSupply).revision > ownBefore.revision,
    "the purchase publication advances the service revision"
  )
  Assert.isNil(findTarget(backAtSupply, actionIs("commit")), "the supplier leaves the review state after continuing")
  child:dispose()
end

function T.stale_quote_and_reordered_recipient_refresh_without_spending_or_consuming()
  -- Stale quote: the domain revision moves while a confirmation is held.
  local quoteChild, quoteState = openAt({
    money = 1000,
    monCount = 1,
    apricorns = { YLW_APRICORN = 1 },
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 30,
      servings = 3,
      mixState = 1,
    },
  })
  local confirm = reachConfirm(quoteChild, "preset", 1, 0)
  local commitTarget, _, plan = requireTarget(confirm, actionIs("commit"), "the commit control")
  local hostX, hostY = hostPoint(plan, commitTarget)
  pointerDown(quoteChild, "touch:quote", hostX, hostY)
  Assert.isTrue(
    quoteState.service:queueApricornForJuice("YLW_APRICORN"),
    "an external mixer change advances the quote revision while the press is held"
  )
  pointerUp(quoteChild, "touch:quote", hostX, hostY)
  Assert.equal(quoteState.profile.money, 1000, "a stale quote never charges the wallet")
  Assert.equal(quoteState.mons:partyAprijuice(0).power, 0, "a stale quote never writes a party row")
  local staleMix = quoteState.service:aprijuiceState()
  Assert.equal(staleMix.servings, 3, "a stale quote never consumes an own serving")
  Assert.equal(staleMix.queue[1], "YLW_APRICORN", "the external pending ingredient remains queued")
  Assert.isNil(viewOf(quoteChild:status()).result, "a stale quote publishes no committed result")
  reachConfirm(quoteChild, "preset", 1, 0)
  local resultChild = activateTarget(quoteChild, actionIs("commit"), "the commit control", "result")
  Assert.equal(quoteState.profile.money, 750, "the deliberate fresh confirmation charges once")
  Assert.equal(viewOf(resultChild).result.charged, 250, "the committed result reports the charge")
  Assert.equal(quoteState.service:aprijuiceState().servings, 3, "the paid purchase still leaves own servings intact")
  quoteChild:dispose()

  -- Stale/reordered recipient: the party swaps while a confirmation is held.
  local recipientChild, recipientState = openAt({
    money = 1000,
    monCount = 2,
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 0,
      servings = 3,
      mixState = 1,
    },
  })
  local reorderedConfirm = reachConfirm(recipientChild, "preset", 0, 0)
  local reorderedTarget, _, reorderedPlan = requireTarget(reorderedConfirm, actionIs("commit"), "the commit control")
  local reorderX, reorderY = hostPoint(reorderedPlan, reorderedTarget)
  pointerDown(recipientChild, "touch:recipient", reorderX, reorderY)
  local partyRevisionBeforeSwap = recipientState.mons:partyRevision()
  recipientState.mons:swapPartyMons(0, 1)
  Assert.isTrue(
    recipientState.mons:partyRevision() > partyRevisionBeforeSwap,
    "reordering the party advances the party revision"
  )
  pointerUp(recipientChild, "touch:recipient", reorderX, reorderY)
  Assert.equal(recipientState.profile.money, 1000, "a stale recipient confirmation never charges")
  Assert.equal(recipientState.mons:partyAprijuice(0).power, 0, "the new slot occupant receives nothing on refusal")
  Assert.equal(recipientState.mons:partyAprijuice(1).power, 0, "the previous occupant receives nothing on refusal")
  reachConfirm(recipientChild, "preset", 0, 0)
  local moodBefore = recipientState.mons:partyMon(0).mood
  local resultStatus = activateTarget(recipientChild, actionIs("commit"), "the commit control", "result")
  local expectedModifiers = Aprijuice.modifiers(recipientState.service:aprijuiceOffer(0))
  Assert.equal(recipientState.profile.money, 750, "the refreshed confirmation charges exactly once")
  Assert.deepEqual(recipientState.mons:partyAprijuice(0), expectedModifiers, "the current slot-0 occupant is served")
  Assert.equal(recipientState.mons:partyAprijuice(1).power, 0, "the swapped-out occupant is untouched")
  Assert.equal(recipientState.mons:partyMon(0).mood, Friendship.applyMood(moodBefore, 20))
  Assert.equal(viewOf(resultStatus).result.charged, 250)
  recipientChild:dispose()
end

function T.pointer_gestures_focus_resize_inactive_layout_and_candidate_failure_share_the_accepted_plan()
  local child, state = openAt({ apricorns = { RED_APRICORN = 5, YLW_APRICORN = 5 } })
  local opened = assertStageAdmission(child:status(), "dashboard")
  local token = assert(planToken(opened), "the dashboard carries a genuine plan")
  local redTarget, _, redPlan = requireTarget(opened, function(action)
    return action.kind == "add" and action.ingredientKey == "RED_APRICORN"
  end, "the Red add control")
  local ylwTarget = requireTarget(opened, function(action)
    return action.kind == "add" and action.ingredientKey == "YLW_APRICORN"
  end, "the Yellow add control")
  local redX, redY = hostPoint(redPlan, redTarget)
  local ylwX, ylwY = hostPoint(redPlan, ylwTarget)

  -- Releasing a held press over a different control never activates either.
  pointerDown(child, "touch:drag", redX, redY)
  pointerUp(child, "touch:drag", ylwX, ylwY)
  Assert.equal(state.service:apricornQuantity("RED_APRICORN"), 5, "a dragged release cannot add the pressed ingredient")
  Assert.equal(state.service:apricornQuantity("YLW_APRICORN"), 5, "a dragged release cannot add the release target")
  Assert.equal(#state.service:aprijuiceState().queue, 0, "a dragged release leaves the queue empty")

  -- Explicit capture cancellation discards the matching release.
  pointerDown(child, "touch:cancel", redX, redY)
  child:cancelPointerCapture()
  pointerUp(child, "touch:cancel", redX, redY)
  Assert.equal(state.service:apricornQuantity("RED_APRICORN"), 5, "captured cancellation discards the release")

  -- Resizing while a press is held publishes a new plan and invalidates the capture.
  pointerDown(child, "touch:resize", redX, redY)
  local wide = measurement(1000, 600, "workshop:wide")
  state.setDisplay(wide)
  child:updateFixed({})
  local resized = assertStageAdmission(child:status(), "dashboard")
  local resizedToken = assert(planToken(resized), "the resized plan publishes a genuine token")
  Assert.isTrue(resizedToken ~= token, "a changed display measurement publishes a new plan token")
  Assert.equal(planOf(resized).inputKey, "blend-workshop", "the resized plan keeps the workshop identity")
  local resizedPane = interactivePane(planOf(resized))
  local nativePane = interactivePane(redPlan)
  Assert.isTrue(
    resizedPane.placement.frame.width ~= nativePane.placement.frame.width
      or resizedPane.placement.frame.height ~= nativePane.placement.frame.height
      or resizedPane.placement.scale ~= nativePane.placement.scale,
    "the wide display publishes different measured geometry"
  )
  pointerUp(child, "touch:resize", redX, redY)
  Assert.equal(state.service:apricornQuantity("RED_APRICORN"), 5, "a release after resize cannot add the stale control")

  -- The resized plan still drives pointer and focus admission.
  local resizedStatus = child:status()
  local resizedRed = requireTarget(resizedStatus, function(action)
    return action.kind == "add" and action.ingredientKey == "RED_APRICORN"
  end, "the resized Red add control")
  local resizedX, resizedY = hostPoint(planOf(resizedStatus), resizedRed)
  pointerDown(child, "touch:add", resizedX, resizedY)
  pointerUp(child, "touch:add", resizedX, resizedY)
  waitFor(child, function(status)
    return stockQuantity(status, "RED_APRICORN") == 4
  end, "the resized plan accepts a real add")
  activateFocused(child, function(action)
    return action.kind == "add" and action.ingredientKey == "YLW_APRICORN"
  end, "the Yellow add control")
  waitFor(child, function(status)
    return stockQuantity(status, "YLW_APRICORN") == 4
  end, "focus navigation in the resized plan adds Yellow stock once")

  -- A fully occupied display keeps the live stage-admitted plan with zero
  -- panes: input admits only safe semantic cancel/back/close.
  local beforeOccupied = child:status()
  local accepted = assert(planToken(beforeOccupied), "the accepted plan before unavailable geometry")
  local acceptedFocus = viewOf(beforeOccupied).focusId
  state.setDisplay(measurement(1000, 600, "workshop:occupied", true))
  child:updateFixed({})
  local hidden = assertStageAdmission(child:status(), "dashboard")
  local hiddenPlan = planOf(hidden)
  Assert.equal(hiddenPlan.inputKey, "blend-workshop", "unavailable geometry keeps the live input key")
  Assert.equal(#hiddenPlan.panes, 0, "unavailable geometry publishes no placeable pane")
  local hiddenToken = assert(planToken(hidden), "unavailable geometry keeps its genuine menu surface")
  Assert.isTrue(MenuSurface.isPlan(hiddenToken), "the zero-pane workshop plan is admitted")
  Assert.equal(viewOf(hidden).focusId, acceptedFocus, "unavailable geometry retains the admitted focus")
  local stockBeforeHidden = state.service:capture()
  clickPoint(child, resizedX, resizedY)
  child:updateFixed({ { type = "navigate", direction = "right" } })
  child:updateFixed({ { type = "confirm" } })
  Assert.deepEqual(state.service:capture(), stockBeforeHidden, "invisible controls admit no pointer or keyboard action")
  local stillHidden = child:status()
  Assert.isTrue(stillHidden.open == true, "unavailable geometry leaves the workshop open")
  Assert.equal(viewOf(stillHidden).stage, "dashboard", "hidden confirmation leaves the stage unchanged")
  Assert.isNil(child:takeResult(), "hidden input publishes no close result")

  -- Restoring a valid display returns the same semantic state and focus on a fresh plan.
  state.setDisplay(wide)
  child:updateFixed({})
  local restored = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(viewOf(restored).focusId, acceptedFocus, "a restored pane keeps the retained focus")
  Assert.equal(stockQuantity(restored, "RED_APRICORN"), 4, "the unavailable interval kept the committed stock")
  Assert.equal(stockQuantity(restored, "YLW_APRICORN"), 4, "the unavailable interval kept the committed stock")
  Assert.isTrue(planToken(restored) ~= accepted, "restoring the display publishes a replacement plan")

  -- Losing the pane while a press is held cancels the capture and its stale release mutates nothing.
  local heldRed, _, restoredPlan =
    requireTarget(restored, actionIs("add", { ingredientKey = "RED_APRICORN" }), "the Red add control")
  local stockBeforeLost = state.service:capture()
  local queueBeforeLost = #state.service:aprijuiceState().queue
  local heldX, heldY = hostPoint(restoredPlan, heldRed)
  pointerDown(child, "touch:lostpane", heldX, heldY)
  state.setDisplay(measurement(1000, 600, "workshop:occupied", true))
  child:updateFixed({})
  state.setDisplay(wide)
  child:updateFixed({})
  pointerUp(child, "touch:lostpane", heldX, heldY)
  Assert.deepEqual(state.service:capture(), stockBeforeLost, "a release after losing the pane changes no mart state")
  Assert.equal(
    #state.service:aprijuiceState().queue,
    queueBeforeLost,
    "a release after losing the pane leaves the queue unchanged"
  )

  -- A failed candidate resolution surfaces its cause and retains the last accepted plan.
  local retained = assert(planToken(child:status()), "the accepted plan before the failing display")
  state.setDisplay({ width = 256, height = 192, pixelRatio = 1, signature = "broken", topology = { surfaces = {} } })
  local ok, failure = pcall(function()
    child:updateFixed({})
  end)
  Assert.isFalse(ok, "an invalid display measurement fails the update loudly")
  Assert.notNil(failure, "the failing candidate raises its cause")
  local afterFailure = child:status()
  Assert.isTrue(planToken(afterFailure) == retained, "a failed candidate retains the accepted plan token")
  state.setDisplay(wide)
  local recovered = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(stockQuantity(recovered, "RED_APRICORN"), 4, "a failed candidate retains the accepted view")

  child:dispose()
  child:dispose()
  Assert.equal(
    state.service:apricornQuantity("RED_APRICORN"),
    4,
    "disposing the workshop keeps borrowed services alive"
  )
  Assert.equal(state.mons:partyCount(), 0, "disposing the workshop keeps the borrowed mon service alive")
  Assert.equal(state.profile.money, 1000, "disposing the workshop keeps the borrowed profile alive")
end

local function controlFillCount(token, target)
  local count = 0
  local hit = assert(target.hitRect, "measured target carries its press rectangle")
  MenuSurface.draw(token, {
    clip = function(_, draw)
      draw()
    end,
    fill = function(op)
      local rect = assert(op.rect, "fill op carries its rect")
      if
        rect.x >= hit.x
        and rect.y >= hit.y
        and rect.x + rect.width <= hit.x + hit.width
        and rect.y + rect.height <= hit.y + hit.height
      then
        count = count + 1
      end
    end,
    text = function() end,
    image = function() end,
    custom = function() end,
  })
  return count
end

local function textValues(token)
  local values = {}
  MenuSurface.draw(token, {
    clip = function(_, draw)
      draw()
    end,
    fill = function() end,
    text = function(op)
      values[#values + 1] = tostring(op.value)
    end,
    image = function() end,
    custom = function() end,
  })
  return values
end

local function hasText(value, values)
  for _, text in ipairs(values) do
    if text == value then
      return true
    end
  end
  return false
end

function T.focus_is_visible_navigates_spatially_and_persists_or_relocates_deterministically()
  local child, state = openAt({
    money = 1000,
    monCount = 1,
    apricorns = { RED_APRICORN = 3 },
    juice = { servings = 3, mixState = 1 },
  })
  local opened = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(viewOf(opened).focusId, "inspect", "the dashboard opens with its non-destructive inspect focus")
  local inspectTarget = requireTarget(opened, actionIs("inspect"), "the focused inspect control")
  local ownBefore = requireTarget(opened, actionIs("ownServe"), "the unfocused serve control")
  local openedToken = assert(planToken(opened))
  local inspectFocusedFills = controlFillCount(openedToken, inspectTarget)
  local ownUnfocusedFills = controlFillCount(openedToken, ownBefore)
  Assert.isTrue(
    inspectFocusedFills > ownUnfocusedFills,
    "the focused control paints a visible selection distinct from an unfocused control"
  )

  -- Right on the bottom action row moves to the adjacent visible control and republishes the marker.
  local beforeMoveToken = openedToken
  child:updateFixed({ { type = "navigate", direction = "right" } })
  local moved = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(viewOf(moved).focusId, "ownServe", "right moves along the visible bottom action row")
  local movedToken = assert(planToken(moved))
  Assert.isTrue(movedToken ~= beforeMoveToken, "a focus-only move publishes a fresh admitted plan")
  local ownTarget = requireTarget(moved, actionIs("ownServe"), "the newly focused serve control")
  local ownFocusedFills = controlFillCount(movedToken, ownTarget)
  local inspectUnfocusedFills = controlFillCount(movedToken, inspectTarget)
  Assert.isTrue(ownFocusedFills > inspectUnfocusedFills, "the moved focus paints the newly selected control")
  Assert.isTrue(inspectUnfocusedFills < inspectFocusedFills, "the old control loses its selection")

  -- Ordinary data refreshes keep a still-valid focus.
  Assert.isTrue(state.service:tryGiveApricorn("BLU_APRICORN", 1), "the external stock change advances the mixer")
  child:updateFixed({})
  local refreshed = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(viewOf(refreshed).focusId, "ownServe", "a valid focus survives an ordinary data refresh")

  -- When the focused control becomes unavailable, focus relocates deterministically.
  local redTarget, _, redPlan =
    requireTarget(refreshed, actionIs("add", { ingredientKey = "RED_APRICORN" }), "the Red add control")
  local events =
    focusPathTo(assert(planToken(refreshed)), "ownServe", actionIs("add", { ingredientKey = "RED_APRICORN" }))
  for _, event in ipairs(events) do
    child:updateFixed({ event })
  end
  local focusedAdd = child:status()
  Assert.equal(viewOf(focusedAdd).focusId, "add:RED_APRICORN", "the add button is reachable by spatial focus")
  _ = redTarget
  _ = redPlan
  for _ = 1, 3 do
    Assert.isTrue(state.service:queueApricornForJuice("RED_APRICORN"), "consuming the focused stock advances the queue")
  end
  child:updateFixed({})
  local relocated = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(viewOf(relocated).focusId, "inspect", "a disabled focus relocates to the stable safe default")
  Assert.isNil(
    findTarget(relocated, actionIs("add", { ingredientKey = "RED_APRICORN" })),
    "the disabled add control disappears"
  )

  -- Rapid intentional stage changes accept the next input immediately without dead time.
  activateTarget(child, actionIs("openSupply"), "the supply control", "supply")
  local supply = assertStageAdmission(child:status(), "supply")
  Assert.equal(viewOf(supply).focusId, "preset:0", "the supplier opens on its first enabled preset")
  child:updateFixed({ { type = "navigate", direction = "down" } })
  local movedPreset = assertStageAdmission(child:status(), "supply")
  Assert.equal(viewOf(movedPreset).focusId, "preset:1", "down moves between visible preset rows")
  child:updateFixed({ { type = "navigate", direction = "up" } })
  Assert.equal(viewOf(child:status()).focusId, "preset:0", "up returns along the visible preset rows")
  child:updateFixed({ { type = "cancel" } })
  Assert.equal(
    viewOf(child:status()).stage,
    "dashboard",
    "immediate cancel after navigation returns without a blackout"
  )

  -- Confirmation defaults to its non-destructive Back control and repeated confirms commit once.
  local confirmStatus = reachConfirm(child, "preset", 0, 0)
  Assert.equal(viewOf(confirmStatus).focusId, "back", "review opens on its non-destructive back control")
  local walletBefore = state.profile.money
  local custodyBefore = state.mons:partyAprijuice(0)
  local moodBefore = state.mons:partyMon(0).mood
  child:updateFixed({ { type = "confirm" } })
  Assert.equal(viewOf(child:status()).stage, "recipient", "confirming the safe default backs out of review")
  Assert.equal(state.profile.money, walletBefore, "the safe review default spends nothing")
  Assert.deepEqual(state.mons:partyAprijuice(0), custodyBefore, "the safe review default writes no custody")
  Assert.equal(state.mons:partyMon(0).mood, moodBefore, "the safe review default changes no mood")
  local reviewAgain = activateTarget(child, actionIs("selectRecipient", { slot = 0 }), "the recipient again", "confirm")
  Assert.equal(viewOf(reviewAgain).focusId, "back", "re-entering review restores the safe default")
  child:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(viewOf(child:status()).focusId, "commit", "right moves from back to the visible commit control")
  child:updateFixed({ { type = "confirm" }, { type = "confirm" } })
  local result = waitForStage(child, "result", "repeated confirmation publishes one committed result")
  Assert.equal(state.profile.money, walletBefore - 250, "repeated activation charges exactly once")
  Assert.equal(viewOf(result).stage, "result")
  child:dispose()
end

function T.identical_party_members_are_distinguished_by_one_based_slot_and_only_the_chosen_one_changes()
  local child, state = openAt({
    money = 1000,
    monCount = 2,
    identicalMons = true,
    nickname = "SAME",
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 30,
      servings = 3,
      mixState = 1,
    },
  })
  assertStageAdmission(child:status(), "dashboard")
  activateTarget(child, actionIs("ownServe"), "the own serving control", "recipient")
  local recipients = assertStageAdmission(child:status(), "recipient")
  local token = assert(planToken(recipients), "the recipient picker publishes its plan")
  local texts = textValues(token)
  Assert.isTrue(hasText("1. SAME", texts), "the picker labels the first slot in one-based notation")
  Assert.isTrue(hasText("2. SAME", texts), "the picker labels the second identical member in one-based notation")
  Assert.equal(state.mons:partyAprijuice(0).power, 0, "choosing has not yet served slot 0")
  Assert.equal(state.mons:partyAprijuice(1).power, 0, "choosing has not yet served slot 1")
  local firstMood = state.mons:partyMon(0).mood
  local secondMood = state.mons:partyMon(1).mood

  local confirm =
    activateTarget(child, actionIs("selectRecipient", { slot = 1 }), "the second identical recipient", "confirm")
  local reviewTexts = textValues(assert(planToken(confirm), "the review publishes its plan"))
  Assert.isTrue(hasText("To SAME (slot 2)", reviewTexts), "the review carries the chosen member's one-based slot")
  local resultStatus = activateTarget(child, actionIs("commit"), "the commit control", "result")
  local resultTexts = textValues(assert(planToken(resultStatus), "the result publishes its plan"))
  Assert.isTrue(hasText("Served SAME (slot 2)", resultTexts), "the result carries the chosen member's one-based slot")
  local expected = Aprijuice.modifiers(assert(state.service:aprijuiceOffer(Aprijuice.OWN_INDEX)))
  Assert.equal(state.mons:partyAprijuice(0).power, 0, "the unchosen identical member keeps its zero custody row")
  Assert.deepEqual(
    state.mons:partyAprijuice(1),
    expected,
    "the second identical member receives the committed modifiers"
  )
  Assert.equal(state.mons:partyMon(0).mood, firstMood, "the unchosen identical member keeps its mood")
  Assert.equal(state.mons:partyMon(1).mood, Friendship.applyMood(secondMood, 20), "the chosen member's mood rises once")
  child:dispose()
end

function T.no_pane_geometry_still_routes_safe_cancel_close_and_restores_cleanly()
  local child, state = openAt({ apricorns = { RED_APRICORN = 1 } })
  Assert.equal(viewOf(child:status()).stage, "dashboard")
  state.setDisplay(measurement(1000, 600, "workshop:occupied-close", true))
  child:updateFixed({})
  local hidden = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(#planOf(hidden).panes, 0, "the occupied display carries no pane")
  child:updateFixed({ { type = "cancel" } })
  local closed = waitFor(child, function(status)
    return status.open == false
  end, "a hidden workshop still accepts safe semantic close")
  Assert.equal(closed.open, false)
  Assert.deepEqual(child:takeResult(), { kind = "closed" }, "the hidden close publishes its ordinary close result")
  child:updateFixed({})
  Assert.equal(state.service:apricornQuantity("RED_APRICORN"), 1, "closing without a pane leaves stock intact")
  child:dispose()
end

function T.constrained_and_wide_tall_layouts_preserve_every_visible_control()
  local dualDisplay = {
    width = 1024,
    height = 768,
    pixelRatio = 1,
    signature = "workshop:dual-display",
    topology = ScreenTopology.dualDisplay({
      id = "world",
      rect = { x = 0, y = 0, width = 512, height = 384 },
      role = "world",
      touch = true,
    }, {
      id = "auxiliary",
      rect = { x = 512, y = 0, width = 512, height = 384 },
      role = "auxiliary",
      touch = true,
    }),
  }
  local reserved = {
    width = 360,
    height = 800,
    pixelRatio = 1,
    signature = "workshop:reserved",
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = 360, height = 800 },
      safeRect = { x = 12, y = 20, width = 336, height = 780 },
      role = "world",
      touch = true,
      occupiedRegions = { { x = 12, y = 584, width = 336, height = 216 } },
    }),
  }
  local layouts = {
    { name = "constrained", display = measurement(256, 184, "workshop:constrained") },
    { name = "wide", display = measurement(1000, 600, "workshop:wide-layout") },
    { name = "tall", display = measurement(600, 1000, "workshop:tall-layout") },
    { name = "dual-display", display = dualDisplay },
    { name = "reserved-area", display = reserved },
  }
  for _, case in ipairs(layouts) do
    local child, state = openAt({ apricorns = { RED_APRICORN = 2, YLW_APRICORN = 1 } })
    state.setDisplay(case.display)
    child:updateFixed({})
    local status = assertStageAdmission(child:status(), "dashboard")
    local plan = planOf(status)
    local token = assert(planToken(status), case.name .. " publishes its menu surface")
    local pane = interactivePane(plan)
    local placement = pane.placement
    Assert.equal(placement.crop and placement.crop.left or 0, 0, case.name .. " does not crop the left edge")
    Assert.equal(placement.crop and placement.crop.right or 0, 0, case.name .. " does not crop the right edge")
    Assert.equal(placement.crop and placement.crop.top or 0, 0, case.name .. " does not crop the top edge")
    Assert.equal(placement.crop and placement.crop.bottom or 0, 0, case.name .. " does not crop the bottom edge")
    for _, target in ipairs(MenuSurface.targets(token)) do
      local rect = assert(target.hitRect, case.name .. " target carries its rectangle")
      local x1, y1 = LayoutGeometry.hostToLogical(placement, LayoutGeometry.logicalToHost(placement, rect.x, rect.y))
      local x2, y2 = LayoutGeometry.hostToLogical(
        placement,
        LayoutGeometry.logicalToHost(placement, rect.x + rect.width, rect.y + rect.height)
      )
      Assert.isTrue(
        x1 ~= nil and y1 ~= nil and x2 ~= nil and y2 ~= nil,
        case.name .. " target " .. target.id .. " stays inside visible clipped bounds"
      )
    end
    child:dispose()
  end
end

function T.presentation_override_keeps_stage_admission_and_rejected_candidate_retains_accepted_plan()
  local state = fixture({
    money = 1000,
    monCount = 1,
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 30,
      servings = 3,
      mixState = 1,
    },
  })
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
  local reject = false
  local function custom(context, view)
    if reject then
      error("rejected override candidate", 0)
    end
    local plan = defaultSet[assert(context.configuration)](context, view)
    local content = plan.content
    if type(content) == "table" and content.menuSurface ~= nil then
      content = { menuSurface = content.menuSurface, source = "override" }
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
  local child = BlendWorkshopComposition.open(state.runtime, {
    measureDisplay = state.opts.measureDisplay,
    effect = state.opts.effect,
    overrides = { nativeLike = custom },
  })
  local opened = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(planOf(opened).content.source, "override", "the production composition applies the case override")
  local accepted = assert(planToken(opened))
  local focusBefore = viewOf(opened).focusId
  state.setDisplay(measurement(256, 192, "workshop:override-rejected"))
  reject = true
  local ok = pcall(function()
    child:updateFixed({})
  end)
  Assert.isFalse(ok, "a failing candidate override propagates its cause")
  reject = false
  local retained = child:status()
  Assert.equal(planToken(retained), accepted, "the rejected candidate retains the accepted plan token")
  Assert.equal(planOf(retained).content.source, "override", "the rejected candidate retains the accepted plan")
  Assert.equal(viewOf(retained).focusId, focusBefore, "the rejected candidate retains the accepted focus")
  child:updateFixed({})
  assertStageAdmission(child:status(), "dashboard")
  child:dispose()
end

function T.stage_boundary_batches_retire_the_suffix_and_accept_next_tick_input()
  local child, state =
    openAt({ apricorns = { RED_APRICORN = 4, YLW_APRICORN = 2 }, monCount = 1, juice = { servings = 3, mixState = 1 } })
  assertStageAdmission(child:status(), "dashboard")
  activateTarget(child, actionIs("openSupply"), "the supply control", "supply")
  Assert.equal(viewOf(child:status()).stage, "supply", "the supplier is open before the batch")

  -- Two cancels in one batch retire the second after the first leaves supply.
  child:updateFixed({ { type = "cancel" }, { type = "cancel" } })
  local returned = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(viewOf(returned).stage, "dashboard", "the first cancel leaves the supplier")
  Assert.equal(returned.open, true, "the discarded cancel cannot close the dashboard")
  child:updateFixed({ { type = "cancel" } })
  Assert.equal(child:status().open, false, "a deliberate cancel in the next tick closes immediately")
  Assert.deepEqual(child:takeResult(), { kind = "closed" }, "the close publishes one ordinary result")

  -- Confirm on the safe focus followed by cancel retires the cancel in the same batch.
  local confirmChild = openAt({ apricorns = { RED_APRICORN = 2 } })
  assertStageAdmission(confirmChild:status(), "dashboard")
  Assert.equal(viewOf(confirmChild:status()).focusId, "inspect", "the dashboard starts on inspect")
  confirmChild:updateFixed({ { type = "confirm" }, { type = "cancel" } })
  local inspected = assertStageAdmission(confirmChild:status(), "inspect")
  Assert.equal(viewOf(inspected).stage, "inspect", "the discarded cancel does not back out of inspection")
  confirmChild:updateFixed({ { type = "cancel" } })
  assertStageAdmission(confirmChild:status(), "dashboard")
  confirmChild:dispose()

  -- A held pointer press followed by a keyboard stage change retires the later release.
  local mixedChild, mixedState = openAt({ apricorns = { RED_APRICORN = 3 } })
  local mixedOpened = assertStageAdmission(mixedChild:status(), "dashboard")
  local redTarget, _, mixedPlan =
    requireTarget(mixedOpened, actionIs("add", { ingredientKey = "RED_APRICORN" }), "the Red add control")
  local redX, redY = hostPoint(mixedPlan, redTarget)
  mixedChild:updateFixed({
    { type = "pointer_down", pointerId = "touch:mixed", x = redX, y = redY },
    { type = "confirm" },
  })
  local inspectStage = assertStageAdmission(mixedChild:status(), "inspect")
  Assert.equal(viewOf(inspectStage).stage, "inspect", "the focused inspect opens while the pointer is held")
  mixedChild:updateFixed({ { type = "pointer_up", pointerId = "touch:mixed", x = redX, y = redY } })
  Assert.equal(
    mixedState.service:apricornQuantity("RED_APRICORN"),
    3,
    "the stale release cannot add stock across the stage boundary"
  )
  local backTarget, _, inspectPlan = requireTarget(mixedChild:status(), actionIs("back"), "the inspect back control")
  local backX, backY = hostPoint(inspectPlan, backTarget)
  mixedChild:updateFixed({ { type = "pointer_down", pointerId = "touch:next", x = backX, y = backY } })
  mixedChild:updateFixed({ { type = "pointer_up", pointerId = "touch:next", x = backX, y = backY } })
  assertStageAdmission(mixedChild:status(), "dashboard")
  mixedChild:dispose()

  -- A queued activation after commit is retired; the next tick's deliberate confirm advances.
  local commitChild = openAt({
    money = 1000,
    monCount = 1,
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 30,
      servings = 3,
      mixState = 1,
    },
  })
  reachConfirm(commitChild, "preset", 0, 0)
  commitChild:updateFixed({ { type = "navigate", direction = "right" } })
  Assert.equal(viewOf(commitChild:status()).focusId, "commit", "the review focuses commit before the batch")
  commitChild:updateFixed({ { type = "confirm" }, { type = "navigate", direction = "right" }, { type = "confirm" } })
  local resultStatus = assertStageAdmission(commitChild:status(), "result")
  Assert.equal(viewOf(resultStatus).stage, "result", "the queued suffix cannot leave the committed result")
  Assert.equal(commitChild:status().open, true, "the committed result keeps the workshop open")
  commitChild:updateFixed({ { type = "confirm" } })
  assertStageAdmission(commitChild:status(), "supply")
  commitChild:dispose()
  child:dispose()
end

function T.focus_projection_is_coherent_during_rejection_and_stable_status_reads()
  -- Direct status after a focused target disappears publishes one coherent pair.
  local child, state = openAt({ apricorns = { RED_APRICORN = 1 } })
  assertStageAdmission(child:status(), "dashboard")
  local addEvents =
    focusPathTo(assert(planToken(child:status())), "inspect", actionIs("add", { ingredientKey = "RED_APRICORN" }))
  for _, event in ipairs(addEvents) do
    child:updateFixed({ event })
  end
  Assert.equal(viewOf(child:status()).focusId, "add:RED_APRICORN", "the Red add control holds focus")
  Assert.isTrue(state.service:queueApricornForJuice("RED_APRICORN"), "an external consume exhausts Red stock")
  local coherent = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(viewOf(coherent).focusId, "inspect", "the status reports the accepted fallback focus coherently")
  local token = assert(planToken(coherent))
  Assert.isNil(
    findTarget(coherent, actionIs("add", { ingredientKey = "RED_APRICORN" })),
    "the exhausted control is gone"
  )
  local reread = child:status()
  Assert.equal(planToken(reread), token, "an ordinary status read reuses the accepted plan without re-resolution")
  child:dispose()

  -- A rejected stage-entry candidate retains focus and capture; recovery republishes cleanly.
  local rstate = fixture({
    money = 1000,
    monCount = 1,
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 30,
      servings = 3,
      mixState = 1,
    },
  })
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
  local rejectStage = nil
  local function custom(context, view)
    if view.open == true and view.view ~= nil and view.view.stage == rejectStage then
      error("rejected stage-entry candidate", 0)
    end
    return defaultSet[assert(context.configuration)](context, view)
  end
  local guarded = BlendWorkshopComposition.open(rstate.runtime, {
    measureDisplay = rstate.opts.measureDisplay,
    effect = rstate.opts.effect,
    overrides = { nativeLike = custom },
  })
  assertStageAdmission(guarded:status(), "dashboard")
  guarded:updateFixed({ { type = "navigate", direction = "right" } })
  local focusedStatus = guarded:status()
  Assert.equal(viewOf(focusedStatus).focusId, "ownServe", "the valid focus moves to serve before rejection")
  local acceptedHostPlan = planOf(focusedStatus)
  local acceptedFocusToken = assert(planToken(focusedStatus))
  local captureTarget, _, capturePlan = requireTarget(guarded:status(), actionIs("inspect"), "the inspect control")
  local captureX, captureY = hostPoint(capturePlan, captureTarget)
  rejectStage = "recipient"
  local ok = pcall(function()
    guarded:updateFixed({
      { type = "pointer_down", pointerId = "touch:guarded", x = captureX, y = captureY },
      { type = "confirm" },
    })
  end)
  Assert.isFalse(ok, "a returned stage-entry rejection propagates its cause")
  Assert.equal(
    guarded._presentation:plan(),
    acceptedHostPlan,
    "the rejected stage entry retains the accepted host plan"
  )
  Assert.equal(
    guarded._menuInteraction:plan(),
    acceptedFocusToken,
    "the rejected stage entry retains the accepted menu plan"
  )
  Assert.equal(guarded._menuInteraction:focusId(), "ownServe", "the rejected stage entry retains the accepted focus")
  Assert.isTrue(guarded._menuInteraction:captureActive(), "the rejected stage entry retains its capture")
  rejectStage = nil
  guarded:updateFixed({})
  local recovered = assertStageAdmission(guarded:status(), "recipient")
  Assert.equal(viewOf(recovered).focusId, "recipient:0", "recovery selects the new stage default focus")
  Assert.isFalse(guarded._menuInteraction:captureActive(), "successful stage recovery retires the prior capture")
  guarded:dispose()

  -- A returned wrong-role candidate is rejected before either accepted side changes.
  local roleState = fixture({ apricorns = { RED_APRICORN = 1 } })
  local returnWrongRole = false
  local roleDefault = BlendWorkshopInterface.defaults(stubCommands)
  local function wrongRole(context, view)
    local plan = roleDefault[assert(context.configuration)](context, view)
    if returnWrongRole then
      plan = {
        panes = plan.panes,
        frames = plan.frames,
        content = plan.content,
        inputKey = "apricorn-box",
        render = plan.render,
        mapInput = plan.mapInput,
      }
    end
    return plan
  end
  local roleChild = BlendWorkshopComposition.open(roleState.runtime, {
    measureDisplay = roleState.opts.measureDisplay,
    effect = roleState.opts.effect,
    overrides = { nativeLike = wrongRole },
  })
  local roleOpened = assertStageAdmission(roleChild:status(), "dashboard")
  local roleToken = assert(planToken(roleOpened))
  local rolePlan = planOf(roleOpened)
  returnWrongRole = true
  roleState.setDisplay(measurement(256, 192, "workshop:wrong-role"))
  local roleOk = pcall(function()
    roleChild:updateFixed({})
  end)
  Assert.isFalse(roleOk, "a returned wrong application role propagates its cause")
  returnWrongRole = false
  local roleRetained = roleChild:status()
  Assert.equal(planToken(roleRetained), roleToken, "the wrong-role rejection retains the accepted menu token")
  Assert.equal(planOf(roleRetained), rolePlan, "the wrong-role rejection retains the accepted host plan")
  roleChild:dispose()

  -- A returned out-of-stage bound command is rejected before either accepted side changes.
  local stageState = fixture({ apricorns = { RED_APRICORN = 1 } })
  local returnOutsideStage = false
  local stageDefault = BlendWorkshopInterface.defaults(stubCommands)
  local supplyToken = BlendWorkshopMenuSurface.resolve({
    stage = "supply",
    stock = {
      { key = "RED_APRICORN", label = "Red", quantity = 1, canAdd = true },
      { key = "YLW_APRICORN", label = "Ylw", quantity = 0, canAdd = false },
      { key = "BLU_APRICORN", label = "Blu", quantity = 0, canAdd = false },
      { key = "GRN_APRICORN", label = "Grn", quantity = 0, canAdd = false },
      { key = "PNK_APRICORN", label = "Pnk", quantity = 0, canAdd = false },
      { key = "WHT_APRICORN", label = "Wht", quantity = 0, canAdd = false },
      { key = "BLK_APRICORN", label = "Blk", quantity = 0, canAdd = false },
    },
    mixer = {
      queue = {},
      queueCapacity = 5,
      queueRemaining = 5,
      flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 0,
      servings = 0,
      mixProgress = 0,
      mixState = 0,
      ageRemainder = 0,
      revision = 1,
      notice = nil,
      mixThreshold = 100,
    },
    wallet = 1000,
    partyRevision = 1,
    sourceOfferIndex = nil,
    queueFull = false,
    focusId = nil,
    offers = {
      {
        index = 0,
        price = 250,
        revision = 1,
        label = "Preset 1",
        offer = { mildness = 0, flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 } },
      },
      {
        index = 1,
        price = 250,
        revision = 1,
        label = "Preset 2",
        offer = { mildness = 0, flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 } },
      },
      {
        index = 2,
        price = 250,
        revision = 1,
        label = "Preset 3",
        offer = { mildness = 0, flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 } },
      },
      {
        index = 3,
        price = 250,
        revision = 1,
        label = "Preset 4",
        offer = { mildness = 0, flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 } },
      },
      {
        index = 4,
        price = 250,
        revision = 1,
        label = "Preset 5",
        offer = { mildness = 0, flavors = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 } },
      },
    },
  }, stubCommands)
  local function outsideStage(context, view)
    local plan = stageDefault[assert(context.configuration)](context, view)
    if returnOutsideStage then
      plan = {
        panes = plan.panes,
        frames = plan.frames,
        content = { menuSurface = supplyToken, source = "outside-stage" },
        inputKey = plan.inputKey,
        render = plan.render,
        mapInput = plan.mapInput,
      }
    end
    return plan
  end
  local stageChild = BlendWorkshopComposition.open(stageState.runtime, {
    measureDisplay = stageState.opts.measureDisplay,
    effect = stageState.opts.effect,
    overrides = { nativeLike = outsideStage },
  })
  local stageOpened = assertStageAdmission(stageChild:status(), "dashboard")
  local stageTokenAccepted = assert(planToken(stageOpened))
  local stageHostAccepted = planOf(stageOpened)
  returnOutsideStage = true
  stageState.setDisplay(measurement(256, 192, "workshop:outside-stage"))
  local stageOk = pcall(function()
    stageChild:updateFixed({})
  end)
  Assert.isFalse(stageOk, "a returned out-of-stage bound command propagates its cause")
  returnOutsideStage = false
  local stageRetained = stageChild:status()
  Assert.equal(planToken(stageRetained), stageTokenAccepted, "the out-of-stage rejection retains the accepted token")
  Assert.equal(planOf(stageRetained), stageHostAccepted, "the out-of-stage rejection retains the accepted host plan")
  stageChild:dispose()

  -- A valid override may still own independent geometry.
  local geometryState = fixture({ apricorns = { RED_APRICORN = 1 } })
  local geometryDefault = BlendWorkshopInterface.defaults(stubCommands)
  local function geometryOverride(context, view)
    local plan = geometryDefault[assert(context.configuration)](context, view)
    if plan.panes[1] ~= nil then
      local pane = plan.panes[1]
      local placement = {}
      for key, value in pairs(assert(pane.placement)) do
        placement[key] = value
      end
      local frame = {}
      for key, value in pairs(assert(placement.frame)) do
        frame[key] = value
      end
      frame = { x = frame.x + 16, y = frame.y + 8, width = frame.width, height = frame.height }
      placement.frame = frame
      if placement.origin ~= nil then
        local origin = {}
        for key, value in pairs(placement.origin) do
          origin[key] = value
        end
        origin = { x = origin.x + 16, y = origin.y + 8 }
        placement.origin = origin
      end
      if placement.clipRect ~= nil then
        local clip = {}
        for key, value in pairs(placement.clipRect) do
          clip[key] = value
        end
        clip = { x = clip.x + 16, y = clip.y + 8, width = clip.width, height = clip.height }
        placement.clipRect = clip
      end
      plan = {
        panes = { { id = pane.id, placement = placement, interactive = pane.interactive } },
        frames = plan.frames,
        content = { menuSurface = plan.content.menuSurface, focusId = plan.content.focusId, source = "geometry" },
        inputKey = plan.inputKey,
        render = plan.render,
        mapInput = plan.mapInput,
      }
    end
    return plan
  end
  local geometryChild = BlendWorkshopComposition.open(geometryState.runtime, {
    measureDisplay = geometryState.opts.measureDisplay,
    effect = geometryState.opts.effect,
    overrides = { nativeLike = geometryOverride },
  })
  local geometryStatus = assertStageAdmission(geometryChild:status(), "dashboard")
  Assert.equal(planOf(geometryStatus).content.source, "geometry", "an independent geometry override is accepted")
  Assert.notNil(interactivePane(planOf(geometryStatus)), "the geometry-changing override keeps its pane")
  geometryChild:dispose()
end

function T.cancel_navigates_back_before_closing_and_close_publishes_one_result()
  local child, state = openAt({ apricorns = { RED_APRICORN = 2 } })
  assertStageAdmission(child:status(), "dashboard")
  activateTarget(child, actionIs("openSupply"), "the supply control", "supply")

  child:updateFixed({ { type = "cancel" } })
  local returned = waitForStage(child, "dashboard", "cancel returns from the supplier to the dashboard")
  _ = returned
  Assert.isNil(child:takeResult(), "cancel inside a subview does not close the base application")

  child:updateFixed({ { type = "cancel" } })
  local closed = waitFor(child, function(status)
    return status.open == false
  end, "cancel on the dashboard closes the workshop")
  _ = closed
  local result = child:takeResult()
  Assert.deepEqual(result, { kind = "closed" }, "the base application publishes one closed result")
  Assert.isNil(child:takeResult(), "the closed result is consumed once")
  Assert.isNil(child:takeIntent(), "closing publishes no external intent")
  Assert.equal(state.service:apricornQuantity("RED_APRICORN"), 2, "closing leaves the live stock untouched")
  child:dispose()
end

return { tests = T }
