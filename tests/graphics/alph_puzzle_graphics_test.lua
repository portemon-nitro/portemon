-- Production field presentation with each chamber picture puzzle
-- open: the field leaves, the native two-pane puzzle presents with
-- that board's own art, pointer input lands on the presented board,
-- and confirming the quit returns a healthy field. This layer owns
-- the GPU evidence; blocking and flag rules are proven headlessly.

local Assert = require("tests.support.Assert")
local Drive = require("tests.support.AlphPuzzleDrive")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldCoordinates = require("libs.hgss.src.field.FieldCoordinates")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local RomImporter = require("romdump.src.source.RomImporter")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local GameVersion = require("romdump.src.source.GameVersion")

local T = {}

local CHAMBERS = {
  { mapSymbol = "MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_FIRST_ROOM", scriptId = "vanilla.hgss.scr_seq.0039.script_000" },
  { mapSymbol = "MAP_RUINS_OF_ALPH_SOUTHEAST_ENTRANCE_FIRST_ROOM", scriptId = "vanilla.hgss.scr_seq.0041.script_000" },
  { mapSymbol = "MAP_RUINS_OF_ALPH_SOUTHWEST_ENTRANCE_FIRST_ROOM", scriptId = "vanilla.hgss.scr_seq.0043.script_000" },
  { mapSymbol = "MAP_RUINS_OF_ALPH_NORTHWEST_ENTRANCE_FIRST_ROOM", scriptId = "vanilla.hgss.scr_seq.0045.script_000" },
}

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
  for _ = 1, 900 do
    if predicate() then
      return
    end
    local runtime = state.runtime
    if runtime ~= nil and runtime.errorText ~= nil then
      error(label .. ": the field faulted: " .. tostring(runtime.errorText) .. " — the puzzle never opened", 0)
    end
    if runtime ~= nil and runtime.scriptHosts ~= nil and runtime.scriptHosts.events ~= nil then
      for _, record in ipairs(runtime.scriptHosts.events.records) do
        if record.name == "script.error" then
          local payload = record.payload or {}
          error(
            label .. ": the puzzle script faulted: " .. tostring(payload.message) .. " — the puzzle never opened",
            0
          )
        end
      end
    end
    state:update(1 / 60)
    local rt = state.runtime
    if rt ~= nil and rt.session ~= nil and rt.session.mapEntryStage == "await_presentation" then
      state:draw()
    end
  end
  local runtime = state.runtime
  local foreground = runtime ~= nil and runtime.scripts ~= nil and runtime.scripts.scheduler ~= nil
    and runtime.scripts.scheduler:foregroundScriptId()
  error(
    label
      .. ": the condition never held (foreground="
      .. tostring(foreground)
      .. ", error="
      .. tostring(runtime ~= nil and runtime.errorText)
      .. ") — the puzzle never opened",
    0
  )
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

function T.each_puzzle_presents_its_own_board_and_quits_back_to_the_field(scope)
  local versions = readyVersions()
  Assert.isTrue(#versions > 0, "the puzzle presentation needs a ready user-owned dump")
  for _, versionId in ipairs(versions) do
    local firstBoard = nil
    for _, chamber in ipairs(CHAMBERS) do
      local cacheFs = GeneratedCacheFixture.reader(versionId)
      local state = FieldState.new(
        FinalizedGameFixture.build(versionId, {
          location = { mapSymbol = chamber.mapSymbol, fieldX = 6, fieldZ = 16, facing = "north" },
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
        end, "the chamber presentation settles")
        local map = assert(runtime.runtimeMap, "the chamber map is active")
        local fieldX, fieldZ = FieldCoordinates.localToField(map, 6, 7)
        runtime.player:setScriptPosition({ fieldX = fieldX, fieldZ = fieldZ })
        runtime.player:turn("north")
        advanceUntil(state, function()
          return runtime.player.motion == "idle"
        end, "the fixture turn settles")
        local width, height = love.graphics.getDimensions()
        local before = render(scope, state, width, height)
        runtime:pressAction()
        local started = false
        for _ = 1, 180 do
          state:update(1 / 60)
          local scheduler = runtime.scripts ~= nil and runtime.scripts.scheduler or nil
          if
            Drive.hostActive(runtime)
            or (scheduler ~= nil and scheduler:foregroundScriptId() == chamber.scriptId)
          then
            started = true
            break
          end
        end
        runtime:releaseAction()
        Assert.isTrue(started, "action at the picture starts the source puzzle script " .. chamber.scriptId)
        advanceUntil(state, function()
          return Drive.hostActive(runtime)
        end, "the picture puzzle opens in " .. chamber.mapSymbol)
        local host = assert(Drive.hostOf(runtime), "the puzzle host owns the presented child")
        advanceUntil(state, function()
          local status = host:status()
          return status ~= nil and status.preparing ~= true
        end, "the puzzle preparation commits over the presented field")
        -- The entry fade presents black first; capture the board once
        -- the fade settles to idle at full brightness.
        advanceUntil(state, function()
          return Drive.phaseOf(host) == "idle"
        end, "the presented puzzle settles from its entry fade")
        local board = render(scope, state, width, height)
        local changed = changedPixels(before, board)
        Assert.isTrue(changed >= 500, "the presented puzzle replaces the field pixels, got " .. changed)
        if firstBoard == nil then
          firstBoard = board
        else
          local distinct = changedPixels(firstBoard, board)
          Assert.isTrue(distinct >= 200, "this board's art differs from the first board's, got " .. distinct)
        end
        -- Pointer input through the presented pane: press Quit and
        -- confirm through the shared prompt's keyboard lane. The
        -- entry fade gates the first press, so settle to idle first.
        advanceUntil(state, function()
          local status = host:status()
          return status ~= nil and Drive.phaseOf(host) == "idle"
        end, "the presented puzzle accepts input")
        local quitX, quitY = Drive.hostPoint(host, Drive.QUIT_POINT.x, Drive.QUIT_POINT.y)
        runtime.input:pointerDown("graphics:alph-puzzle:quit", quitX, quitY)
        state:update(1 / 60)
        runtime.input:pointerUp("graphics:alph-puzzle:quit", quitX, quitY)
        state:update(1 / 60)
        advanceUntil(state, function()
          local status = host:status()
          if status == nil then
            return false
          end
          local view = Drive.viewOf(status)
          return view.prompt ~= nil and view.prompt.visible ~= false
        end, "the presented quit prompt shows")
        runtime:press("south")
        state:update(1 / 60)
        runtime:release("south")
        runtime:pressAction()
        state:update(1 / 60)
        runtime:releaseAction()
        advanceUntil(state, function()
          return not Drive.hostActive(runtime)
        end, "confirming the quit closes the presented puzzle")
        advanceUntil(state, function()
          return runtime.session ~= nil and runtime.session.mapEntryStage == nil
        end, "the field resumes after the puzzle")
        render(scope, state, width, height)
        Assert.isNil(runtime.errorText, "the presented field stays healthy after the puzzle")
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
  "map:312",
  "map-data:312",
  "map:314",
  "map-data:314",
  "map:315",
  "map-data:315",
  "map:316",
  "map-data:316",
  "map:318",
  "map-data:318",
  "message-bank:74",
  "message-bank:75",
  "message-bank:76",
  "message-bank:77",
  "alph-puzzle:global",
  "audio-bank:1",
  "audio-bank:700",
  "audio-bank:728",
}
return suite
