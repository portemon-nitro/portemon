-- Lua production plan contracts that need no ROM: the bag leaf inventory
-- is derived from the bag recipe's own family declarations, audio-summary
-- declares every dependency its native operation requires, the job graph
-- walk declares each job once after its dependencies and parks on a
-- missing discovery inventory, finalizer builders match the bundle
-- families, and the complete scope covers every asset kind the application
-- can request plus every battle scene the field battle selection can
-- produce.

local Assert = require("tests.support.Assert")
local ProductionInventories = require("tests.support.ProductionInventories")

local T = {}

---@param versionId string? HeartGold when absent
local function planWithDiscovery(versionId)
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create(versionId or "heartgold")
  plan.adopted["source-plan"] = ProductionInventories.sourcePlan()
  plan.adopted["mon-layout"] = ProductionInventories.monLayout()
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

local function dependencyFamilies(plan, ref)
  local families = {}
  for _, child in ipairs(assert(plan:dependencies(ref))) do
    families[child.family] = true
  end
  return families
end

function T.audio_summary_declares_the_audio_catalog_dependency()
  local plan = planWithDiscovery()
  Assert.isTrue(
    dependencyFamilies(plan, plan:reference("audio-summary"))["audio-catalog"] == true,
    "audio-summary declares audio-catalog, which its native operation requires"
  )
end

function T.a_job_that_reads_discovery_is_blocked_until_the_inventory_is_adopted()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local children, inventory = plan:dependencies(plan:reference("audio-summary"))
  Assert.isNil(children, "dependencies that read the source inventory are not guessed")
  Assert.equal(inventory, "source-plan", "the blocked job names the inventory it needs")
  local walk = plan:declarations({ plan:reference("audio-summary") }, {})
  local _, state, blockedOn = walk(1000)
  Assert.equal(state, "blocked", "the walk parks on the missing inventory")
  Assert.equal(blockedOn, "source-plan", "the walk names the inventory to adopt")
  Assert.notNil(plan:dependencies(plan:reference("mon-layout")), "discovery roots themselves need no inventory")
end

function T.declarations_list_each_job_once_after_everything_it_depends_on()
  local plan = planWithDiscovery()
  local scopes = assert(plan:scopes())
  local declared, order = {}, {}
  local walk = plan:declarations(scopes.complete, declared)
  local jobs = {}
  while true do
    local batch, state = walk(50)
    for _, job in ipairs(batch) do
      jobs[#jobs + 1] = job
    end
    Assert.isTrue(state ~= "blocked", "an adopted plan never blocks")
    if state == "done" then
      break
    end
  end
  Assert.isTrue(#jobs > 0, "the complete scope declares jobs")
  for index, job in ipairs(jobs) do
    local key = refKeyOf(job)
    Assert.isNil(order[key], "a job is declared once: " .. key)
    order[key] = index
    for _, dependency in ipairs(job.depends) do
      Assert.isTrue(
        order[refKeyOf(dependency)] ~= nil,
        key .. " depends on " .. refKeyOf(dependency) .. " that is declared later"
      )
    end
  end
  local again = plan:declarations(scopes.complete, declared)
  local batch, state = again(50)
  Assert.equal(#batch, 0, "already declared jobs are not declared again")
  Assert.equal(state, "done", "a repeated walk over declared roots is empty")
end

function T.finalizer_flag_marks_exactly_the_bundle_families()
  local plan = planWithDiscovery()
  local scopes = assert(plan:scopes())
  local walk = plan:declarations(scopes.complete, {})
  local seenBundle = false
  while true do
    local batch, state = walk(500)
    for _, job in ipairs(batch) do
      Assert.equal(job.finalizer == true, plan:isFinalizer(job.family), job.family .. " finalizer flag")
      seenBundle = seenBundle or job.finalizer == true
    end
    if state == "done" then
      break
    end
  end
  Assert.isTrue(seenBundle, "the complete scope declares finalizer jobs")
end

function T.the_pokedex_waits_for_the_sounds_its_browser_plays()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local undiscovered = ProductionPlan.create("heartgold")
  local children, inventory = undiscovered:dependencies(undiscovered:reference("pokedex"))
  Assert.isNil(children, "the sound banks are not guessed before discovery")
  Assert.equal(inventory, "source-plan", "the pokedex names the inventory it needs")
  local plan = planWithDiscovery()
  local families = dependencyFamilies(plan, plan:reference("pokedex"))
  Assert.isTrue(families["audio-catalog"] == true, "the pokedex depends on the audio catalog")
  Assert.isTrue(families["audio-bank"] == true, "the pokedex depends on the banks behind its cues")
end

function T.every_radio_show_prints_from_a_selectable_message_bank()
  local FieldMessages = require("romdump.src.config.FieldMessages")
  local PokegearSources = require("romdump.src.config.PokegearSources")
  local required = {}
  for _, bankId in ipairs(FieldMessages.requiredBankIds({}, {})) do
    required[bankId] = true
  end
  for show, references in pairs(PokegearSources.broadcastMessages) do
    Assert.isTrue(required[references.title.bank] == true, show .. " title bank is built")
  end
end

function T.the_ending_builds_every_message_bank_it_reads()
  local EndingSources = require("romdump.src.config.EndingSources")
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local ProductionPlan = require("romdump.src.build.ProductionPlan")
    local plan = ProductionPlan.create(versionId)
    local profile = plan:profile("d" .. string.rep("a", 64), {
      revision = 1,
      scriptApi = 1,
      sourceDigest = string.rep("b", 64),
      definitions = {},
    })
    local selectable = {}
    for _, family in ipairs(profile.families) do
      if family.name == "source-plan" then
        for _, bankId in ipairs(family.parameters.messageBankIds) do
          selectable[bankId] = true
        end
      end
    end
    local banks = {}
    for _, child in ipairs(assert(plan:dependencies(plan:reference("ending")))) do
      if child.family == "message-bank" then
        banks[#banks + 1] = child.selector.bankId
        Assert.isTrue(
          selectable[child.selector.bankId] == true,
          "the source plan selects ending bank " .. child.selector.bankId
        )
      end
    end
    table.sort(banks)
    local expected = EndingSources.messageBankIds()
    table.sort(expected)
    Assert.deepEqual(banks, expected, "the ending depends on its message banks for " .. versionId)
    Assert.isTrue(
      selectable[440] == true and selectable[750] == true,
      "the credit roll and move-name banks are selectable"
    )
  end
end

function T.every_bundle_family_has_one_finalize_builder_and_no_other_does()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PlanFinalizers = require("romdump.src.build.plan.PlanFinalizers")
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local plan = ProductionPlan.create(versionId)
    local profile = plan:profile("d" .. string.rep("a", 64), {
      revision = 1,
      scriptApi = 1,
      sourceDigest = string.rep("b", 64),
      definitions = {},
    })
    local bundles = {}
    for _, family in ipairs(profile.families) do
      if family.operation == "emit.bundle" then
        bundles[family.name] = true
      end
    end
    Assert.deepEqual(
      bundles,
      familySet((function()
        local names = {}
        for name in pairs(PlanFinalizers.builders) do
          names[#names + 1] = name
        end
        return names
      end)()),
      "finalize builders equal the emit.bundle families for " .. versionId
    )
  end
end

function T.static_milestones_resolve_without_discovery_and_audio_ones_wait_for_it()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local roots = assert(plan:milestoneRoots("bootstrap"))
  Assert.equal(roots[1].family, "field-font", "bootstrap needs only the field font")
  Assert.notNil(plan:milestoneRoots("field-runtime"), "field-runtime needs no inventory")
  local audio, inventory = plan:milestoneRoots("startup-audio")
  Assert.isNil(audio, "audio banks are chosen from the source inventory")
  Assert.equal(inventory, "source-plan", "the audio milestone names the inventory")
  Assert.notNil(planWithDiscovery():milestoneRoots("startup-audio"), "the audio milestone resolves once adopted")
end

local function rootKeys(roots)
  local keys = {}
  for _, ref in ipairs(roots) do
    keys[refKeyOf(ref)] = true
  end
  return keys
end

local function bankOf(plan, sequence)
  for _, record in ipairs(plan.adopted["source-plan"].audioSequences) do
    if record.sequenceId == sequence or record.symbol == sequence then
      return record.bankId
    end
  end
  error("the inventory names no sequence " .. tostring(sequence))
end

function T.startup_audio_waits_for_both_banks_of_the_title_cry()
  local CryPlayer = require("libs.hgss.src.audio.CryPlayer")
  local StartupSources = require("romdump.src.config.StartupSources")
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local plan = planWithDiscovery(versionId)
    local keys = rootKeys(assert(plan:milestoneRoots("startup-audio")))
    local species = StartupSources.TITLE_RESOURCES[versionId].crySpeciesId
    Assert.isTrue(keys["audio-bank|bankId=" .. species] == true, "the legendary's own cry bank for " .. versionId)
    local sequenceBank = bankOf(plan, CryPlayer.STANDARD_CRY_SEQUENCE_ID)
    Assert.isTrue(keys["audio-bank|bankId=" .. sequenceBank] == true, "the bank behind the standard cry sequence")
  end
end

function T.field_runtime_waits_for_the_menu_label_banks_and_the_pokewalker()
  local MenuProtocol = require("libs.assets.src.MenuProtocol")
  local keys = rootKeys(assert(planWithDiscovery():milestoneRoots("field-runtime")))
  for _, bankId in ipairs({ MenuProtocol.START_MENU_MESSAGE_BANK, MenuProtocol.STANDARD_MESSAGE_BANK }) do
    Assert.isTrue(keys["message-bank|bankId=" .. bankId] == true, "menu labels come from bank " .. bankId)
  end
  Assert.isTrue(keys.pokewalker == true, "the Pokewalker screen is ready with the field")
end

function T.on_demand_screens_wait_for_the_shared_ui_and_every_cue_they_declare()
  local screens = {
    ["alph-inscription"] = false,
    ["alph-puzzle"] = "AlphPuzzleSources",
    ["berry-pots"] = "BerryPotsSources",
    ["bug-contest-swap"] = "BugContestSwapSources",
    ["safari-area-customizer"] = "SafariAreaCustomizerSources",
    ["safari-decoration"] = "SafariDecorationSources",
    ["unown-report"] = "UnownReportSources",
    ["voltorb-flip"] = "VoltorbFlipSources",
  }
  local plan = planWithDiscovery()
  for family, sources in pairs(screens) do
    local keys = rootKeys(assert(plan:dependencies(plan:reference(family))))
    Assert.isTrue(keys["field-ui"] == true, family .. " waits for the field UI")
    Assert.isTrue(keys["field-font"] == true, family .. " waits for the field font")
    if sources then
      local audio = require("romdump.src.config." .. sources).audio
      Assert.isTrue(keys["audio-catalog"] == true, family .. " waits for the audio catalog")
      for _, cue in pairs(audio.sequences or audio) do
        Assert.isTrue(keys["audio-bank|bankId=" .. bankOf(plan, cue)] == true, family .. " waits for " .. cue)
      end
    end
  end
  local decoration = rootKeys(assert(plan:dependencies(plan:reference("safari-decoration"))))
  Assert.isTrue(decoration["safari-object-models"] == true, "decorating draws the safari object models")
  local pots = rootKeys(assert(plan:dependencies(plan:reference("berry-pots"))))
  Assert.isTrue(pots.items == true and pots.bag == true, "berry pots draw bag items")
end

function T.pokegear_waits_for_the_music_of_every_radio_role()
  local PokegearSources = require("romdump.src.config.PokegearSources")
  local plan = planWithDiscovery()
  local keys = rootKeys(assert(plan:dependencies(plan:reference("pokegear"))))
  Assert.isTrue(keys["audio-catalog"] == true, "the radio waits for the audio catalog")
  for role, sequence in pairs(assert(PokegearSources.radioAudioRecords("heartgold"))) do
    Assert.isTrue(keys["audio-bank|bankId=" .. bankOf(plan, sequence)] == true, "the radio waits for " .. role)
  end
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
