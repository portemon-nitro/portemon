-- Runtime composition for the directional entrance field effect. This keeps
-- generated-asset loading and lifecycle rebinding outside FieldRuntime's large
-- boot closure while leaving the effect state itself pure and engine-owned.

local FieldEffectAssetCache = require("libs.assets.src.field.FieldEffectAssetCache")
local FieldEntranceIndicator = require("libs.hgss.src.transition.FieldEntranceIndicator")
local ModelAsset = require("libs.assets.src.model.ModelAsset")
local Contract = require("libs.assets.src.DerivedAssetContract")

local M = {}

function M.load(cacheFs)
  local index = assert(
    cacheFs:loadLua(FieldEffectAssetCache.indexPath()),
    "field-effect cache is cold -- run `scripts/buildcache.sh` first"
  )
  assert(index.schema == Contract.fieldEffects.indexSchema, "field-effect index schema is unsupported")
  -- Effect definitions are trusted published artifacts: presence through the
  -- ready cache path is sufficient, and the producer pipeline plus explicit
  -- audit own whole-definition validation. Model construction asserts the
  -- model fields it actually consumes.
  local effects = {}
  for _, kind in ipairs({
    "warp_entrance",
    "tall_grass",
    "very_tall_grass",
    "trainer_reveal",
    "apricorn_regrowth",
    "surf_attachment",
    "flash_darkness",
    "script_move_effects",
    "violet_gym_car",
    "azalea_gym_spinarak",
    "ecruteak_gym_candle",
    "blackthorn_gym_platform_wide",
    "blackthorn_gym_platform_narrow",
  }) do
    local entry = assert(index.effects[kind], "field-effect index is missing " .. kind)
    local definition = assert(cacheFs:loadLua(entry.path), "field-effect definition is missing: " .. kind)
    effects[kind] = definition
  end
  local scriptMoveEntry = assert(index.effects.script_move_effects, "field-effect index is missing script_move_effects")
  assert(
    scriptMoveEntry.kind == "script_move_effects"
      and scriptMoveEntry.definition == "script_move_effects"
      and scriptMoveEntry.path == FieldEffectAssetCache.definitionPath("script_move_effects"),
    "field-effect index has an invalid script_move_effects entry"
  )
  for selector = 1, 14 do
    local kind = "follower_reaction_" .. selector
    local entry = assert(index.effects[kind], "field-effect index is missing " .. kind)
    local definition = assert(cacheFs:loadLua(entry.path), "field-effect definition is missing: " .. kind)
    effects[kind] = definition
  end
  -- The legendary-story scenes the field script platform drives.
  for _, kind in ipairs(FieldEffectAssetCache.LEGEND_SCENE_KINDS) do
    local entry = assert(index.effects[kind], "field-effect index is missing " .. kind)
    effects[kind] = assert(cacheFs:loadLua(entry.path), "field-effect definition is missing: " .. kind)
  end
  local healingEntry = assert(index.effects.pokemon_center_heal, "field-effect index is missing pokemon_center_heal")
  assert(
    healingEntry.kind == "healing"
      and healingEntry.definition == "pokemon_center_heal"
      and healingEntry.path == FieldEffectAssetCache.definitionPath("pokemon_center_heal"),
    "field-effect index has an invalid pokemon_center_heal entry"
  )
  local healingDefinition =
    assert(cacheFs:loadLua(healingEntry.path), "field-effect definition is missing: pokemon_center_heal")
  assert(type(healingDefinition.models) == "table" and #healingDefinition.models == 1, "healing model is missing")
  ModelAsset.validate(healingDefinition.models[1])
  effects.pokemon_center_heal = healingDefinition
  local hallEntry = assert(index.effects.hall_of_fame_machine, "field-effect index is missing hall_of_fame_machine")
  assert(
    hallEntry.kind == "hall_of_fame"
      and hallEntry.definition == "hall_of_fame_machine"
      and hallEntry.path == FieldEffectAssetCache.definitionPath("hall_of_fame_machine"),
    "field-effect index has an invalid hall_of_fame_machine entry"
  )
  local hallDefinition =
    assert(cacheFs:loadLua(hallEntry.path), "field-effect definition is missing: hall_of_fame_machine")
  assert(type(hallDefinition.models) == "table" and #hallDefinition.models == 1, "Hall of Fame ball model is missing")
  ModelAsset.validate(hallDefinition.models[1])
  effects.hall_of_fame_machine = hallDefinition
  local departureEntry = assert(index.effects.lance_departure, "field-effect index is missing lance_departure")
  assert(
    departureEntry.kind == "lance_departure"
      and departureEntry.definition == "lance_departure"
      and departureEntry.path == FieldEffectAssetCache.definitionPath("lance_departure"),
    "field-effect index has an invalid lance_departure entry"
  )
  local departureDefinition =
    assert(cacheFs:loadLua(departureEntry.path), "field-effect definition is missing: lance_departure")
  assert(type(departureDefinition.model) == "table", "Lance departure model is missing")
  ModelAsset.validate(departureDefinition.model)
  effects.lance_departure = departureDefinition
  local model = effects.warp_entrance.model
  return { model = model, schema = index.schema, index = index, effects = effects }, FieldEntranceIndicator.new()
end

return M
