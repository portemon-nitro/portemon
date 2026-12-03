-- Production naming pixels through FieldState composition: the naming
-- session opens through the scripted GiveMon acceptance fixture instead of
-- the retail Elm story, so this smoke proves the production draw and
-- resource contract without replaying the starter journey. Story flow
-- stays with starter_choice_acceptance_test; nickname commit semantics
-- stay with mon_naming_acceptance_test.

local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local SelectedAssetRuntimeFixture = require("tests.support.SelectedAssetRuntimeFixture")
local SourceTick = require("libs.hgss.src.field.SourceTick")
local Assert = require("tests.support.Assert")
local FinalizedGameFixture = require("tests.support.FinalizedGameFixture")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldState = require("game.hgss.src.field.FieldState")
local FakeAudioOutput = require("tests.acceptance.support.FakeAudioOutput")
local FieldStatePresentationFixture = require("tests.support.FieldStatePresentationFixture")
local GameVersion = require("romdump.src.source.GameVersion")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local RomImporter = require("romdump.src.source.RomImporter")
local AcceptanceScriptFs = require("tests.acceptance.support.AcceptanceScriptFs")
local AcceptanceScripts = require("tests.acceptance.support.AcceptanceScripts")
local RepoFs = require("libs.storage.src.RepoFs")

local T = {}

local FIXED_DT = SourceTick.DT
local NAMING_SCRIPT = "acceptance.mon_naming"

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  Assert.isTrue(#versions > 0, "a ready ROM-derived cache is required")
  return versions
end

local function newGame(versionId)
  return FinalizedGameFixture.build(versionId, {
    location = { mapSymbol = "MAP_NEW_BARK", fieldX = 4, fieldZ = 10, facing = "south" },
  })
end

local function step(state)
  state:update(FIXED_DT)
  if state.runtime.session.mapEntryStage == "await_presentation" then
    state:draw()
  end
end

local function advanceUntil(state, label, predicate, bound)
  for _ = 1, bound do
    if predicate() then
      return
    end
    step(state)
  end
  local runtime = state.runtime
  error(
    "timed out waiting for "
      .. label
      .. " (mapEntryStage="
      .. tostring(runtime and runtime.session.mapEntryStage)
      .. ", map="
      .. tostring(runtime and runtime.runtimeMap and runtime.runtimeMap.mapSymbol)
      .. ", error="
      .. tostring(runtime and runtime.errorText)
      .. ")",
    0
  )
end
-- The acceptance fixture scripts install through the production script
-- registry: patch the runtime constructor for the boot, then restore it so
-- the production composition under test stays unsubstituted.
local function fieldStateWithAcceptanceScripts(scope, versionId, cacheFs, assetRuntime, audioOutput)
  local originalNew = FieldRuntime.new
  FieldRuntime.new = function(game, options)
    local runtimeOptions = {}
    for key, value in pairs(options or {}) do
      runtimeOptions[key] = value
    end
    runtimeOptions.overrideFs =
      AcceptanceScriptFs.new(RepoFs.new(love.filesystem.getSourceBaseDirectory()), AcceptanceScripts)
    return originalNew(game, runtimeOptions)
  end
  local ok, stateOrError = xpcall(function()
    return FieldState.new(newGame(versionId), {
      audioOutput = { audio = audioOutput.audio, sound = audioOutput.sound },
      derivedAssets = FieldStatePresentationFixture.iconHost().derivedAssets,
      cacheFs = cacheFs,
      assetRuntime = assetRuntime,
    })
  end, debug.traceback)
  FieldRuntime.new = originalNew
  if not ok then
    error(stateOrError, 0)
  end
  return stateOrError
end

local function startNamingScript(state)
  local runtime = assert(state.runtime)
  local scripts = assert(runtime.scripts, "field scripts unavailable")
  local composed = assert(scripts.composition:effective(NAMING_SCRIPT), "the naming fixture is composed")
  local instanceId = scripts.scheduler:startInteraction(
    { kind = "acceptance", scriptId = NAMING_SCRIPT },
    composed,
    assert(runtime.session).tick,
    true
  )
  Assert.notNil(instanceId, "the naming fixture starts through the production scheduler")
end

local function renderPixels(scope, state, canvas)
  local graphics = love.graphics
  graphics.setCanvas(canvas)
  graphics.clear(0, 0, 0, 0)
  state:draw()
  graphics.setCanvas()
  return scope:own(canvas:newImageData())
end

local function regionChanged(first, second, placement, logical)
  local scale = assert(placement.scale)
  local origin = assert(placement.origin)
  local left = math.floor(origin.x + logical.x * scale)
  local top = math.floor(origin.y + logical.y * scale)
  local right = math.ceil(origin.x + (logical.x + logical.width) * scale)
  local bottom = math.ceil(origin.y + (logical.y + logical.height) * scale)
  for y = top, bottom - 1 do
    for x = left, right - 1 do
      local firstRed, firstGreen, firstBlue, firstAlpha = first:getPixel(x, y)
      local secondRed, secondGreen, secondBlue, secondAlpha = second:getPixel(x, y)
      if firstRed ~= secondRed or firstGreen ~= secondGreen or firstBlue ~= secondBlue or firstAlpha ~= secondAlpha then
        return true
      end
    end
  end
  return false
end
local function verifyVersion(scope, versionId)
  local audioOutput = FakeAudioOutput.new()
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  -- The presented runtime borrows the selected epoch's CPU owners for the boot;
  -- the scope releases them after the state disposes.
  local assetRuntime = SelectedAssetRuntimeFixture.new(cacheFs, scope)
  local state = fieldStateWithAcceptanceScripts(scope, versionId, cacheFs, assetRuntime, audioOutput)
  scope:own({
    release = function()
      state:dispose()
    end,
  })
  local runtime = assert(state.runtime)
  advanceUntil(state, "field entry", function()
    return runtime.session.mapEntryStage == nil
  end, 240)
  startNamingScript(state)
  advanceUntil(state, "the naming task opens", function()
    return runtime.monNaming:isActive()
  end, 240)

  local status = assert(state.runtime.monNaming:status(), "the fixture script owns an active naming session")
  Assert.equal(status.snapshot.subject.kind, "pokemon", "the task publishes the selected mon as naming subject")
  Assert.notNil(status.snapshot.subject.iconKey, "the naming subject resolves through the real mon icon contract")
  Assert.equal(status.snapshot.presentation.subjectTick, 0, "opening the naming task preserves presentation tick 0")
  advanceUntil(state, "naming subject icon preparation", function()
    return state._namingPresentationReady
  end, 120)
  local preparedStatus = assert(runtime.monNaming:status(), "the naming task remains active after preparation")
  Assert.equal(
    preparedStatus.snapshot.presentation.subjectTick,
    0,
    "presentation stays at tick 0 until its first frame can be drawn"
  )

  local imageAcquisitions, quadAcquisitions, cacheReads = 0, 0, 0
  local namingDrawImages, namingDrawQuads, namingDrawReads = 0, 0, 0
  local graphics = love.graphics
  local originalNewImage, originalNewQuad = graphics.newImage, graphics.newQuad
  local cacheFs = assert(state.presentationResources.cacheFs, "field presentation owns the cache filesystem")
  local originalRead = cacheFs.read
  local namingRenderer = state.presentationResources:monNamingRenderer()
  local originalNamingDraw = namingRenderer.draw
  local namingManifest = namingRenderer.naming
  local markerRecords = assert(namingManifest.pokemonGenderMarkers)
  local markerImages = {}
  for _, gender in ipairs({ "male", "female" }) do
    local marker = assert(markerRecords[gender])
    local frame = assert(marker.frames[1])
    markerImages[assert(namingRenderer.images["atlas:" .. frame.asset])] = gender
  end
  local observedSubjectParts = {}
  ---@type { x: number, y: number, gender: string }?
  local observedMarker = nil
  local failures = {}
  local originalDrawSubject = assert(namingRenderer.drawSubject)
  namingRenderer.drawSubject = function(hostGraphics, subject, placement)
    observedSubjectParts[#observedSubjectParts + 1] = {
      x = placement.x,
      y = placement.y,
      frameIndex = placement.frameIndex,
    }
    return originalDrawSubject(hostGraphics, subject, placement)
  end
  local originalGraphicsDraw = graphics.draw
  graphics.draw = function(image, quad, x, y, ...)
    local gender = markerImages[image]
    if gender ~= nil then
      assert(type(x) == "number", "gender marker draws use numeric x coordinates")
      assert(type(y) == "number", "gender marker draws use numeric y coordinates")
      observedMarker = { x = x, y = y, gender = gender }
    end
    originalGraphicsDraw(image, quad, x, y, ...)
  end
  local subjectChanged, slotChanged = false, false
  graphics.newImage = function(...)
    imageAcquisitions = imageAcquisitions + 1
    return originalNewImage(...)
  end
  graphics.newQuad = function(...)
    quadAcquisitions = quadAcquisitions + 1
    return originalNewQuad(...)
  end
  cacheFs.read = function(self, ...)
    cacheReads = cacheReads + 1
    return originalRead(self, ...)
  end
  local canvas = scope:own(graphics.newCanvas(width, height))
  namingRenderer.draw = function(self, ...)
    local imagesBefore, quadsBefore, readsBefore = imageAcquisitions, quadAcquisitions, cacheReads
    originalNamingDraw(self, ...)
    namingDrawImages = namingDrawImages + imageAcquisitions - imagesBefore
    namingDrawQuads = namingDrawQuads + quadAcquisitions - quadsBefore
    namingDrawReads = namingDrawReads + cacheReads - readsBefore
  end
  local function renderNamingFrame(expectedTick, expectedFrameIdx)
    local current = assert(runtime.monNaming:status(), "the retail naming task remains active")
    local presentation = current.snapshot.presentation
    Assert.equal(presentation.subjectTick, expectedTick, "field updates advance naming presentation at 60 Hz")
    Assert.equal(presentation.cursorTick, expectedTick, "cursor presentation shares the 60 Hz clock")
    Assert.equal(presentation.entrySlotTick, expectedTick, "slot presentation shares the 60 Hz clock")

    observedSubjectParts = {}
    observedMarker = nil
    local image = renderPixels(scope, state, canvas)
    local subject = namingManifest.pokemonSubject
    local frame = assert(subject.frames[expectedFrameIdx], "the expected semantic subject frame exists")
    Assert.equal(#frame.parts, 1, "the v19 subject frame contains one visible semantic icon part")
    Assert.equal(#observedSubjectParts, #frame.parts, "production draws each visible semantic subject part once")
    for index, part in ipairs(observedSubjectParts) do
      local sourcePart = frame.parts[index]
      Assert.equal(part.frameIndex, sourcePart.iconFrame, "production uses the semantic mon icon frame selector")
      Assert.equal(part.x, subject.anchor.x + sourcePart.offset.x, "production uses the semantic horizontal placement")
      Assert.equal(part.y, subject.anchor.y + sourcePart.offset.y, "production uses the semantic vertical placement")
    end

    if status.snapshot.subject.gender == "genderless" then
      Assert.isNil(observedMarker, "genderless Pokemon do not draw a gender marker")
    else
      local marker = assert(observedMarker, "gendered Pokemon draw a gender marker")
      Assert.equal(marker.gender, status.snapshot.subject.gender)
      Assert.equal(marker.x, markerRecords.anchor.x)
      Assert.equal(marker.y, markerRecords.anchor.y)
    end
    return image
  end

  local ok, err = xpcall(function()
    local subjectBefore = renderNamingFrame(0, 1)
    local selectedBefore = subjectBefore
    for _ = 1, 10 do
      step(state)
    end
    local secondFrame = renderNamingFrame(20, 2)
    step(state)
    local slotFrame = renderNamingFrame(22, 2)
    step(state)
    local loopedFrame = renderNamingFrame(24, 1)

    -- The modal surface is opaque over the sampled subject/slot regions, so
    -- compare its source-logical bounds through the production pane transform.
    local placement = assert(status.presentation.panes[1].placement)
    subjectChanged = regionChanged(subjectBefore, secondFrame, placement, { x = 24, y = 8, width = 32, height = 32 })
    slotChanged = regionChanged(selectedBefore, slotFrame, placement, { x = 80, y = 39, width = 16, height = 16 })
    Assert.isFalse(
      regionChanged(subjectBefore, loopedFrame, placement, { x = 24, y = 8, width = 32, height = 32 }),
      "sequence 50 returns to its first source frame after the loop"
    )
  end, debug.traceback)
  graphics.newImage, graphics.newQuad = originalNewImage, originalNewQuad
  graphics.draw = originalGraphicsDraw
  cacheFs.read = originalRead
  namingRenderer.draw = originalNamingDraw
  namingRenderer.drawSubject = originalDrawSubject
  if not ok then
    error(err, 0)
  end
  if not subjectChanged then
    failures[#failures + 1] = "subject pixels do not advance at source bounds"
  end
  if not slotChanged then
    failures[#failures + 1] = "selected slot pixels do not advance at source bounds"
  end
  if cacheReads ~= 0 then
    failures[#failures + 1] = "draw read " .. cacheReads .. " generated files"
  end
  if imageAcquisitions ~= 0 then
    failures[#failures + 1] = "draw created " .. imageAcquisitions .. " images"
  end
  if quadAcquisitions ~= 0 then
    failures[#failures + 1] = "draw created " .. quadAcquisitions .. " quads"
  end
  local failureText = table.concat(failures, "; ")
  Assert.equal(failureText, "", "production naming graphics contract: " .. failureText)
end

function T.nickname_modal_draws_from_prepared_field_resources(scope)
  for _, versionId in ipairs(readyVersions()) do
    verifyVersion(scope, versionId)
  end
end

local suite = GraphicsSmoke.suite(T, {
  capabilities = { "graphics", "rom_dump" },
  tags = { "field", "naming", "starter" },
})
suite.metadata.derivedAssets = { "field-runtime", "map:60" }

return suite
