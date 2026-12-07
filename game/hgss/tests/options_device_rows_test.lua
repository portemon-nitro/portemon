-- Device rows in the scrolling Options catalogue: the five installation-wide
-- choices sit between the closing frame and the volume slider, in one fixed
-- order, with the narrow three-stop and wide two-stop pill geometry the
-- existing rows already use. Stop counts derive from the declared stops, and
-- every discrete device stop carries its short authored label.

local Assert = require("tests.support.Assert")

local T = {
  metadata = { tags = { "options", "rows" } },
  tests = {},
}

local function rowsModule()
  local ok, module = pcall(require, "game.hgss.src.options.OptionsRows")
  Assert.isTrue(ok, "the options row catalogue is missing: " .. tostring(module))
  return module
end

local EXPECTED_ORDER = {
  "textSpeed",
  "battleScene",
  "battleStyle",
  "battleSpeed",
  "soundMode",
  "textFrame",
  "touchMode",
  "shortcuts",
  "vibration",
  "gamepadLayout",
  "performanceOverlay",
  "uiScaling",
  "volume",
}

local function rowKind(rows, rowId)
  local ok, kind = pcall(rows.rowKind, rowId)
  Assert.isTrue(ok, "the catalogue publishes the installation " .. rowId .. " row: " .. tostring(kind))
  return kind
end

function T.tests.thirteen_rows_publish_in_fixed_order_with_device_group_after_text_frame()
  local rows = rowsModule()
  Assert.deepEqual(rows.ROW_IDS, EXPECTED_ORDER, "the menu carries the player rows, the six device rows, then volume")
end

function T.tests.device_rows_carry_their_choice_kinds_and_stop_counts()
  local rows = rowsModule()
  Assert.isTrue(rows.ROW_IDS ~= nil, "the catalogue publishes its row order")
  local kinds = {
    touchMode = "choice",
    shortcuts = "choice",
    vibration = "choice",
    gamepadLayout = "choice",
    performanceOverlay = "choice",
    uiScaling = "choice",
  }
  for rowId, kind in pairs(kinds) do
    Assert.equal(rowKind(rows, rowId), kind, rowId .. " stays a discrete choice row")
  end
  local counts = {
    touchMode = 2,
    shortcuts = 3,
    vibration = 2,
    gamepadLayout = 3,
    performanceOverlay = 3,
    uiScaling = 3,
    volume = 101,
  }
  for rowId, count in pairs(counts) do
    local ok, actual = pcall(rows.valueCount, rowId)
    Assert.isTrue(ok, "the catalogue publishes stop counts for " .. rowId .. ": " .. tostring(actual))
    Assert.equal(actual, count, rowId .. " derives its stop count from its declared stops")
  end
end

function T.tests.device_choice_geometry_reuses_the_existing_narrow_and_wide_pills()
  local rows = rowsModule()
  Assert.isTrue(rows.ROW_IDS ~= nil, "the catalogue publishes its row order")
  local chrome = {
    touchMode = "wide",
    shortcuts = "small",
    vibration = "wide",
    gamepadLayout = "small",
    performanceOverlay = "small",
    uiScaling = "small",
  }
  for rowId, kind in pairs(chrome) do
    local ok, actual = pcall(rows.chromeKind, rowId)
    Assert.isTrue(ok, "the catalogue publishes pill geometry for " .. rowId .. ": " .. tostring(actual))
    Assert.equal(actual, kind, rowId .. " reuses the existing pill geometry")
  end
end

function T.tests.device_stops_round_trip_between_semantic_values_and_indices()
  local rows = rowsModule()
  Assert.isTrue(rows.ROW_IDS ~= nil, "the catalogue publishes its row order")
  local stops = {
    touchMode = { "tap", "pad" },
    shortcuts = { "auto", "on", "off" },
    vibration = { false, true },
    gamepadLayout = { "auto", "nds", "xbox" },
    performanceOverlay = { "off", "simple", "full" },
    uiScaling = { "auto", "integer", "fit" },
  }
  for rowId, values in pairs(stops) do
    for index, value in ipairs(values) do
      local okIndex, actualIndex = pcall(rows.indexFor, rowId, value)
      Assert.isTrue(okIndex, rowId .. " indexes its stop: " .. tostring(actualIndex))
      Assert.equal(actualIndex, index, rowId .. " keeps its stop order")
      local okValue, actualValue = pcall(rows.valueAt, rowId, index)
      Assert.isTrue(okValue, rowId .. " resolves its stop: " .. tostring(actualValue))
      Assert.equal(actualValue, value, rowId .. " round-trips its stop")
    end
  end
end

function T.tests.device_stops_carry_their_short_authored_labels()
  local rows = rowsModule()
  Assert.isTrue(rows.ROW_IDS ~= nil, "the catalogue publishes its row order")
  local labels = {
    touchMode = { "TAP", "PAD" },
    shortcuts = { "AUTO", "ON", "OFF" },
    vibration = { "OFF", "ON" },
    gamepadLayout = { "AUTO", "NDS", "XBOX" },
    performanceOverlay = { "OFF", "SIMPLE", "FULL" },
    uiScaling = { "AUTO", "INTEGER", "FIT" },
  }
  for rowId, expected in pairs(labels) do
    local ok, actual = pcall(rows.choiceLabels, rowId, nil)
    Assert.isTrue(ok, rowId .. " publishes its choice labels: " .. tostring(actual))
    Assert.deepEqual(actual, expected, rowId .. " keeps its short authored labels")
  end
end

return T
