-- Lua owns the explicit production recipe and discovery-dependent requests.

local Assert = require("tests.support.Assert")

local T = {}
local scriptGenerationKey = string.rep("a", 40)
local scriptMarker = "script-cache-v8:" .. string.rep("b", 40) .. ":" .. scriptGenerationKey

local function discoveredSourcePlan()
  local PokedexSources = require("romdump.src.config.PokedexSources")
  local messageBankIds = { 3, 9, 21, 224 }
  local seen = { [3] = true, [9] = true, [21] = true, [224] = true }
  for _, bankId in ipairs(PokedexSources.messageBankIds()) do
    if not PokedexSources.unbuildableMessageBanks[bankId] and not seen[bankId] then
      seen[bankId] = true
      messageBankIds[#messageBankIds + 1] = bankId
    end
  end
  table.sort(messageBankIds)
  return {
    mapIds = { 0, 7 },
    messageBankIds = messageBankIds,
    cells = { { matrixMemberId = 3, index = 0 }, { matrixMemberId = 9, index = 2 } },
    mapCells = {
      { mapId = 0, cells = { { matrixMemberId = 3, index = 0 } } },
      { mapId = 7, cells = { { matrixMemberId = 9, index = 2 } } },
    },
    scriptMemberIds = { 0, 12 },
    scriptGenerationKey = scriptGenerationKey,
    scriptMarker = scriptMarker,
    audioBankIds = { 2, 18, 700, 750, 758 },
    audioSequences = {
      { sequenceId = 0, symbol = "SEQ_ZERO", bankId = 2 },
      { sequenceId = 2, bankId = 2 },
      { sequenceId = 3, symbol = "SEQ_GS_STARTING", bankId = 2 },
      { sequenceId = 4, symbol = "SEQ_GS_STARTING2", bankId = 18 },
      { sequenceId = 5, symbol = "SEQ_SE_DP_BOWA2", bankId = 18 },
      { sequenceId = 6, symbol = "SEQ_SE_DP_SELECT", bankId = 2 },
      { sequenceId = 7, symbol = "SEQ_SE_GS_HERO_SHUKUSHOU", bankId = 18 },
      { sequenceId = 8, symbol = "SEQ_GS_TITLE", bankId = 2 },
      { sequenceId = 9, symbol = "SEQ_GS_POKEMON_THEME", bankId = 18 },
      { sequenceId = 10, symbol = "SEQ_SE_GS_GEARCANCEL", bankId = 2 },
      { sequenceId = 11, symbol = "SEQ_SE_DP_BAG_004", bankId = 18 },
      { sequenceId = 12, symbol = "SEQ_SE_DP_BUTTON9", bankId = 2 },
      { sequenceId = 13, symbol = "SEQ_SE_DP_CUSTOM06", bankId = 18 },
      { sequenceId = 1603, bankId = 2 },
    },
    excludedMaps = { { mapId = 4, reason = "unsupported-layout" } },
  }
end

function T.message_summary_request_expands_to_every_source_selected_bank()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local prerequisites
  local request
  request, prerequisites = plan:request("message-summary", {})
  Assert.isNil(request, "message summary waits for source inventory")
  Assert.deepEqual(prerequisites, { { family = "source-plan", selector = {} } })

  Assert.isTrue(plan:adopt("source-plan", {
    mapIds = {}, cells = {}, mapCells = {}, messageBankIds = { 3, 9 }, scriptMemberIds = {},
    scriptGenerationKey = scriptGenerationKey, scriptMarker = scriptMarker,
    audioBankIds = {}, audioSequences = {}, excludedMaps = {},
  }), "message bank inventory is adopted")
  local requested, missing = plan:request("message-summary", {})
  Assert.isNil(missing, "a source-backed summary has no missing prerequisites")
  Assert.deepEqual(requested.roots, { { family = "message-summary", selector = {} } })
  Assert.equal(#requested.jobs, 4, "summary request includes source, both banks, and the index")
  Assert.deepEqual(requested.jobs[1], {
    family = "source-plan", selector = {}, depends = {},
  })
  Assert.deepEqual(requested.jobs[2], {
    family = "message-bank", selector = { bankId = 3 },
    depends = { { family = "source-plan", selector = {} } },
  })
  Assert.deepEqual(requested.jobs[3], {
    family = "message-bank", selector = { bankId = 9 },
    depends = { { family = "source-plan", selector = {} } },
  })
  Assert.deepEqual(requested.jobs[4], {
    family = "message-summary", selector = {},
    depends = {
      { family = "source-plan", selector = {} },
      { family = "message-bank", selector = { bankId = 3 } },
      { family = "message-bank", selector = { bankId = 9 } },
    },
  })
end

local function containsFunction(value, visited)
  if type(value) == "function" then
    return true
  end
  if type(value) ~= "table" then
    return false
  end
  if visited[value] then
    return false
  end
  visited[value] = true
  for key, item in pairs(value) do
    if containsFunction(key, visited) or containsFunction(item, visited) then
      return true
    end
  end
  return false
end

function T.production_profile_and_request_graph_are_lua_owned_data()
  local loaded, ProductionPlan = pcall(require, "romdump.src.build.ProductionPlan")
  Assert.isTrue(loaded, "Lua production policy must construct profiles and requests before native execution")

  local runtime = require("portemon.runtime")
  local plan = ProductionPlan.create("heartgold")
  local profile = plan:profile("d" .. string.rep("1", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  Assert.isTrue(type(profile.families) == "table" and #profile.families > 0, "the plan declares selected asset families")
  Assert.isFalse(containsFunction(profile, {}), "native profiles contain evaluated data, never Lua callbacks")
  Assert.equal(profile.families[1].operation, "hgss.source_plan",
    "source discovery runs through the native source-plan handler")
  Assert.deepEqual(profile.families[1].outputs, {}, "source discovery publishes only its typed result")
  Assert.keySet(profile.families[1].sources, "mapMatrices,scripts,sound",
    "source planning names only its source archives")
  Assert.equal(profile.families[1].sources.mapMatrices.kind, "rom_file")
  Assert.equal(profile.families[1].sources.scripts.kind, "rom_file")
  Assert.equal(profile.families[1].sources.sound.kind, "rom_file")
  local parameters = profile.families[1].parameters
  Assert.isTrue(#parameters.mapCatalog > 0, "the source plan receives normalized map policy")
  Assert.isTrue(#parameters.messageBankIds > 0, "the source plan receives message membership policy")
  Assert.isTrue(#parameters.mapDataIds > 0, "the source plan receives map-data membership policy")
  Assert.isTrue(#parameters.stdScriptCatalog.groups > 0, "the source plan receives standard-script identities")
  Assert.isTrue(#parameters.scriptMemberBanks > 0, "the source plan receives script-bank identities")
  Assert.isTrue(#parameters.sequenceSymbols > 0, "the source plan receives sequence symbols")
  local scriptMember
  for _, family in ipairs(profile.families) do
    if family.name == "script-member" then scriptMember = family end
  end
  Assert.isTrue(scriptMember ~= nil, "script member recipe is present")
  local bellNeeds
  for _, record in ipairs(scriptMember.parameters.productionNeeds) do
    if record.operation == "legend_cutscene_bell_begin" then bellNeeds = record.needs end
  end
  Assert.deepEqual(bellNeeds, {
    { kind = "field-effect", id = "ho_oh_appearance" },
  }, "script profile projects the Lua schema's production asset declaration")
  local commandByOpcode = {}
  local previousOpcode
  for _, record in ipairs(scriptMember.parameters.commandCatalog) do
    Assert.isTrue(previousOpcode == nil or previousOpcode < record.id, "command catalog is ascending")
    previousOpcode = record.id
    commandByOpcode[record.id] = record.value
  end
  Assert.equal(commandByOpcode[582].classification, "continue_same_tick", "opcode 582 classification rides the catalog row")
  Assert.equal(commandByOpcode[582].name, "ScrCmd_SetSpecialSpawnWarp")
  Assert.isTrue(commandByOpcode[400].variants ~= nil, "variant rows survive profile normalization")
  Assert.equal(commandByOpcode[400].variants[1].when.equal, 2)
  Assert.equal(commandByOpcode[580].deferredReason, "seal")
  Assert.isTrue(commandByOpcode[2].classification ~= nil, "classified rows keep classification")
  local movementByCode = {}
  local previousCode
  for _, record in ipairs(scriptMember.parameters.movementCatalog) do
    Assert.isTrue(previousCode == nil or previousCode < record.id, "movement catalog is ascending")
    previousCode = record.id
    movementByCode[record.id] = record.value
  end
  Assert.equal(movementByCode[254].name, "EndMovement")
  Assert.equal(movementByCode[94].name, "JumpFartherWest")

  local MonSources = require("romdump.src.config.MonSources")
  local monFamily, monLayout, monPortraitPage, monSummary
  for _, family in ipairs(profile.families) do
    if family.name == "mon-catalog" then monFamily = family end
    if family.name == "mon-layout" then monLayout = family end
    if family.name == "mon-portrait-page" then monPortraitPage = family end
    if family.name == "mon-summary" then monSummary = family end
  end
  Assert.isTrue(monFamily ~= nil, "mon catalog recipe is present")
  local sourceConfig = monFamily.parameters.sourceConfig
  local speciesIndex, formIndex = 0, 0
  local previousSpecies, previousForm = -1, -1
  for speciesId = 0, MonSources.BAD_EGG_SPECIES do
    local speciesKey = MonSources.speciesKeys[speciesId]
    if speciesKey ~= nil then
      speciesIndex = speciesIndex + 1
      local species = sourceConfig.species[speciesIndex]
      Assert.equal(species.nativeId, speciesId, "catalog species are source ordered")
      Assert.equal(species.key, speciesKey, "catalog species identity is source derived")
      for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
        formIndex = formIndex + 1
        local record = sourceConfig.forms[formIndex]
        Assert.isTrue(speciesId > previousSpecies or (speciesId == previousSpecies and form > previousForm),
          "catalog forms ascend by species and form")
        Assert.equal(record.speciesId, speciesId, "form species identity matches MonSources")
        Assert.equal(record.form, form, "runtime form membership matches MonSources")
        Assert.equal(record.personalMember, MonSources.resolvePersonalMember(speciesId, form),
          "personal member selection matches MonSources")
        Assert.equal(record.performanceMember, MonSources.performanceMember(speciesId, form),
          "performance member selection matches MonSources")
        local male = MonSources.portraitIds(speciesId, "male", 2, false, form)
        local female = MonSources.portraitIds(speciesId, "female", 2, false, form)
        Assert.equal(record.malePortraitMember, male.charMemberId, "male portrait member matches MonSources")
        Assert.equal(record.malePortraitOther, male.narc == "pokemon_graphics_other",
          "male portrait archive matches MonSources")
        Assert.equal(record.femalePortraitMember, female.charMemberId, "female portrait member matches MonSources")
        Assert.equal(record.femalePortraitOther, female.narc == "pokemon_graphics_other",
          "female portrait archive matches MonSources")
        local followerEligible = speciesId >= 1 and speciesId <= MonSources.MAX_SPECIES
        Assert.equal(record.followerMember,
          followerEligible and MonSources.followerParamIndex(speciesId, form, false) or nil,
          "follower source membership matches the compiler's species range")
        previousSpecies, previousForm = speciesId, form
      end
    end
  end
  Assert.equal(#sourceConfig.species, speciesIndex, "catalog includes every species key")
  Assert.equal(#sourceConfig.forms, formIndex, "catalog includes every runtime form")

  Assert.isTrue(monLayout ~= nil, "mon layout recipe is present")
  Assert.equal(monLayout.operation, "hgss.mon_layout", "layout uses the native layout operation")
  Assert.keySet(monLayout.sources, "pokemonGraphics,pokemonGraphicsOther,pokemonIcons",
    "layout names only its three graphics archives")
  for _, source in pairs(monLayout.sources) do Assert.equal(source.kind, "rom_file") end
  local layoutConfig = monLayout.parameters.sourceConfig
  local MonCache = require("libs.assets.src.MonCache")
  Assert.keySet(layoutConfig,
    "iconPage,iconRepresentatives,icons,language,portraitPage,portraitRepresentatives,portraits,spinda,visualsPerPage",
    "layout config is a closed projection")
  Assert.equal(layoutConfig.language, MonSources.versionLanguages.heartgold)
  local MonPresentationCompiler = require("romdump.src.digest.mons.MonPresentationCompiler")
  local layoutPolicy = MonPresentationCompiler.layoutPolicy()
  Assert.deepEqual(layoutConfig.iconRepresentatives, layoutPolicy.iconRepresentatives,
    "icon representative policy comes from MonPresentationCompiler")
  Assert.deepEqual(layoutConfig.portraitRepresentatives, layoutPolicy.portraitRepresentatives,
    "portrait representative policy comes from MonPresentationCompiler")
  Assert.deepEqual(layoutConfig.iconPage, layoutPolicy.iconPage)
  Assert.deepEqual(layoutConfig.portraitPage, layoutPolicy.portraitPage)
  Assert.deepEqual(layoutConfig.spinda, layoutPolicy.spinda)
  Assert.equal(layoutConfig.visualsPerPage, layoutPolicy.visualsPerPage)
  local expectedIcons, expectedPortraits = {}, {}
  for speciesId = 0, MonSources.BAD_EGG_SPECIES do
    local speciesKey = MonSources.speciesKeys[speciesId]
    if speciesKey ~= nil then
      for _, form in ipairs(MonSources.runtimeForms(speciesId)) do
        expectedIcons[#expectedIcons + 1] = {
          selector = MonCache.iconSelector(speciesKey, form, false),
          naix = MonSources.iconNaix(speciesId, false, form),
          palette = MonSources.iconPalette(speciesId, form, false),
        }
        for _, facing in ipairs({ 2, 0 }) do
          for _, gender in ipairs({ "male", "female" }) do
            local normal = MonSources.portraitIds(speciesId, gender, facing, false, form)
            for _, shiny in ipairs({ false, true }) do
              local selected = MonSources.portraitIds(speciesId, gender, facing, shiny, form)
              expectedPortraits[#expectedPortraits + 1] = {
                selector = MonCache.portraitSelector(
                  speciesKey, form, gender, shiny, facing == 0 and "back" or nil
                ),
                speciesId = speciesId,
                form = form,
                facing = facing,
                gender = gender,
                shiny = shiny,
                probeNarc = normal.narc,
                probeMemberId = normal.charMemberId,
                narc = selected.narc,
                charMemberId = selected.charMemberId,
                palMemberId = selected.palMemberId,
              }
            end
          end
        end
      end
      if speciesId >= 1 and speciesId <= MonSources.MAX_SPECIES then
        expectedIcons[#expectedIcons + 1] = {
          selector = MonCache.iconSelector(speciesKey, 0, true),
          naix = MonSources.iconNaix(speciesId, true, 0),
          palette = MonSources.iconPalette(speciesId, 0, true),
        }
      end
    end
  end
  table.sort(expectedIcons, function(left, right) return left.selector < right.selector end)
  table.sort(expectedPortraits, function(left, right) return left.selector < right.selector end)
  Assert.deepEqual(layoutConfig.icons, expectedIcons, "layout covers ordered forms and eligible egg icons")
  Assert.deepEqual(layoutConfig.portraits, expectedPortraits,
    "layout covers ordered form/gender/facing/shiny portrait selectors")
  Assert.deepEqual(monLayout.outputs, {
    icons = { kind = "file", path = MonCache.iconManifestPath() },
    portraits = { kind = "file", path = MonCache.portraitManifestPath() },
    marker = { kind = "file", path = MonCache.layoutMarkerPath() },
    sourceIndex = { kind = "file", path = "data/generated/producer/mon-layout/index.lua" },
    iconPages = {
      kind = "id", directory = "data/generated/producer/mon-layout/icons/", suffix = ".lua", minDigits = 0,
    },
    portraitPages = {
      kind = "id", directory = "data/generated/producer/mon-layout/portraits/", suffix = ".lua", minDigits = 0,
    },
  }, "layout outputs match MonCacheWriter's public manifests and private index")
  Assert.isTrue(monPortraitPage ~= nil, "mon portrait page recipe is present")
  Assert.equal(monPortraitPage.operation, "emit.bundle")
  Assert.deepEqual(monPortraitPage.sources, {}, "portrait page root consumes only committed pack outputs")
  Assert.deepEqual(monPortraitPage.parameters, {}, "portrait page selection is carried by its typed page selector")
  Assert.deepEqual(monPortraitPage.outputs, {
    marker = { kind = "id", directory = "data/generated/mon/portrait-pages/", suffix = ".complete" },
  }, "portrait page root owns only its completion marker")
  Assert.isTrue(monSummary ~= nil, "mon summary recipe is present")
  Assert.equal(monSummary.operation, "emit.bundle")
  Assert.deepEqual(monSummary.sources, {}, "summary consumes typed producer facts and the live cache only")
  Assert.deepEqual(monSummary.parameters, {},
    "summary provenance is built by the Lua finalize from the mon source owner")
  Assert.deepEqual(monSummary.outputs, {
    index = { kind = "file", path = MonCache.indexPath() },
    provenance = { kind = "file", path = MonCache.provenancePath() },
    marker = { kind = "file", path = MonCache.markerPath() },
  }, "summary writes the MonCache index, provenance, and completion marker")
  local function fakeMonMarker(suffix)
    return "mon-cache-v5:" .. string.rep("b", 40) .. ":" .. string.rep(suffix, 40)
  end
  local portraitPlan = require("romdump.src.build.ProductionPlan").create("heartgold")
  local pendingPortrait, portraitPrerequisites = portraitPlan:request("mon-portrait-page", { pageId = 0 })
  Assert.isNil(pendingPortrait, "portrait page waits for native layout membership")
  Assert.deepEqual(portraitPrerequisites, { portraitPlan:reference("mon-layout") })
  Assert.isTrue(portraitPlan:adopt("mon-layout", {
    iconPageIds = {}, portraitPageIds = { 0 },
    portraitPageMarkers = { fakeMonMarker("c") },
    portraitPageCombos = { { { archiveId = 1, characterMemberId = 10, paletteMemberId = 20 } } },
  }))
  local portraitPending, portraitPackPrerequisites =
    portraitPlan:request("mon-portrait-page", { pageId = 0 })
  Assert.isNil(portraitPending, "portrait page root waits for its pack result")
  Assert.deepEqual(portraitPackPrerequisites,
    { portraitPlan:reference("mon-portrait-page.pack", { pageId = 0 }) })
  Assert.isTrue(portraitPlan:adoptResult(
    portraitPlan:reference("mon-portrait-page.pack", { pageId = 0 }),
    { pageId = 0, width = 640, height = 320, portraits = true, paletteCount = 1 }))
  local portraitRequest = assert(portraitPlan:request("mon-portrait-page", { pageId = 0 }))
  local portraitJobs = {}
  for _, job in ipairs(portraitRequest.jobs) do portraitJobs[job.family] = job end
  Assert.deepEqual(portraitJobs["mon-catalog"].depends, {})
  Assert.deepEqual(portraitJobs["mon-layout"].depends, { { family = "mon-catalog", selector = {} } })
  Assert.deepEqual(portraitJobs["mon-portrait-visual"].selector,
    { archiveId = 1, characterMemberId = 10, paletteMemberId = 20 },
    "portrait pack reads its adopted layout combo as a visual leaf")
  Assert.deepEqual(portraitJobs["mon-portrait-page.pack"].depends, {
    { family = "mon-layout", selector = {} },
    portraitPlan:reference("mon-portrait-visual",
      { archiveId = 1, characterMemberId = 10, paletteMemberId = 20 }),
  }, "portrait pack depends on layout and visual leaf")
  Assert.deepEqual(portraitJobs["mon-portrait-page"].depends, {
    { family = "mon-layout", selector = {} },
    portraitPlan:reference("mon-portrait-page.pack", { pageId = 0 }),
  }, "portrait page expands through its source catalog and retained layout")
  Assert.isTrue(portraitJobs["mon-portrait-page"].finalize ~= nil,
    "portrait page root carries its marker finalize")
  local summaryPlan = require("romdump.src.build.ProductionPlan").create("heartgold")
  Assert.isTrue(summaryPlan:adopt("mon-layout", {
    iconPageIds = { 0, 2 }, portraitPageIds = { 0 },
    iconPageMarkers = { fakeMonMarker("d"), fakeMonMarker("e") },
    portraitPageMarkers = { fakeMonMarker("f") },
    iconPageCombos = { { { naix = 3, palette = 2 } }, { { naix = 4, palette = 0 } } },
    portraitPageCombos = { { { archiveId = 0, characterMemberId = 10, paletteMemberId = 20 } } },
  }))
  local summaryPending, summaryPrerequisites = summaryPlan:request("mon-summary")
  Assert.isNil(summaryPending, "summary waits for the adopted catalog digest")
  local summaryPrerequisiteKeys = {}
  for _, prerequisite in ipairs(summaryPrerequisites) do
    summaryPrerequisiteKeys[prerequisite.family
      .. (prerequisite.selector.pageId ~= nil and ":" .. prerequisite.selector.pageId or "")] = true
  end
  for _, key in ipairs({
    "mon-icon-page:0", "mon-icon-page:2", "mon-portrait-page:0",
    "mon-catalog", "mon-layout", "source-plan",
  }) do
    Assert.isTrue(summaryPrerequisiteKeys[key], "summary names prerequisite " .. key)
  end
  Assert.isTrue(summaryPlan:adoptResult(summaryPlan:reference("mon-catalog"),
    { catalogHash = string.rep("a", 40) }))
  local summaryRequest = assert(summaryPlan:request("mon-summary"))
  local summaryJobs = {}
  for _, job in ipairs(summaryRequest.jobs) do
    summaryJobs[job.family .. (job.selector.pageId ~= nil and ":" .. job.selector.pageId or "")] = job
  end
  Assert.deepEqual(summaryJobs["source-plan"].depends, {})
  Assert.deepEqual(summaryJobs["mon-catalog"].depends, {})
  Assert.deepEqual(summaryJobs["mon-layout"].depends, { { family = "mon-catalog", selector = {} } })
  Assert.deepEqual(summaryJobs["mon-summary"].depends, {
    { family = "source-plan", selector = {} },
    { family = "mon-catalog", selector = {} },
    { family = "mon-layout", selector = {} },
    { family = "mon-icon-page", selector = { pageId = 0 } },
    { family = "mon-icon-page", selector = { pageId = 2 } },
    { family = "mon-portrait-page", selector = { pageId = 0 } },
  }, "summary graph includes the retained layout and every selected page")
  Assert.isTrue(summaryJobs["mon-summary"].finalize ~= nil,
    "summary root carries its bundle finalize")
  local FieldMessages = require("romdump.src.config.FieldMessages")
  local charmap = require("romdump.src.catalog.hgss.charmap")
  Assert.equal(sourceConfig.charmapVersion, FieldMessages.charmapVersion,
    "catalog text uses the current field-message charmap version")
  Assert.deepEqual(sourceConfig.messageBanks, {
    species = MonSources.messageBanks.species,
    moveName = MonSources.messageBanks.moveName,
    moveDescription = MonSources.messageBanks.moveDescription,
    abilityName = MonSources.messageBanks.abilityName,
    abilityDescription = MonSources.messageBanks.abilityDescription,
  },
    "catalog text bank IDs match MonSources")
  Assert.deepEqual(sourceConfig.messageCounts, {
    species = MonSources.messageCounts.species,
    moveName = MonSources.messageCounts.moves,
    moveDescription = MonSources.messageCounts.moves,
    abilityName = MonSources.messageCounts.abilities,
    abilityDescription = MonSources.messageCounts.abilities,
  }, "message counts bind to their configured native banks")
  local previousCode = -1
  for _, glyph in ipairs(sourceConfig.glyphs) do
    Assert.equal(glyph.text, charmap.glyphs[glyph.code], "catalog text glyph matches the current charmap")
    Assert.isTrue(glyph.code > previousCode, "catalog glyph rows ascend by code")
    previousCode = glyph.code
  end
  local glyphCount = 0
  for _ in pairs(charmap.glyphs) do glyphCount = glyphCount + 1 end
  Assert.equal(#sourceConfig.glyphs, glyphCount, "catalog text config carries the complete charmap")
  local controlCount = 0
  local previousControl = -1
  for code, name in pairs(charmap.controlNames) do
    controlCount = controlCount + 1
    local found = false
    for _, control in ipairs(sourceConfig.textControls) do
      if control.code == code and control.name == name then found = true end
    end
    Assert.isTrue(found, "catalog text config carries each control name")
  end
  for _, control in ipairs(sourceConfig.textControls) do
    Assert.isTrue(control.code > previousControl, "catalog text controls ascend by code")
    previousControl = control.code
  end
  Assert.equal(#sourceConfig.textControls, controlCount, "catalog text config carries all control names")

  local sourcePlan = plan:reference("source-plan", nil)
  Assert.deepEqual(sourcePlan, { family = "source-plan", selector = {} })
  local request, prerequisites = plan:request("source-plan", nil)
  Assert.isTrue(type(request) == "table", "source discovery is requestable before its inventory exists")
  Assert.isNil(prerequisites, "a source inventory request has no prerequisite inventory")
  Assert.deepEqual(request.roots, { sourcePlan }, "the source request has one explicit root")
  Assert.equal(#request.jobs, 1, "source discovery does not eagerly enqueue unrelated work")
  Assert.equal(request.jobs[1].family, "source-plan")
  Assert.deepEqual(request.jobs[1].depends, {}, "source discovery does not invent a prerequisite")

  local pending, state = plan:nextSweep()
  Assert.isNil(pending, "the sweep remains unexpanded until native discovery is adopted")
  Assert.equal(state, "pending", "missing inventory remains pending, not an empty complete scope")
end

function T.profile_declares_the_field_cell_index_operation_from_its_lua_owners()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local runtime = require("portemon.runtime")
  local profile = ProductionPlan.create("heartgold"):profile("d" .. string.rep("2", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local fieldIndex
  for _, family in ipairs(profile.families) do
    if family.name == "field-cell-index" then fieldIndex = family end
  end
  Assert.isTrue(fieldIndex ~= nil, "the field recipe contributes the native cell-index family")
  Assert.equal(fieldIndex.operation, "hgss.field_cell_index")
  Assert.keySet(fieldIndex.sources, "mapMatrices")
  Assert.deepEqual(fieldIndex.sources.mapMatrices, {
    kind = "rom_file",
    path = require("romdump.src.config.HgssArchives").resolve("map_matrices", "heartgold").path,
  })
  Assert.keySet(fieldIndex.outputs, "index")
  Assert.deepEqual(fieldIndex.outputs.index, {
    kind = "file",
    path = require("libs.assets.src.field.FieldCellCache").indexPath(),
  })
  Assert.equal(fieldIndex.size, "heavy")
  Assert.isTrue(#fieldIndex.parameters.mapCatalog > 0)
  Assert.keySet(fieldIndex.parameters.mapCatalog[1],
    "areaDataMemberId,followMode,id,mapCode,mapSection,mapSectionNativeId,matrixMemberId,symbol")
end

function T.profile_declares_the_world_catalog_reader_contract()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local runtime = require("portemon.runtime")
  local profile = ProductionPlan.create("heartgold"):profile("d" .. string.rep("3", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local world
  for _, family in ipairs(profile.families) do
    if family.name == "world-catalog" then world = family end
  end
  Assert.isTrue(world ~= nil, "the field recipe contributes the native world catalog family")
  Assert.equal(world.operation, "hgss.world_catalog")
  Assert.deepEqual(world.sources.mapMatrices, {
    kind = "rom_file",
    path = require("romdump.src.config.HgssArchives").resolve("map_matrices", "heartgold").path,
  })
  Assert.deepEqual(world.outputs.world, {
    kind = "file",
    path = require("libs.assets.src.MapAssetCache").worldPath(),
  })
  Assert.deepEqual(world.parameters.mapCatalog, profile.families[2].parameters.mapCatalog,
    "world selection and field-cell indexing share the normalized source map records")
end

function T.profile_declares_selector_bound_field_cell_outputs()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local runtime = require("portemon.runtime")
  local profile = ProductionPlan.create("heartgold"):profile("d" .. string.rep("4", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local cell
  for _, family in ipairs(profile.families) do
    if family.name == "field-cell" then cell = family end
  end
  Assert.isTrue(cell ~= nil, "the Field recipe contributes the native physical-cell family")
  Assert.equal(cell.operation, "hgss.field_cell")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local sourceNames = {
    "mapMatrices", "areaData", "areaBuildConfig", "landData", "mapTextures",
    "buildingTextures", "interiorBuildModels", "interiorBuildAnimList",
    "exteriorBuildModels", "exteriorBuildAnimList", "buildAnim",
    "fieldTextureAnimations", "fieldAreaTextureSrt",
  }
  local sourceAliases = {
    "map_matrices", "area_data", "area_build_config", "land_data", "map_textures",
    "building_textures", "interior_build_models", "interior_build_anim_list",
    "exterior_build_models", "exterior_build_anim_list", "build_anim",
    "field_texture_animations", "field_area_texture_srt",
  }
  Assert.keySet(cell.sources,
    "areaBuildConfig,areaData,buildAnim,buildingTextures,exteriorBuildAnimList,exteriorBuildModels," ..
      "fieldAreaTextureSrt,fieldTextureAnimations,interiorBuildAnimList,interiorBuildModels,landData," ..
      "mapMatrices,mapTextures")
  for index, name in ipairs(sourceNames) do
    Assert.deepEqual(cell.sources[name], {
      kind = "rom_file", path = HgssArchives.resolve(sourceAliases[index], "heartgold").path,
    })
  end

  local FieldCellCache = require("libs.assets.src.field.FieldCellCache")
  local outputSuffixes = {
    cell = "/cell.lua", collision = "/collision.g4collision", terrain = "/terrain.lua",
    dependencies = "/dependencies.lua", marker = "/complete",
  }
  for role, suffix in pairs(outputSuffixes) do
    Assert.deepEqual(cell.outputs[role], {
      kind = "id", directory = FieldCellCache.dir(), suffix = suffix, minDigits = 0,
    }, "physical output role binds the selected matrix and index under the current cache root")
  end
  Assert.deepEqual(cell.outputs.modelBank, { kind = "key", directory = "assets/generated/maps/models/", suffix = ".g4gx" })
  Assert.deepEqual(cell.outputs.textureBank,
    { kind = "key", directory = "assets/generated/maps/texture-banks/", suffix = ".g4tx" })
  Assert.deepEqual(cell.outputs.model, { kind = "key", directory = "data/generated/models/", suffix = ".lua" })
  Assert.equal(cell.size, "jumbo")
end

function T.profile_declares_field_camera_overlay_and_cache_outputs()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local runtime = require("portemon.runtime")
  local profile = ProductionPlan.create("heartgold"):profile("d" .. string.rep("5", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local camera
  for _, family in ipairs(profile.families) do
    if family.name == "field-camera" then camera = family end
  end
  Assert.isTrue(camera ~= nil, "the Field recipe contributes the singleton camera family")
  Assert.equal(camera.operation, "hgss.field_camera")
  Assert.deepEqual(camera.sources.overlay, { kind = "overlay", cpu = "arm9", overlayId = 1 })
  local source = require("romdump.src.config.FieldCameras").heartgold
  Assert.deepEqual(camera.parameters, {
    pointerFileOffsets = source.pointerFileOffsets,
    recordCount = source.recordCount,
    recordSize = source.recordSize,
    expectedTableRamAddress = source.expectedTableRamAddress,
  })
  local FieldCameraCache = require("libs.assets.src.field.FieldCameraCache")
  Assert.deepEqual(camera.outputs, {
    profiles = { kind = "file", path = FieldCameraCache.profilesPath() },
    provenance = { kind = "file", path = FieldCameraCache.provenancePath() },
    marker = { kind = "file", path = FieldCameraCache.markerPath() },
  })
  Assert.equal(camera.size, "heavy")
end

function T.profile_declares_the_field_weather_catalog_operation()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local runtime = require("portemon.runtime")
  local profile = ProductionPlan.create("heartgold"):profile("d" .. string.rep("5", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local weather
  for _, family in ipairs(profile.families) do
    if family.name == "field-weather" then weather = family end
  end
  Assert.isTrue(weather ~= nil, "the Field recipe contributes the singleton weather family")
  local FieldWeatherSources = require("romdump.src.config.FieldWeatherSources")
  local MapCatalog = require("romdump.src.digest.map.MapCatalog")
  local FieldScriptSymbols = require("libs.assets.src.field.FieldScriptSymbols")
  local FieldWeatherCache = require("libs.assets.src.field.FieldWeatherCache")
  Assert.equal(weather.operation, "hgss.field_weather")
  Assert.deepEqual(weather.sources, {})
  Assert.deepEqual(weather.parameters, {
    diamondDustDates = FieldWeatherSources.diamondDustDates,
    mtSilverSummitMapId = MapCatalog.idForSymbol(FieldWeatherSources.mtSilverSummitMapSymbol),
    lakeOfRageMapId = MapCatalog.idForSymbol(FieldWeatherSources.lakeOfRageMapSymbol),
    defogFlagId = FieldScriptSymbols.flagsByName[FieldWeatherSources.defogFlagName],
    flashFlagId = FieldScriptSymbols.flagsByName[FieldWeatherSources.flashFlagName],
  })
  Assert.deepEqual(weather.outputs, {
    catalog = { kind = "file", path = FieldWeatherCache.catalogPath() },
    provenance = { kind = "file", path = FieldWeatherCache.provenancePath() },
    marker = { kind = "file", path = FieldWeatherCache.markerPath() },
  })
  Assert.equal(weather.size, "normal")
end

function T.profile_declares_the_field_emote_model_recipe()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local profile = ProductionPlan.create("heartgold"):profile(
    "d" .. string.rep("1", 64),
    { schema = 23, producerSchema = 1, sourceDigest = string.rep("a", 64) }
  )
  local emotes
  for _, family in ipairs(profile.families) do
    if family.name == "field-emotes" then emotes = family end
  end
  Assert.isTrue(type(emotes) == "table", "field-emotes has a production recipe")
end

function T.profile_declares_field_effect_sources_and_cache_bindings()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local runtime = require("portemon.runtime")
  local profile = ProductionPlan.create("heartgold"):profile("d" .. string.rep("7", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local effects
  for _, family in ipairs(profile.families) do
    if family.name == "field-effects" then effects = family end
  end
  Assert.isTrue(effects ~= nil, "the Field recipe contributes the singleton effects family")
  Assert.equal(effects.operation, "emit.bundle", "field-effects root is the generic finalizer")
  local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
  Assert.deepEqual(effects.parameters, {}, "field-effects root carries no frozen parameters")
  Assert.deepEqual(effects.sources, {}, "field-effects root carries no direct sources")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local FieldEffects = require("romdump.src.config.FieldEffects")
  Assert.deepEqual(FieldEffects.legendEffects.wingParts[1], {
    key = "legend_wing_0", modelMemberId = 55, phases = {
      { role = "intro", anims = {
        { memberId = 57, format = "NSBCA" },
        { memberId = 56, format = "NSBMA" },
        { memberId = 58, format = "NSBTP" },
      } },
      { role = "loop", anims = {
        { memberId = 59, format = "NSBCA" },
        { memberId = 60, format = "NSBMA" },
        { memberId = 61, format = "NSBTP" },
      } },
      { role = "end", anims = {
        { memberId = 62, format = "NSBCA" },
        { memberId = 63, format = "NSBMA" },
        { memberId = 64, format = "NSBTP" },
      } },
    },
  }, "legendary wing member and phase selection is declared by FieldEffects")
  Assert.equal(FieldEffects.legendEffects.stageParts[3].modelMemberId, 107)
  Assert.equal(FieldEffects.legendEffects.unownParts[3].phases[2].anims[1].format, "NSBMA")
  Assert.equal(FieldEffects.legendEffects.eggParts[2].phases[1].anims[1].memberId, 100)
  Assert.equal(#FieldEffects.legendEffects.arceusTimeline, 513)
  Assert.deepEqual(FieldEffects.legendEffects.arceusTimeline[11], { 14, "SEQ_GS_E_ARCEUS" })
  Assert.equal(FieldEffects.legendEffects.arceusBgm, "SEQ_GS_E_ARCEUS")
  Assert.deepEqual(FieldEffects.legendEffects.celebi, {
    archive = "NARC_demo_legend",
    modelMemberId = 75,
    animations = {
      { memberId = 76, format = "NSBCA", id = "celebi.joint", category = "joint", kind = "trs" },
      { memberId = 78, format = "NSBTP", id = "celebi.pattern", category = "material", kind = "pattern" },
      { memberId = 77, format = "NSBTA", id = "celebi.srt", category = "material", kind = "texsrt" },
    },
  }, "Celebi model and animation selection is declared by FieldEffects")
  Assert.isTrue(type(FieldEffects.legendEffects.hoOh) == "table", "Ho-Oh selectors are declared by FieldEffects")
  Assert.deepEqual(FieldEffects.legendEffects.lugia, {
    archive = "NARC_demo_legend",
    cinematicArchive = "NARC_a_2_4_4",
    models = {
      {
        id = "eyeGlimmer", memberId = 28, cinematic = false, noMaterialColors = false,
        animations = {
          { memberId = 29, format = "NSBMA", id = "eye.color", category = "material", kind = "color" },
          { memberId = 30, format = "NSBTP", id = "eye.pattern", category = "material", kind = "pattern" },
          { memberId = 31, format = "NSBCA", id = "eye.joint", category = "joint", kind = "trs" },
        },
      },
      {
        id = "cinematic.lugia.0", memberId = 0, cinematic = true, noMaterialColors = false,
        animations = {
          { memberId = 1, format = "NSBCA", id = "lugia.joint", category = "joint", kind = "trs" },
          { memberId = 2, format = "NSBMA", id = "lugia.color", category = "material", kind = "color" },
          { memberId = 3, format = "NSBTA", id = "lugia.srt", category = "material", kind = "texsrt" },
          { memberId = 4, format = "NSBTP", id = "lugia.pattern", category = "material", kind = "pattern" },
        },
      },
      {
        id = "cinematic.lugia.1", memberId = 5, cinematic = true, noMaterialColors = true,
        animations = {{ memberId = 6, format = "NSBCA", id = "lugia.far.joint", category = "joint", kind = "trs" }},
      },
    },
  }, "Lugia source model, compression, material-color policy, and clip selectors are declared")
  local MapCatalog = require("romdump.src.digest.map.MapCatalog")
  local azaleaLeaf
  for _, family in ipairs(profile.families) do
    if family.name == "field-effects.prop.azalea_gym_spinarak" then
      azaleaLeaf = family
    end
  end
  Assert.isTrue(azaleaLeaf ~= nil, "mechanism props compile through building leaves")
  local azaleaRecord = MapCatalog.require("MAP_AZALEA_GYM")
  Assert.deepEqual(azaleaLeaf.parameters.mapRecord, {
    id = azaleaRecord.id,
    symbol = azaleaRecord.symbol,
    mapCode = azaleaRecord.mapCode,
    matrixMemberId = azaleaRecord.matrixMemberId,
    areaDataMemberId = azaleaRecord.areaDataMemberId,
    mapSection = azaleaRecord.mapSection,
    mapSectionNativeId = azaleaRecord.mapSectionNativeId,
    followMode = azaleaRecord.followMode,
  }, "mechanism props receive their exact MapCatalog source record")
  local expectedOutputs = {
    index = { kind = "file", path = FieldEffectAssetCache.indexPath() },
    marker = { kind = "file", path = FieldEffectAssetCache.markerPath() },
  }
  for kind in pairs(FieldEffectAssetCache.newIndex().effects) do
    expectedOutputs[kind] = { kind = "file", path = FieldEffectAssetCache.definitionPath(kind) }
  end
  for _, prop in ipairs(FieldEffects.mechanismPropModels) do
    expectedOutputs[prop.key] = {
      kind = "file",
      path = FieldEffectAssetCache.definitionPath(prop.key),
    }
  end
  Assert.deepEqual(effects.outputs, expectedOutputs,
    "field-effects root declares every published definition plus index and marker")
  Assert.equal(effects.size, "jumbo")
end

function T.discovery_adoption_is_validated_idempotent_and_drives_explicit_requests()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local request, prerequisites = plan:request("map", { mapId = 7 })
  Assert.isNil(request, "map request waits for source discovery")
  Assert.deepEqual(prerequisites, { { family = "source-plan", selector = {} } })

  local metadata = discoveredSourcePlan()
  Assert.isTrue(plan:adopt("source-plan", metadata), "source projection is adopted")
  Assert.isTrue(plan:adopt("source-plan", metadata), "equal source projection is idempotent")
  local changed = discoveredSourcePlan()
  changed.mapIds = { 0 }
  Assert.throws(function()
    plan:adopt("source-plan", changed)
  end, "conflicting source projection is rejected")
  local mismatchedScriptIdentity = discoveredSourcePlan()
  mismatchedScriptIdentity.scriptMarker = "script-cache-v8:" .. string.rep("b", 40) .. ":" ..
    string.rep("c", 40)
  Assert.throws(function()
    ProductionPlan.create("heartgold"):adopt("source-plan", mismatchedScriptIdentity)
  end, "source projection rejects a script marker from another generation")

  local mapped, missing = plan:request("map", { mapId = 7 })
  Assert.isNil(missing, "known map request has no inventory prerequisite")
  Assert.deepEqual(mapped.roots, { { family = "map", selector = { mapId = 7 } } })
  local seen = {}
  for _, job in ipairs(mapped.jobs) do
    seen[job.family .. ":" .. tostring(job.selector.mapId or job.selector.matrixMemberId or "global")] = job
  end
  Assert.isTrue(seen["source-plan:global"] ~= nil, "map graph includes source inventory")
  Assert.isTrue(seen["world-catalog:global"] ~= nil, "map graph includes world catalog")
  Assert.isTrue(seen["field-cell-index:global"] ~= nil, "map graph includes the cell index")
  Assert.isTrue(seen["field-cell:9"] ~= nil, "map graph includes its declared cell")
  Assert.isTrue(seen["map:7"] ~= nil, "map graph includes its requested root")
  for _, job in ipairs(mapped.jobs) do
    if job.family == "field-cell" then
      Assert.deepEqual(job.depends, {
        { family = "source-plan", selector = {} },
        { family = "field-cell-index", selector = {} },
      }, "cell work directly declares its source and index prerequisites")
    end
  end

  Assert.throws(function()
    plan:adopt("source-plan", { mapIds = { 2 }, callback = function() end })
  end, "unknown and executable metadata is rejected")
  Assert.throws(function()
    plan:request("map", { mapId = 8 })
  end, "unknown source selector is rejected")
  Assert.throws(function()
    plan:reference("map", { mapId = 0, callback = function() end })
  end, "unknown executable selector fields are rejected before profile submission")
  Assert.throws(function()
    plan:adopt("source-plan", {
      mapIds = { 0, 7 }, cells = {}, mapCells = {}, scriptMemberIds = {},
      scriptGenerationKey = scriptGenerationKey, scriptMarker = scriptMarker,
      audioBankIds = {}, audioSequences = { { sequenceId = 0, bankId = 1, callback = function() end } },
      excludedMaps = {},
    })
  end, "nested callbacks cannot enter adopted profile state")
end

function T.mon_layout_adoption_and_sweep_have_pending_and_done_states()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local sweep, state = plan:nextSweep()
  Assert.isNil(sweep, "source discovery keeps sweep pending")
  Assert.equal(state, "pending")
  Assert.isTrue(plan:adopt("source-plan", discoveredSourcePlan()))
  local scopes, missing = plan:scopes()
  Assert.isNil(scopes, "scopes wait for mon page discovery")
  Assert.isTrue(type(missing) == "table", "scopes explain their prerequisites")
  local sweepLayout = {
    iconPageIds = { 0, 5 }, portraitPageIds = { 3 },
    iconPageMarkers = {
      "mon-cache-v5:" .. string.rep("b", 40) .. ":" .. string.rep("c", 40),
      "mon-cache-v5:" .. string.rep("b", 40) .. ":" .. string.rep("d", 40),
    },
    portraitPageMarkers = {
      "mon-cache-v5:" .. string.rep("b", 40) .. ":" .. string.rep("e", 40),
    },
    iconPageCombos = { { { naix = 1, palette = 0 } }, { { naix = 2, palette = 0 } } },
    portraitPageCombos = { { { archiveId = 0, characterMemberId = 10, paletteMemberId = 20 } } },
  }
  Assert.isTrue(plan:adopt("mon-layout", sweepLayout))
  Assert.isTrue(plan:adopt("mon-layout", sweepLayout))
  local sourcePlan = discoveredSourcePlan()
  local roots = plan:scopes()
  Assert.isTrue(type(roots) == "table", "scopes become available after both inventories")
  local firstPlay = false
  for _, milestone in ipairs(roots.milestones) do
    if milestone.name == "first-play" then firstPlay = true end
  end
  Assert.isTrue(firstPlay, "first-play milestone is Lua-owned")
  local first, firstState = plan:nextSweep()
  Assert.isTrue(type(first) == "table", "sweep yields one request at a time")
  Assert.equal(firstState, "pending", "one emitted request does not claim exhaustion")
  local last, lastState
  repeat
    last, lastState = plan:nextSweep()
  until last == nil or lastState == "done"
  Assert.isNil(last, "exhausted sweep has no request")
  Assert.equal(lastState, "done", "sweep explicitly reports exhaustion")
  Assert.isTrue(plan:adopt("source-plan", sourcePlan), "identical re-adoption remains a no-op")
end

function T.sweep_promotes_unresolved_roots_and_fails_loudly_without_pending()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local function sweepLayout()
    return {
      iconPageIds = { 0 }, portraitPageIds = { 3 },
      iconPageMarkers = { "mon-cache-v5:" .. string.rep("b", 40) .. ":" .. string.rep("c", 40) },
      portraitPageMarkers = { "mon-cache-v5:" .. string.rep("b", 40) .. ":" .. string.rep("d", 40) },
      iconPageCombos = { { { naix = 1, palette = 0 } } },
      portraitPageCombos = { { { archiveId = 0, characterMemberId = 10, paletteMemberId = 20 } } },
    }
  end
  local plan = ProductionPlan.create("heartgold")
  local sweep, state = plan:nextSweep()
  Assert.isNil(sweep, "missing inventories keep the sweep pending")
  Assert.equal(state, "pending")
  Assert.isTrue(plan:adopt("source-plan", discoveredSourcePlan()))
  sweep, state = plan:nextSweep()
  Assert.isNil(sweep, "missing mon-layout keeps the sweep pending")
  Assert.equal(state, "pending")
  Assert.isTrue(plan:adopt("mon-layout", sweepLayout()))
  local roots = assert(plan:scopes(), "scopes build once both inventories are adopted")
  local done = false
  for _ = 1, #roots.complete + 1 do
    local request, requestState = plan:nextSweep()
    if requestState == "done" then
      Assert.isNil(request, "an exhausted sweep has no request")
      done = true
      break
    end
    Assert.equal(requestState, "pending")
    Assert.isTrue(type(request) == "table", "a pending sweep step still yields a request")
    Assert.isTrue(
      #request.roots + #request.jobs > 0,
      "unresolved sweep roots promote to their prerequisite requests instead of wedging"
    )
  end
  Assert.isTrue(done, "the sweep terminates within the complete-scope bound with no leaf results adopted")
  local broken = discoveredSourcePlan()
  local sequences = {}
  for _, sequence in ipairs(broken.audioSequences) do
    if sequence.symbol ~= "SEQ_GS_STARTING" then
      sequences[#sequences + 1] = sequence
    end
  end
  broken.audioSequences = sequences
  local failingPlan = ProductionPlan.create("heartgold")
  Assert.isTrue(failingPlan:adopt("source-plan", broken))
  Assert.isTrue(failingPlan:adopt("mon-layout", sweepLayout()))
  local ok, err = pcall(function()
    return failingPlan:nextSweep()
  end)
  Assert.isFalse(ok, "a broken inventory fails the sweep loudly instead of pending forever")
  Assert.isTrue(
    tostring(err):find("audio milestone sequence is absent", 1, true) ~= nil,
    "the sweep surfaces the inventory failure: " .. tostring(err)
  )
end

function T.spawns_reference_and_leafless_request_carry_the_bundle_root()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local runtime = require("portemon.runtime")
  local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
  local plan = ProductionPlan.create("heartgold")
  Assert.deepEqual(plan:reference("spawns"), { family = "spawns", selector = {} },
    "spawns reference carries the empty selector")
  Assert.throws(function()
    plan:reference("spawns", { spawnKey = "SPAWN_NEW_BARK" })
  end, "spawns rejects a nonempty selector")
  local profile = plan:profile("d" .. string.rep("8", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local spawns
  for _, family in ipairs(profile.families) do
    if family.name == "spawns" then spawns = family end
  end
  Assert.isTrue(spawns ~= nil, "the plan declares the spawns recipe")
  Assert.equal(spawns.operation, "emit.bundle")
  Assert.deepEqual(spawns.sources, {})
  Assert.deepEqual(spawns.parameters, {})
  Assert.equal(spawns.size, "normal")
  Assert.deepEqual(spawns.outputs, {
    index = { kind = "file", path = FieldMapDataCache.spawnIndexPath() },
    marker = { kind = "file", path = FieldMapDataCache.spawnIndexMarkerPath() },
  })
  local request, prerequisites = plan:request("spawns")
  Assert.isNil(prerequisites, "the leafless spawns root waits for no prerequisites")
  local request = assert(request, "spawns request resolves immediately")
  Assert.deepEqual(request.roots, { { family = "spawns", selector = {} } })
  Assert.equal(#request.jobs, 1, "spawns request carries only its root job")
  Assert.deepEqual(request.jobs[1].depends, {})
  Assert.isTrue(request.jobs[1].finalize ~= nil, "spawns root carries its finalize payload")
  Assert.deepEqual(request.jobs[1].finalize.references, {}, "spawns references no external files")
  local roles = {}
  for _, record in ipairs(request.jobs[1].finalize.records) do
    roles[record.role] = record.kind
  end
  Assert.equal(roles.index, "lua")
  Assert.equal(roles.marker, "bytes")
end

function T.new_game_init_reference_and_two_phase_request_carry_the_bundle_root()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local NewGameInitCache = require("libs.assets.src.newgame.NewGameInitCache")
  local HgssArchives = require("romdump.src.config.HgssArchives")
  local runtime = require("portemon.runtime")
  local plan = ProductionPlan.create("heartgold")
  Assert.deepEqual(plan:reference("new-game-init"), { family = "new-game-init", selector = {} },
    "new-game-init reference carries the empty selector")
  Assert.deepEqual(plan:reference("new-game-init.source"), { family = "new-game-init.source", selector = {} },
    "new-game-init leaf reference carries the empty selector")
  Assert.throws(function()
    plan:reference("new-game-init", { pageId = 1 })
  end, "new-game-init rejects a nonempty selector")
  local profile = plan:profile("d" .. string.rep("8", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local root, leaf
  for _, family in ipairs(profile.families) do
    if family.name == "new-game-init" then
      root = family
    elseif family.name == "new-game-init.source" then
      leaf = family
    end
  end
  Assert.isTrue(root ~= nil and leaf ~= nil, "the plan declares the new-game-init leaf and root recipes")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {})
  Assert.deepEqual(root.parameters, {})
  Assert.equal(root.size, "normal")
  Assert.deepEqual(root.outputs, {
    init = { kind = "file", path = NewGameInitCache.path() },
    marker = { kind = "file", path = NewGameInitCache.markerPath() },
  })
  Assert.equal(leaf.operation, "hgss.source_facts")
  Assert.deepEqual(leaf.outputs, {})
  Assert.equal(leaf.size, "normal")
  Assert.equal(leaf.parameters.maxValueBytes, 4096)
  Assert.deepEqual(leaf.parameters.facts, {
    {
      role = "standard-init",
      source = {
        kind = "narc_member",
        path = HgssArchives.resolve("field_scripts", "heartgold").path,
        memberId = 149,
      },
      values = true,
    },
  })
  local pending, prerequisites = plan:request("new-game-init")
  Assert.isNil(pending, "the root waits for its source leaf fact")
  Assert.deepEqual(prerequisites, { { family = "new-game-init.source", selector = {} } },
    "no source-plan prerequisite gates the new-game-init root")
  local ScriptFixture = require("tests.support.ScriptFixture")
  local Hashing = require("romdump.src.digest.Hashing")
  local memberBytes = ScriptFixture.member({
    scripts = {
      {
        offset = 0x20,
        instructions = {
          { op = 30, args = { { value = 413, width = 2 } } },
          { op = 2, args = {} },
        },
      },
    },
  })
  local values = {}
  for i = 1, #memberBytes do
    values[i] = memberBytes:byte(i)
  end
  Assert.isTrue(plan:adoptResult(plan:reference("new-game-init.source"), {
    facts = {
      { role = "standard-init", sha1 = Hashing.sha1hex(memberBytes), size = #memberBytes, values = values },
    },
  }), "the standard-init source fact adopts")
  local request = assert(plan:request("new-game-init"), "no source-plan adoption is needed to finalize")
  Assert.deepEqual(request.roots, { { family = "new-game-init", selector = {} } })
  local rootJob
  for _, job in ipairs(request.jobs) do
    if job.family == "new-game-init" then
      rootJob = job
    end
  end
  rootJob = assert(rootJob, "the request carries the new-game-init root job")
  Assert.deepEqual(rootJob.depends, { { family = "new-game-init.source", selector = {} } })
  Assert.isTrue(rootJob.finalize ~= nil, "new-game-init root carries its finalize payload")
  Assert.deepEqual(rootJob.finalize.references, {}, "new-game-init references no external files")
  local roles = {}
  for _, record in ipairs(rootJob.finalize.records) do
    roles[record.role] = record.kind
  end
  Assert.equal(roles.init, "lua")
  Assert.equal(roles.marker, "bytes")
end

function T.startup_loader_reference_and_two_phase_request_carry_the_catalog_root()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local StartupAssetCache = require("libs.assets.src.StartupAssetCache")
  local StartupSources = require("romdump.src.config.StartupSources")
  local runtime = require("portemon.runtime")
  local plan = ProductionPlan.create("heartgold")
  Assert.deepEqual(plan:reference("startup-loader"), { family = "startup-loader", selector = {} },
    "startup-loader reference carries the empty selector")
  Assert.deepEqual(plan:reference("startup-loader.visuals"), { family = "startup-loader.visuals", selector = {} },
    "startup-loader leaf reference carries the empty selector")
  Assert.throws(function()
    plan:reference("startup-loader", { pageId = 1 })
  end, "startup-loader rejects a nonempty selector")
  local profile = plan:profile("d" .. string.rep("8", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local root, leaf
  for _, family in ipairs(profile.families) do
    if family.name == "startup-loader" then
      root = family
    elseif family.name == "startup-loader.visuals" then
      leaf = family
    end
  end
  Assert.isTrue(root ~= nil and leaf ~= nil, "the plan declares the startup-loader leaf and root recipes")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {})
  Assert.deepEqual(root.parameters, {})
  Assert.deepEqual(root.outputs, {
    catalog = { kind = "file", path = StartupAssetCache.walkerCatalogPath() },
  })
  Assert.equal(leaf.operation, "hgss.startup_loader_visuals")
  Assert.isTrue(#leaf.parameters.subjects > 2, "the visuals leaf selects every catalog subject")
  local pending, prerequisites = plan:request("startup-loader")
  Assert.isNil(pending, "the root waits for its visuals leaf")
  Assert.deepEqual(prerequisites, { { family = "startup-loader.visuals", selector = {} } },
    "no source-plan prerequisite gates the startup-loader root")
  local function stubResult(eastFrames)
    local subjects, atlasPaths = {}, {}
    for _, subject in ipairs(StartupSources.loaderSubjects()) do
      local atlasPath = "assets/generated/startup/loader/subjects/" .. subject.key .. ".g4im"
      atlasPaths[#atlasPaths + 1] = atlasPath
      local frames = {}
      for _, frameIndex in ipairs(eastFrames) do
        frames[#frames + 1] = { frameIndex = frameIndex, ticks = 2 }
      end
      subjects[#subjects + 1] = {
        key = subject.key,
        atlasPath = atlasPath,
        spriteId = subject.spriteId,
        kind = "atlas",
        frameWidth = 32,
        frameHeight = 32,
        frameCount = 4,
        eastWalk = { frames = frames, loop = true, durationTicks = 4 },
        atlasSha1 = string.rep("a", 40),
      }
    end
    return { subjects = subjects, atlasPaths = atlasPaths }
  end
  Assert.isTrue(plan:adoptResult(plan:reference("startup-loader.visuals"), stubResult({ 1, 2 })),
    "the visuals projection adopts")
  local request = assert(plan:request("startup-loader"), "no source-plan adoption is needed to finalize")
  Assert.deepEqual(request.roots, { { family = "startup-loader", selector = {} } })
  local rootJob
  for _, job in ipairs(request.jobs) do
    if job.family == "startup-loader" then
      rootJob = job
    end
  end
  rootJob = assert(rootJob, "the request carries the startup-loader root job")
  Assert.deepEqual(rootJob.depends, { { family = "startup-loader.visuals", selector = {} } })
  Assert.isTrue(rootJob.finalize ~= nil, "startup-loader root carries its finalize payload")
  Assert.equal(#rootJob.finalize.references, #stubResult({ 1, 2 }).subjects,
    "the finalizer references every subject atlas")
  local roles = {}
  for _, record in ipairs(rootJob.finalize.records) do
    roles[record.role] = record.kind
  end
  Assert.equal(roles.catalog, "lua")
  Assert.isNil(roles.marker, "startup-loader publishes no marker")
  local singleFramePlan = ProductionPlan.create("heartgold")
  Assert.isTrue(singleFramePlan:adoptResult(singleFramePlan:reference("startup-loader.visuals"), stubResult({ 1 })),
    "the single-frame projection adopts")
  Assert.throws(function()
    singleFramePlan:request("startup-loader")
  end, "a single-frame east walk never finalizes")
end

function T.intro_reference_and_two_phase_request_carry_the_bundle_root()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
  local IntroAssetCache = require("libs.assets.src.newgame.IntroAssetCache")
  local runtime = require("portemon.runtime")
  local plan = ProductionPlan.create("heartgold")
  Assert.deepEqual(plan:reference("intro"), { family = "intro", selector = {} },
    "intro reference carries the empty selector")
  Assert.throws(function()
    plan:reference("intro", { pageId = 1 })
  end, "intro rejects a nonempty selector")
  local profile = plan:profile("d" .. string.rep("8", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local byName = {}
  for _, family in ipairs(profile.families) do
    byName[family.name] = family
  end
  local root = assert(byName["intro"], "the plan declares the intro root recipe")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {})
  Assert.deepEqual(root.parameters, {})
  Assert.deepEqual(root.outputs, {
    manifest = { kind = "file", path = IntroAssetCache.manifestPath() },
    provenance = { kind = "file", path = IntroAssetCache.provenancePath() },
    marker = { kind = "file", path = IntroAssetCache.markerPath() },
  })
  for _, name in ipairs(PlanRegistries.INTRO_LEAF_NAMES) do
    Assert.isTrue(byName[name] ~= nil, "the plan declares intro leaf " .. name)
    Assert.deepEqual(plan:reference(name), { family = name, selector = {} },
      "intro leaf reference carries the empty selector: " .. name)
  end
  Assert.equal(byName["intro.source-facts"].operation, "hgss.source_facts")
  Assert.equal(byName["intro.background"].operation, "nitro.g2d.screen")
  Assert.equal(byName["intro.gender_male"].operation, "nitro.g2d.resdat_frames")
  Assert.equal(byName["intro.naming_male"].operation, "nitro.g2d.animation")
  Assert.equal(byName["intro.naming_male.metadata"].operation, "nitro.g2d.animation_metadata")
  Assert.equal(byName["intro.gender-selector-tone"].operation, "nitro.g2d.palette")

  local pending, prerequisites = plan:request("intro")
  Assert.isNil(pending, "the root waits for its intro leaves")
  local expectedRefs = {}
  for _, name in ipairs(PlanRegistries.INTRO_LEAF_NAMES) do
    expectedRefs[#expectedRefs + 1] = { family = name, selector = {} }
  end
  Assert.deepEqual(prerequisites, expectedRefs,
    "phase one surfaces only the intro leaves (no source-plan prerequisite)")
  Assert.isTrue(plan:adoptResult(plan:reference("intro.source-facts"), { facts = {} }),
    "a partial intro leaf adoption is recorded")
  local stillPending, stillPrerequisites = plan:request("intro")
  Assert.isNil(stillPending, "the root still waits for the remaining intro leaves")
  Assert.deepEqual(stillPrerequisites, expectedRefs, "phase one still surfaces every intro leaf")
end

function T.ending_reference_and_two_phase_request_carry_the_bundle_root()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
  local EndingAssetCache = require("libs.assets.src.ending.EndingAssetCache")
  local runtime = require("portemon.runtime")
  local plan = ProductionPlan.create("heartgold")
  Assert.deepEqual(plan:reference("ending"), { family = "ending", selector = {} },
    "ending reference carries the empty selector")
  Assert.throws(function()
    plan:reference("ending", { sceneNumber = 1 })
  end, "ending rejects a nonempty selector")
  local profile = plan:profile("d" .. string.rep("8", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local byName = {}
  for _, family in ipairs(profile.families) do
    byName[family.name] = family
  end
  local root = assert(byName["ending"], "the plan declares the ending root recipe")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {})
  Assert.deepEqual(root.parameters, {})
  Assert.deepEqual(root.outputs, {
    registration = { kind = "file", path = EndingAssetCache.DIR .. "/registration.lua" },
    showcase = { kind = "file", path = EndingAssetCache.DIR .. "/showcase.lua" },
    credits = { kind = "file", path = EndingAssetCache.DIR .. "/credits.lua" },
    index = { kind = "file", path = EndingAssetCache.indexPath() },
    marker = { kind = "file", path = EndingAssetCache.markerPath() },
  })
  for _, name in ipairs(PlanRegistries.ENDING_LEAF_NAMES) do
    Assert.isTrue(byName[name] ~= nil, "the plan declares ending leaf " .. name)
    Assert.deepEqual(plan:reference(name), { family = name, selector = {} },
      "ending leaf reference carries the empty selector: " .. name)
  end
  Assert.equal(byName["ending.mon-tracks"].operation, "nitro.g2d.picture_tracks")
  Assert.equal(byName["ending.heights-0"].operation, "hgss.source_facts")
  Assert.equal(byName["ending.dance-0"].operation, "nitro.g2d.animation")
  Assert.equal(byName["ending.credits-bg-1-lower"].operation, "nitro.g2d.screen")
  Assert.equal(byName["ending.player-ethan"].operation, "nitro.g2d.animation")

  local pending, prerequisites = plan:request("ending")
  Assert.isNil(pending, "the root waits for its ending leaves")
  local expectedRefs = {}
  for _, name in ipairs(PlanRegistries.ENDING_LEAF_NAMES) do
    expectedRefs[#expectedRefs + 1] = { family = name, selector = {} }
  end
  Assert.deepEqual(prerequisites, expectedRefs,
    "phase one surfaces only the ending leaves (message banks are facts, not adopted gates)")
  Assert.isTrue(plan:adoptResult(plan:reference("ending.mon-tracks"), { tracks = {} }),
    "a partial ending leaf adoption is recorded")
  local stillPending, stillPrerequisites = plan:request("ending")
  Assert.isNil(stillPending, "the root still waits for the remaining ending leaves")
  Assert.deepEqual(stillPrerequisites, expectedRefs, "phase one still surfaces every ending leaf")
end

function T.starter_choice_reference_and_two_phase_request_carry_the_bundle_root()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
  local StarterChoiceAssetCache = require("libs.assets.src.StarterChoiceAssetCache")
  local runtime = require("portemon.runtime")
  local plan = ProductionPlan.create("heartgold")
  Assert.deepEqual(plan:reference("starter-choice"), { family = "starter-choice", selector = {} },
    "starter-choice reference carries the empty selector")
  Assert.throws(function()
    plan:reference("starter-choice", { sceneNumber = 1 })
  end, "starter-choice rejects a nonempty selector")
  local profile = plan:profile("d" .. string.rep("8", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local byName = {}
  for _, family in ipairs(profile.families) do
    byName[family.name] = family
  end
  local root = assert(byName["starter-choice"], "the plan declares the starter-choice root recipe")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {})
  Assert.deepEqual(root.parameters, {})
  Assert.deepEqual(root.outputs, {
    manifest = { kind = "file", path = StarterChoiceAssetCache.manifestPath() },
    marker = { kind = "file", path = StarterChoiceAssetCache.markerPath() },
  })
  for _, name in ipairs(PlanRegistries.STARTER_CHOICE_LEAF_NAMES) do
    Assert.isTrue(byName[name] ~= nil, "the plan declares starter-choice leaf " .. name)
    Assert.deepEqual(plan:reference(name), { family = name, selector = {} },
      "starter-choice leaf reference carries the empty selector: " .. name)
  end
  Assert.equal(byName["starter-choice.model-tabletop"].operation, "nitro.g3d.model")
  Assert.equal(byName["starter-choice.model-tabletop"].parameters.static, true)
  Assert.equal(byName["starter-choice.model-ball"].operation, "nitro.g3d.model")
  Assert.equal(byName["starter-choice.background-info-base"].operation, "nitro.g2d.screen")
  Assert.equal(byName["starter-choice.background-info-base"].parameters.forcePaletteZero, true)
  Assert.equal(byName["starter-choice.messages"].operation, "hgss.message_entries")
  Assert.equal(byName["starter-choice.text-palette"].operation, "nitro.g2d.palette")
  Assert.equal(byName["starter-choice.source-facts"].operation, "hgss.source_facts")
  -- The producer owns no candidate species list: no starter-choice
  -- family parameter selects species.
  for _, name in ipairs(PlanRegistries.STARTER_CHOICE_LEAF_NAMES) do
    for key in pairs(byName[name].parameters or {}) do
      Assert.isFalse(
        tostring(key):find("species", 1, true) ~= nil,
        "starter-choice leaf " .. name .. " carries no species selection"
      )
    end
  end

  local pending, prerequisites = plan:request("starter-choice")
  Assert.isNil(pending, "the root waits for its starter-choice leaves")
  local expectedRefs = {}
  for _, name in ipairs(PlanRegistries.STARTER_CHOICE_LEAF_NAMES) do
    expectedRefs[#expectedRefs + 1] = { family = name, selector = {} }
  end
  Assert.deepEqual(prerequisites, expectedRefs,
    "phase one surfaces only the starter-choice leaves (no source-plan gate)")
  Assert.isTrue(plan:adoptResult(plan:reference("starter-choice.messages"), { entries = {} }),
    "a partial starter-choice leaf adoption is recorded")
  local stillPending, stillPrerequisites = plan:request("starter-choice")
  Assert.isNil(stillPending, "the root still waits for the remaining starter-choice leaves")
  Assert.deepEqual(stillPrerequisites, expectedRefs, "phase one still surfaces every starter-choice leaf")
end

function T.startup_title_reference_and_two_phase_request_carry_the_bundle_root()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
  local StartupAssetCache = require("libs.assets.src.StartupAssetCache")
  local runtime = require("portemon.runtime")
  local plan = ProductionPlan.create("heartgold")
  Assert.deepEqual(plan:reference("startup-title"), { family = "startup-title", selector = {} },
    "startup-title reference carries the empty selector")
  Assert.throws(function()
    plan:reference("startup-title", { sceneNumber = 1 })
  end, "startup-title rejects a nonempty selector")
  local profile = plan:profile("d" .. string.rep("8", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local byName = {}
  for _, family in ipairs(profile.families) do
    byName[family.name] = family
  end
  local root = assert(byName["startup-title"], "the plan declares the startup-title root recipe")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {})
  Assert.deepEqual(root.parameters, {})
  Assert.deepEqual(root.outputs, {
    manifest = { kind = "file", path = StartupAssetCache.titlePath() },
  })
  for _, name in ipairs(PlanRegistries.STARTUP_TITLE_LEAF_NAMES) do
    Assert.isTrue(byName[name] ~= nil, "the plan declares startup-title leaf " .. name)
    Assert.deepEqual(plan:reference(name), { family = name, selector = {} },
      "startup-title leaf reference carries the empty selector: " .. name)
  end
  Assert.equal(byName["startup-title.model"].operation, "nitro.g3d.model")
  Assert.equal(byName["startup-title.sparkle"].operation, "nitro.g3d.model")
  Assert.equal(byName["startup-title.surface-editionLogo"].operation, "raster.compose")
  Assert.equal(byName["startup-title.prompt"].operation, "hgss.message_entries")
  Assert.equal(byName["startup-title.source-facts"].operation, "hgss.source_facts")

  local pending, prerequisites = plan:request("startup-title")
  Assert.isNil(pending, "the root waits for its startup-title leaves")
  local expectedRefs = {}
  for _, name in ipairs(PlanRegistries.STARTUP_TITLE_LEAF_NAMES) do
    expectedRefs[#expectedRefs + 1] = { family = name, selector = {} }
  end
  Assert.deepEqual(prerequisites, expectedRefs,
    "phase one surfaces only the startup-title leaves (no source-plan gate, no field-font edge)")
  Assert.isTrue(plan:adoptResult(plan:reference("startup-title.prompt"), { entries = {} }),
    "a partial startup-title leaf adoption is recorded")
  local stillPending, stillPrerequisites = plan:request("startup-title")
  Assert.isNil(stillPending, "the root still waits for the remaining startup-title leaves")
  Assert.deepEqual(stillPrerequisites, expectedRefs, "phase one still surfaces every startup-title leaf")
end

function T.opening_scene_reference_and_selector_scoped_two_phase_request_carry_each_scene()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
  local runtime = require("portemon.runtime")
  local plan = ProductionPlan.create("heartgold")
  for sceneNumber = 1, 5 do
    Assert.deepEqual(
      plan:reference("opening-scene", { sceneNumber = sceneNumber }),
      { family = "opening-scene", selector = { sceneNumber = sceneNumber } },
      "opening-scene reference carries the sceneNumber selector"
    )
  end
  Assert.throws(function()
    plan:reference("opening-scene", { sceneNumber = 0 })
  end, "opening-scene rejects sceneNumber 0")
  Assert.throws(function()
    plan:reference("opening-scene", { sceneNumber = 6 })
  end, "opening-scene rejects sceneNumber 6")
  Assert.throws(function()
    plan:reference("opening-scene", {})
  end, "opening-scene rejects a missing sceneNumber")
  local profile = plan:profile("d" .. string.rep("8", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local byName = {}
  for _, family in ipairs(profile.families) do
    byName[family.name] = family
  end
  local root = assert(byName["opening-scene"], "the plan declares the opening-scene root recipe")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {})
  Assert.deepEqual(root.parameters, {})
  Assert.deepEqual(root.outputs, {
    manifest = { kind = "id", directory = "data/generated/startup/opening/", suffix = ".lua" },
  }, "opening-scene root owns the numbered manifest only (no marker)")
  for sceneNumber = 1, 5 do
    for _, name in ipairs(PlanRegistries.OPENING_SCENE_LEAF_NAMES[sceneNumber]) do
      Assert.isTrue(byName[name] ~= nil, "the plan declares opening-scene leaf " .. name)
      Assert.deepEqual(
        plan:reference(name),
        { family = name, selector = {} },
        "opening-scene leaf reference carries the empty selector: " .. name
      )
    end
  end
  Assert.equal(byName["opening-scene-1.layer-main-bg0"].operation, "nitro.g2d.screen")
  Assert.equal(byName["opening-scene-1.sprite-bird-seq0"].operation, "nitro.g2d.animation")
  Assert.equal(byName["opening-scene-3.town-new-bark-town"].operation, "nitro.g3d.model")
  Assert.equal(byName["opening-scene-4.particles"].operation, "nitro.spl.particles")
  for sceneNumber = 1, 5 do
    local pending, prerequisites = plan:request("opening-scene", { sceneNumber = sceneNumber })
    Assert.isNil(pending, "the opening-scene root waits for its scene leaves")
    local expectedRefs = {}
    for _, name in ipairs(PlanRegistries.OPENING_SCENE_LEAF_NAMES[sceneNumber]) do
      expectedRefs[#expectedRefs + 1] = { family = name, selector = {} }
    end
    Assert.deepEqual(
      prerequisites,
      expectedRefs,
      "phase one surfaces only scene " .. sceneNumber .. " leaves (no source-plan gate)"
    )
  end
  local firstLeaf = PlanRegistries.OPENING_SCENE_LEAF_NAMES[1][1]
  Assert.isTrue(plan:adoptResult(plan:reference(firstLeaf), { path = "x.g4im", width = 256, height = 192 }),
    "a partial opening-scene leaf adoption is recorded")
  local stillPending, stillPrerequisites = plan:request("opening-scene", { sceneNumber = 1 })
  Assert.isNil(stillPending, "the root still waits for the remaining scene 1 leaves")
  local expectedScene1 = {}
  for _, name in ipairs(PlanRegistries.OPENING_SCENE_LEAF_NAMES[1]) do
    expectedScene1[#expectedScene1 + 1] = { family = name, selector = {} }
  end
  Assert.deepEqual(stillPrerequisites, expectedScene1, "phase one still surfaces every scene 1 leaf")
end

function T.follower_interactions_reference_and_two_phase_request_carry_the_catalog_root()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local Cache = require("libs.assets.src.field.FollowerInteractionCache")
  local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
  local runtime = require("portemon.runtime")
  local plan = ProductionPlan.create("heartgold")
  Assert.deepEqual(
    plan:reference("follower-interactions"),
    { family = "follower-interactions", selector = {} },
    "follower reference carries the empty selector"
  )
  Assert.deepEqual(
    plan:reference("follower-interactions.catalog"),
    { family = "follower-interactions.catalog", selector = {} },
    "follower leaf reference carries the empty selector"
  )
  Assert.throws(function()
    plan:reference("follower-interactions", { pageId = 1 })
  end, "follower rejects a nonempty selector")
  local profile = plan:profile("d" .. string.rep("8", 64), {
    revision = 23,
    scriptApi = require("libs.script.src.Schema").API_VERSION,
    sourceDigest = runtime.info().assetContractSourceDigest,
    definitions = require("libs.assets.src.NativeAssetContract"),
  })
  local root, leaf
  for _, family in ipairs(profile.families) do
    if family.name == "follower-interactions" then
      root = family
    elseif family.name == "follower-interactions.catalog" then
      leaf = family
    end
  end
  Assert.isTrue(root ~= nil and leaf ~= nil, "the plan declares the follower leaf and root recipes")
  Assert.equal(root.operation, "emit.bundle")
  Assert.deepEqual(root.sources, {})
  Assert.deepEqual(root.parameters, {})
  Assert.equal(root.size, "normal")
  Assert.deepEqual(root.outputs, {
    catalog = { kind = "file", path = Cache.catalogPath() },
    provenance = { kind = "file", path = Cache.dir() .. "/provenance.lua" },
    marker = { kind = "file", path = Cache.markerPath() },
  })
  Assert.equal(leaf.operation, "hgss.follower_interactions")
  Assert.deepEqual(leaf.outputs, {}, "the follower leaf publishes only its result projection")
  Assert.equal(leaf.size, "normal")

  local pending, prerequisites = plan:request("follower-interactions")
  Assert.isNil(pending, "the follower root waits for its catalog leaf projection")
  Assert.deepEqual(prerequisites, { { family = "follower-interactions.catalog", selector = {} } })

  local stubCatalog = {
    schema = Cache.SCHEMA,
    version = "heartgold",
    rulesByMapSection = {},
    programs = {},
    motions = {},
    reactions = {},
    speciesClassBySpeciesId = {},
    locationNames = {},
    fashionNames = {},
  }
  for sectionId = 0, 234 do
    stubCatalog.rulesByMapSection[sectionId] = {}
  end
  for selector = 1, 14 do
    local definition = "follower_reaction_" .. selector
    stubCatalog.reactions[selector] = {
      definition = definition,
      resourceKey = FieldEffectAssetCache.definitionPath(definition),
    }
  end
  for speciesId = 1, 493 do
    stubCatalog.speciesClassBySpeciesId[speciesId] = 0
  end
  for accessoryId = 0, 99 do
    stubCatalog.fashionNames[accessoryId] = { name = "x", nameWithArticle = "x" }
  end
  Assert.isTrue(Cache.validateCatalog(stubCatalog), "the adopted stub catalog satisfies the cache contract")
  plan:adoptResult({ family = "follower-interactions.catalog", selector = {} }, {
    catalog = stubCatalog,
    nameBanks = {},
  })
  local request = assert(plan:request("follower-interactions"), "the follower root finalizes after adoption")
  local finalizeJob
  for _, job in ipairs(request.jobs) do
    if job.family == "follower-interactions" then
      finalizeJob = job
    end
  end
  finalizeJob = assert(finalizeJob, "phase two carries the follower finalizer job")
  local dependsFamilies = {}
  for _, dependency in ipairs(finalizeJob.depends) do
    dependsFamilies[dependency.family] = true
  end
  Assert.isTrue(dependsFamilies["follower-interactions.catalog"], "the finalizer depends on its leaf")
  Assert.isTrue(dependsFamilies["field-effects"], "the finalizer depends on the field-effects edge")
  local expectedReferences = {}
  for selector = 1, 14 do
    expectedReferences[#expectedReferences + 1] =
      FieldEffectAssetCache.definitionPath("follower_reaction_" .. selector)
  end
  table.sort(expectedReferences)
  Assert.deepEqual(
    finalizeJob.finalize.references,
    expectedReferences,
    "the finalizer references the reaction definitions it names"
  )
  local roles = {}
  for _, record in ipairs(finalizeJob.finalize.records) do
    roles[record.role] = record.kind
  end
  Assert.equal(roles.catalog, "lua")
  Assert.equal(roles.provenance, "lua")
  Assert.equal(roles.marker, "bytes")
end

function T.battle_scene_effect_references_are_demand_only_and_two_phase()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local scenePending, scenePrerequisites = plan:request("battle-scene", { sceneKey = "general/grass/day" })
  Assert.isNil(scenePending, "the scene root waits for its leaf and the baseline global edge")
  Assert.deepEqual(scenePrerequisites, {
    plan:reference("battle-presentation"),
    plan:reference("battle-scene.program", { sceneKey = "general/grass/day" }),
  }, "scene phase one surfaces the global edge and the scene leaf")
  local effectPending, effectPrerequisites = plan:request("battle-effect", { effectKey = "POUND" })
  Assert.isNil(effectPending, "the effect root waits for its leaf and the baseline global edge")
  Assert.deepEqual(effectPrerequisites, {
    plan:reference("battle-presentation"),
    plan:reference("battle-effect.program", { effectKey = "POUND" }),
  }, "effect phase one surfaces the global edge and the effect leaf")
  Assert.throws(function()
    plan:request("battle-scene", { sceneKey = "general/grass/bogus" })
  end, "an unknown scene key is rejected by the plan")
  Assert.throws(function()
    plan:request("battle-effect", { effectKey = "NO_SUCH_EFFECT" })
  end, "an unknown effect key is rejected by the plan")
  Assert.isTrue(plan:adopt("source-plan", discoveredSourcePlan()))
  Assert.isTrue(plan:adopt("mon-layout", {
    iconPageIds = { 0 }, portraitPageIds = { 3 },
    iconPageMarkers = { "mon-cache-v5:" .. string.rep("b", 40) .. ":" .. string.rep("c", 40) },
    iconPageCombos = { { { naix = 1, palette = 0 } } },
    portraitPageMarkers = { "mon-cache-v5:" .. string.rep("b", 40) .. ":" .. string.rep("d", 40) },
    portraitPageCombos = { { { archiveId = 0, characterMemberId = 10, paletteMemberId = 20 } } },
  }))
  local roots = plan:scopes()
  Assert.isTrue(type(roots) == "table", "scopes become available after both inventories")
  local demandFamilies = {
    ["battle-scene"] = true, ["battle-scene.program"] = true,
    ["battle-effect"] = true, ["battle-effect.program"] = true,
  }
  for _, ref in ipairs(roots.complete) do
    Assert.isTrue(demandFamilies[ref.family] == nil, "scenes/effects stay out of complete scope: " .. ref.family)
  end
  for _, milestone in ipairs(roots.milestones) do
    for _, ref in ipairs(milestone.roots or {}) do
      Assert.isTrue(demandFamilies[ref.family] == nil, "scenes/effects stay out of milestones: " .. ref.family)
    end
  end
end

function T.typed_result_adoption_is_keyed_idempotent_and_conflict_checked()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local ref = plan:reference("audio-catalog")
  Assert.isNil(plan:adoptedResult(ref), "no result is adopted before lookup")
  Assert.isTrue(plan:adoptResult(ref, { marker = "audio-cache-v1:synthetic" }))
  Assert.isTrue(plan:adoptResult(ref, { marker = "audio-cache-v1:synthetic" }),
    "equal typed result re-adoption is idempotent")
  Assert.deepEqual(plan:adoptedResult(ref), { marker = "audio-cache-v1:synthetic" })
  local adopted = plan:adoptedResult(ref)
  adopted.marker = "mutated"
  Assert.deepEqual(plan:adoptedResult(ref), { marker = "audio-cache-v1:synthetic" },
    "adopted results are detached copies")
  local ok, err = pcall(function()
    plan:adoptResult(ref, { marker = "audio-cache-v1:different" })
  end)
  Assert.isFalse(ok, "conflicting typed result adoption is rejected")
  Assert.isTrue(tostring(err):find("conflicting"), "conflict names the adoption")
  Assert.deepEqual(plan:adoptedResult(ref), { marker = "audio-cache-v1:synthetic" },
    "a rejected conflict preserves the adopted result")
  local other = plan:reference("message-bank", { bankId = 3 })
  Assert.isTrue(plan:adoptResult(other, { width = 640, height = 320 }))
  Assert.deepEqual(plan:adoptedResult(other), { width = 640, height = 320 })
  Assert.isNil(plan:adoptedResult(plan:reference("message-bank", { bankId = 9 })),
    "results key by canonical job reference")
end

function T.profile_digest_inputs_match_the_retired_digest_owners()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local MapSources = require("romdump.src.config.MapSources")
  local FieldMessages = require("romdump.src.config.FieldMessages")
  local AudioSources = require("romdump.src.config.AudioSources")
  local StdScriptCatalog = require("romdump.src.catalog.hgss.std_script_catalog")
  local ScriptMembers = require("romdump.src.catalog.hgss.script_members")
  local ScriptCommands = require("romdump.src.catalog.hgss.script_commands")
  local OldMapCatalog = require("romdump.src.digest.map.MapCatalog")
  local OldFieldMessageCompiler = require("romdump.src.digest.ui.FieldMessageCompiler")
  local OldFieldMapDataCompiler = require("romdump.src.digest.field.FieldMapDataCompiler")
  local OldScriptCompiler = require("romdump.src.digest.script.ScriptCompiler")
  local OldAudioCompiler = require("romdump.src.digest.audio.AudioCompiler")
  local OldMovement = require("romdump.src.digest.field.HgssObjectMovement")
  Assert.equal(MapSources.catalog.VERSION, OldMapCatalog.VERSION, "map catalog version is preserved")
  Assert.deepEqual(MapSources.supportedMapIds(), OldFieldMapDataCompiler.supportedMapIds(),
    "supported map ids match the retired compiler enumeration")
  local fullMaps = {}
  for record in MapSources.catalog.all() do
    fullMaps[#fullMaps + 1] = record
  end
  Assert.deepEqual(FieldMessages.requiredBankIds(fullMaps, ScriptMembers.banks),
    OldFieldMessageCompiler.requiredBankIds(),
    "required message bank set matches the retired compiler enumeration")
  Assert.equal(AudioSources.sdatPath, OldAudioCompiler.SOURCE_PATH, "SDAT source path is preserved")
  Assert.equal(StdScriptCatalog.version, OldScriptCompiler.stdCatalogVersion(), "std catalog version is preserved")
  Assert.equal(ScriptCommands.version, OldScriptCompiler.commandCatalogVersion(),
    "command catalog version is preserved")
  Assert.equal(ScriptMembers.version, OldScriptCompiler.memberBanksVersion(), "member banks version is preserved")
  local movementNames = {}
  for _, row in ipairs(MapSources.objectMovementTypes) do
    movementNames[row.id + 1] = row.value
  end
  Assert.deepEqual(movementNames, OldMovement.SOURCE_TYPES, "movement type names match the retired selector table")
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local profile = ProductionPlan.create(versionId):profile("d" .. string.rep("1", 64), {
      revision = 23,
      scriptApi = 1,
      sourceDigest = "synthetic",
      definitions = {},
    })
    local sourcePlan = profile.families[1]
    Assert.equal(sourcePlan.name, "source-plan")
    Assert.equal(sourcePlan.sources.sound.path, OldAudioCompiler.SOURCE_PATH)
    Assert.deepEqual(sourcePlan.parameters.messageBankIds, OldFieldMessageCompiler.requiredBankIds(),
      versionId .. " profile carries the full required bank set")
    Assert.deepEqual(sourcePlan.parameters.mapDataIds, OldFieldMapDataCompiler.supportedMapIds(),
      versionId .. " profile carries the supported map ids")
    local expectedMaps = {}
    for record in OldMapCatalog.all() do
      expectedMaps[#expectedMaps + 1] = {
        id = record.id,
        symbol = record.symbol,
        mapCode = record.mapCode,
        matrixMemberId = record.matrixMemberId,
        areaDataMemberId = record.areaDataMemberId,
        mapSection = record.mapSection,
        mapSectionNativeId = record.mapSectionNativeId,
        followMode = record.followMode,
      }
    end
    Assert.deepEqual(sourcePlan.parameters.mapCatalog, expectedMaps,
      versionId .. " profile carries the projected map catalog")
    Assert.deepEqual(sourcePlan.parameters.stdScriptCatalog.groups, StdScriptCatalog.groups)
    Assert.equal(sourcePlan.parameters.scriptConfig.commandCatalog, OldScriptCompiler.commandCatalogVersion())
    Assert.equal(sourcePlan.parameters.scriptConfig.stdCatalog, OldScriptCompiler.stdCatalogVersion())
    Assert.equal(sourcePlan.parameters.scriptConfig.memberBanks, OldScriptCompiler.memberBanksVersion())
  end
end

function T.forced_rebuild_refs_expand_root_to_own_leaves_only()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")
  local plan = ProductionPlan.create("heartgold")
  local function familiesOf(refs)
    local names = {}
    for _, ref in ipairs(refs) do
      names[ref.family] = true
    end
    return names
  end
  local martRefs = plan:forcedRebuildRefs(plan:reference("mart"))
  Assert.deepEqual(martRefs[1], plan:reference("mart"), "forced rebuild lists the root first")
  local martLeaves = {}
  for i = 2, #martRefs do
    martLeaves[#martLeaves + 1] = martRefs[i]
  end
  Assert.deepEqual(martLeaves, PlanRegistries.martLeafRefs(plan),
    "mart forced rebuild expands to exactly its own leaves")
  local martFamilies = familiesOf(martRefs)
  for _, shared in ipairs({ "field-font", "items", "mon-catalog", "message-bank", "audio-catalog" }) do
    Assert.isNil(martFamilies[shared], "mart forced rebuild never omits shared prerequisite " .. shared)
  end
  local sceneRefs = plan:forcedRebuildRefs(plan:reference("battle-scene", { sceneKey = "general/grass/day" }))
  Assert.deepEqual(sceneRefs, {
    plan:reference("battle-scene", { sceneKey = "general/grass/day" }),
    plan:reference("battle-scene.program", { sceneKey = "general/grass/day" }),
  }, "battle-scene forced rebuild omits only its program leaf, not shared battle-presentation")
  local effectRefs = plan:forcedRebuildRefs(plan:reference("battle-effect", { effectKey = "POUND" }))
  Assert.deepEqual(effectRefs, {
    plan:reference("battle-effect", { effectKey = "POUND" }),
    plan:reference("battle-effect.program", { effectKey = "POUND" }),
  }, "battle-effect forced rebuild omits only its program leaf")
  local pageRefs = plan:forcedRebuildRefs(plan:reference("mon-icon-page", { pageId = 0 }))
  Assert.deepEqual(pageRefs, {
    plan:reference("mon-icon-page", { pageId = 0 }),
    plan:reference("mon-icon-page.pack", { pageId = 0 }),
  }, "mon page forced rebuild omits only its pack leaf")
  local itemRefs = plan:forcedRebuildRefs(plan:reference("items"))
  Assert.deepEqual(itemRefs, { plan:reference("items") }, "a leafless root omits only itself")
  local ballRow = PlanRegistries.ballRows()[1]
  local ballRefs = plan:forcedRebuildRefs(plan:reference("battle-ball", { itemKey = ballRow.itemKey }))
  Assert.equal(#ballRefs, #PlanRegistries.ballLeafRefs(plan, { itemKey = ballRow.itemKey }) + 1,
    "battle-ball forced rebuild expands to its configured leaves")
  local trainerClass = require("romdump.src.build.recipes.Battle").trainerPictureClassRows()[1]
  local trainerRefs = plan:forcedRebuildRefs(plan:reference("battle-trainer-picture",
    { side = trainerClass.side, classKey = trainerClass.classKey }))
  local framesRef, paletteRef = PlanRegistries.trainerPictureLeafRefs(plan,
    { side = trainerClass.side, classKey = trainerClass.classKey })
  Assert.deepEqual(trainerRefs, {
    plan:reference("battle-trainer-picture", { side = trainerClass.side, classKey = trainerClass.classKey }),
    framesRef,
    paletteRef,
  }, "trainer picture forced rebuild omits only its two leaves")
  local profile = plan:profile("d" .. string.rep("1", 64), {
    revision = 23,
    scriptApi = 1,
    sourceDigest = "synthetic",
    definitions = {},
  })
  local profileFamilies = {}
  for _, family in ipairs(profile.families) do
    profileFamilies[family.name] = true
  end
  for _, rootKind in ipairs({ "mart", "pc", "field-ui", "party" }) do
    for _, ref in ipairs(plan:forcedRebuildRefs(plan:reference(rootKind))) do
      Assert.isTrue(profileFamilies[ref.family] == true or ref.family == rootKind,
        rootKind .. " forced leaf " .. ref.family .. " is in the configured profile")
    end
  end
end

function T.validate_dispatches_to_recipe_validators_over_cached_payloads()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local plan = ProductionPlan.create("heartgold")
  local function fakeCache(files)
    return {
      read = function(_, path)
        local value = files[path]
        if type(value) == "string" then
          return value
        end
        return nil
      end,
      exists = function(_, path)
        return files[path] ~= nil
      end,
      loadLua = function(_, path)
        local value = files[path]
        if type(value) == "table" then
          return value
        end
        return nil
      end,
      loadModule = function(_, path)
        local value = files[path]
        if type(value) == "table" then
          return value
        end
        return nil
      end,
    }
  end
  local empty = fakeCache({})
  for _, ref in ipairs({
    plan:reference("field-camera"),
    plan:reference("items"),
    plan:reference("message-bank", { bankId = 3 }),
    plan:reference("audio-bank", { bankId = 2 }),
    plan:reference("audio-catalog"),
    plan:reference("battle-effect", { effectKey = "POUND" }),
    plan:reference("startup-loader"),
    plan:reference("mon-catalog"),
    plan:reference("script-summary"),
  }) do
    local ok, diagnostic = plan:validate(empty, ref)
    Assert.isFalse(ok, ref.family .. " audit rejects an empty cache")
    Assert.isTrue(type(diagnostic) == "string" and diagnostic ~= "",
      ref.family .. " audit names its failure")
  end
  local sourcePlanOk, sourcePlanDiagnostic = plan:validate(empty, plan:reference("source-plan"))
  Assert.isFalse(sourcePlanOk, "source-plan has no auditable cache payload")
  Assert.isTrue(sourcePlanDiagnostic:find("no cache payload", 1, true) ~= nil,
    "source-plan audit explains the missing payload")
  local leafOk, leafDiagnostic = plan:validate(empty, plan:reference("field-ui-start-menu-main"))
  Assert.isFalse(leafOk, "leaf families carry no audit validator")
  Assert.isTrue(leafDiagnostic:find("no audit validator", 1, true) ~= nil,
    "leaf audit diagnostic names the missing validator")
  local FieldCameraCache = require("libs.assets.src.field.FieldCameraCache")
  local cameraCache = fakeCache({
    [FieldCameraCache.markerPath()] = "camera-marker",
    [FieldCameraCache.profilesPath()] = "profiles",
    [FieldCameraCache.provenancePath()] = "provenance",
  })
  Assert.isTrue(plan:validate(cameraCache, plan:reference("field-camera")) == true,
    "field-camera audit passes over consistent cached payloads")
  local MonCache = require("libs.assets.src.MonCache")
  local monCache = fakeCache({
    [MonCache.catalogMarkerPath()] = "catalog-marker",
    [MonCache.catalogPath()] = "catalog",
  })
  Assert.isTrue(plan:validate(monCache, plan:reference("mon-catalog")) == true,
    "mon-catalog audit passes over consistent cached payloads")
  local EasyChatCache = require("libs.assets.src.EasyChatCache")
  local chatCache = fakeCache({
    [EasyChatCache.dataMarkerPath()] = "data-marker",
    [EasyChatCache.catalogPath()] = { schema = EasyChatCache.CATALOG_SCHEMA },
    [EasyChatCache.provenancePath("data")] = { schema = 1 },
  })
  Assert.isTrue(plan:validate(chatCache, plan:reference("easy-chat-data")) == true,
    "easy-chat-data audit passes over consistent cached payloads")
  local ScriptCache = require("libs.assets.src.ScriptCache")
  local generation = string.rep("a", 40)
  local scriptBundle = {
    schema = ScriptCache.MEMBER_SCHEMA,
    scripts = {
      { id = "common.foo", metadata = { generated = true } },
      { id = "common.bar", metadata = { generated = true } },
    },
    direct = {
      [0] = { audioSequences = {}, scriptTargets = {}, assetNeeds = {} },
      [1] = { audioSequences = {}, scriptTargets = {}, assetNeeds = {} },
    },
    coverage = {
      source = {},
      opcodes = {},
      totals = { members = 1, scripts = 2 },
      scripts = {
        { publicId = "common.foo", sourceId = "hgss.scr_seq.0003.000" },
        { publicId = "common.bar", sourceId = "hgss.scr_seq.0003.001" },
      },
    },
  }
  local scriptCache = fakeCache({
    [ScriptCache.activeIndexPath()] = {
      schema = ScriptCache.INDEX_SCHEMA,
      generation = generation,
      marker = "script-marker",
      resources = {
        { id = "common.bar", member = 3, scriptIndex = 1 },
        { id = "common.foo", member = 3, scriptIndex = 0 },
      },
      memberAudioSequences = { ["3"] = {} },
      memberAssetNeeds = { ["3"] = {} },
    },
    [ScriptCache.memberPath(generation, 3)] = scriptBundle,
  })
  Assert.isTrue(plan:validate(scriptCache, plan:reference("script-member", { memberId = 3 })) == true,
    "script-member audit reconstructs the plan from the active index")
  Assert.isTrue(plan:validate(scriptCache, plan:reference("script-summary")) == true,
    "script-summary audit passes over consistent cached bundles")
  local corruptCache = fakeCache({
    [ScriptCache.activeIndexPath()] = scriptCache:loadLua(ScriptCache.activeIndexPath()),
    [ScriptCache.memberPath(generation, 3)] = {
      schema = ScriptCache.MEMBER_SCHEMA,
      scripts = {},
      direct = {},
      coverage = {},
    },
  })
  local corruptOk, corruptDiagnostic = plan:validate(corruptCache, plan:reference("script-member", { memberId = 3 }))
  Assert.isFalse(corruptOk, "script-member audit rejects a corrupt bundle")
  Assert.isTrue(type(corruptDiagnostic) == "string", "corrupt script audit names its failure")
end

function T.forced_rebuild_expansion_omits_root_and_own_leaves_only()
  local ProductionPlan = require("romdump.src.build.ProductionPlan")
  local ref = function(family)
    return { family = family, selector = {} }
  end
  local jobs = {
    { family = "root", selector = {}, depends = { ref("leaf-a"), ref("leaf-b") } },
    { family = "leaf-a", selector = {}, depends = { ref("shared") } },
    { family = "leaf-b", selector = {}, depends = { ref("shared") } },
    { family = "shared", selector = {}, depends = {} },
  }
  Assert.deepEqual(ProductionPlan.expandForcedRebuild(jobs, { ref("root") }), {
    ref("leaf-a"),
    ref("leaf-b"),
    ref("root"),
  }, "forcing a root omits the root and its own leaves, never shared transitive dependencies")
  Assert.deepEqual(ProductionPlan.expandForcedRebuild(jobs, { ref("leaf-a") }), {
    ref("leaf-a"),
    ref("shared"),
  }, "forcing a leaf omits the leaf and its direct dependencies only")
  Assert.deepEqual(ProductionPlan.expandForcedRebuild(jobs, { ref("root"), ref("leaf-a") }), {
    ref("leaf-a"),
    ref("leaf-b"),
    ref("root"),
    ref("shared"),
  }, "overlapping forced rebuilds deduplicate and still omit each forced job's direct dependencies")
  local ok, err = pcall(function()
    ProductionPlan.expandForcedRebuild(jobs, { ref("absent") })
  end)
  Assert.isFalse(ok, "forcing a job outside the request graph is rejected")
  Assert.isTrue(tostring(err):find("absent", 1, true) ~= nil, "the rejection names the unknown job")
end

return { metadata = { capabilities = {} }, tests = T }
