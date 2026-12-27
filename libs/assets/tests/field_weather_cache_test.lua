local Assert = require("tests.support.Assert")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")

---@class FieldWeatherTest.Cache
---@field SCHEMA string
---@field catalogPath fun(): string
---@field isReady fun(cacheFs: table): boolean
---@field validateCatalog fun(catalog: FieldWeatherTest.Catalog): boolean, table?

---@return FieldWeatherTest.Cache
local function requireCache()
  local ok, mod = pcall(require, "libs.assets.src.field.FieldWeatherCache")
  if not ok then
    error("FieldWeatherCache is absent: runtime has no generated weather catalog authority", 0)
  end
  local cache = mod ---@cast cache FieldWeatherTest.Cache
  return cache
end

local T = {}

---@class FieldWeatherTest.Preset
---@field enabled boolean|string
---@field color number
---@field offset number
---@field slope number
---@field alpha number
---@field table number[]

---@class FieldWeatherTest.Catalog
---@field schema string
---@field presets table<integer, FieldWeatherTest.Preset>
---@field rules FieldWeatherTest.Rule[]

---@class FieldWeatherTest.Rule
---@field kind string
---@field dates table[]?
---@field [string] table|string|number|boolean|nil

---@return table
local function cache()
  return CacheFs.forVersion("heartgold", FakeCache.new())
end

---@return number[]
local function rampTable()
  local t = {} ---@type number[]
  for i = 1, 32 do
    t[i] = (i - 1) * 4
  end
  return t
end

---@return number[]
local function flashTable()
  local t = {} ---@type number[]
  for i = 1, 32 do
    t[i] = 255
  end
  return t
end

---@param id integer
---@return FieldWeatherTest.Preset
local function validPreset(id)
  local enabled = (id ~= 0 and id ~= 7)
  local preset = {
    enabled = enabled,
    color = 0,
    offset = 0,
    slope = enabled and 3 or 0,
    alpha = enabled and 31 or 0,
    table = rampTable(),
  } ---@cast preset FieldWeatherTest.Preset
  return preset
end

---@return FieldWeatherTest.Catalog
local function validCatalog()
  local presets = {} ---@type table<integer, FieldWeatherTest.Preset>
  local rules = {} ---@type FieldWeatherTest.Rule[]
  for id = 0, 13 do
    presets[id] = validPreset(id)
  end
  presets[11].table = flashTable()
  presets[12].table = flashTable()
  presets[11].slope = 10
  presets[12].slope = 10
  rules = {
    {
      kind = "calendar_map_override",
      mapId = 465,
      weatherId = 8,
      requireNoPenalty = true,
      dates = { { month = 1, day = 1 } },
    },
    { kind = "map_var_equals", mapId = 88, varId = 0x4037, value = 0xF229, weatherId = 0 },
    { kind = "weather_flag_override", fromWeatherId = 9, flagId = 2420, weatherId = 0 },
    { kind = "weather_flag_override", fromWeatherId = 11, flagId = 2419, weatherId = 12 },
  }
  local catalog = {
    schema = "g4-field-weather-v1",
    presets = presets,
    rules = rules,
  } ---@cast catalog FieldWeatherTest.Catalog
  return catalog
end

function T.contract_constants_flow_from_the_contract_owner()
  local FieldWeatherCache = requireCache()
  local DerivedAssetContract = require("libs.assets.src.DerivedAssetContract")
  Assert.notNil(DerivedAssetContract.fieldWeather, "DerivedAssetContract must expose fieldWeather")
  Assert.equal(FieldWeatherCache.SCHEMA, DerivedAssetContract.fieldWeather.schema)
  Assert.equal(FieldWeatherCache.SCHEMA, "g4-field-weather-v1")
end

function T.ready_requires_a_valid_catalog_with_all_presets()
  local FieldWeatherCache = requireCache()
  local c = cache()
  local catalog = validCatalog()
  Assert.isFalse(FieldWeatherCache.isReady(c))
  c:writeLua(FieldWeatherCache.catalogPath(), catalog)
  Assert.isTrue(FieldWeatherCache.isReady(c))
end

function T.validation_rejects_incomplete_preset_range()
  local FieldWeatherCache = requireCache()
  local catalog = validCatalog()
  catalog.presets[13] = nil
  local ok, err = FieldWeatherCache.validateCatalog(catalog)
  Assert.isFalse(ok)
  Assert.notNil(err)
end

function T.validation_rejects_table_with_wrong_entry_count()
  local FieldWeatherCache = requireCache()
  local catalog = validCatalog()
  catalog.presets[1].table = { 0, 1, 2 }
  local ok = FieldWeatherCache.validateCatalog(catalog)
  Assert.isFalse(ok)
end

function T.validation_rejects_renderer_incompatible_preset_shape()
  local FieldWeatherCache = requireCache()
  local catalog = validCatalog()
  catalog.presets[1].enabled = "yes"
  local ok = FieldWeatherCache.validateCatalog(catalog)
  Assert.isFalse(ok)
end

function T.validation_rejects_unknown_rule_kind()
  local FieldWeatherCache = requireCache()
  local catalog = validCatalog()
  catalog.rules[1].kind = "unknown_kind"
  local ok = FieldWeatherCache.validateCatalog(catalog)
  Assert.isFalse(ok)
end

function T.validation_rejects_rule_missing_required_field()
  local FieldWeatherCache = requireCache()
  local catalog = validCatalog()
  catalog.rules[1].dates = nil
  local ok = FieldWeatherCache.validateCatalog(catalog)
  Assert.isFalse(ok)
end

function T.validation_preserves_calendar_date_domain_errors()
  local FieldWeatherCache = requireCache()
  local cases = {
    { field = "month", value = 13 },
    { field = "day", value = 32 },
  }
  for _, case in ipairs(cases) do
    local catalog = validCatalog()
    catalog.rules[1].dates[1][case.field] = case.value
    local ok, err = FieldWeatherCache.validateCatalog(catalog)
    Assert.isFalse(ok)
    local errorValue = assert(err)
    Assert.equal(errorValue.code, "FIELD_WEATHER_CATALOG_INVALID")
    Assert.equal(errorValue.context.index, 1)
    Assert.equal(errorValue.context.entry, 1)
  end
end

function T.validation_rejects_catalog_whose_target_preset_is_absent()
  local FieldWeatherCache = requireCache()
  local catalog = validCatalog()
  catalog.presets[8] = nil
  local ok = FieldWeatherCache.validateCatalog(catalog)
  Assert.isFalse(ok)
end

function T.validation_requires_schema_exact_match()
  local FieldWeatherCache = requireCache()
  local catalog = validCatalog()
  catalog.schema = "g4-field-weather-v0"
  local ok = FieldWeatherCache.validateCatalog(catalog)
  Assert.isFalse(ok)
end

return { tests = T }
