-- The album pairs its rendered photo viewport and input mapping under each
-- supported application display layout.

local Assert = require("tests.support.Assert")
local ApplicationPresentation = require("libs.ui.src.ApplicationPresentation")
local ScreenTopology = require("libs.ui.src.ScreenTopology")

local T = {}

local function interfaceModule()
  local ok, module = pcall(require, "game.hgss.src.pc.PhotoAlbumInterface")
  Assert.isTrue(ok, "Photo Album display layouts must be paired render and input resolvers")
  return assert(module)
end

local function measurement(width, height, topology, signature)
  return {
    width = width,
    height = height,
    topology = topology,
    pixelRatio = 1,
    signature = signature,
  }
end

local function displays()
  return {
    dualDisplay = measurement(
      912,
      684,
      ScreenTopology.dualDisplay({
        id = "world",
        rect = { x = 400, y = 100, width = 256, height = 192 },
        role = "world",
        touch = false,
      }, {
        id = "aux",
        rect = { x = 100, y = 300, width = 256, height = 192 },
        role = "auxiliary",
        touch = true,
      }),
      "photo-dual"
    ),
    nativeLike = measurement(
      640,
      480,
      ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 640, height = 480 },
        role = "world",
        touch = false,
      }),
      "photo-native"
    ),
    wide = measurement(
      1280,
      720,
      ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 0, y = 0, width = 1280, height = 720 },
        role = "world",
        touch = false,
      }),
      "photo-wide"
    ),
    tall = measurement(
      390,
      844,
      ScreenTopology.oneDisplay({
        id = "main",
        rect = { x = 20, y = 30, width = 390, height = 844 },
        role = "world",
        touch = false,
      }),
      "photo-tall"
    ),
  }
end

local function visual(path, width, height)
  return { image = path, width = width, height = height, anchorX = 0, anchorY = 0 }
end

local function manifest()
  local locationIcons = {}
  for _, iconId in ipairs({ 0, 1, 4, 5, 6, 7, 8, 9 }) do
    locationIcons[iconId] = visual("assets/generated/pc/test-photo-icon-" .. iconId .. ".g4im", 40, 40)
  end
  return {
    photoAlbum = {
      ui = {
        backgrounds = {},
        sprites = {},
        animations = {},
        locationIcons = locationIcons,
        blankIcon = visual("assets/generated/pc/test-photo-blank.g4im", 40, 40),
        pageArt = {
          [0] = visual("assets/generated/pc/test-photo-page-0.g4im", 256, 192),
          [1] = visual("assets/generated/pc/test-photo-page-1.g4im", 256, 192),
          [2] = visual("assets/generated/pc/test-photo-page-2.g4im", 256, 192),
        },
        viewerBackground = visual("assets/generated/pc/test-photo-viewer.g4im", 256, 192),
      },
      geometry = {
        list = { rows = 3 },
        actions = { entries = 4 },
        confirmation = { choices = 2 },
      },
    },
  }
end

local function containsViewport(value, seen)
  if type(value) ~= "table" then
    return false
  end
  if seen[value] then
    return false
  end
  seen[value] = true
  if value.x == 4 and value.y == 3 and value.width == 249 and value.height == 186 then
    return true
  end
  for _, child in pairs(value) do
    if containsViewport(child, seen) then
      return true
    end
  end
  return false
end

function T.viewer_geometry_and_input_resolve_together_for_each_display_shape()
  local interfaces = interfaceModule().defaults(manifest())
  local expectedInputKey
  for configuration, display in pairs(displays()) do
    Assert.isTrue(type(interfaces[configuration]) == "function", configuration .. " has a paired resolver")
    local session = ApplicationPresentation.new(interfaces)
    local views = {
      {
        phase = "list",
        occupiedSlots = { 0 },
        selectedSlot = 0,
        visiblePhotos = { { slot = 0, photo = { party = {} } } },
      },
      { phase = "actions", occupiedSlots = { 0 }, selectedSlot = 0, selectedAction = "view" },
      { phase = "delete_confirm", occupiedSlots = { 0 }, selectedSlot = 0, deleteChoice = "yes" },
      {
        phase = "move_target",
        occupiedSlots = { 0, 8 },
        selectedSlot = 0,
        visiblePhotos = { { slot = 0, photo = { party = {} } }, { slot = 8, photo = { party = {} } } },
      },
      {
        phase = "viewer",
        occupiedSlots = { 0, 8 },
        selectedSlot = 0,
        selectedIndex = 1,
        viewer = { phase = "ready", view = { viewport = { x = 4, y = 3, width = 249, height = 186 } } },
      },
    }
    local view = views[#views]
    local plan = session:resolve(display, view)
    Assert.isTrue(type(plan.render) == "function", configuration .. " resolves its viewer renderer")
    Assert.isTrue(type(plan.mapInput) == "function", configuration .. " resolves matching viewer input")
    Assert.isTrue(
      type(plan.inputKey) == "string" and plan.inputKey ~= "",
      configuration .. " has stable input identity"
    )
    Assert.isTrue(containsViewport(plan, {}), configuration .. " keeps the source photo viewport and clipping")
    if expectedInputKey == nil then
      expectedInputKey = plan.inputKey
    else
      Assert.equal(plan.inputKey, expectedInputKey, "each display layout keeps the same viewer input contract")
    end
    local mapped = session:mapInput({ { type = "navigate", direction = "right" } }, view)
    Assert.deepEqual(
      mapped,
      { { type = "navigate", direction = "right" } },
      "keyboard next is shared by the resolved plan"
    )
    local expected = {
      { type = "activate", target = "photo", slot = 0 },
      { type = "activate", target = "action", action = "view" },
      { type = "activate", target = "delete-choice", choice = "yes" },
      { type = "activate", target = "photo", slot = 0 },
      { type = "activate", target = "viewer", action = "next" },
    }
    for index, screen in ipairs(views) do
      local screenPlan = session:resolve(display, screen)
      local control
      for _, candidate in ipairs(screenPlan.controls) do
        if
          (index == 1 and candidate.target == "photo")
          or (index == 2 and candidate.action == "view")
          or (index == 3 and candidate.choice == "yes")
          or (index == 4 and candidate.target == "photo")
          or (index == 5 and candidate.action == "next")
        then
          control = candidate
          break
        end
      end
      Assert.notNil(control, configuration .. " renders the control it accepts")
      local rect = assert(control).rect
      local hit = screenPlan.mapInput(
        { type = "pointer_down", x = rect.x + rect.width / 2, y = rect.y + rect.height / 2 },
        screen,
        screenPlan
      )
      Assert.deepEqual(hit, expected[index], configuration .. " hit testing targets the rendered control")
      for _, renderedControl in ipairs(screenPlan.controls) do
        local targetRect = renderedControl.rect
        local targetHit = screenPlan.mapInput({
          type = "pointer_down",
          x = targetRect.x + targetRect.width / 2,
          y = targetRect.y + targetRect.height / 2,
        }, screen, screenPlan)
        if renderedControl.enabled == false then
          Assert.isNil(targetHit, configuration .. " disabled viewer buttons cannot activate")
        elseif renderedControl.target == "photo" then
          Assert.deepEqual(
            targetHit,
            { type = "activate", target = "photo", slot = renderedControl.slot },
            configuration .. " photo art hit matches its persistent slot"
          )
        elseif renderedControl.target == "action" then
          Assert.deepEqual(
            targetHit,
            { type = "activate", target = "action", action = renderedControl.action },
            configuration .. " action hit matches its label"
          )
        elseif renderedControl.target == "delete-choice" then
          Assert.deepEqual(
            targetHit,
            { type = "activate", target = "delete-choice", choice = renderedControl.choice },
            configuration .. " confirmation hit matches its choice"
          )
        elseif renderedControl.target == "page" then
          Assert.deepEqual(
            targetHit,
            { type = "activate", target = "page", action = renderedControl.action },
            configuration .. " page hit matches its direction"
          )
        elseif renderedControl.target == "exit" then
          Assert.deepEqual(
            targetHit,
            { type = "activate", target = "exit" },
            configuration .. " exit hit matches the grid exit"
          )
        else
          Assert.deepEqual(
            targetHit,
            { type = "activate", target = "viewer", action = renderedControl.action },
            configuration .. " viewer sprite hit matches its action"
          )
        end
      end
    end
    session:dispose()
  end
end

-- Grid slots sit in paired columns: ordinals 0,1,6,7 across the top row pair
-- block, then 2,3,8,9, then 4,5,10,11. Both logical surfaces exist in every
-- host layout, page and exit controls carry their source rectangles, and a
-- touch on an empty paired slot activates nothing.
function T.grid_slots_use_paired_columns_and_two_panes_in_every_layout()
  local PhotoAlbumInterface = interfaceModule()
  local gridX = { 32, 80, 136, 184 }
  local gridY = { 12, 52, 92 }
  local positions = {
    [0] = { 0, 0 }, [1] = { 1, 0 }, [2] = { 0, 1 }, [3] = { 1, 1 },
    [4] = { 0, 2 }, [5] = { 1, 2 }, [6] = { 2, 0 }, [7] = { 3, 0 },
    [8] = { 2, 1 }, [9] = { 3, 1 }, [10] = { 2, 2 }, [11] = { 3, 2 },
  }
  local function gridView(count, page, pageCount)
    local visiblePhotos = {}
    for ordinal = page * 12, math.min(page * 12 + 11, count - 1) do
      visiblePhotos[#visiblePhotos + 1] =
        { slot = ordinal, ordinal = ordinal, photo = { party = {} } }
    end
    return {
      phase = "list",
      occupiedSlots = {},
      selectedSlot = page * 12,
      selectedOrdinal = page * 12,
      page = page,
      pageCount = pageCount,
      draftCount = count,
      visiblePhotos = visiblePhotos,
    }
  end
  local function controlFor(plan, predicate)
    for _, control in ipairs(plan.controls) do
      if predicate(control) then
        return control
      end
    end
    return nil
  end
  for configuration, display in pairs(displays()) do
    local session = ApplicationPresentation.new(PhotoAlbumInterface.defaults(manifest()))
    local view = gridView(13, 0, 2)
    local plan = session:resolve(display, view)
    local paneIds = {}
    for _, pane in ipairs(plan.panes) do
      paneIds[pane.id] = true
      Assert.notNil(pane.placement, configuration .. " gives every logical surface a placement")
    end
    Assert.isTrue(paneIds.upper and paneIds.lower,
      configuration .. " resolves separate upper and lower logical surfaces")
    for ordinal = 0, 11 do
      local control = controlFor(plan, function(candidate)
        return candidate.target == "photo" and candidate.slot == ordinal
      end)
      Assert.notNil(control, configuration .. " renders grid slot " .. ordinal)
      local column, row = positions[ordinal][1] + 1, positions[ordinal][2] + 1
      Assert.deepEqual(control.rect,
        { x = gridX[column], y = gridY[row], width = 40, height = 32 },
        configuration .. " places ordinal " .. ordinal .. " in its paired column")
      local hit = plan.mapInput({
        type = "pointer_down",
        x = control.rect.x + 20,
        y = control.rect.y + 16,
      }, view, plan)
      Assert.deepEqual(hit, { type = "activate", target = "photo", slot = ordinal },
        configuration .. " touches ordinal " .. ordinal .. " exactly once")
    end
    local previous = controlFor(plan, function(candidate)
      return candidate.target == "page" and candidate.action == "previous"
    end)
    local nextPage = controlFor(plan, function(candidate)
      return candidate.target == "page" and candidate.action == "next"
    end)
    Assert.notNil(previous, configuration .. " exposes the previous-page control")
    Assert.notNil(nextPage, configuration .. " exposes the next-page control")
    Assert.deepEqual(previous.rect, { x = 8, y = 48, width = 16, height = 32 },
      configuration .. " previous page keeps its source rectangle")
    Assert.deepEqual(nextPage.rect, { x = 232, y = 48, width = 16, height = 32 },
      configuration .. " next page keeps its source rectangle")
    Assert.equal(previous.enabled, false, configuration .. " cannot page before the first page")
    Assert.equal(nextPage.enabled, true, configuration .. " can page forward from the first of two pages")
    local exit = controlFor(plan, function(candidate)
      return candidate.target == "exit"
    end)
    Assert.notNil(exit, configuration .. " exposes the grid exit control")
    Assert.deepEqual(exit.rect, { x = 194, y = 162, width = 60, height = 26 },
      configuration .. " exit keeps its source rectangle")
    local exitHit = plan.mapInput({
      type = "pointer_down",
      x = exit.rect.x + 30,
      y = exit.rect.y + 13,
    }, view, plan)
    Assert.deepEqual(exitHit, { type = "activate", target = "exit" },
      configuration .. " exit touch activates the exit control")
    -- A touch where an empty paired slot would sit activates nothing.
    local sparseView = gridView(3, 0, 1)
    local sparsePlan = session:resolve(display, sparseView)
    local emptyHit = sparsePlan.mapInput({ type = "pointer_down", x = 136 + 20, y = 12 + 16 }, sparseView, sparsePlan)
    Assert.isNil(emptyHit, configuration .. " touches on empty paired slots do nothing")
    -- Resizing keeps the same logical input identity and rectangles.
    local resized = session:resolve(displays().wide, view)
    Assert.equal(resized.inputKey, plan.inputKey, configuration .. " keeps input identity across resize")
    session:dispose()
  end
end

return { tests = T }
