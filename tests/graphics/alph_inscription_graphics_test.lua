-- Production field presentation with the chamber inscription open: the
-- field stays drawn underneath and the native clue window changes
-- pixels over it, then a fresh action edge dismisses the overlay and
-- the field carries on. This layer owns the GPU evidence; the blocking
-- and lifecycle rules are proven by the non-rendering journeys.

local Assert = require("tests.support.Assert")
local AlphInscriptionCache = require("libs.assets.src.AlphInscriptionCache")
local Drive = require("tests.support.AlphInscriptionDrive")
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

local CHAMBER = "MAP_RUINS_OF_ALPH_NORTHEAST_ENTRANCE_FIRST_ROOM"
local SCRIPT_ID = "vanilla.hgss.scr_seq.0039.script_001"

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
  for _ = 1, 600 do
    if predicate() then
      return
    end
    local runtime = state.runtime
    if runtime ~= nil and runtime.errorText ~= nil then
      error(label .. ": the field faulted: " .. tostring(runtime.errorText) .. " — the clue overlay never opened", 0)
    end
    if runtime ~= nil and runtime.scriptHosts ~= nil and runtime.scriptHosts.events ~= nil then
      for _, record in ipairs(runtime.scriptHosts.events.records) do
        if record.name == "script.error" then
          local payload = record.payload or {}
          error(
            label
              .. ": the inscription script faulted: "
              .. tostring(payload.message)
              .. " — the clue overlay never opened",
            0
          )
        end
      end
    end
    state:update(1 / 60)
    local rt = state.runtime
    if rt ~= nil and rt.session ~= nil and rt.session.mapEntryStage == "await_presentation" then
      -- Drawing is the presentation acknowledgement the entry lifecycle
      -- waits on; the presented frame is the settling evidence.
      state:draw()
    end
  end
  local runtime = state.runtime
  local stage = runtime ~= nil and runtime.session ~= nil and runtime.session.mapEntryStage or nil
  local phase = runtime ~= nil and runtime.transition ~= nil and runtime.transition.phase or nil
  Assert.isTrue(predicate(), label .. " (entryStage=" .. tostring(stage) .. " transition=" .. tostring(phase) .. ")")
end

-- Changed pixels inside the native window proportion of the presented
-- frame (the clue window occupies x 72..184, y 80..96 of the 256x192
-- native pane).
local function changedInWindowBand(before, after)
  local width, height = after:getWidth(), after:getHeight()
  local x0, x1 = math.floor(width * 72 / 256), math.floor(width * 184 / 256)
  local y0, y1 = math.floor(height * 80 / 192), math.floor(height * 96 / 192)
  local changed = 0
  for y = y0, y1 - 1 do
    for x = x0, x1 - 1 do
      local r1, g1, b1, a1 = before:getPixel(x, y)
      local r2, g2, b2, a2 = after:getPixel(x, y)
      if r1 ~= r2 or g1 ~= g2 or b1 ~= b2 or a1 ~= a2 then
        changed = changed + 1
      end
    end
  end
  return changed
end

-- Foreground-slot pixels inside the window band: count and bounding
-- box of pixels carrying the manifest's foreground color. The solid
-- window fill alone (background slot) must not satisfy this: glyphs
-- in the foreground slot, roughly centered, are the evidence.
local function foregroundEvidence(frame, manifest)
  local window = assert(manifest.window, "the inscription manifest carries its window")
  local palette = assert(manifest.palette, "the inscription manifest carries its palette")
  local entry = assert(palette[window.foregroundIndex + 1], "the foreground slot publishes")
  local fr, fg, fb = entry.r / 255, entry.g / 255, entry.b / 255
  local width, height = frame:getWidth(), frame:getHeight()
  local x0, x1 = math.floor(width * 72 / 256), math.floor(width * 184 / 256)
  local y0, y1 = math.floor(height * 80 / 192), math.floor(height * 96 / 192)
  local count, minX, maxX = 0, math.huge, -math.huge
  for y = y0, y1 - 1 do
    for x = x0, x1 - 1 do
      local r, g, b = frame:getPixel(x, y)
      if math.abs(r - fr) < 0.01 and math.abs(g - fg) < 0.01 and math.abs(b - fb) < 0.01 then
        count = count + 1
        minX = math.min(minX, x)
        maxX = math.max(maxX, x)
      end
    end
  end
  return count, minX, maxX, x0, x1
end

function T.the_inscription_window_draws_over_the_live_field(scope)
  local versions = readyVersions()
  Assert.isTrue(#versions > 0, "the inscription presentation needs a ready user-owned dump")
  for _, versionId in ipairs(versions) do
    local cacheFs = GeneratedCacheFixture.reader(versionId)
    local state = FieldState.new(
      FinalizedGameFixture.build(versionId, {
        location = { mapSymbol = CHAMBER, fieldX = 6, fieldZ = 16, facing = "north" },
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
      local fieldX, fieldZ = FieldCoordinates.localToField(map, 6, 3)
      runtime.player:setScriptPosition({ fieldX = fieldX, fieldZ = fieldZ })
      runtime.player:turn("north")
      local width, height = love.graphics.getDimensions()
      local before = render(scope, state, width, height)

      runtime:pressAction()
      advanceUntil(state, function()
        if not Drive.hostActive(runtime) then
          return false
        end
        local host = Drive.hostOf(runtime)
        local status = host ~= nil and host:status() or nil
        return status ~= nil and status.showing == true
      end, "the inscription overlay opens over the field in " .. CHAMBER)
      runtime:releaseAction()
      local open = render(scope, state, width, height)
      local changed = changedInWindowBand(before, open)
      Assert.isTrue(
        changed >= 200,
        "the clue window changes pixels over the live field, got " .. changed .. " changed pixels"
      )
      local manifest = assert(
        cacheFs:loadLua(AlphInscriptionCache.manifestPath()),
        "the inscription manifest loads for pixel evidence"
      )
      local fgCount, fgMinX, fgMaxX, bandX0, bandX1 = foregroundEvidence(open, manifest)
      Assert.isTrue(
        fgCount >= 20,
        "the clue glyphs draw in the foreground slot, got " .. fgCount .. " foreground pixels"
      )
      local fgCenter = (fgMinX + fgMaxX) / 2
      local bandCenter = (bandX0 + bandX1) / 2
      local tolerance = (bandX1 - bandX0) * 8 / 112
      Assert.isTrue(
        math.abs(fgCenter - bandCenter) <= tolerance,
        "the clue glyphs are centered in the window (center "
          .. tostring(fgCenter)
          .. " vs band "
          .. tostring(bandCenter)
          .. ")"
      )
      Assert.isTrue(
        (fgMaxX - fgMinX) < (bandX1 - bandX0) * 0.8,
        "the foreground pixels are the word, not the window fill"
      )

      runtime:pressAction()
      advanceUntil(state, function()
        return not Drive.hostActive(runtime)
      end, "a fresh action edge dismisses the inscription overlay")
      runtime:releaseAction()
      advanceUntil(state, function()
        return runtime.session ~= nil
      end, "the field continues after the inscription")
      render(scope, state, width, height)
      Assert.isNil(runtime.errorText, "the presented field stays healthy after the inscription")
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
  "map:312",
  "map-data:312",
  "map:113",
  "map-data:113",
  "message-bank:74",
  "audio-bank:700",
  "audio-bank:728",
  "alph-inscription:global",
}
return suite
