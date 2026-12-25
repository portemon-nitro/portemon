-- Exhaustive ROM census behind on-demand battle effects and scenes:
-- every semantic root (move and named battle-animation) must close
-- through the native producer into a staged effect record that passes
-- the generated-contract schema, stages only task kinds the live native
-- factory admits, and names one content identity per shared payload
-- path across every effect that publishes it. One scene per battle
-- background must additionally be ready under the production scene
-- readiness check and publish the safari HUD palette. Runtime compiles
-- one effect per demanded key, so this corpus walk is the only proof
-- that no root fails when a battle first reaches it. Failures are
-- collected and reported together.

local Assert = require("tests.support.Assert")
local BattleAnimationSchema = require("libs.assets.src.battle.BattleAnimationSchema")
local BattleAnimationSources = require("romdump.src.config.BattleAnimationSources")
local BattleEffectTasks = require("libs.hgss.src.presentation.BattleEffectTasks")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local GameVersion = require("romdump.src.source.GameVersion")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local RomImporter = require("romdump.src.source.RomImporter")

local T = {}

local TERRAIN_BY_BACKGROUND = {
  general = "grass",
  ocean = "water",
  city = "sand",
  forest = "grass",
  mountain = "mountain",
  snow = "snow",
  building_1 = "building",
  building_2 = "building",
  building_3 = "building",
  cave_1 = "cave",
  cave_2 = "cave",
  cave_3 = "cave",
  will = "will",
  koga = "koga",
  bruno = "bruno",
  karen = "karen",
  lance = "lance",
  distortion_world = "distortion_world",
}

local function sceneKeys()
  local keys = {}
  for _, background in ipairs(BattlePresentationCache.BACKGROUNDS) do
    local terrain = TERRAIN_BY_BACKGROUND[background]
    Assert.notNil(terrain, "census names a terrain for background " .. background)
    keys[#keys + 1] = BattlePresentationCache.sceneKey(background, terrain, "day")
  end
  return keys
end

local function readyCaches(context)
  local runnable = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      runnable[#runnable + 1] = { versionId = versionId, cache = GeneratedCacheFixture.reader(versionId) }
    end
  end
  if #runnable == 0 then
    context:skip("no ready version with a prepared derived cache")
  end
  return runnable
end

function T.every_semantic_root_closes_through_its_effect_job(context)
  local roots = BattleAnimationSources.listSemanticRoots()
  Assert.isTrue(#roots > 0, "the census reaches semantic animation roots")
  local failures = {}
  for _, handle in ipairs(readyCaches(context)) do
    local versionId, cacheFs = handle.versionId, handle.cache
    local publishedBy = {}
    for _, root in ipairs(roots) do
      local record = cacheFs:loadLua(BattlePresentationCache.effectPath(root.key))
      if type(record) ~= "table" then
        failures[#failures + 1] = versionId .. ": " .. root.key .. ": produced effect record is missing"
      elseif record.key ~= root.key then
        failures[#failures + 1] = versionId .. ": " .. root.key .. ": closure names " .. tostring(record.key)
      else
        local valid, err = pcall(BattleAnimationSchema.assertEffect, record)
        if not valid then
          failures[#failures + 1] = versionId .. ": " .. root.key .. ": schema: " .. tostring(err)
        end
        local marker = cacheFs:read(BattlePresentationCache.effectMarkerPath(root.key))
        if type(marker) ~= "string" or marker == "" then
          failures[#failures + 1] = versionId .. ": " .. root.key .. ": effect marker is missing"
        end
        for _, taskKind in ipairs(record.program.taskKinds or {}) do
          if not BattleEffectTasks.supportsKind(taskKind) then
            failures[#failures + 1] =
              versionId .. ": " .. root.key .. ": unadmitted native task kind " .. tostring(taskKind)
          end
        end
        for resourceKey, descriptor in pairs(record.resources or {}) do
          if not cacheFs:exists(descriptor.payload, "file") then
            failures[#failures + 1] =
              versionId .. ": " .. root.key .. ": resource " .. resourceKey .. " payload is not staged"
          else
            local first = publishedBy[descriptor.payload]
            if first == nil then
              publishedBy[descriptor.payload] = { key = root.key, contentIdentity = descriptor.contentIdentity }
            elseif first.contentIdentity ~= descriptor.contentIdentity then
              failures[#failures + 1] = versionId
                .. ": "
                .. root.key
                .. ": shared resource "
                .. descriptor.payload
                .. " contradicts the payload "
                .. first.key
                .. " published"
            end
          end
        end
      end
    end
  end
  Assert.equal(#failures, 0, "every semantic root closes:\n" .. table.concat(failures, "\n"))
end

function T.one_scene_per_background_is_ready_and_publishes_the_safari_palette(context)
  local keys = sceneKeys()
  Assert.isTrue(#keys > 0, "the census reaches battle backgrounds")
  local failures = {}
  for _, handle in ipairs(readyCaches(context)) do
    local versionId, cacheFs = handle.versionId, handle.cache
    for _, sceneKey in ipairs(keys) do
      local marker = cacheFs:read(BattlePresentationCache.sceneMarkerPath(sceneKey))
      if type(marker) ~= "string" or marker == "" then
        failures[#failures + 1] = versionId .. ": " .. sceneKey .. ": scene marker is missing"
      elseif not BattlePresentationCache.isSceneReady(cacheFs, sceneKey, marker) then
        failures[#failures + 1] = versionId .. ": " .. sceneKey .. ": scene is not ready"
      else
        local record = cacheFs:loadLua(BattlePresentationCache.scenePath(sceneKey))
        local paletteSource = record ~= nil and cacheFs:loadLua(record.paletteSource.path) or nil
        local safariHud = paletteSource ~= nil and paletteSource.mainObjSources or nil
        safariHud = safariHud ~= nil and safariHud.safariHud or nil
        if
          type(safariHud) ~= "table" or safariHud.firstSlot ~= 32 or type(safariHud.words) ~= "table" or #safariHud.words ~= 16
        then
          failures[#failures + 1] = versionId .. ": " .. sceneKey .. ": safari HUD palette is missing or misshaped"
        end
      end
    end
  end
  Assert.equal(#failures, 0, "every background scene is ready:\n" .. table.concat(failures, "\n"))
end

local derivedAssets = {}
for _, root in ipairs(BattleAnimationSources.listSemanticRoots()) do
  derivedAssets[#derivedAssets + 1] = "battle-effect:" .. root.key
end
for _, sceneKey in ipairs(sceneKeys()) do
  derivedAssets[#derivedAssets + 1] = "battle-scene:" .. sceneKey
end

return {
  metadata = {
    fullCorpus = true,
    capabilities = { "rom_dump", "derived_assets" },
    derivedAssets = derivedAssets,
    tags = { "census", "battle" },
  },
  tests = T,
}
