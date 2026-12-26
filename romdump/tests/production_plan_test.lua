-- Lua production plan contracts that need no ROM: the bag leaf inventory
-- is derived from the bag recipe's own family declarations, audio-summary
-- declares every dependency its native operation requires, a committed
-- dependency is named as a satisfied bundle marker instead of being
-- re-expanded on a resumed build, and the complete scope covers every
-- asset kind the application can request plus every battle scene the
-- field battle selection can produce.

local Assert = require("tests.support.Assert")

local T = {}

local function planWithDiscovery()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local sequences = {}
  for _, symbol in ipairs({
    "SEQ_GS_STARTING",
    "SEQ_GS_STARTING2",
    "SEQ_SE_DP_BOWA2",
    "SEQ_SE_DP_SELECT",
    "SEQ_SE_GS_HERO_SHUKUSHOU",
    "SEQ_GS_TITLE",
    "SEQ_GS_POKEMON_THEME",
  }) do
    sequences[#sequences + 1] = { sequenceId = symbol, symbol = symbol, bankId = 1 }
  end
  sequences[#sequences + 1] = { sequenceId = 2, symbol = "SEQ_SE_DP_SELECT", bankId = 1 }
  plan.adopted["source-plan"] = {
    audioBankIds = { 1 },
    audioSequences = sequences,
    scriptMemberIds = { 0 },
    cells = { { matrixMemberId = 0, index = 0 } },
    mapIds = { 0 },
  }
  plan.adopted["mon-layout"] = { iconPageIds = { 0 }, portraitPageIds = { 0 } }
  return plan
end

local function familySet(names)
  local set = {}
  for _, name in ipairs(names) do
    set[name] = true
  end
  return set
end

function T.bag_leaf_names_are_derived_from_the_recipe_families()
  local Bag = require("romdump.src.build.recipes.menus.Bag")
  Assert.notNil(Bag.leafNames, "the bag recipe derives its leaf inventory from its declared families")
  local GameVersion = require("romdump.src.source.GameVersion")
  Assert.isTrue(
    familySet(Bag.leafNames(GameVersion.VERSIONS.heartgold))["bag.messages-40"] == true,
    "the derived inventory carries the bank-40 messages leaf"
  )
  local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
  local planned = familySet(PlanRegistries.BAG_REQUIRED_NAMES)
  Assert.isTrue(planned["bag.messages-40"] == true, "the plan requests the bank-40 bag messages leaf")
  Assert.isTrue(planned["bag.messages"] == true, "the plan requests the bank-10 bag messages leaf")
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local declared = {}
    for _, family in ipairs(Bag.families(GameVersion.VERSIONS[versionId])) do
      -- The emit.bundle root family finalizes the leaves; the plan
      -- leaf inventory excludes it (it cannot be its own prerequisite).
      if family.name ~= "bag" then
        declared[family.name] = true
      end
    end
    Assert.deepEqual(planned, declared, "planned bag leaves equal the recipe-declared families for " .. versionId)
  end
end

function T.audio_summary_declares_the_audio_catalog_dependency()
  local plan = planWithDiscovery()
  local request = plan:request("audio-summary", {})
  Assert.notNil(request, "audio-summary expands once the source inventory is adopted")
  local found = false
  for _, job in ipairs(request.jobs) do
    if job.family == "audio-catalog" then
      found = true
    end
  end
  Assert.isTrue(found, "audio-summary declares audio-catalog, which its native operation requires")
end

function T.committed_dependency_is_a_bundle_marker_not_a_reexpansion()
  local plan = planWithDiscovery()
  plan:adoptCommitted(plan:reference("audio-catalog"))
  local request = plan:request("audio-summary", {})
  Assert.notNil(request, "audio-summary expands with a committed catalog")
  local marker = nil
  for _, job in ipairs(request.jobs) do
    if job.family == "audio-catalog" then
      marker = job
    end
  end
  Assert.notNil(marker, "the committed catalog rides the expansion as a satisfied dependency")
  Assert.isTrue(
    marker.bundleMarker == true,
    "a committed dependency is named by bundle marker instead of being rebuilt from unloaded leaves"
  )
end

function T.battle_effect_prerequisites_name_the_committed_presentation()
  local plan = planWithDiscovery()
  local BattleAnimationSources = require("romdump.src.config.BattleAnimationSources")
  local effectKey = BattleAnimationSources.listSemanticRoots()[1].key
  plan:adoptCommitted(plan:reference("battle-presentation"))
  local request, prerequisites = plan:request("battle-effect", { effectKey = effectKey })
  Assert.isNil(request, "the effect stays gated on its program leaf")
  Assert.notNil(prerequisites, "the gate names its prerequisites")
  local found = false
  for _, ref in ipairs(prerequisites) do
    if ref.family == "battle-presentation" then
      found = true
    end
  end
  Assert.isTrue(found, "battle-presentation is the named prerequisite a resumed build can satisfy from cache")
end

local function refKeyOf(ref)
  local fields = {}
  for field in pairs(ref.selector) do
    fields[#fields + 1] = field
  end
  table.sort(fields)
  local parts = { ref.family }
  for _, field in ipairs(fields) do
    parts[#parts + 1] = field .. "=" .. tostring(ref.selector[field])
  end
  return table.concat(parts, "|")
end

function T.complete_scope_covers_every_application_request_kind()
  local plan = planWithDiscovery()
  local scopes = plan:scopes()
  Assert.notNil(scopes, "scopes seal once discovery is adopted")
  local completeKeys, completeKinds = {}, {}
  for _, ref in ipairs(scopes.complete) do
    completeKeys[refKeyOf(ref)] = true
    completeKinds[ref.family] = true
  end
  -- Every selector kind app/src/CacheService.lua can issue, mapped to the
  -- coordinator family it enrolls. A new CacheService kind must extend
  -- this matrix and the complete scope together.
  local requiredKinds = {
    "field-cell",
    "map",
    "map-data",
    "battle-scene",
    "audio-bank",
    "battle-effect",
    "battle-trainer-picture",
    "battle-ball",
    "opening-scene",
    "mon-portrait-page",
    "mon-icon-page",
    "pokedex",
    "easy-chat",
    "battle-presentation",
    "battle-evolution",
    "ending",
    "startup-loader",
    "pokewalker",
    "alph-inscription",
    "alph-puzzle",
    "unown-report",
    "berry-pots",
    "safari-object-models",
    "safari-area-customizer",
    "safari-decoration",
    "voltorb-flip",
    "bug-contest-swap",
    "battle-data",
    "trainers",
    "encounters",
  }
  for _, kind in ipairs(requiredKinds) do
    Assert.isTrue(completeKinds[kind] == true, "the complete scope covers the requested kind " .. kind)
  end
  for _, milestone in ipairs(scopes.milestones) do
    if milestone.name ~= "first-play" then
      for _, ref in ipairs(milestone.roots) do
        Assert.isTrue(
          completeKeys[refKeyOf(ref)] == true,
          "milestone " .. milestone.name .. " root " .. refKeyOf(ref) .. " is in the complete scope"
        )
      end
    end
  end
end

function T.battle_scene_keys_cover_every_field_selectable_scene()
  local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
  local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
  Assert.notNil(
    BattlePresentationCache.battleSceneKeys,
    "the shared battle presentation owner enumerates the selectable scenes"
  )
  local keys = familySet(BattlePresentationCache.battleSceneKeys())
  Assert.deepEqual(
    keys,
    familySet(PlanRegistries.battleSceneKeys()),
    "the producer plan enumerates scenes through the one shared owner"
  )
  local standing = familySet(BattlePresentationCache.STANDING_TERRAINS)
  for _, background in ipairs(BattlePresentationCache.BACKGROUNDS) do
    local defaultTerrain = BattlePresentationCache.DEFAULT_BATTLE_TERRAINS[background]
    Assert.notNil(defaultTerrain, "every background names its default battle terrain: " .. background)
    Assert.isTrue(
      keys[background .. "/" .. defaultTerrain .. "/day"] == true,
      "the default scene builds for " .. background
    )
    for terrain in pairs(standing) do
      Assert.isTrue(
        keys[background .. "/" .. terrain .. "/day"] == true,
        "a standing-terrain scene builds for " .. background .. " on " .. terrain
      )
    end
    if BattlePresentationCache.isOutdoorBackground(background) then
      for _, time in ipairs(BattlePresentationCache.TIMES) do
        Assert.isTrue(
          keys[background .. "/" .. defaultTerrain .. "/" .. time] == true,
          "outdoor scenes build for every time band: " .. background .. " " .. time
        )
      end
    else
      for _, time in ipairs(BattlePresentationCache.TIMES) do
        if time ~= "day" then
          Assert.isTrue(
            keys[background .. "/" .. defaultTerrain .. "/" .. time] ~= true,
            "interior scenes never leave the day band: " .. background .. " " .. time
          )
        end
      end
    end
    Assert.isTrue(
      BattlePresentationCache.parseSceneKey(background .. "/" .. defaultTerrain .. "/day") ~= nil,
      "every enumerated scene parses against the runtime vocabulary: " .. background
    )
  end
end

return { tests = T }
