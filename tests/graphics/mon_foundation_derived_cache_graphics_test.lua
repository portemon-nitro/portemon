-- Production-cache coverage for the integrated mon flow: follower-variant
-- portrait/icon selectors against the real atlases, and a real
-- party-application frame cycle through the production menu.

local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local SourceTick = require("libs.hgss.src.field.SourceTick")
local Assert = require("tests.support.Assert")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local GameVersion = require("romdump.src.source.GameVersion")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local MonCache = require("libs.assets.src.MonCache")
local RomImporter = require("romdump.src.source.RomImporter")

local T = {}

-- Page image data loads lazily for the selectors the scenarios actually
-- sample: each page decodes once on first access, is shared by page id
-- within the test, and releasePages frees every loaded page exactly once.
-- Sampling two selectors never decodes the pages no selector touches.
local function atlasPages(cache, manifestPath)
  local manifest = assert(cache:loadLua(manifestPath), "manifest must load: " .. manifestPath)
  local pages = {}
  setmetatable(pages, {
    __index = function(self, pageId)
      local page = assert(manifest.pages[pageId], "page must be declared: " .. pageId)
      local imageBytes = assert(cache:read(page.image), "page must be present: " .. tostring(page.image))
      local data = ImageDerivative.imageDataFromBytes(imageBytes, page.image)
      rawset(self, pageId, data)
      return data
    end,
  })
  return manifest, pages
end

local function releasePages(pages)
  for _, data in pairs(pages) do
    data:release()
  end
end

local function visiblePixels(data, rect)
  local count = 0
  for row = rect.y, rect.y + rect.height - 1 do
    for col = rect.x, rect.x + rect.width - 1 do
      local _, _, _, alpha = data:getPixel(col, row)
      if alpha > 0 then
        count = count + 1
      end
    end
  end
  return count
end

local function frameRect(entry)
  local frame = assert(entry.frames and entry.frames[1], "entries carry at least one frame")
  return { x = frame.x, y = frame.y, width = frame.width, height = frame.height }
end

-- Gender, shiny, and form variants of the journey species must address
-- distinct rendered frames: aliasing a variant to the wrong frame would
-- show the wrong mon in the starter and party screens. The representative
-- suite pins that frames exist; this pins that variants differ.
function T.follower_variant_selectors_address_distinct_rendered_pixels(_, _)
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) then
      local cache = GeneratedCacheFixture.reader(versionId)
      local portraits, portraitPages = atlasPages(cache, MonCache.portraitManifestPath())
      local function portraitRect(selector)
        local entry = assert(portraits.entries[selector], versionId .. " portrait resolves: " .. selector)
        return frameRect(entry), assert(portraitPages[entry.pageId], versionId .. " portrait page resolves")
      end
      for _, pair in ipairs({
        { "CHIKORITA/f0/male/plain", "CHIKORITA/f0/female/plain" },
        { "TOTODILE/f0/male/plain", "TOTODILE/f0/male/shiny" },
        { "UNOWN/f0/male/plain", "UNOWN/f5/male/plain" },
      }) do
        local first, firstData = portraitRect(pair[1])
        local second, secondData = portraitRect(pair[2])
        Assert.isTrue(
          first.x ~= second.x or first.y ~= second.y or firstData ~= secondData,
          versionId .. " " .. pair[1] .. " and " .. pair[2] .. " address distinct frames"
        )
        Assert.isTrue(visiblePixels(firstData, first) > 0, versionId .. " " .. pair[1] .. " paints pixels")
        Assert.isTrue(visiblePixels(secondData, second) > 0, versionId .. " " .. pair[2] .. " paints pixels")
      end
      releasePages(portraitPages)
      local icons, iconPages = atlasPages(cache, MonCache.iconManifestPath())
      local function iconRect(selector)
        local entry = assert(icons.entries[selector], versionId .. " icon resolves: " .. selector)
        return frameRect(entry), assert(iconPages[entry.pageId], versionId .. " icon page resolves")
      end
      local unownPlain, unownPlainData = iconRect("UNOWN/f0")
      local unownVariant, unownVariantData = iconRect("UNOWN/f1")
      Assert.isTrue(
        unownPlain.x ~= unownVariant.x or unownPlain.y ~= unownVariant.y or unownPlainData ~= unownVariantData,
        versionId .. " form icons address distinct frames"
      )
      Assert.isTrue(visiblePixels(unownPlainData, unownPlain) > 0, versionId .. " UNOWN/f0 paints pixels")
      Assert.isTrue(visiblePixels(unownVariantData, unownVariant) > 0, versionId .. " UNOWN/f1 paints pixels")
      releasePages(iconPages)
    end
  end
end

-- A real presentation boot opens the party application through the
-- production menu, draws one settled modal frame, and closes it: the modal
-- surface replaces field-attached UI (production never draws both), and
-- closing leaves no stale modal behind. Pixels prove the frame; host status
-- proves the layering contract underneath it.
function T.party_application_frame_cycle_leaves_no_stale_modal(scope)
  local FieldState = require("game.hgss.src.field.FieldState")
  local FieldApplicationHost = require("libs.hgss.src.field.FieldApplicationHost")
  local FieldFontLoader = require("libs.hgss.src.ui.FieldFontLoader")
  local HgssMonService = require("libs.hgss.src.mons.HgssMonService")
  local MonBucket = require("tests.support.MonBucket")
  local MonsSave = require("libs.mons.src.MonsSave")

  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) then
      local cacheFs = GeneratedCacheFixture.reader(versionId)
      local catalog = MonBucket.openCatalogs(versionId)
      local fontDef = FieldFontLoader.load(cacheFs)
      local service = HgssMonService.new({
        catalog = catalog,
        bucket = MonsSave.empty(7),
        profile = { name = "GOLD", gender = 0, trainerId = 1 },
        game = versionId,
        language = MonCache.loadCatalog(cacheFs).version.language,
        charmap = assert(fontDef.charmap, "production font carries the charmap"),
        -- Write-only interim met metadata (no summary/legality/script
        -- consumer reads it): the town map below carries id 60 in the
        -- generated world.
        mapSection = function()
          return 60
        end,
        date = { year = 2000, month = 1, day = 1 },
      })
      Assert.isTrue(
        service:giveMon({ species = "CHIKORITA", level = 5, location = 60 }),
        "the frame-cycle gift enters through the production service"
      )
      local game = FinalizedGameFixture.build(versionId, { mons = service:capture() })
      -- Presented composition demands the semantic icon host: the
      -- warmed cache already carries the compiled pages, so readiness
      -- is immediate and the real queue decodes the real page bytes.
      -- Other host calls report ready: the generated cache is present,
      -- so no readiness gate may block this frame-cycle test.
      local readyHost = {
        requestMilestone = function(_, _)
          return true
        end,
        requestField = function(_, _)
          return true
        end,
        ensureField = function(_)
          return true
        end,
        requestLogicalField = function(_, _)
          return true
        end,
        ensureLogicalField = function(_)
          return true
        end,
        requestCell = function(_, _)
          return true
        end,
        ensureCell = function(_)
          return true
        end,
        requestMonPortraitPage = function(_, _)
          return true
        end,
        requestIconPage = function(pageId, _)
          assert(type(pageId) == "number", "icon demand carries its page")
          return true
        end,
        milestoneStatus = function(_)
          return { state = "ready" }
        end,
        status = function()
          return { bootstrap = "ready" }
        end,
      }
      local cacheFs = GeneratedCacheFixture.reader(versionId)
      -- The presented runtime borrows the selected epoch's CPU owners for the
      -- boot; the scope releases them after the state disposes.
      local assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
      local state = assert(FieldState.new(game, {
        derivedAssets = readyHost,
        cacheFs = cacheFs,
        assetRuntime = assetRuntime,
      }))
      local ok, err = xpcall(function()
        local runtime = assert(state.runtime)
        local function step()
          state:update(SourceTick.DT)
        end
        local function waitFor(label, predicate, bound, yieldWorker)
          if yieldWorker then
            local deadline = love.timer.getTime() + 10
            while not predicate() do
              step()
              love.timer.sleep(0.001)
              if love.timer.getTime() >= deadline then
                error("timed out waiting for " .. label, 0)
              end
            end
            return
          end
          for _ = 1, bound do
            if predicate() then
              return
            end
            step()
            -- Icon pages decode on worker threads in wall time: a tight
            -- step loop can burn the whole bound before the workers
            -- finish, so the icon wait yields briefly per iteration like
            -- the battle warmup coverage does. Logical waits need no
            -- wall time and stay tight.
            if yieldWorker and love.timer ~= nil and love.timer.sleep ~= nil then
              love.timer.sleep(0.005)
            end
          end
          error("timed out waiting for " .. label, 0)
        end
        waitFor("field entry", function()
          -- Map entry completes only once presentation acknowledges it,
          -- which happens inside draw: pump both until the stage clears.
          state:draw()
          return runtime.session.mapEntryStage == nil
        end, 240)
        local function hostStatus()
          return runtime.applicationHost:status()
        end
        -- Source policy gates the party route on starter progression; the
        -- owned mon alone is not enough.
        do
          local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
          runtime.scripts.worldState:setFlag(FieldScriptSymbols.flagsByName.FLAG_GOT_STARTER)
        end
        runtime:pressMenu()
        step()
        runtime:releaseMenu()
        waitFor("start menu", function()
          return hostStatus().phase == FieldApplicationHost.PHASES.menu
        end, 120)
        local function menuStatus()
          local status = hostStatus()
          Assert.equal(status.phase, FieldApplicationHost.PHASES.menu, "the menu owns the tick")
          return assert(status.menu, "the menu phase exposes its controller")
        end
        local function cursorActionId(status)
          local position = assert(status.selectedPosition, "menu status must expose the selected position")
          for _, action in ipairs(assert(status.actions, "menu status lists actions")) do
            if action.position == position then
              return action.id
            end
          end
          error("menu cursor resolves to no visible action", 0)
        end
        for _ = 1, #menuStatus().actions + 1 do
          if cursorActionId(menuStatus()) == "vanilla.pokemon" then
            break
          end
          state:keypressed("s")
          step()
          state:keyreleased("s")
        end
        Assert.equal(cursorActionId(menuStatus()), "vanilla.pokemon", "an owned party offers its route")
        runtime.input:pressAction("key:return")
        step()
        runtime.input:releaseAction("key:return")
        waitFor("party application", function()
          return hostStatus().phase == FieldApplicationHost.PHASES.application
        end, 180)
        local shown = hostStatus()
        Assert.equal(shown.applicationId, "pokemon", "confirming the route launches the party screen")
        Assert.notNil(shown.menu, "the retained menu stays published under the party application")
        Assert.notNil(shown.menu.presentation, "the retained menu stays drawable while the party owns input")
        -- Icon pages prepare on demand after launch: capture only once
        -- the party reports its own pages ready.
        waitFor("party icons and reveal", function()
          local application = hostStatus().application
          local child = application ~= nil and application.child or nil
          return child ~= nil and child.preparationState == "ready" and child.phase == "interactive"
        end, 300, true)
        -- The handover and its settling tick carry no cover; draw only
        -- once the screen forwards so the sample reads party chrome.
        step()
        step()
        local width, height = love.graphics.getDimensions()
        local canvas = scope:own(love.graphics.newCanvas(width, height))
        love.graphics.setCanvas(canvas)
        love.graphics.clear(0, 0, 0, 0)
        state:draw()
        love.graphics.setCanvas()
        local image = scope:own(canvas:newImageData())
        local settle = hostStatus()
        -- Launch layers the child over the retained menu with no host
        -- transition overlay: both surfaces publish on the launch tick, so
        -- the modal surface draws over the field frame with the menu
        -- beneath it and no stale world/UI of its own.
        local untypedSettle = settle --[[@as table<string, unknown>]]
        Assert.isNil(untypedSettle.fadeAlpha, "the application frame holds no transition field")
        Assert.notNil(settle.menu, "the retained menu layers under the party application")
        local settleFlow = assert(settle.application, "the party application exposes its flow status")
        local plan = assert(settleFlow.child.presentation, "the party application presents its plan")
        local pane = assert(plan.panes[1], "the party plan carries its content pane")
        local placement = assert(pane.placement, "the party pane carries its placement")
        local hostX, hostY = LayoutGeometry.logicalToHost(placement, 10, 50)
        assert(hostX ~= nil and hostY ~= nil, "the lead blank chrome stays visible")
        local r, g, b, a = image:getPixel(math.floor(hostX), math.floor(hostY))
        Assert.near(a, 1, 0.01, "the modal chrome paints opaquely over the field frame")
        Assert.isTrue(r > 0.01 or g > 0.01 or b > 0.01, "the modal chrome paints compiled art over the cleared frame")
        runtime:pressCancel()
        step()
        runtime:releaseCancel()
        waitFor("party close", function()
          local phase = hostStatus().phase
          return phase == FieldApplicationHost.PHASES.menu or phase == FieldApplicationHost.PHASES.closed
        end, 120)
        if hostStatus().phase == FieldApplicationHost.PHASES.menu then
          runtime:pressMenu()
          step()
          runtime:releaseMenu()
          waitFor("menu close", function()
            return hostStatus().phase == FieldApplicationHost.PHASES.closed
          end, 120)
        end
        local closed = hostStatus()
        Assert.equal(closed.phase, FieldApplicationHost.PHASES.closed, "closing returns to the field")
        Assert.isNil(closed.menu, "no menu survives the close")
        Assert.isNil(closed.application, "no application survives the close")
        love.graphics.setCanvas(canvas)
        love.graphics.clear(0, 0, 0, 0)
        state:draw()
        love.graphics.setCanvas()
      end, debug.traceback)
      state:dispose()
      if not ok then
        error(err, 0)
      end
    end
  end
end

local suite = GraphicsSmoke.suite(T)
suite.metadata.capabilities = { "graphics", "rom_dump" }
suite.metadata.derivedAssets = {
  "field-runtime",
  "field-font:global",
  "field-ui:global",
  "mon-catalog:global",
  "mon-layout:global",
  "party:global",
  "mon-icon-page:0",
  "mon-icon-page:4",
  "audio-bank:700",
  "audio-bank:702",
  "audio-bank:709",
  "mon-summary:global",
  "map-data:31",
  "map-data:33",
  "map-data:47",
  "map-data:48",
  "map-data:60",
  "map:60",
}
return suite
