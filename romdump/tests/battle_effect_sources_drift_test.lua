-- The hgss.battle_effect operation receives the animation source
-- tables as its effectSources parameter from the Battle recipe, so
-- the Lua catalogs are the single copy. This suite asserts the recipe
-- actually passes every table the native resolvers read, deep-equal
-- to the catalogs that own the values.

local Assert = require("tests.support.Assert")

local T = {}

local function expectedSources()
  local BAS = require("romdump.src.config.BattleAnimationSources")
  local BPS = require("romdump.src.config.BattlePresentationSources")
  local sources = {}
  for _, field in ipairs({
    "ANIMATION_NARCS",
    "BACKGROUND_MEMBER_ROWS",
    "BATTLER_PICTURE_TARGETS",
    "CONFIGURED_SPRITE_TASK_COUNT",
    "DISPATCH_ENTRIES",
    "DISPATCH_EXTENT_BYTES",
    "EFFECT_SOUND_BANKS",
    "EMITTER_AXIS_BASE",
    "EMITTER_AXIS_MODE1",
    "EMITTER_AXIS_MODE10",
    "EMITTER_AXIS_MODE12",
    "EMITTER_AXIS_MODE14",
    "EMITTER_AXIS_MODE16",
    "EMITTER_AXIS_MODE18",
    "EMITTER_AXIS_MODE20",
    "EMITTER_AXIS_MODE8",
    "EMITTER_AXIS_POSITIONS",
    "EMITTER_AXIS_ROWS",
    "EMITTER_CAMERA_ANGLES",
    "EMITTER_OFFSET_X",
    "EMITTER_OFFSET_Y",
    "EMITTER_PLACEMENTS",
    "EMITTER_POSITIONS_MODE30",
    "EMITTER_POSITIONS_MODE31",
    "EMITTER_POSITIONS_MODE32",
    "HANDLER_LABELS",
    "LOWER_NARC",
    "MOVE_NARC",
    "OBJECT_WINDOW_BG_ROWS",
    "PARTICLE_RESOURCES",
    "PARTICLE_SOURCE_INPUTS",
    "SCENE_NARC",
    "SIDE_MASK_BRANCHES",
    "SOURCE_INPUTS",
    "SPRITE_EFFECT_MODES",
    "SUPPORTING_OVERLAYS",
    "TRANSITION_NARC",
    "VISUAL_TASK_KINDS",
    "VISUAL_UPDATE_KINDS",
    "provenance",
  }) do
    sources["BAS." .. field] = BAS[field]
  end
  for _, field in ipairs({
    "FEEDBACK_DISPLAY_POLICY",
    "MAIN_OBJ_PALETTE_BASE",
    "MANAGED_SPRITE_SLOT_BY_ROLE",
    "MANAGED_SPRITE_TEMPLATE_SLOTS",
  }) do
    sources["BPS." .. field] = BPS[field]
  end
  sources["MON.moveKeys"] = require("romdump.src.config.MonSources").moveKeys
  sources["SNDSEQ.byId"] = require("romdump.src.catalog.hgss.sndseq").byId
  for _, field in ipairs({
    "BATTLER_PARTICLE_CANDIDATES",
    "BATTLER_POSITION_BY_INDEX",
    "BATTLER_POSITION_INDEX",
    "CONFIGURED_SPRITE_PARAMETERS",
    "CONFIGURED_SPRITE_TASKS",
    "NON_MOVE_ANIMATION_ROOTS",
    "PARTICLE_ACTION_PROFILES",
  }) do
    sources["UP." .. field] = BAS[field]
  end
  return sources
end

function T.recipe_passes_the_effect_source_tables()
  local Battle = require("romdump.src.build.recipes.Battle")
  local parameters = Battle.battleEffectParameters({ id = "heartgold" })
  local passed = assert(parameters.effectSources, "recipe passes no effectSources parameter")
  Assert.deepEqual(expectedSources(), passed, "effectSources")
  Assert.isTrue(
    type(passed["BAS.SOURCE_INPUTS"]) == "table" and passed["BAS.SOURCE_INPUTS"][45] ~= nil,
    "effectSources carries the source-input definitions"
  )
  Assert.isTrue(
    type(passed["BAS.HANDLER_LABELS"][1]) == "string",
    "effectSources carries the handler labels"
  )
end

return {
  metadata = {
    capabilities = {},
  },
  tests = T,
}
