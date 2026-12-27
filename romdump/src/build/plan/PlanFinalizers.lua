-- Finalize payload builders: one per emit.bundle family. Each reads its
-- committed dependencies through the injected reader (`result`, `field`,
-- `count`, `leaf`, `inventory`, `bytes`) and returns `{records, references}`.

local Checkpoint = require("romdump.src.build.Checkpoint")
local MonCache = require("libs.assets.src.MonCache")
local PlanRegistries = require("romdump.src.build.plan.PlanRegistries")

local builders = {}

-- Whole results of the named leaf families, keyed by family.
local function results(plan, reader, names)
  local byName = {}
  for _, name in ipairs(names) do
    byName[name] = reader.result(plan:reference(name))
  end
  return byName
end

local function resultsOfRefs(reader, refs)
  local byName = {}
  for _, ref in ipairs(refs) do
    byName[ref.family] = reader.result(ref)
  end
  return byName
end

-- A root whose payload is built from its named leaf results alone.
---@param module string recipe module path
---@param builder string builder function name in that module
---@param names string[] leaf families
---@param extra? fun(plan: ProductionPlanInstance, ref: table<string, unknown>): unknown trailing argument
---@return fun(plan: ProductionPlanInstance, ref: table<string, unknown>, reader: table<string, function>): table<string, unknown>
local function fromLeaves(module, builder, names, extra)
  local function build(plan, ref, reader)
    local recipes = require(module)
    if extra == nil then
      return recipes[builder](results(plan, reader, names))
    end
    return recipes[builder](results(plan, reader, names), extra(plan, ref))
  end
  return build
end

local function versionId(plan)
  return plan.version.id
end

local MENUS = "romdump.src.build.recipes.Menus"
local FIELD = "romdump.src.build.recipes.Field"
local STARTUP = "romdump.src.build.recipes.Startup"
local BATTLE = "romdump.src.build.recipes.Battle"

builders["mart"] = fromLeaves(MENUS, "buildMartFinalize", PlanRegistries.MART_REQUIRED_NAMES)
builders["field-entry"] = fromLeaves(FIELD, "buildFieldEntryFinalize", PlanRegistries.FIELD_ENTRY_REQUIRED_NAMES)
builders["field-move-cut-in-banner"] =
  fromLeaves(FIELD, "buildFieldMoveCutInBannerFinalize", PlanRegistries.CUT_IN_BANNER_REQUIRED_NAMES)
builders["field-font"] = fromLeaves(FIELD, "buildFieldFontFinalize", PlanRegistries.FIELD_FONT_LEAF_NAMES)
local function finalizeFieldWeather()
  return require(FIELD).buildFieldWeatherFinalize()
end
builders["field-weather"] = finalizeFieldWeather
local function finalizeSpawns()
  return require(FIELD).buildSpawnsFinalize()
end
builders["spawns"] = finalizeSpawns
local function finalizeFieldEffects(plan, _, reader)
  return require(FIELD).buildFieldEffectsFinalize(reader, versionId(plan))
end
builders["field-effects"] = finalizeFieldEffects
local function finalizeFollowerInteractions(_, _, reader)
  return require(FIELD).buildFollowerInteractionsFinalize(reader)
end
builders["follower-interactions"] = finalizeFollowerInteractions
local function finalizeActors(_, _, reader)
  return require(FIELD).buildActorsFinalize(reader)
end
builders["actors"] = finalizeActors
local function finalizeFieldUi(plan, _, reader)
  local byName = {}
  for _, name in ipairs(PlanRegistries.FIELD_UI_REQUIRED_NAMES) do
    byName[name] = reader.result(PlanRegistries.fieldUiRequiredRef(plan, name))
  end
  return require(FIELD).buildFieldUiFinalize(byName)
end
builders["field-ui"] = finalizeFieldUi

local function finalizeNewGameInit(plan, _, reader)
  local name = PlanRegistries.NEW_GAME_INIT_LEAF_NAME
  return require(STARTUP).buildNewGameInitFinalize(results(plan, reader, { name }), versionId(plan))
end
builders["new-game-init"] = finalizeNewGameInit
local function finalizeStartupLoader(plan, _, reader)
  local name = PlanRegistries.STARTUP_LOADER_LEAF_NAME
  return require(STARTUP).buildStartupLoaderFinalize(
    results(plan, reader, { name }),
    versionId(plan),
    plan._generationId
  )
end
builders["startup-loader"] = finalizeStartupLoader
local function finalizeIntro(plan, _, reader)
  return require(STARTUP).buildIntroFinalize(results(plan, reader, PlanRegistries.INTRO_LEAF_NAMES), versionId(plan))
end
builders["intro"] = finalizeIntro
builders["ending"] = fromLeaves(STARTUP, "buildEndingFinalize", PlanRegistries.ENDING_LEAF_NAMES)
builders["starter-choice"] = fromLeaves(STARTUP, "buildStarterChoiceFinalize", PlanRegistries.STARTER_CHOICE_LEAF_NAMES)
local function finalizeStartupTitle(plan, _, reader)
  return require(STARTUP).buildStartupTitleFinalize(
    results(plan, reader, PlanRegistries.STARTUP_TITLE_LEAF_NAMES),
    versionId(plan)
  )
end
builders["startup-title"] = finalizeStartupTitle
local function finalizeOpeningScene(plan, ref, reader)
  local byName = resultsOfRefs(reader, PlanRegistries.openingSceneLeafRefs(plan, ref.selector))
  return require(STARTUP).buildOpeningSceneFinalize(
    byName,
    versionId(plan),
    ref.selector.sceneNumber,
    plan._generationId
  )
end
builders["opening-scene"] = finalizeOpeningScene

builders["move-icons"] = fromLeaves(MENUS, "buildMoveIconsFinalize", PlanRegistries.MOVE_ICON_REQUIRED_NAMES)
builders["bank"] = fromLeaves(MENUS, "buildBankFinalize", PlanRegistries.BANK_REQUIRED_NAMES)
builders["alph-inscription"] =
  fromLeaves(MENUS, "buildAlphInscriptionFinalize", PlanRegistries.ALPH_INSCRIPTION_REQUIRED_NAMES)
builders["alph-puzzle"] = fromLeaves(MENUS, "buildAlphPuzzleFinalize", PlanRegistries.ALPH_PUZZLE_REQUIRED_NAMES)
builders["berry-pots"] =
  fromLeaves(MENUS, "buildBerryPotsFinalize", PlanRegistries.BERRY_POTS_REQUIRED_NAMES, versionId)
builders["bug-contest-swap"] =
  fromLeaves(MENUS, "buildBugContestSwapFinalize", PlanRegistries.BUG_CONTEST_SWAP_REQUIRED_NAMES, versionId)
builders["unown-report"] = fromLeaves(MENUS, "buildUnownReportFinalize", PlanRegistries.UNOWN_REPORT_REQUIRED_NAMES)
builders["voltorb-flip"] =
  fromLeaves(MENUS, "buildVoltorbFlipFinalize", PlanRegistries.VOLTORB_FLIP_REQUIRED_NAMES, versionId)
builders["safari-object-models"] =
  fromLeaves(MENUS, "buildSafariObjectModelsFinalize", PlanRegistries.SAFARI_OBJECT_MODEL_REQUIRED_NAMES)
builders["safari-decoration"] =
  fromLeaves(MENUS, "buildSafariDecorationFinalize", PlanRegistries.SAFARI_DECORATION_REQUIRED_NAMES)
local function finalizeSafariAreaCustomizer(plan, _, reader)
  local byName = results(plan, reader, PlanRegistries.SAFARI_AREA_CUSTOMIZER_REQUIRED_NAMES)
  local mainBytes = reader.bytes(assert(byName["safari-area-customizer.screen-main"].path))
  return require(MENUS).buildSafariAreaCustomizerFinalize(byName, mainBytes)
end
builders["safari-area-customizer"] = finalizeSafariAreaCustomizer
local function finalizePokewalker(plan, _, reader)
  local Menus = require(MENUS)
  local byName = results(plan, reader, PlanRegistries.POKEWALKER_REQUIRED_NAMES)
  local fingerprints = {}
  for _, combo in ipairs(Menus.pokewalkerFingerprintSelections()) do
    local ref = plan:reference("pokewalker.icon-fingerprint", { naix = combo.naix, palette = combo.palette })
    fingerprints[combo.naix .. ":" .. combo.palette] = MonCache.iconAppearanceHash(reader.field(ref, { "framePixels" }))
    Checkpoint.here()
  end
  return Menus.buildPokewalkerFinalize(byName, versionId(plan), fingerprints)
end
builders["pokewalker"] = finalizePokewalker
builders["apricorn-box"] = fromLeaves(MENUS, "buildApricornFinalize", PlanRegistries.APRICORN_REQUIRED_NAMES)
builders["party"] = fromLeaves(MENUS, "buildPartyFinalize", PlanRegistries.PARTY_REQUIRED_NAMES)
local function finalizePc(plan, _, reader)
  return require(MENUS).buildPcFinalize(
    results(plan, reader, PlanRegistries.PC_REQUIRED_NAMES),
    reader.inventory("source-plan")
  )
end
builders["pc"] = finalizePc
builders["easy-chat"] = fromLeaves(MENUS, "buildEasyChatFinalize", PlanRegistries.EASY_CHAT_LEAF_NAMES, versionId)
local function finalizePokedex(plan, _, reader)
  local byName = results(plan, reader, { "pokedex-data" })
  for _, ref in ipairs(PlanRegistries.pokedexLeafRefs(plan)) do
    byName[ref.family] = reader.result(ref)
  end
  return require(MENUS).buildPokedexFinalize(byName, versionId(plan))
end
builders["pokedex"] = finalizePokedex
builders["pokegear"] = fromLeaves(MENUS, "buildPokegearFinalize", PlanRegistries.POKEGEAR_REQUIRED_NAMES, versionId)
builders["bag"] = fromLeaves(MENUS, "buildBagFinalize", PlanRegistries.BAG_REQUIRED_NAMES)
local function finalizePokemonCare(plan, _, reader)
  return require("romdump.src.build.recipes.Items").buildPokemonCareFinalize(
    results(plan, reader, PlanRegistries.careLeafNamesFor(versionId(plan))),
    plan.version
  )
end
builders["pokemon-care"] = finalizePokemonCare

local function finalizeBattleTrainerPicture(plan, ref, reader)
  local framesRef, paletteRef = PlanRegistries.trainerPictureLeafRefs(plan, ref.selector)
  return require(BATTLE).buildBattleTrainerPictureFinalize(
    ref.selector,
    reader.result(framesRef),
    reader.result(paletteRef),
    plan.version.sha1,
    versionId(plan)
  )
end
builders["battle-trainer-picture"] = finalizeBattleTrainerPicture
local function finalizeBattleBall(plan, ref, reader)
  return require(BATTLE).buildBattleBallFinalize(ref.selector, reader, plan.version.sha1, versionId(plan))
end
builders["battle-ball"] = finalizeBattleBall
local function finalizeBattleEffect(plan, ref, reader)
  return require(BATTLE).buildBattleEffectFinalize(
    ref.selector,
    reader,
    plan:reference("battle-effect.program", { effectKey = ref.selector.effectKey })
  )
end
builders["battle-effect"] = finalizeBattleEffect
local function finalizeBattleScene(plan, ref, reader)
  return require(BATTLE).buildBattleSceneFinalize(
    ref.selector,
    reader,
    plan:reference("battle-scene.program", { sceneKey = ref.selector.sceneKey })
  )
end
builders["battle-scene"] = finalizeBattleScene
local function finalizeBattleEvolution(plan, _, reader)
  local byName = resultsOfRefs(reader, PlanRegistries.evolutionLeafRefs(plan))
  return require(BATTLE).buildBattleEvolutionFinalize(
    byName["battle-evolution.main"],
    byName["battle-evolution.sub"],
    byName["battle-evolution.menu"],
    byName["battle-evolution.cursor-idle"],
    byName["battle-evolution.cursor-select"],
    byName["battle-evolution.text-palette"],
    byName["battle-evolution.particles"],
    plan.version.sha1,
    versionId(plan)
  )
end
builders["battle-evolution"] = finalizeBattleEvolution
local function finalizeBattlePresentation(plan, _, reader)
  return require(BATTLE).buildBattleGlobalFinalize(
    resultsOfRefs(reader, PlanRegistries.battleGlobalLeafRefs(plan)),
    plan.version.sha1,
    versionId(plan)
  )
end
builders["battle-presentation"] = finalizeBattlePresentation

local function finalizeMonSummary(plan, _, reader)
  return require("romdump.src.build.recipes.Mons").buildMonSummaryFinalize(
    reader.inventory("mon-layout"),
    versionId(plan)
  )
end
builders["mon-summary"] = finalizeMonSummary
local function finalizeSummary(plan, _, reader)
  return require("romdump.src.build.recipes.Mons").buildSummaryFinalize(
    results(plan, reader, PlanRegistries.SUMMARY_LEAF_NAMES),
    reader.result(plan:reference("mon-catalog")),
    reader.inventory("mon-layout")
  )
end
builders["summary"] = finalizeSummary

return { builders = builders }
