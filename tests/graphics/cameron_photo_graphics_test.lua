-- The photographer capture through a presented field boot: the real
-- town interaction stages the private scene behind the script cover,
-- then the presented resources paint the capture scene with the
-- source viewfinder on the main surface and the idle choice
-- background on the lower surface while the exposure choreography
-- runs. The headless acceptance journey proves the script, album,
-- and save rules; this layer owns the GPU pixels.

local Assert = require("tests.support.Assert")
local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
local FieldState = require("game.hgss.src.field.FieldState")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local ImageDerivative = require("libs.hgss.src.presentation.ImageDerivative")
local LocalClock = require("game.src.LocalClock")
local PcCache = require("libs.assets.src.PcCache")
local PlayerProgression = require("libs.hgss.src.save.PlayerProgression")
local RomImporter = require("romdump.src.source.RomImporter")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local ApplicationLayout = require("libs.ui.src.ApplicationLayout")
local LayoutGeometry = require("libs.ui.src.LayoutGeometry")
local GameVersion = require("romdump.src.source.GameVersion")

local T = {}

local FLAG_HIDE_CAMERON = FieldScriptSymbols.flagsByName.FLAG_HIDE_CAMERON

-- 2024-02-27 is a Tuesday, the weekday the town photographer appears.
local function tuesdayClock()
  return LocalClock.new(function()
    return { year = 2024, month = 2, day = 27, hour = 12, minute = 10, second = 0 }
  end)
end

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  return versions
end

local function step(state)
  state:update(1 / 60)
  local runtime = state.runtime
  if runtime ~= nil and runtime.session ~= nil and runtime.session.mapEntryStage == "await_presentation" then
    state:draw()
  end
end

local function renderFrame(scope, state)
  local graphics = love.graphics
  local width, height = graphics.getDimensions()
  local canvas = scope:own(graphics.newCanvas(width, height))
  graphics.setCanvas(canvas)
  graphics.clear(0, 0, 0, 1)
  state:draw()
  graphics.setCanvas()
  return scope:own(canvas:newImageData())
end

local function advanceUntil(state, label, predicate, bound)
  for _ = 1, bound or 600 do
    if predicate() then
      return
    end
    local runtime = state.runtime
    if runtime ~= nil and runtime.errorText ~= nil then
      error(label .. ": the field faulted: " .. tostring(runtime.errorText), 0)
    end
    step(state)
  end
  Assert.isTrue(predicate(), label)
end

local function scriptFault(runtime)
  local events = runtime.scriptHosts and runtime.scriptHosts.events
  if events == nil then
    return nil
  end
  for _, record in ipairs(events.records) do
    if record.name == "script.error" then
      local payload = record.payload or {}
      return tostring(payload.message) .. " code=" .. tostring(payload.code)
    end
  end
  return nil
end

local function photographerActor(runtime)
  local mapId = assert(runtime.runtimeMap, "the town map is active").mapId
  for _, actor in ipairs(runtime.actors:actorsOf(mapId)) do
    if actor.sourceEvent ~= nil and actor.sourceEvent.eventFlag == FLAG_HIDE_CAMERON then
      return actor
    end
  end
  return nil
end

-- Pixels in the placement frame that differ between two frames.
local function changedInFrame(before, after, placement)
  local frame = assert(placement.frame, "the capture placement carries its frame")
  local changed, total = 0, 0
  for y = frame.y, frame.y + frame.height - 1, 2 do
    for x = frame.x, frame.x + frame.width - 1, 2 do
      total = total + 1
      local r1, g1, b1 = before:getPixel(x, y)
      local r2, g2, b2 = after:getPixel(x, y)
      if math.abs(r1 - r2) > 0.03 or math.abs(g1 - g2) > 0.03 or math.abs(b1 - b2) > 0.03 then
        changed = changed + 1
      end
    end
  end
  return changed, total
end

-- Samples in the placement frame that are not near-black: the live
-- capture scene itself, as opposed to its black clear or the
-- viewfinder chrome drawn over it.
local function litInFrame(frame, placement)
  local rect = assert(placement.frame, "the capture placement carries its frame")
  local lit, total = 0, 0
  for y = rect.y, rect.y + rect.height - 1, 2 do
    for x = rect.x, rect.x + rect.width - 1, 2 do
      total = total + 1
      local r, g, b = frame:getPixel(x, y)
      if math.max(r, g, b) > 0.08 then
        lit = lit + 1
      end
    end
  end
  return lit, total
end

-- Fraction of the authored image's fully opaque logical pixels whose
-- rendered frame pixel (sampled at the logical pixel's center through
-- the placement) carries the authored color.
local function opaqueMatchFraction(frame, imageData, placement)
  local origin = placement.origin or placement.frame
  local scale = assert(placement.scale, "the capture placement carries its scale")
  local sampled, matched = 0, 0
  for ly = 0, imageData:getHeight() - 1 do
    for lx = 0, imageData:getWidth() - 1 do
      local r, g, b, a = imageData:getPixel(lx, ly)
      if a > 0.99 then
        sampled = sampled + 1
        local fx = math.floor(origin.x + (lx + 0.5) * scale)
        local fy = math.floor(origin.y + (ly + 0.5) * scale)
        if fx >= 0 and fy >= 0 and fx < frame:getWidth() and fy < frame:getHeight() then
          local fr, fg, fb = frame:getPixel(fx, fy)
          if math.abs(fr - r) < 0.04 and math.abs(fg - g) < 0.04 and math.abs(fb - b) < 0.04 then
            matched = matched + 1
          end
        end
      end
    end
  end
  return matched, sampled
end

-- The topology-resolved capture panes: a genuine dual-display pair
-- resolves both panes (nativeDual); a single display (no secondary
-- surface) resolves only the top capture pane, fit to the one surface.
-- The lower idle-choice pane exists only on a real second surface.
local CAPTURE_UPPER = { id = "upper", width = 256, height = 192 }
local CAPTURE_LOWER = { id = "lower", width = 256, height = 192 }


local function capturePanePlacements(runtime)
  local measurement = assert(runtime.presentationDisplay, "the capture panes require the measured display")
  local configuration = ApplicationLayout.classify(measurement)
  local selection = ApplicationLayout.selectSurfaces(measurement)
  local context = {
    measurement = measurement,
    configuration = configuration,
    primary = selection.primary,
    secondary = selection.secondary,
  }
  if selection.secondary == nil then
    local geometry = ApplicationLayout.centered(context, CAPTURE_UPPER)
    if geometry ~= nil and geometry.placements[CAPTURE_UPPER.id] ~= nil then
      return geometry.placements[CAPTURE_UPPER.id], nil
    end
    local usable = assert(context.primary and context.primary.usableBounds, "the single capture pane requires drawable space")
    local envelope = LayoutGeometry.centeredFit(usable, 256, 192, {
      pixelRatio = context.measurement.pixelRatio,
    })
    return assert(
      LayoutGeometry.subPlacement(envelope, { x = 0, y = 0, width = 256, height = 192 }),
      "the capture upper pane fits its envelope"
    ), nil
  end
  local geometry = ApplicationLayout.nativeDual(context, CAPTURE_UPPER, CAPTURE_LOWER, {
    lower = { maxOverdraw = { left = 0, right = 0, top = 0, bottom = 0 } },
  })
  return assert(geometry.placements[CAPTURE_UPPER.id], "the capture scene needs its upper pane"),
    assert(geometry.placements[CAPTURE_LOWER.id], "the idle background needs its lower pane")
end


local function captureImageData(cacheFs, visual)
  local bytes = assert(cacheFs:read(visual.image), "the compiled capture art is present")
  return ImageDerivative.imageDataFromBytes(bytes, visual.image)
end

function T.the_capture_paints_viewfinder_and_idle_lower_screen(scope)
  local versions = readyVersions()
  Assert.isTrue(#versions > 0, "the capture presentation needs a ready user-owned dump")
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local game = FinalizedGameFixture.build(versionId, {
      location = { mapSymbol = "MAP_NEW_BARK", fieldX = 8, fieldZ = 10, facing = "south" },
    })
    PlayerProgression.new(game.playerData.profile):awardBadge("plain")
    local state = FieldState.new(game, {
      derivedAssets = FieldStatePresentationFixture.iconHost().derivedAssets,
      cacheFs = cacheFs,
      assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope),
      recordingScriptHosts = true,
      localClock = tuesdayClock(),
    })
    scope:own({
      release = function()
        state:dispose()
      end,
    })
    local ok, err = xpcall(function()
      local runtime = assert(state.runtime, "the presented field owns a runtime")
      advanceUntil(state, "the town presentation settles", function()
        return runtime.session.mapEntryStage == nil and runtime.transition.phase == "idle"
      end, 1200)
      local mons = assert(runtime.monService, "the field runtime owns the live party service")
      Assert.isTrue(mons:giveMon({ species = "CHIKORITA", level = 5 }), "the party gains its living lead")

      local actor = assert(photographerActor(runtime), "the appointed photographer is visible on Tuesday")
      local committed = actor:getFieldPosition()
      local sides = {
        { dx = 0, dz = 1, face = "north" },
        { dx = 0, dz = -1, face = "south" },
        { dx = 1, dz = 0, face = "west" },
        { dx = -1, dz = 0, face = "east" },
      }
      local placed = false
      for _, side in ipairs(sides) do
        local targetX, targetZ = committed.fieldX + side.dx, committed.fieldZ + side.dz
        local blocked = false
        for _, other in ipairs(runtime.actors:actorsOf(runtime.runtimeMap.mapId)) do
          local pos = other:getFieldPosition()
          if pos.fieldX == targetX and pos.fieldZ == targetZ then
            blocked = true
          end
        end
        if not blocked then
          runtime.player:setScriptPosition({ fieldX = targetX, fieldZ = targetZ })
          runtime.player:turn(side.face)
          placed = true
          break
        end
      end
      Assert.isTrue(placed, "the player can stand beside the photographer")

      local before = renderFrame(scope, state)
      runtime:pressAction()
      step(state)
      runtime:releaseAction()

      local host = assert(runtime.photoCaptureHost, "the presented field owns the capture host")
      local captureFrame = nil
      local exposed = false
      for _ = 1, 30000 do
        local fault = scriptFault(runtime)
        Assert.isNil(fault, "the photographer interaction must not fault: " .. tostring(fault))
        Assert.isNil(runtime.errorText, "the presented field stays healthy during the capture")
        if host:isActive() then
          local status = assert(host:status(), "the active capture publishes its status")
          if status.captured then
            exposed = true
          end
          if captureFrame == nil and status.view ~= nil and status.coverAlpha == 0 then
            captureFrame = renderFrame(scope, state)
          end
          if captureFrame ~= nil and not host:isActive() then
            break
          end
        elseif captureFrame ~= nil then
          break
        end
        local choiceStatus = runtime.contextChoiceProvider and runtime.contextChoiceProvider:status() or nil
        local dialogueHost = runtime.scripts and runtime.scripts.dialogueHost
        local yesNo = dialogueHost ~= nil and dialogueHost:yesNoPresentation() ~= nil
        -- The dialogue controller publishes modality through status(),
        -- not a `modal` field; reading the field never advances plain
        -- messages and the script stalls before the capture opens.
        local dialogueModal = runtime.dialogue ~= nil and runtime.dialogue:status().modal or false
        if choiceStatus ~= nil or yesNo or dialogueModal then
          runtime:pressAction()
          step(state)
          step(state)
          runtime:releaseAction()
        else
          step(state)
        end
      end
      Assert.notNil(captureFrame, "the capture presents its scene uncovered between reveal and cover")
      Assert.isTrue(exposed, "the presented capture reaches its exposure")
      local frame = assert(captureFrame, "the uncovered capture frame was rendered")

      local mainPlacement, lowerPlacement = capturePanePlacements(runtime)
      local mainFrame = assert(mainPlacement.frame, "the main capture pane carries its frame")
      Assert.isNil(lowerPlacement, "a single display capture resolves only the top pane")
      local mainChanged, mainTotal = changedInFrame(before, frame, mainPlacement)
      Assert.isTrue(
        mainChanged >= mainTotal * 0.25,
        "the capture scene replaces the field on the main surface, got "
          .. mainChanged
          .. "/"
          .. mainTotal
          .. " changed samples"
      )
      local lit, litTotal = litInFrame(frame, mainPlacement)
      Assert.isTrue(
        lit >= litTotal * 0.25,
        "the capture scene paints lit pixels on the main surface, got "
          .. lit
          .. "/"
          .. litTotal
          .. " lit samples"
      )
      -- The rect the old stacked pair would have given the lower pane:
      -- on a single display the idle background must NOT paint there.
      local stackedLower = assert(
        ApplicationLayout.stacked({
          measurement = assert(runtime.presentationDisplay),
          configuration = ApplicationLayout.classify(assert(runtime.presentationDisplay)),
          primary = assert(ApplicationLayout.selectSurfaces(assert(runtime.presentationDisplay)).primary),
        }, CAPTURE_UPPER, CAPTURE_LOWER).placements[CAPTURE_LOWER.id],
        "the stacked lower rect resolves for the negative sampling"
      )

      local manifest = PcCache.loadManifest(cacheFs)
      local capture = assert(manifest.photoAlbum.capture, "the compiled PC manifest carries the capture chrome")
      local viewfinderData = captureImageData(cacheFs, capture.viewfinder)
      local viewMatched, viewSampled = opaqueMatchFraction(frame, viewfinderData, mainPlacement)
      -- The authored viewfinder brackets carry 380 fully opaque logical
      -- pixels; the match fraction below is the behavioral assertion.
      Assert.isTrue(viewSampled >= 300, "the viewfinder authors opaque chrome, got " .. viewSampled .. " pixels")
      Assert.isTrue(
        viewMatched >= viewSampled * 0.9,
        "the viewfinder overlay paints over the scene, matched "
          .. viewMatched
          .. "/"
          .. viewSampled
          .. " opaque pixels"
      )
      local idleData = captureImageData(cacheFs, capture.idleChoiceBackground)
      local idleMatched, idleSampled = opaqueMatchFraction(frame, idleData, stackedLower)
      Assert.isTrue(idleSampled >= 500, "the idle background authors opaque pixels, got " .. idleSampled)
      Assert.isTrue(
        idleMatched < idleSampled * 0.5,
        "the idle choice background stays off a single display, matched "
          .. idleMatched
          .. "/"
          .. idleSampled
          .. " opaque pixels"
      )
      viewfinderData:release()
      idleData:release()

      advanceUntil(state, "the field returns after the capture", function()
        return not host:isActive()
      end, 12000)
      local album = assert(runtime.photoAlbum, "the presented field owns the photo album")
      Assert.equal(album:usedCount(), 1, "the presented capture saves exactly one photograph")
      Assert.isNil(runtime.errorText, "the presented field stays healthy after the capture")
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
  "audio-bank:700",
  "audio-bank:702",
  "audio-bank:709",
  "message-bank:30",
  "pc:global",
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
}
return suite
