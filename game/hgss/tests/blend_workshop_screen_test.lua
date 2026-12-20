-- The solo blend workshop over the live mart/mon services and the shared
-- menu framework: stock and pending/serving state, read-only inspection,
-- explicit completion acknowledgment, own and paid recipient workflows,
-- pointer/focus admission, measurement changes and coherent publication.

local Assert = require("tests.support.Assert")
local Aprijuice = require("libs.hgss.src.items.Aprijuice")
local BlendWorkshopComposition = require("game.hgss.src.apricorn.BlendWorkshopComposition")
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

local STAGE_KINDS = {
  dashboard = { add = true, inspect = true, ownServe = true, openSupply = true, close = true },
  readyNotice = { acknowledge = true, close = true },
  inspect = { back = true },
  supply = { selectPreset = true, back = true },
  recipient = { selectRecipient = true, back = true },
  confirm = { commit = true, back = true },
  result = { continue = true, back = true },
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
    local species = index == 1 and "CHIKORITA" or "EEVEE"
    Assert.isTrue(
      mons:addMon(factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 5 }))),
      "the fixture mon joins the party"
    )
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

local function classify(status)
  local kinds = kindsOf(status)
  local view = viewOf(status)
  if kinds.acknowledge then
    return "readyNotice"
  end
  if kinds.continue then
    return "result"
  end
  if kinds.commit then
    return "confirm"
  end
  if kinds.selectRecipient then
    return "recipient"
  end
  if kinds.selectPreset then
    return "supply"
  end
  if kinds.add or kinds.openSupply or kinds.ownServe or kinds.inspect or kinds.close then
    return "dashboard"
  end
  if kinds.back then
    if view.confirmation ~= nil then
      return "confirm"
    end
    if view.result ~= nil then
      return "result"
    end
    if view.inspect ~= nil then
      return "inspect"
    end
    if view.recipients ~= nil then
      return "recipient"
    end
    if view.offers ~= nil then
      return "supply"
    end
    return "inspect"
  end
  return "unknown"
end

local function assertStageAdmission(status, expectedStage)
  local stage = classify(status)
  Assert.equal(stage, expectedStage, "the published workshop plan reaches the expected stage")
  local allowed = assert(STAGE_KINDS[expectedStage], "known workshop stage " .. tostring(expectedStage))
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

local function actionSubject(action, names)
  for _, name in ipairs(names) do
    if action[name] ~= nil then
      return action[name]
    end
  end
  return nil
end

local function actionIs(kind, subject)
  return function(action)
    if action.kind ~= kind then
      return false
    end
    if subject == nil then
      return true
    end
    for field, expected in pairs(subject) do
      if actionSubject(action, field) ~= expected then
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
      if last.open ~= false then
        for _ = 1, 12 do
          child:updateFixed({})
        end
        last = child:status()
      end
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
  error(label .. " (stage=" .. classify(last) .. " kinds=[" .. table.concat(names, ",") .. "])", 0)
end

local function waitForStage(child, stage, label)
  local status = waitFor(child, function(candidate)
    return classify(candidate) == stage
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
  return child:status()
end

local function clickPoint(child, hostX, hostY, pointerId)
  pointerDown(child, pointerId or "touch:stale", hostX, hostY)
  pointerUp(child, pointerId or "touch:stale", hostX, hostY)
end

local function stockRow(status, key)
  local view = viewOf(status)
  local stock = assert(view.stock, "the workshop view carries ingredient stock")
  for _, row in ipairs(stock) do
    if actionSubject(row, { "key", "apricornKey" }) == key then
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

local function confirmationSlot(confirmation)
  return actionSubject(confirmation, { "slot", "slot0" })
end

local function confirmationOffer(confirmation)
  return actionSubject(confirmation, { "offerIndex", "offer", "presetIndex" })
end

local function quoteAt(view, offerIndex)
  for _, offer in ipairs(assert(view.offers, "the supplier view carries preset quotes")) do
    if actionSubject(offer, { "index", "offerIndex", "presetIndex" }) == offerIndex then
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
    if actionSubject(row, { "slot", "slot0" }) == slot0 then
      return row
    end
  end
  return nil
end

local function reachConfirm(child, source, offerIndex, slot0)
  for _ = 1, 24 do
    local status = child:status()
    local stage = classify(status)
    if stage == "confirm" then
      local confirmation = confirmationOf(status)
      Assert.equal(confirmationOffer(confirmation), offerIndex, "the review keeps its selected domain offer identity")
      Assert.equal(confirmationSlot(confirmation), slot0, "the review keeps its selected recipient slot")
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
        return action.kind == "selectPreset"
          and actionSubject(action, { "offerIndex", "presetIndex", "offer" }) == offerIndex
      end, "the preset " .. tostring(offerIndex) .. " offer", "recipient")
    elseif stage == "recipient" then
      activateTarget(child, function(action)
        return action.kind == "selectRecipient" and actionSubject(action, { "slot", "slot0" }) == slot0
      end, "recipient slot " .. tostring(slot0), "confirm")
    else
      error("cannot reach confirmation from workshop stage " .. tostring(stage), 0)
    end
  end
  error("the workshop confirmation flow did not settle", 0)
end

local function focusPathTo(token, predicate)
  local targets = MenuSurface.targets(token)
  local byId = {}
  local firstFocusable = nil
  for _, target in ipairs(targets) do
    byId[target.id] = target
    if firstFocusable == nil and target.focusable == true then
      firstFocusable = target
    end
  end
  Assert.notNil(firstFocusable, "the workshop plan declares a focusable control")
  local graph = MenuSurface.focusGraph(token)
  if predicate(firstFocusable.action, firstFocusable) then
    return { { type = "navigate", direction = "down" } }, firstFocusable
  end
  local directions = { "up", "down", "left", "right" }
  local function nextId(currentId, direction)
    local links = assert(graph[currentId], "focus node exists in the graph")
    local candidates = assert(links[direction], "focus direction exists in the graph")
    for _, candidateId in ipairs(candidates) do
      if graph[candidateId] ~= nil and candidateId ~= currentId then
        return candidateId
      end
    end
    return nil
  end
  local queue = { { id = firstFocusable.id, path = {} } }
  local seen = { [firstFocusable.id] = true }
  local head = 1
  while head <= #queue do
    local current = queue[head]
    head = head + 1
    for _, direction in ipairs(directions) do
      local nextNode = nextId(current.id, direction)
      if nextNode ~= nil and not seen[nextNode] then
        local path = {}
        for index, step in ipairs(current.path) do
          path[index] = step
        end
        path[#path + 1] = direction
        local nextTarget = byId[nextNode]
        if nextTarget ~= nil and predicate(nextTarget.action, nextTarget) then
          local events = { { type = "navigate", direction = "down" } }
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
  error("the workshop focus graph never reaches the requested control", 0)
end

local function activateFocused(child, predicate, label)
  local token = assert(planToken(child:status()), "the workshop plan carries a genuine menu surface")
  local events, target = focusPathTo(token, predicate)
  for _, event in ipairs(events) do
    child:updateFixed({ event })
  end
  child:updateFixed({ { type = "confirm" } })
  return target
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
      return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "BLU_APRICORN"
    end),
    "a zero-quantity ingredient cannot be added"
  )
  local ylwBefore, ylwToken = requireTarget(opened, function(action)
    return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "YLW_APRICORN"
  end, "the Yellow add control")
  _ = ylwToken

  activateTarget(child, function(action)
    return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "RED_APRICORN"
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
    return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "YLW_APRICORN"
  end, "the Yellow add control")
  Assert.equal(ylwAfterPointer.id, ylwBefore.id, "the ingredient control keeps its stable id across a revision")
  Assert.isTrue(
    ylwAfterPointer.identity ~= ylwBefore.identity,
    "the ingredient action identity advances with the mixer revision"
  )
  assertStageAdmission(afterPointer, "dashboard")

  activateFocused(child, function(action)
    return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "YLW_APRICORN"
  end, "the Yellow add control")
  local afterFocus = waitFor(child, function(status)
    return stockQuantity(status, "YLW_APRICORN") == 1 and #mixerOf(status).queue == 2
  end, "the focused add debits Yellow stock once")
  Assert.deepEqual(mixerOf(afterFocus).queue, { "RED_APRICORN", "YLW_APRICORN" }, "focus activation adds one Apricorn")

  for _ = 1, 3 do
    activateTarget(child, function(action)
      return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "RED_APRICORN"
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
  for _ = 1, 12 do
    child:updateFixed({})
  end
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
    return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "RED_APRICORN"
  end, "the Red add control")
  local hostX, hostY = hostPoint(plan, target)
  pointerDown(child, "touch:held", hostX, hostY)
  Assert.isTrue(state.service:tryGiveApricorn("BLU_APRICORN", 1), "an external stock change advances the revision")
  pointerUp(child, "touch:held", hostX, hostY)
  for _ = 1, 12 do
    child:updateFixed({})
  end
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
    return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "RED_APRICORN"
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
  Assert.equal(mixerOf(progressed).mixState, 0, "an unfinished mix carries no completion notice")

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
  for _ = 1, 12 do
    reopened:updateFixed({})
  end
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
      return action.kind == "selectRecipient" and actionSubject(action, { "slot", "slot0" }) == eggSlot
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
    return action.kind == "selectRecipient" and actionSubject(action, { "slot", "slot0" }) == 0
  end, "recipient slot 0", "confirm")
  local review = confirmationOf(confirmStatus)
  Assert.equal(confirmationOffer(review), Aprijuice.OWN_INDEX, "the review uses the domain own offer identity")
  Assert.equal(confirmationSlot(review), 0, "the review names the selected party slot")
  Assert.equal(state.mons:partyAprijuice(0).power, 0, "reviewing consumes nothing")
  Assert.equal(state.profile.money, 1000, "reviewing an own serving costs nothing")

  local recipientAgain = activateTarget(child, actionIs("back"), "the confirm back control", "recipient")
  _ = recipientAgain
  activateTarget(child, function(action)
    return action.kind == "selectRecipient" and actionSubject(action, { "slot", "slot0" }) == 0
  end, "recipient slot 0", "confirm")

  local commitTarget, _, commitPlan = requireTarget(child:status(), actionIs("commit"), "the commit control")
  local commitX, commitY = hostPoint(commitPlan, commitTarget)
  local moodBefore = state.mons:partyMon(0).mood
  pointerDown(child, "touch:commit", commitX, commitY)
  pointerUp(child, "touch:commit", commitX, commitY)
  -- Replayed releases and a held confirm while feedback gates must not commit twice.
  pointerUp(child, "touch:commit", commitX, commitY)
  child:updateFixed({ { type = "confirm" } })
  local resultStatus = waitForStage(child, "result", "the own serving presents its committed result")
  local expectedModifiers = ownModifiers(state)
  Assert.deepEqual(state.mons:partyAprijuice(0), expectedModifiers, "the committed own serving writes its modifiers")
  Assert.equal(state.mons:partyMon(0).mood, Friendship.applyMood(moodBefore, 20), "the recipient mood rises once")
  Assert.equal(state.mons:partyAprijuice(1).power, 0, "the other party member keeps its zero row")
  Assert.equal(state.service:aprijuiceState().servings, 2, "one own serving is consumed once")
  Assert.equal(state.profile.money, 1000, "serving the player's own juice costs nothing")
  local result = assert(viewOf(resultStatus).result, "the result stage exposes the committed result")
  Assert.equal(
    actionSubject(result, { "offerIndex", "offer", "presetIndex" }),
    Aprijuice.OWN_INDEX,
    "the result names the own offer"
  )
  Assert.equal(actionSubject(result, { "slot", "slot0" }), 0, "the result names the served slot")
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
  Assert.equal(confirmationOffer(confirmation), 2, "the review names the quoted preset")
  Assert.equal(confirmationSlot(confirmation), 0, "the review names the selected recipient")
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
  Assert.equal(
    actionSubject(result, { "offerIndex", "offer", "presetIndex" }),
    2,
    "the result names the purchased preset"
  )
  Assert.equal(actionSubject(result, { "slot", "slot0" }), 0)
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
  for _ = 1, 12 do
    quoteChild:updateFixed({})
  end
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
  for _ = 1, 12 do
    recipientChild:updateFixed({})
  end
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
    return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "RED_APRICORN"
  end, "the Red add control")
  local ylwTarget = requireTarget(opened, function(action)
    return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "YLW_APRICORN"
  end, "the Yellow add control")
  local redX, redY = hostPoint(redPlan, redTarget)
  local ylwX, ylwY = hostPoint(redPlan, ylwTarget)

  -- Releasing a held press over a different control never activates either.
  pointerDown(child, "touch:drag", redX, redY)
  pointerUp(child, "touch:drag", ylwX, ylwY)
  for _ = 1, 8 do
    child:updateFixed({})
  end
  Assert.equal(state.service:apricornQuantity("RED_APRICORN"), 5, "a dragged release cannot add the pressed ingredient")
  Assert.equal(state.service:apricornQuantity("YLW_APRICORN"), 5, "a dragged release cannot add the release target")
  Assert.equal(#state.service:aprijuiceState().queue, 0, "a dragged release leaves the queue empty")

  -- Explicit capture cancellation discards the matching release.
  pointerDown(child, "touch:cancel", redX, redY)
  child:cancelPointerCapture()
  pointerUp(child, "touch:cancel", redX, redY)
  for _ = 1, 8 do
    child:updateFixed({})
  end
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
  for _ = 1, 8 do
    child:updateFixed({})
  end
  Assert.equal(state.service:apricornQuantity("RED_APRICORN"), 5, "a release after resize cannot add the stale control")

  -- The resized plan still drives pointer and focus admission.
  local resizedStatus = child:status()
  local resizedRed = requireTarget(resizedStatus, function(action)
    return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "RED_APRICORN"
  end, "the resized Red add control")
  local resizedX, resizedY = hostPoint(planOf(resizedStatus), resizedRed)
  pointerDown(child, "touch:add", resizedX, resizedY)
  pointerUp(child, "touch:add", resizedX, resizedY)
  waitFor(child, function(status)
    return stockQuantity(status, "RED_APRICORN") == 4
  end, "the resized plan accepts a real add")
  activateFocused(child, function(action)
    return action.kind == "add" and actionSubject(action, { "ingredientKey", "apricornKey", "key" }) == "YLW_APRICORN"
  end, "the Yellow add control")
  waitFor(child, function(status)
    return stockQuantity(status, "YLW_APRICORN") == 4
  end, "focus navigation in the resized plan adds Yellow stock once")

  -- A fully occupied display publishes the inactive workshop plan and admits nothing.
  local accepted = assert(planToken(child:status()), "the accepted plan before the inactive display")
  state.setDisplay(measurement(1000, 600, "workshop:occupied", true))
  child:updateFixed({})
  local inactive = child:status()
  local inactivePlan = planOf(inactive)
  Assert.equal(
    inactivePlan.inputKey,
    "blend-workshop-inactive",
    "the occupied display publishes the inactive input key"
  )
  Assert.isNil(inactivePlan.content.menuSurface, "the inactive plan admits no menu surface")
  local stockBeforeInactiveClick = state.service:capture()
  clickPoint(child, resizedX, resizedY)
  child:updateFixed({ { type = "navigate", direction = "right" } })
  child:updateFixed({ { type = "confirm" } })
  child:updateFixed({ { type = "cancel" } })
  for _ = 1, 8 do
    child:updateFixed({})
  end
  Assert.deepEqual(state.service:capture(), stockBeforeInactiveClick, "the inactive plan admits no stale control")
  local stillInactive = child:status()
  Assert.isTrue(stillInactive.open == true, "inactive input never closes the hidden workshop")
  Assert.equal(viewOf(stillInactive).stage, "dashboard", "inactive keyboard input leaves the semantic stage unchanged")
  Assert.isNil(child:takeResult(), "inactive input publishes no close result")

  -- Restoring a valid display returns the same semantic state on a fresh plan.
  state.setDisplay(wide)
  child:updateFixed({})
  local restored = assertStageAdmission(child:status(), "dashboard")
  Assert.equal(stockQuantity(restored, "RED_APRICORN"), 4, "the inactive interval kept the committed stock")
  Assert.equal(stockQuantity(restored, "YLW_APRICORN"), 4, "the inactive interval kept the committed stock")
  Assert.isTrue(planToken(restored) ~= accepted, "restoring the display publishes a replacement plan")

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
