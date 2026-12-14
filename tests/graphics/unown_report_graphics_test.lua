-- Production field presentation with the Unown Report open through
-- its registered slot: the field leaves, the presented book shows
-- the cover, a mapped touch on the next arrow turns to the form
-- spread, and closing returns a healthy field. This layer owns the
-- GPU evidence; blocking, snapshot, and return rules are proven
-- headlessly by the acceptance suites.

local Assert = require("tests.support.Assert")
local Drive = require("tests.support.UnownReportDrive")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local GameVersion = require("romdump.src.source.GameVersion")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local RomImporter = require("romdump.src.source.RomImporter")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")

local T = {}

local MAP = "MAP_RUINS_OF_ALPH_UNDERGROUND_HALL"
local REPORT = "UNOWN_REPORT"

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  return versions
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

local function advanceUntil(state, predicate, label)
  for _ = 1, 1200 do
    if predicate() then
      return
    end
    local runtime = state.runtime
    if runtime ~= nil and runtime.errorText ~= nil then
      error(label .. ": the field faulted: " .. tostring(runtime.errorText), 0)
    end
    if runtime ~= nil and runtime.scriptHosts ~= nil and runtime.scriptHosts.events ~= nil then
      for _, record in ipairs(runtime.scriptHosts.events.records) do
        if record.name == "script.error" then
          local payload = record.payload or {}
          error(label .. ": the Report route faulted: " .. tostring(payload.message), 0)
        end
      end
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

function T.the_registered_report_presents_turns_and_returns(scope)
  local versions = readyVersions()
  Assert.isTrue(#versions > 0, "the Report presentation needs a ready user-owned dump")
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local state = FieldState.new(
      FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = MAP, fieldX = 10, fieldZ = 10, facing = "south" },
      }),
      {
        derivedAssets = FieldStatePresentationFixture.iconHost().derivedAssets,
        cacheFs = cacheFs,
        assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope),
        recordingScriptHosts = true,
      }
    )
    local ok, err = xpcall(function()
      local runtime = assert(state.runtime, "the presented field owns a runtime")
      advanceUntil(state, function()
        return runtime.session.mapEntryStage == nil and runtime.transition.phase == "idle"
      end, "the hall presentation settles")
      local bag = assert(runtime.bagService, "the presented field owns its Bag")
      Assert.isTrue(bag:add(REPORT, 1), "setup stocks the Report through the live Bag owner")
      Assert.notNil(bag:tryRegister(REPORT), "the Report occupies a registered slot")
      Drive.seedCaughtUnown(runtime, 3)
      local width, height = love.graphics.getDimensions()
      local before = render(scope, state, width, height)

      state:keypressed("y")
      advanceUntil(state, function()
        return Drive.hostActive(runtime)
      end, "the registered Report host opens over the presented field")
      local host = assert(Drive.hostOf(runtime), "the presented Report host is installed")
      advanceUntil(state, function()
        local status = host:status()
        return status ~= nil and status.preparing ~= true
      end, "the presented Report preparation commits")
      local cover = render(scope, state, width, height)
      Assert.isTrue(
        changedPixels(before, cover) >= 500,
        "the presented Report replaces the field pixels"
      )

      advanceUntil(state, function()
        local status = host:status()
        if status == nil then
          return false
        end
        local phase = Drive.phaseOf(host)
        return phase == "input" or phase == "idle" or phase == "ready"
      end, "the presented Report accepts input")
      local nextX, nextY = Drive.hostPoint(host, Drive.NEXT_POINT.x, Drive.NEXT_POINT.y)
      runtime.input:pointerDown("graphics:unown-report:next", nextX, nextY)
      state:update(1 / 60)
      runtime.input:pointerUp("graphics:unown-report:next", nextX, nextY)
      state:update(1 / 60)
      advanceUntil(state, function()
        local status = host:status()
        if status == nil then
          return false
        end
        local view = Drive.viewOf(status)
        local page = view.page or view.pageIndex or view.currentPage
        local phase = tostring(view.phase or view.stage or "")
        return page ~= nil and page >= 1 and (phase == "input" or phase == "idle" or phase == "ready")
      end, "the presented Report turns to its form spread")
      local forms = render(scope, state, width, height)
      Assert.isTrue(
        changedPixels(cover, forms) >= 200,
        "the turned spread replaces the cover pixels"
      )

      runtime:pressCancel()
      state:update(1 / 60)
      runtime:releaseCancel()
      advanceUntil(state, function()
        return not Drive.hostActive(runtime)
      end, "closing the presented Report returns to the field")
      advanceUntil(state, function()
        return runtime.session ~= nil and runtime.session.mapEntryStage == nil
      end, "the field resumes after the Report")
      render(scope, state, width, height)
      Assert.isNil(runtime.errorText, "the presented field stays healthy after the Report")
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
  "map:315",
  "map-data:315",
  "audio-bank:1",
  "audio-bank:700",
  "audio-bank:734",
  "message-bank:1",
  "unown-report:global",
}
return suite
