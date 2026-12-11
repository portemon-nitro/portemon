-- The shared daily performance calculation at its own layer: complete
-- modifier rows, bound clamping, and rejection of malformed inputs. The
-- source day/modifier vector lives with the summary projection tests.

local Assert = require("tests.support.Assert")
local Performance = require("libs.mons.src.gen4.PokeathlonPerformance")

local T = {}

local function bounds(base, minimum, maximum)
  return { base = base, min = minimum, max = maximum }
end

local function uniformForm(base, minimum, maximum)
  local form = {}
  for _, stat in ipairs({ "power", "stamina", "skill", "jump", "speed" }) do
    form[stat] = bounds(base, minimum, maximum)
  end
  return form
end

local function zeroRow()
  return { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 }
end

function T.a_complete_zero_row_reads_as_zero()
  local result = Performance.calculate({ personality = 0 }, 1, zeroRow(), uniformForm(3, 1, 5))
  for stat, entry in pairs(result) do
    Assert.equal(entry.modifier, 0, stat .. " reads its zero modifier")
  end
end

function T.a_complete_row_carries_every_named_modifier()
  local row = zeroRow()
  row.power = 12
  local result = Performance.calculate({ personality = 0 }, 1, row, uniformForm(3, 1, 5))
  Assert.equal(result.power.modifier, 12)
  Assert.equal(result.speed.modifier, 0)
end

function T.missing_or_partial_rows_are_refused()
  Assert.throws(function()
    Performance.calculate({ personality = 0 }, 1, nil, uniformForm(3, 1, 5))
  end, "a missing modifier row is refused")
  Assert.throws(function()
    Performance.calculate({ personality = 0 }, 1, { power = 12 }, uniformForm(3, 1, 5))
  end, "a partial modifier row is refused")
end

function T.stars_clamp_inside_degenerate_bounds()
  local row = zeroRow()
  row.power = 127
  row.speed = -128
  local result = Performance.calculate({ personality = 4294967295 }, 31, row, uniformForm(2, 2, 2))
  for stat, entry in pairs(result) do
    Assert.equal(entry.stars, 2, stat .. " stays inside its only bound")
  end
end

function T.malformed_inputs_fail_before_calculation()
  Assert.throws(function()
    Performance.calculate({}, 1, zeroRow(), uniformForm(3, 1, 5))
  end, "a mon without personality is refused")
  Assert.throws(function()
    Performance.calculate({ personality = 0 }, 0, zeroRow(), uniformForm(3, 1, 5))
  end, "day zero is refused")
  Assert.throws(function()
    Performance.calculate({ personality = 0 }, 32, zeroRow(), uniformForm(3, 1, 5))
  end, "day thirty-two is refused")
  Assert.throws(function()
    local row = zeroRow()
    row.power = 128
    Performance.calculate({ personality = 0 }, 1, row, uniformForm(3, 1, 5))
  end, "a modifier outside the signed byte range is refused")
  Assert.throws(function()
    Performance.calculate({ personality = 0 }, 1, zeroRow(), { power = bounds(3, 1, 5) })
  end, "incomplete form bounds are refused")
end

return { tests = T }
