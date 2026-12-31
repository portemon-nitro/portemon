-- Production field presentation with the Berry Pots planter open
-- through its registered slot: the prepared native panes replace the
-- field pixels, a context confirmation opens the real restricted Bag
-- over the same field, cancelling the excursion returns to the pots,
-- and a warm reopen presents again with no fault. This layer owns
-- the GPU and prepared-artifact evidence; the headless acceptance
-- suites own the flow rules.

local Assert = require("tests.support.Assert")
local BagCache = require("libs.assets.src.BagCache")
local BerryPots = require("libs.hgss.src.field.BerryPots")
local BerryPotsCache = require("libs.assets.src.BerryPotsCache")
local BerryPotsSurface = require("game.hgss.src.berrypots.BerryPotsSurface")
local Drive = require("tests.support.BerryPotsDrive")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local GameVersion = require("romdump.src.source.GameVersion")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local RomImporter = require("romdump.src.source.RomImporter")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")

local T = {}

local MAP = "MAP_BURNED_TOWER_1F"
local PLANTER = "BERRY_POTS"

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      local cacheFs = GeneratedCacheFixture.reader(versionId)
      if cacheFs:exists(BerryPotsCache.manifestPath()) then
        versions[#versions + 1] = versionId
      end
    end
  end
  return versions
end

-- Every canvas pixel in a small host neighbourhood of one native
-- MAIN-pane point, resolved through the plan's own placement.
---@param image love.ImageData
---@param placement table<string, unknown>
---@param nx number native x
---@param ny number native y
---@return table[] pixels { r, g, b } in 0..255
local function nativeNeighborhood(image, placement, nx, ny)
  local origin = assert(placement.origin or placement.frame, "the main placement carries its origin")
  local scale = assert(placement.scale, "the main placement carries its scale")
  local cx = math.floor(origin.x + (nx + 0.5) * scale)
  local cy = math.floor(origin.y + (ny + 0.5) * scale)
  local pixels = {}
  for dy = -3, 3 do
    for dx = -3, 3 do
      local x, y = cx + dx, cy + dy
      if x >= 0 and y >= 0 and x < image:getWidth() and y < image:getHeight() then
        local r, g, b = image:getPixel(x, y)
        pixels[#pixels + 1] = { r = r * 255, g = g * 255, b = b * 255 }
      end
    end
  end
  return pixels
end

---@param image love.ImageData
---@param placement table<string, unknown>
---@param nx number
---@param ny number
---@param pred fun(p: table<string, number>): boolean
---@return boolean
local function anyNative(image, placement, nx, ny, pred)
  for _, pixel in ipairs(nativeNeighborhood(image, placement, nx, ny)) do
    if pred(pixel) then
      return true
    end
  end
  return false
end

-- The demand recorded for one request kind in the fixture host log.
local function demandCount(host, kind)
  local count = 0
  for _, demand in ipairs(host.demands) do
    if demand.kind == kind then
      count = count + 1
    end
  end
  return count
end

-- The presented demand host: the shared fixture demands plus a
-- planter demand that answers ready only when the prepared cache
-- really stages the whole family (marker, provenance, and every
-- referenced payload), never by assertion alone.
local function presentedHost(cacheFs)
  local host = FieldStatePresentationFixture.iconHost()
  local fixtureDemand = host.derivedAssets.requestBerryPots
  host.derivedAssets.requestBerryPots = function(urgency)
    fixtureDemand(urgency)
    if BerryPotsCache.isReady(cacheFs) then
      return true
    end
    return nil, "berry pots artifacts are not staged in the prepared cache"
  end
  return host
end

local function render(scope, state, width, height)
  local graphics = love.graphics
  local canvas = scope:own(graphics.newCanvas(width, height))
  graphics.setCanvas(canvas)
  graphics.clear(0, 0, 0, 0)
  state:draw()
  graphics.setCanvas()
  return scope:own(canvas:newImageData())
end

local function advanceUntil(state, predicate, label, budget)
  for _ = 1, budget or 1200 do
    if predicate() then
      return
    end
    local runtime = state.runtime
    if runtime ~= nil and runtime.errorText ~= nil then
      error(label .. ": the field faulted: " .. tostring(runtime.errorText), 0)
    end
    state:update(1 / 60)
    local rt = state.runtime
    if rt ~= nil and rt.session ~= nil and rt.session.mapEntryStage == "await_presentation" then
      state:draw()
    end
  end
  error(label .. ": the condition never held", 0)
end

local function changedPixels(before, after)
  Assert.equal(before:getWidth(), after:getWidth(), "compared frames share a width")
  Assert.equal(before:getHeight(), after:getHeight(), "compared frames share a height")
  local changed = 0
  for y = 0, before:getHeight() - 1 do
    for x = 0, before:getWidth() - 1 do
      local r1, g1, b1, a1 = before:getPixel(x, y)
      local r2, g2, b2, a2 = after:getPixel(x, y)
      if r1 ~= r2 or g1 ~= g2 or b1 ~= b2 or a1 ~= a2 then
        changed = changed + 1
      end
    end
  end
  return changed
end

local function childOf(runtime)
  local status = assert(runtime.applicationHost, "the presented field owns its application host"):status()
  Assert.equal(status.phase, "application", "the planter owns the presented field")
  return assert(status.application, "the planter publishes its presented status"), status
end

-- The MAIN-pane placement of a presented planter child status.
---@param child table<string, unknown>
---@return table<string, unknown> placement
local function mainPlacementOf(child)
  local plan = assert(child.presentation, "the planter child carries its plan")
  for _, pane in ipairs(assert(plan.panes, "the planter plan carries its panes")) do
    if pane.id == "main" then
      return assert(pane.placement, "the main pane carries its placement")
    end
  end
  error("the planter plan places the main pane", 0)
end

local function inputKeyOf(runtime)
  local child = childOf(runtime)
  local plan = child.presentation
  if type(plan) == "table" and type(plan.inputKey) == "string" then
    return plan.inputKey
  end
  return nil
end

local function waitPlan(runtime, state, wanted, label)
  advanceUntil(state, function()
    local key = inputKeyOf(runtime)
    return key == wanted or key == wanted .. "-inactive"
  end, label)
end

local function pressRegisteredPlanter(state)
  state:keypressed("y")
  state:update(1 / 60)
  state:keyreleased("y")
end

local function confirmEdge(runtime, state)
  runtime:pressAction()
  state:update(1 / 60)
  runtime:releaseAction()
  state:update(1 / 60)
end

local function cancelEdge(runtime, state)
  runtime:pressCancel()
  state:update(1 / 60)
  runtime:releaseCancel()
  state:update(1 / 60)
end

local function directionEdge(runtime, state, direction)
  runtime:press(direction)
  state:update(1 / 60)
  runtime:release(direction)
  state:update(1 / 60)
end

-- The presented planter status carrying the live restricted Bag child.
local function bagChildOf(runtime)
  local planter = childOf(runtime)
  if type(planter.child) == "table" then
    return planter.child
  end
  local view = planter.view
  if type(view) == "table" and type(view.child) == "table" then
    return view.child
  end
  return planter
end

local function planterScreenOf(runtime)
  return {
    status = function()
      return childOf(runtime)
    end,
  }
end

function T.the_registered_planter_presents_excursions_and_reopens_warm(scope)
  local versions = readyVersions()
  Assert.isTrue(#versions > 0, "the planter presentation needs a ready user-owned dump with staged planter assets")
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)

    -- The staged families themselves: the planter manifest validates
    -- whole, and the Bag family carries both single-pocket strips
    -- plus the cannot-choose refusal template.
    local berryManifest = BerryPotsCache.loadManifest(cacheFs)
    local valid, reason = BerryPotsCache.validateManifest(berryManifest)
    Assert.isTrue(valid, "the staged planter manifest validates: " .. tostring(reason))
    local growthCount = 0
    for _ in pairs(berryManifest.growth) do
      growthCount = growthCount + 1
    end
    Assert.equal(growthCount, 64, "the staged planter carries every berry's growth record")
    Assert.equal(berryManifest.backgrounds.top.width, 256, "the top pane is native width")
    Assert.equal(berryManifest.backgrounds.bottom.height, 192, "the bottom pane is native height")
    local bagManifest = BagCache.loadManifest(cacheFs)
    local strips = bagManifest.interactive.pocketTabs.singlePocketStrips
    Assert.isTrue(
      type(strips) == "table" and type(strips.items) == "table" and type(strips.berries) == "table",
      "the staged Bag carries both single-pocket strips"
    )
    Assert.isTrue(strips.items.image ~= strips.berries.image, "the two strips are the distinct pocket variants")
    Assert.isTrue(
      type(bagManifest.interactive.text.berryPotsCannotChoose) == "table",
      "the staged Bag carries the cannot-choose refusal template"
    )

    local host = presentedHost(cacheFs)
    local state = FieldState.new(
      FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = MAP, fieldX = 10, fieldZ = 10, facing = "south" },
      }),
      {
        derivedAssets = host.derivedAssets,
        cacheFs = cacheFs,
        assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope),
      }
    )
    local ok, err = xpcall(function()
      local runtime = assert(state.runtime, "the presented field owns a runtime")
      advanceUntil(state, function()
        return runtime.session.mapEntryStage == nil and runtime.transition.phase == "idle"
      end, "the tower presentation settles")
      local bag = assert(runtime.bagService, "the presented field owns its Bag")
      Assert.isTrue(bag:add(PLANTER, 1), "setup stocks the planter through the live Bag owner")
      Assert.isTrue(bag:add("CHERI_BERRY", 1), "setup stocks a berry through the live Bag owner")
      Assert.isTrue(bag:add("ORAN_BERRY", 1), "setup stocks the species the later excursion selects")
      Assert.isTrue(bag:add("GROWTH_MULCH", 1), "setup stocks a mulch through the live Bag owner")
      Assert.notNil(bag:tryRegister(PLANTER), "the planter occupies a registered slot")
      -- Stage pots 1-3 at growth stages 2/3/5 (pot 0 stays empty for
      -- the three-row menu below) so sprite alignment is observable
      -- in the idle frame. The far-future RTC reference makes the
      -- entry catch-up rebase on rollback and advance nothing.
      runtime.berryPots = BerryPots.new(
        Drive.recordWith({
          [2] = Drive.potRecord({
            berryKey = "CHERI_BERRY",
            stage = 2,
            moisture = 30,
            yield = 0,
            minutesToNextStage = 100,
            health = 5,
          }),
          [3] = Drive.potRecord({
            berryKey = "CHERI_BERRY",
            stage = 3,
            moisture = 100,
            yield = 0,
            minutesToNextStage = 100,
            health = 5,
          }),
          [4] = Drive.potRecord({
            berryKey = "CHERI_BERRY",
            stage = 5,
            moisture = 10,
            yield = 3,
            minutesToNextStage = 100,
            health = 5,
          }),
        }, 9007199254740991),
        bag,
        assert(runtime.gameStats, "the presented field owns its stats owner")
      )
      local width, height = love.graphics.getDimensions()
      local before = render(scope, state, width, height)

      pressRegisteredPlanter(state)
      advanceUntil(state, function()
        return Drive.applicationOpen(runtime)
      end, "the registered planter host opens over the presented field")
      advanceUntil(state, function()
        local child = childOf(runtime)
        return child.preparing ~= true and inputKeyOf(runtime) ~= nil
      end, "the presented planter preparation commits")
      local key = inputKeyOf(runtime)
      Assert.isTrue(
        key == "berry-pots" or key == "berry-pots-inactive",
        "the planter plan names its input geometry, got " .. tostring(key)
      )
      Assert.isTrue(
        demandCount(host, "berry-pots") >= 1,
        "opening demands the planter family through the semantic host"
      )
      local committed = childOf(runtime)
      Assert.notNil(committed.assets, "the presented planter publishes its committed assets")
      Assert.equal(type(committed.assets.visuals), "table", "the presented route carries prepared visuals")
      Assert.notNil(committed.assets.visuals.backgrounds.top, "the presented top pane is a prepared leaf")
      Assert.notNil(committed.assets.visuals.common.soil, "the presented soil clip is a prepared clip")
      Assert.notNil(
        committed.assets.visuals.plants.CHERI_BERRY,
        "the occupied pot's species group is selected for presentation"
      )
      Assert.notNil(committed.assets.texts and committed.assets.texts:get("roles", "idle"), "the presented text is prepared")
      Assert.isNil(committed.assets.images, "the presented route publishes no raw image map")
      Assert.isNil(committed.assets.prepared, "the presented route publishes no prepared record map")
      Assert.isNil(committed.assets.manifest, "the presented route publishes no manifest")
      local demandBeforeDraws = demandCount(host, "berry-pots")
      render(scope, state, width, height)
      render(scope, state, width, height)
      Assert.equal(demandCount(host, "berry-pots"), demandBeforeDraws, "painting demands no further assets")
      local pots = render(scope, state, width, height)
      Assert.isTrue(changedPixels(before, pots) >= 500, "the presented pots replace the field pixels")

      advanceUntil(state, function()
        local child = childOf(runtime)
        local screen = {
          status = function()
            return child
          end,
        }
        return Drive.isIdlePhase(screen)
      end, "the presented planter accepts input")
      confirmEdge(runtime, state)
      advanceUntil(state, function()
        local child = childOf(runtime)
        local screen = {
          status = function()
            return child
          end,
        }
        return #Drive.menuRowsOf(screen) == 3
      end, "the presented context menu opens")
      -- At menu creation every row prints in the normal ink; the
      -- focused row is marked by its border tiles alone. The
      -- selected ink appears only on the confirmation toggle.
      local menuFrame = render(scope, state, width, height)
      local menuPlacement = mainPlacementOf(childOf(runtime))
      Assert.isTrue(
        anyNative(menuFrame, menuPlacement, 184, 72, function(p)
          return p.r < 200 and p.g > 150 and p.b > 120
        end),
        "the focused row keeps the normal ink until confirmation"
      )
      confirmEdge(runtime, state)
      waitPlan(runtime, state, "bag", "the restricted Bag excursion presents over the planter")
      local excursion = render(scope, state, width, height)
      Assert.isTrue(changedPixels(pots, excursion) >= 300, "the real Bag excursion replaces the pots pixels")

      -- Drive plumbing: edges sent during the Bag child's opening
      -- gate are consumed there; step until it settles interactive.
      advanceUntil(state, function()
        local child = childOf(runtime)
        return type(child.child) ~= "table" or child.child.phase ~= "opening"
      end, "the Bag child's opening settles")
      cancelEdge(runtime, state)
      waitPlan(runtime, state, "berry-pots", "cancelling the excursion returns to the pots")
      local returned = render(scope, state, width, height)
      Assert.isTrue(changedPixels(excursion, returned) >= 300, "the returned pots replace the excursion pixels")

      advanceUntil(state, function()
        local child = childOf(runtime)
        local screen = {
          status = function()
            return child
          end,
        }
        return Drive.isIdlePhase(screen)
      end, "the returned planter accepts input")

      -- Sprite alignment against the retail anchors: each clip
      -- frame paints at its sprite position plus its signed cell
      -- origin exactly once, so the stage-3 plant sits in pot 2's
      -- soil, the stage-5 plant in pot 3's, the short cursor
      -- brackets pot 0, and the cancel button fills the corner.
      local idleFrame = render(scope, state, width, height)
      local mainPlacement = mainPlacementOf(childOf(runtime))
      local function plantBlue(p)
        return p.b > 150 and p.g > 120 and p.r > 90 and p.b > p.r + 40
      end
      Assert.isTrue(
        anyNative(idleFrame, mainPlacement, 81, 90, plantBlue),
        "the growing plant paints inside the third pot at its retail anchor"
      )
      Assert.isFalse(
        anyNative(idleFrame, mainPlacement, 73, 66, plantBlue),
        "the growing plant is not drawn twice its cell origin above the pot"
      )
      Assert.isTrue(
        anyNative(idleFrame, mainPlacement, 108, 88, plantBlue),
        "the ripe plant paints inside the fourth pot at its retail anchor"
      )
      Assert.isTrue(
        anyNative(idleFrame, mainPlacement, 14, 83, function(p)
          return p.r > 200 and p.g > 120 and p.g < 210 and p.b < 90
        end),
        "the short cursor brackets the first pot at its retail anchor"
      )
      Assert.isTrue(
        anyNative(idleFrame, mainPlacement, 240, 180, function(p)
          return p.b > p.r + 80 and p.b > p.g + 20
        end),
        "the cancel button fills the lower-right corner at its retail sprite position"
      )
      -- Dynamic species selection: reopen the first pot's context,
      -- choose Plant, focus the previously unselected species in
      -- the real restricted Bag child, take its slot-zero action,
      -- and paint the returned planter.
      confirmEdge(runtime, state)
      advanceUntil(state, function()
        return #Drive.menuRowsOf(planterScreenOf(runtime)) == 3
      end, "the context menu reopens for the species selection")
      directionEdge(runtime, state, "down")
      confirmEdge(runtime, state)
      waitPlan(runtime, state, "bag", "the selection excursion presents over the planter")
      advanceUntil(state, function()
        local bagChild = bagChildOf(runtime)
        return type(bagChild.phase) ~= "string" or bagChild.phase ~= "opening"
      end, "the selection Bag child settles interactive")
      local walk = { "right", "down", "left", "down", "right", "up", "left", "up" }
      local focused = false
      local walkStep = 0
      for _ = 1, 240 do
        local bagChild = bagChildOf(runtime)
        local selected = bagChild.selected
        if selected ~= nil and selected.item == "ORAN_BERRY" then
          focused = true
          break
        end
        if bagChild.focus == "tabs" then
          directionEdge(runtime, state, "down")
        elseif bagChild.focus == "cancel" then
          directionEdge(runtime, state, "up")
        else
          walkStep = walkStep + 1
          directionEdge(runtime, state, walk[((walkStep - 1) % #walk) + 1])
        end
      end
      Assert.isTrue(focused, "the restricted Bag focuses the newly stocked species")
      confirmEdge(runtime, state)
      advanceUntil(state, function()
        return bagChildOf(runtime).state == "action_menu"
      end, "the Bag action menu opens for the new species")
      local actionNeighbors = {
        [0] = { up = 2, down = 2, left = 1, right = 1 },
        [1] = { up = 3, down = 3, left = 0, right = 0 },
        [2] = { up = 0, down = 0, left = 4, right = 3 },
        [3] = { up = 1, down = 1, left = 2, right = 4 },
        [4] = { up = 4, down = 4, left = 3, right = 2 },
      }
      for _ = 1, 10 do
        local bagChild = bagChildOf(runtime)
        if bagChild.actionNode == 0 then
          break
        end
        local queue = { { node = assert(bagChild.actionNode), path = {} } }
        local seen = { [queue[1].node] = true }
        local path
        local head = 1
        while head <= #queue and path == nil do
          local current = queue[head]
          head = head + 1
          for direction, nextNode in pairs(actionNeighbors[current.node]) do
            if not seen[nextNode] then
              local nextPath = {}
              for index, step in ipairs(current.path) do
                nextPath[index] = step
              end
              nextPath[#nextPath + 1] = direction
              if nextNode == 0 then
                path = nextPath
                break
              end
              seen[nextNode] = true
              queue[#queue + 1] = { node = nextNode, path = nextPath }
            end
          end
        end
        directionEdge(runtime, state, assert(path and path[1], "the slot-zero action is reachable"))
      end
      Assert.equal(bagChildOf(runtime).actionNode, 0, "the slot-zero action holds focus")
      confirmEdge(runtime, state)
      waitPlan(runtime, state, "berry-pots", "selecting the new species returns to the pots")
      advanceUntil(state, function()
        return childOf(runtime).preparing ~= true
      end, "the returned planter prepares the new species")
      advanceUntil(state, function()
        return Drive.isIdlePhase(planterScreenOf(runtime))
      end, "the returned planter accepts input")
      local selectedChild = childOf(runtime)
      Assert.notNil(
        selectedChild.assets.visuals.plants.ORAN_BERRY,
        "the newly selected species group is prepared after the Bag return"
      )
      Assert.notNil(
        selectedChild.assets.visuals.plants.CHERI_BERRY,
        "the previously visited species stays warm after the selection"
      )
      Assert.equal(bag:quantity("ORAN_BERRY"), 0, "the excursion consumes exactly the selected berry")
      local plantedPot = Drive.viewOf(selectedChild).pots[1]
      Assert.equal(plantedPot.berryKey, "ORAN_BERRY", "the returned pot names the selected species")
      Assert.equal(plantedPot.stage, 1, "the returned pot stands at the planted seed stage")

      -- Bundle-art steady state: unchanged ready updates enroll no
      -- planter image work, and repeated planter paints create no
      -- host quad. Only berry-pots pool paths and the planter paint
      -- path itself are measured.
      local pool = state.presentationResources and state.presentationResources._imagePool
      local poolRequests = 0
      local originalRequest = pool and pool.request
      if pool ~= nil and originalRequest ~= nil then
        pool.request = function(self, path, ...)
          if type(path) == "string" and path:find("berry%-pots", 1) then
            poolRequests = poolRequests + 1
          end
          return originalRequest(self, path, ...)
        end
      end
      local quadAttempts = 0
      local realNewQuad = love.graphics.newQuad
      love.graphics.newQuad = function(...)
        quadAttempts = quadAttempts + 1
        return realNewQuad(...)
      end
      local okCounters, counterError = xpcall(function()
        for _ = 1, 12 do
          state:update(1 / 60)
        end
        local counterChild = childOf(runtime)
        local counterCanvas = scope:own(love.graphics.newCanvas(width, height))
        love.graphics.setCanvas(counterCanvas)
        BerryPotsSurface.render({ graphics = love.graphics }, counterChild, counterChild.presentation)
        BerryPotsSurface.render({ graphics = love.graphics }, counterChild, counterChild.presentation)
        love.graphics.setCanvas()
      end, debug.traceback)
      love.graphics.newQuad = realNewQuad
      if pool ~= nil and originalRequest ~= nil then
        pool.request = originalRequest
      end
      if not okCounters then
        error(counterError, 0)
      end
      Assert.equal(poolRequests, 0, "unchanged ready updates enroll no new planter image work")
      Assert.equal(quadAttempts, 0, "unchanged updates and repeated planter paints create no quad")

      cancelEdge(runtime, state)
      advanceUntil(state, function()
        return not Drive.applicationOpen(runtime)
      end, "closing the presented planter returns to the field")
      Assert.isNil(runtime.errorText, "the presented field stays healthy after the planter")
      Assert.equal(bag:quantity(PLANTER), 1, "the presented visit consumes no key item")

      -- Time passes off-screen: the berry planted above reaches
      -- its growing stage in the same live domain owner, staged
      -- exactly as the first visit's pots were.
      local grownRecord = runtime.berryPots:capture()
      local grownPot = grownRecord.pots[1]
      grownPot.stage = 3
      grownPot.minutesToNextStage = 100
      grownPot.moisture = 100
      grownPot.health = 5
      grownPot.yield = 0
      grownPot.drainMinutes = 0
      runtime.berryPots = BerryPots.new(
        grownRecord,
        bag,
        assert(runtime.gameStats, "the presented field owns its stats owner")
      )

      -- Warm reopen: the staged family presents again through the
      -- same lane with no fault and no further preparation failure.
      pressRegisteredPlanter(state)
      advanceUntil(state, function()
        return Drive.applicationOpen(runtime)
      end, "the warm reopen opens the planter again")
      advanceUntil(state, function()
        local child = childOf(runtime)
        return child.preparing ~= true and inputKeyOf(runtime) ~= nil
      end, "the warm reopen commits its prepared plan")
      local warmKey = inputKeyOf(runtime)
      Assert.isTrue(
        warmKey == "berry-pots" or warmKey == "berry-pots-inactive",
        "the warm plan names the same geometry"
      )
      -- The entry fade covers the presented panes until it settles;
      -- wait for interactive idle before sampling the warm pixels,
      -- exactly as the first visit does before its sprite checks.
      advanceUntil(state, function()
        local child = childOf(runtime)
        local screen = {
          status = function()
            return child
          end,
        }
        return Drive.isIdlePhase(screen)
      end, "the warm planter accepts input")
      local warmChild = childOf(runtime)
      Assert.notNil(
        warmChild.assets and warmChild.assets.visuals and warmChild.assets.visuals.plants.CHERI_BERRY,
        "the warm reopen reselects the occupied species group"
      )
      Assert.notNil(
        warmChild.assets and warmChild.assets.visuals and warmChild.assets.visuals.plants.ORAN_BERRY,
        "the warm reopen reselects the newly selected species group"
      )
      Assert.isNil(warmChild.assets.images, "the warm reopen publishes no raw image map")
      local warm = render(scope, state, width, height)
      Assert.isTrue(changedPixels(before, warm) >= 500, "the warm pots replace the field pixels again")
      local idlePixels = nativeNeighborhood(idleFrame, mainPlacement, 27, 90)
      local warmPixels = nativeNeighborhood(warm, mainPlacementOf(warmChild), 27, 90)
      Assert.equal(#idlePixels, #warmPixels, "the pot anchor neighbourhoods compare pixel for pixel")
      local speciesChanged = false
      for index = 1, #idlePixels do
        local beforePixel, afterPixel = idlePixels[index], warmPixels[index]
        if
          beforePixel.r ~= afterPixel.r
          or beforePixel.g ~= afterPixel.g
          or beforePixel.b ~= afterPixel.b
        then
          speciesChanged = true
          break
        end
      end
      Assert.isTrue(
        speciesChanged,
        "the newly selected species paints its growing stage at the first pot anchor"
      )
      render(scope, state, width, height)
      cancelEdge(runtime, state)
      advanceUntil(state, function()
        return not Drive.applicationOpen(runtime)
      end, "closing the warm planter returns to the field")
      Assert.isNil(runtime.errorText, "the presented field stays healthy after the warm visit")
    end, debug.traceback)
    state:dispose()
    if not ok then
      error(err, 0)
    end
  end
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = {
  "field-runtime",
  "map:7",
  "map-data:7",
  "audio-bank:1",
  "audio-bank:700",
  "audio-bank:730",
  "audio-bank:734",
  "message-bank:1",
  "berry-pots:global",
}
return suite
