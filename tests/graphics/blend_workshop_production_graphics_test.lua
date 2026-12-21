-- Production graphics coverage for the solo blend workshop: the field's
-- presentation dispatch routes the workshop plan without touching the legacy
-- Box renderer, and the original procedural dashboard draws readable,
-- unclipped controls through the shared plan across its stages and layouts.

local Assert = require("tests.support.Assert")
local BagSave = require("libs.hgss.src.save.BagSave")
local BlendWorkshopComposition = require("game.hgss.src.apricorn.BlendWorkshopComposition")
local CatalogFixture = require("libs.mons.tests.catalog_fixture")
local FieldDialogueFixture = require("tests.support.FieldDialogueFixture")
local FieldPresentationResources = require("game.hgss.src.field.FieldPresentationResources")
local FieldTextRenderer = require("libs.hgss.src.ui.FieldTextRenderer")
local FieldUiFixture = require("tests.support.FieldUiFixture")
local FieldWindowRenderer = require("libs.hgss.src.ui.FieldWindowRenderer")
local Friendship = require("libs.mons.src.gen4.Friendship")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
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
local PixelScale = require("libs.ui.src.PixelScale")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local BACKGROUND = { 0, 0, 0, 1 }

local function measurement(width, height, signature, occupied)
  return {
    width = width,
    height = height,
    pixelRatio = 1,
    signature = signature or ("workshop-graphics:" .. width .. "x" .. height),
    topology = ScreenTopology.oneDisplay({
      id = "main",
      rect = { x = 0, y = 0, width = width, height = height },
      role = "world",
      touch = true,
      occupiedRegions = occupied and { { x = 0, y = 0, width = width, height = height } } or nil,
    }),
  }
end

local function ownerFor(scope, legacyFailure)
  local cache = FieldUiFixture.cacheWithFontAndFrames()
  local manifest = FieldUiFixture.manifest()
  local text = scope:own(FieldTextRenderer.new({ cacheFs = cache, graphics = love.graphics }))
  local window = scope:own(FieldWindowRenderer.new({
    cacheFs = cache,
    manifest = manifest,
    graphics = love.graphics,
  }))
  local owner = setmetatable({
    cacheFs = cache,
    uiManifest = manifest,
    textRenderer = text,
    labelTextRenderer = text,
    pcMessageTextRenderer = text,
    windowRenderer = window,
    applicationFrameIndex = 0,
    _imagePool = nil,
    _legacyCalls = 0,
    _legacyFailure = legacyFailure ~= false,
  }, { __index = FieldPresentationResources })
  function owner:getApricornBoxRenderer()
    self._legacyCalls = self._legacyCalls + 1
    if self._legacyFailure then
      error("the blend workshop plan drew through the legacy Box renderer", 0)
    end
    return assert(self.legacyRenderer, "the legacy branch borrows its Box renderer")
  end
  return owner, cache, manifest
end

local function visiblePixels(image)
  local width, height = image:getWidth(), image:getHeight()
  local count = 0
  for y = 0, height - 1 do
    for x = 0, width - 1 do
      local r, g, b, a = image:getPixel(x, y)
      if
        a > 0.01
        and (
          math.abs(r - BACKGROUND[1]) > 0.02
          or math.abs(g - BACKGROUND[2]) > 0.02
          or math.abs(b - BACKGROUND[3]) > 0.02
        )
      then
        count = count + 1
      end
    end
  end
  return count
end

local function pixelDifference(first, second)
  Assert.equal(first:getWidth(), second:getWidth(), "compared captures share width")
  Assert.equal(first:getHeight(), second:getHeight(), "compared captures share height")
  local difference = 0
  for y = 0, first:getHeight() - 1 do
    for x = 0, first:getWidth() - 1 do
      local r1, g1, b1, a1 = first:getPixel(x, y)
      local r2, g2, b2, a2 = second:getPixel(x, y)
      if
        math.floor(r1 * 255 + 0.5) ~= math.floor(r2 * 255 + 0.5)
        or math.floor(g1 * 255 + 0.5) ~= math.floor(g2 * 255 + 0.5)
        or math.floor(b1 * 255 + 0.5) ~= math.floor(b2 * 255 + 0.5)
        or math.floor(a1 * 255 + 0.5) ~= math.floor(a2 * 255 + 0.5)
      then
        difference = difference + 1
      end
    end
  end
  return difference
end

local function capture(scope, width, height, draw)
  local lg = love.graphics
  local canvas = scope:own(lg.newCanvas(width, height))
  lg.setCanvas(canvas)
  lg.clear(BACKGROUND[1], BACKGROUND[2], BACKGROUND[3], BACKGROUND[4])
  draw()
  lg.setCanvas()
  return scope:own(canvas:newImageData())
end

local function renderStatus(scope, owner, status, width, height)
  return capture(scope, width, height, function()
    FieldPresentationResources.drawApricornBox(owner, status)
  end)
end

local function compositionFixture(options)
  options = options or {}
  local root = ItemFixture.buildAssetRoot()
  local itemCatalog = ItemCatalog.new(root)
  local bag = HgssBagService.new({ catalog = itemCatalog, bag = BagSave.empty() })
  local apricorns = {}
  for _, key in ipairs({
    "RED_APRICORN",
    "YLW_APRICORN",
    "BLU_APRICORN",
    "GRN_APRICORN",
    "PNK_APRICORN",
    "WHT_APRICORN",
    "BLK_APRICORN",
  }) do
    apricorns[key] = true
  end
  local profile = { money = options.money or 1000, badges = {}, nationalDex = false }
  local bucket = MartSave.empty()
  for key, quantity in pairs(options.apricorns or {}) do
    bucket.apricorns[key] = quantity
  end
  bucket.aprijuice = {
    queue = options.juice.queue or {},
    flavors = options.juice.flavors or { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
    mildness = options.juice.mildness or 0,
    servings = options.juice.servings or 0,
    mixState = options.juice.mixState or 0,
    mixProgress = options.juice.mixProgress or 0,
    ageRemainder = 0,
  }
  local service = MartService.new({
    profile = profile,
    bag = bag,
    itemCatalog = itemCatalog,
    catalog = { cards = {}, apricorns = apricorns, seals = {}, decorations = {} },
    bucket = bucket,
  })
  local monCatalog = CatalogFixture.makeCatalog()
  local mons = HgssMonService.new({
    catalog = monCatalog,
    bucket = MonsSave.capture(Party.new():capture(), Lcrng.new(options.seed or 0xB1E0D002):capture()),
    profile = CatalogFixture.profile(),
    game = "heartgold",
    language = "english",
    charmap = CatalogFixture.CHARMAP,
    games = CatalogFixture.GAMES,
    languages = CatalogFixture.LANGUAGES,
    items = CatalogFixture.ITEMS,
    balls = CatalogFixture.BALLS,
  })
  local factory = CatalogFixture.makeFactory(0xB1E0D003, monCatalog)
  local monCount = options.monCount or 0
  for index = 1, monCount do
    local species = index == 1 and "CHIKORITA" or "EEVEE"
    local mon = factory:createNormal(CatalogFixture.normalRequest({ species = species, level = 5 }))
    if options.nickname ~= nil then
      mon.nickname = options.nickname
    end
    Assert.isTrue(mons:addMon(mon), "the fixture mon joins the party")
  end
  local state = {
    service = service,
    mons = mons,
    profile = profile,
    display = options.display or measurement(512, 384, "workshop-graphics:native"),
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
    effect = function() end,
  }
  function state.setDisplay(display)
    state.display = display
    runtime.presentationDisplay = display
  end
  state.runtime = runtime
  state.opts = opts
  return state
end

local function openWorkshop(state)
  return BlendWorkshopComposition.open(state.runtime, state.opts)
end

local function viewOf(status)
  return type(status.view) == "table" and status.view or status
end

local function planToken(status)
  local plan = assert(status.presentation, "the workshop status carries its accepted plan")
  return plan.content ~= nil and plan.content.menuSurface or nil, plan
end

local function kindsOf(status)
  local token = assert(planToken(status), "the accepted workshop plan carries a genuine menu surface")
  local kinds = {}
  for _, target in ipairs(MenuSurface.targets(token)) do
    kinds[target.action.kind] = true
  end
  return kinds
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
  local token = assert(planToken(status), "the accepted workshop plan carries a genuine menu surface")
  for _, target in ipairs(MenuSurface.targets(token)) do
    if predicate(target.action, target) then
      return target, token, assert(status.presentation)
    end
  end
  return nil, token, assert(status.presentation)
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
  Assert.isTrue(hostX ~= nil and hostY ~= nil, "the target center inverts inside its pane")
  return hostX, hostY
end

local function waitForStage(child, expectedStage, label)
  local last = child:status()
  for _ = 1, 180 do
    if viewOf(last).stage == expectedStage then
      return last
    end
    child:updateFixed({})
    last = child:status()
  end
  error(label .. " (stage=" .. tostring(viewOf(last).stage) .. ")", 0)
end

local function activateTarget(child, predicate, label, expectedStage)
  local status = child:status()
  local target, _, plan = requireTarget(status, predicate, label)
  local hostX, hostY = hostPoint(plan, target)
  child:updateFixed({ { type = "pointer_down", pointerId = "graphics:pointer", x = hostX, y = hostY } })
  child:updateFixed({ { type = "pointer_up", pointerId = "graphics:pointer", x = hostX, y = hostY } })
  if expectedStage ~= nil then
    return waitForStage(child, expectedStage, label)
  end
  return child:status()
end

local function assertTargetGeometry(plan, token, label)
  local pane = interactivePane(plan)
  local placement = assert(pane.placement, "the interactive pane carries a placement")
  local boundsWidth = placement.visibleLogicalRect
      and (placement.visibleLogicalRect.x + placement.visibleLogicalRect.width)
    or placement.logicalWidth
  local boundsHeight = placement.visibleLogicalRect
      and (placement.visibleLogicalRect.y + placement.visibleLogicalRect.height)
    or placement.logicalHeight
  local boundsX = placement.visibleLogicalRect and placement.visibleLogicalRect.x or 0
  local boundsY = placement.visibleLogicalRect and placement.visibleLogicalRect.y or 0
  Assert.equal(#MenuSurface.hitConflicts(token), 0, label .. " has no conflicting press rectangles")
  for _, target in ipairs(MenuSurface.targets(token)) do
    local rect = assert(target.hitRect, label .. " target " .. target.id .. " carries a press rectangle")
    Assert.isTrue(rect.width > 0 and rect.height > 0, label .. " target " .. target.id .. " is visible")
    Assert.isTrue(
      rect.x >= boundsX
        and rect.y >= boundsY
        and rect.x + rect.width <= boundsWidth
        and rect.y + rect.height <= boundsHeight,
      label .. " target " .. target.id .. " stays inside the drawable logical pane"
    )
    local hit = MenuSurface.hitTest(token, rect.x + rect.width / 2, rect.y + rect.height / 2)
    Assert.isTrue(hit ~= nil and hit.id == target.id, label .. " target " .. target.id .. " matches its own hit test")
  end
end

local function paintOperationCounts(token)
  local counts = { fill = 0, text = 0, image = 0, custom = 0 }
  MenuSurface.draw(token, {
    clip = function(_, draw)
      draw()
    end,
    fill = function()
      counts.fill = counts.fill + 1
    end,
    text = function()
      counts.text = counts.text + 1
    end,
    image = function()
      counts.image = counts.image + 1
    end,
    custom = function()
      counts.custom = counts.custom + 1
    end,
  })
  return counts
end

local function prepareWorkshop(owner, status, label)
  local ready, failure = owner:prepareBagApplication(status)
  Assert.isTrue(ready == true, label .. " presentation readiness succeeds")
  Assert.isNil(failure, label .. " presentation readiness reports no failure")
end

local function renderWithoutAllocation(scope, owner, status, width, height, label)
  local createdImages, createdQuads = 0, 0
  local lg = love.graphics
  local originalNewImage, originalNewQuad = lg.newImage, lg.newQuad
  lg.newImage = function(...)
    createdImages = createdImages + 1
    return originalNewImage(...)
  end
  lg.newQuad = function(...)
    createdQuads = createdQuads + 1
    return originalNewQuad(...)
  end
  local ok, result = pcall(function()
    return renderStatus(scope, owner, status, width, height)
  end)
  lg.newImage, lg.newQuad = originalNewImage, originalNewQuad
  if not ok then
    error(result, 0)
  end
  Assert.equal(createdImages, 0, label .. " draws without acquiring an image")
  Assert.equal(createdQuads, 0, label .. " draws without allocating a quad")
  return result
end

local function drawAndCheckStage(scope, owner, child, stage, width, height, images)
  local status = child:status()
  Assert.equal(viewOf(status).stage, stage, "the workshop publishes its " .. stage .. " stage")
  local token, plan = planToken(status)
  Assert.notNil(token, "the " .. stage .. " plan carries a genuine menu surface")
  Assert.isTrue(MenuSurface.isPlan(token), "the " .. stage .. " plan token is genuine")
  Assert.equal(plan.inputKey, "blend-workshop", "the " .. stage .. " plan publishes the workshop input key")
  assertTargetGeometry(plan, token, stage)
  local operations = paintOperationCounts(token)
  Assert.isTrue(
    operations.fill + operations.text + operations.image + operations.custom > 0,
    stage .. " paints content"
  )
  prepareWorkshop(owner, status, stage)
  local image = renderWithoutAllocation(scope, owner, status, width, height, stage .. " cold")
  local lit = visiblePixels(image)
  Assert.isTrue(lit >= 256, stage .. " draws visible readable content (" .. tostring(lit) .. " lit pixels)")
  local second = renderWithoutAllocation(scope, owner, status, width, height, stage .. " repeated")
  Assert.equal(pixelDifference(image, second), 0, stage .. " repeated draw repeats the same pixels")
  images[stage] = image
  return lit
end

function T.production_dispatch_routes_the_workshop_plan_without_the_legacy_box_renderer(scope)
  local owner = ownerFor(scope, true)
  local placement = assert(PixelScale.placeFixed({ x = 0, y = 0, width = 512, height = 384 }, 256, 192))
  local rendered = 0
  local function plan(inputKey, panes, paint)
    return {
      panes = panes,
      frames = {},
      content = {},
      inputKey = inputKey,
      render = function(resources, view, planRecord)
        rendered = rendered + 1
        Assert.isTrue(resources.graphics == love.graphics, "the workshop drawing borrows the host graphics namespace")
        if paint ~= nil then
          paint(resources.graphics)
        end
      end,
      mapInput = function()
        return nil
      end,
    }
  end
  local activePlan = plan("blend-workshop", {
    { id = "main", placement = placement, interactive = true },
  }, function(graphics)
    graphics.setColor(0.2, 0.45, 0.7, 1)
    graphics.rectangle("fill", 8, 8, 120, 80)
  end)
  local activeImage = capture(scope, 512, 384, function()
    FieldPresentationResources.drawApricornBox(owner, {
      presentation = activePlan,
      view = {},
      open = true,
    })
  end)
  Assert.equal(rendered, 1, "the active workshop plan draws through its own render callback")
  Assert.equal(owner._legacyCalls, 0, "the blend workshop plan never constructs the legacy Box renderer")
  Assert.isTrue(visiblePixels(activeImage) >= 256, "the routed workshop plan paints visible pixels")

  local inactiveRendered = 0
  local inactivePlan = plan("blend-workshop-inactive", {})
  inactivePlan.render = function()
    inactiveRendered = inactiveRendered + 1
  end
  local inactiveImage = capture(scope, 512, 384, function()
    FieldPresentationResources.drawApricornBox(owner, {
      presentation = inactivePlan,
      view = {},
      open = true,
    })
  end)
  Assert.equal(inactiveRendered, 1, "the inactive workshop plan stays a valid draw plan")
  Assert.equal(owner._legacyCalls, 0, "the inactive workshop plan never constructs the legacy Box renderer")
  Assert.equal(visiblePixels(inactiveImage), 0, "the inactive workshop plan paints no invented frame")

  local legacyOwner = ownerFor(scope, false)
  local legacyRenderer = { drawPane = function() end }
  legacyOwner.legacyRenderer = legacyRenderer
  local legacyPlan = {
    panes = { { id = "lower", placement = placement, interactive = true } },
    frames = {},
    content = {},
    inputKey = "apricorn-box",
    render = function(resources)
      Assert.isTrue(resources.apricornBoxRenderer == legacyRenderer, "the legacy Box branch keeps its renderer")
    end,
    mapInput = function()
      return nil
    end,
  }
  capture(scope, 512, 384, function()
    FieldPresentationResources.drawApricornBox(legacyOwner, {
      presentation = legacyPlan,
      view = { mode = "kurt_select" },
      open = true,
    })
  end)
  Assert.equal(legacyOwner._legacyCalls, 1, "the legacy Box plan still uses the legacy renderer branch")
end

function T.workshop_stages_draw_through_production_dispatch_with_stable_layout_geometry(scope)
  local owner = ownerFor(scope, true)
  local state = compositionFixture({
    money = 1000,
    monCount = 1,
    nickname = "QWERTY",
    apricorns = { RED_APRICORN = 2 },
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 10 },
      mildness = 30,
      servings = 3,
      mixState = 1,
    },
  })
  local child = openWorkshop(state)
  local images = {}
  local nativeToken, nativePlan = planToken(child:status())
  Assert.notNil(nativeToken, "the initial dashboard plan carries a genuine token")
  local dashboardLit = drawAndCheckStage(scope, owner, child, "dashboard", 512, 384, images)
  local nativePane = interactivePane(nativePlan)
  local cornerX, cornerY = LayoutGeometry.logicalToHost(nativePane.placement, 250, 186)
  Assert.isTrue(cornerX ~= nil and cornerY ~= nil, "the dashboard pane placement inverts a host point inside it")
  local cornerR, cornerG, cornerB, cornerA = images.dashboard:getPixel(math.floor(cornerX), math.floor(cornerY))
  Assert.isTrue(
    cornerA > 0.01
      and (
        math.abs(cornerR - BACKGROUND[1]) > 0.02
        or math.abs(cornerG - BACKGROUND[2]) > 0.02
        or math.abs(cornerB - BACKGROUND[3]) > 0.02
      ),
    "the dashboard paints through its measured pane placement into the host pane region"
  )

  local inspected = activateTarget(child, actionIs("inspect"), "the inspect control", "inspect")
  drawAndCheckStage(scope, owner, child, "inspect", 512, 384, images)
  activateTarget(child, actionIs("back"), "the inspect back control", "dashboard")

  activateTarget(child, actionIs("openSupply"), "the supply control", "supply")
  drawAndCheckStage(scope, owner, child, "supply", 512, 384, images)
  activateTarget(child, actionIs("back"), "the supply back control", "dashboard")

  activateTarget(child, actionIs("ownServe"), "the own serving control", "recipient")
  drawAndCheckStage(scope, owner, child, "recipient", 512, 384, images)
  activateTarget(child, function(action)
    return action.kind == "selectRecipient" and action.slot == 0
  end, "recipient slot 0", "confirm")
  drawAndCheckStage(scope, owner, child, "confirm", 512, 384, images)
  activateTarget(child, actionIs("commit"), "the commit control", "result")
  drawAndCheckStage(scope, owner, child, "result", 512, 384, images)
  activateTarget(child, actionIs("continue"), "the result continue control", "dashboard")
  _ = inspected

  -- A wide display reflows the same logical controls through a larger pane.
  local wide = measurement(1000, 600, "workshop-graphics:wide")
  state.setDisplay(wide)
  child:updateFixed({})
  local wideStatus = child:status()
  Assert.equal(viewOf(wideStatus).stage, "dashboard", "the wide display keeps the dashboard")
  local wideToken, widePlan = planToken(wideStatus)
  assertTargetGeometry(widePlan, wideToken, "wide dashboard")
  local wideImage = renderStatus(scope, owner, wideStatus, 1000, 600)
  Assert.isTrue(visiblePixels(wideImage) >= 512, "the wide dashboard draws visible content")
  local nativePlacement = interactivePane(nativePlan).placement
  local widePlacement = interactivePane(widePlan).placement
  Assert.isTrue(
    widePlacement.frame.x ~= nativePlacement.frame.x
      or widePlacement.frame.y ~= nativePlacement.frame.y
      or widePlacement.frame.width ~= nativePlacement.frame.width
      or widePlacement.frame.height ~= nativePlacement.frame.height
      or widePlacement.scale ~= nativePlacement.scale
      or #assert(widePlan.frames, "the wide plan carries its outer frame records") == 0,
    "the wide display publishes different measured geometry"
  )

  -- The ready notice is a distinct drawn stage with its own acknowledged controls.
  local noticeState = compositionFixture({
    money = 1000,
    monCount = 1,
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 0 },
      mildness = 30,
      servings = 3,
      mixState = 2,
    },
  })
  local noticeChild = openWorkshop(noticeState)
  local noticeImages = {}
  drawAndCheckStage(scope, owner, noticeChild, "readyNotice", 512, 384, noticeImages)
  noticeChild:dispose()

  -- Stage contents are visually distinct (not one static dashboard for every mode).
  local distinct = 0
  local names = { "dashboard", "inspect", "supply", "recipient", "confirm", "result" }
  for index = 1, #names do
    local first = images[names[index]]
    local second = images[names[index == #names and 1 or index + 1]]
    if pixelDifference(first, second) > 1000 then
      distinct = distinct + 1
    end
  end
  Assert.isTrue(distinct >= 4, "the workshop stages draw distinct layouts and contents")
  Assert.isTrue(dashboardLit >= 256, "the dashboard keeps visible content throughout")

  -- A fully occupied display keeps the live zero-pane plan and paints nothing.
  state.setDisplay(measurement(1000, 600, "workshop-graphics:occupied", true))
  local ok, err = pcall(function()
    child:updateFixed({})
  end)
  Assert.isTrue(ok, "the occupied display publishes a live zero-pane plan without failing: " .. tostring(err))
  local inactiveStatus = child:status()
  local inactivePlan = assert(inactiveStatus.presentation, "the zero-pane status carries its plan")
  Assert.equal(inactivePlan.inputKey, "blend-workshop", "the occupied display keeps the live workshop input key")
  Assert.equal(#inactivePlan.panes, 0, "the occupied display publishes no pane")
  Assert.isTrue(MenuSurface.isPlan(assert(inactivePlan.content.menuSurface)), "the zero-pane plan keeps its admitted surface")
  local inactiveImage = capture(scope, 1000, 600, function()
    FieldPresentationResources.drawApricornBox(owner, inactiveStatus)
  end)
  Assert.equal(visiblePixels(inactiveImage), 0, "the zero-pane workshop plan paints no invented pixels")
  Assert.equal(owner._legacyCalls, 0, "no workshop stage constructs the legacy Box renderer")

  child:dispose()
end

function T.keyboard_focus_marker_moves_visibly_and_confirm_executes_the_selected_control(scope)
  local owner = ownerFor(scope, true)
  local state = compositionFixture({
    money = 1000,
    monCount = 2,
    apricorns = { RED_APRICORN = 1 },
    juice = {
      flavors = { power = 20, stamina = 0, skill = 0, jump = 0, speed = 10 },
      mildness = 30,
      servings = 3,
      mixState = 1,
    },
  })
  local child = openWorkshop(state)
  local opened = child:status()
  Assert.equal(viewOf(opened).focusId, "inspect", "the dashboard opens with a visible initial focus")
  prepareWorkshop(owner, opened, "keyboard dashboard")
  local dashboardFocus = renderWithoutAllocation(scope, owner, opened, 512, 384, "dashboard focus")
  child:updateFixed({ { type = "navigate", direction = "right" } })
  local moved = child:status()
  Assert.equal(viewOf(moved).focusId, "ownServe", "the marker moves across the visible bottom action row")
  prepareWorkshop(owner, moved, "keyboard moved dashboard")
  local dashboardMoved = renderWithoutAllocation(scope, owner, moved, 512, 384, "dashboard moved focus")
  Assert.isTrue(pixelDifference(dashboardFocus, dashboardMoved) > 100, "the focus marker visibly moves")
  child:updateFixed({ { type = "confirm" } })
  local recipient = waitForStage(child, "recipient", "the focused serve control opens the recipient picker")
  Assert.equal(viewOf(recipient).focusId, "recipient:0", "the picker opens on its first selectable recipient")
  prepareWorkshop(owner, recipient, "keyboard recipient")
  local recipientFocus = renderWithoutAllocation(scope, owner, recipient, 512, 384, "recipient focus")
  child:updateFixed({ { type = "navigate", direction = "down" } })
  local recipientMoved = child:status()
  Assert.equal(viewOf(recipientMoved).focusId, "recipient:1", "down moves the marker to the second visible recipient")
  prepareWorkshop(owner, recipientMoved, "keyboard recipient moved")
  local recipientSecond = renderWithoutAllocation(scope, owner, recipientMoved, 512, 384, "recipient moved focus")
  Assert.isTrue(pixelDifference(recipientFocus, recipientSecond) > 100, "the recipient focus marker visibly moves")
  child:updateFixed({ { type = "confirm" } })
  local confirm = waitForStage(child, "confirm", "the focused second recipient opens the review")
  Assert.equal(viewOf(confirm).focusId, "back", "the review opens on its non-destructive back control")
  prepareWorkshop(owner, confirm, "keyboard confirm")
  local confirmFocus = renderWithoutAllocation(scope, owner, confirm, 512, 384, "confirm focus")
  child:updateFixed({ { type = "navigate", direction = "right" } })
  local confirmMoved = child:status()
  Assert.equal(viewOf(confirmMoved).focusId, "commit", "right moves the marker to the visible commit control")
  prepareWorkshop(owner, confirmMoved, "keyboard confirm moved")
  local confirmCommit = renderWithoutAllocation(scope, owner, confirmMoved, 512, 384, "commit focus")
  Assert.isTrue(pixelDifference(confirmFocus, confirmCommit) > 100, "the confirmation focus marker visibly moves")
  local expected = require("libs.hgss.src.items.Aprijuice").modifiers(assert(state.service:aprijuiceOffer(8)))
  local firstMood = state.mons:partyMon(0).mood
  local secondMood = state.mons:partyMon(1).mood
  child:updateFixed({ { type = "confirm" } })
  local result = waitForStage(child, "result", "the visibly focused commit executes the selected action")
  prepareWorkshop(owner, result, "keyboard result")
  local resultImage = renderWithoutAllocation(scope, owner, result, 512, 384, "result")
  Assert.isTrue(visiblePixels(resultImage) >= 256, "the committed result draws its visible content")
  Assert.deepEqual(state.mons:partyAprijuice(1), expected, "the visibly selected second recipient receives the serving")
  Assert.equal(state.mons:partyAprijuice(0).power, 0, "the unfocused first recipient keeps its zero custody")
  Assert.equal(state.mons:partyMon(0).mood, firstMood, "the unfocused first recipient is untouched")
  Assert.equal(state.mons:partyMon(1).mood, Friendship.applyMood(secondMood, 20), "the visibly selected recipient mood rises once")
  child:dispose()
end

return GraphicsSmoke.suite(T, {
  tags = { "blend_workshop" },
  capabilities = { "graphics" },
})
