-- The Unown Report's detached snapshot projection: exact retail
-- spread arithmetic (cover, fourteen caught forms per form spread,
-- six research spreads gated by their left-page thresholds), the
-- level-dependent display order (acquisition order below level
-- four, the alphabetical prefix plus caught punctuation at level
-- four and above, always bounded by the actual caught count), and
-- the per-side research message ranges. The snapshot neither
-- mutates nor aliases the caller's caught history.

local Assert = require("tests.support.Assert")
local Drive = require("tests.support.UnownReportDrive")

local T = {
  metadata = {
    capabilities = {},
    tags = { "alph", "unown_report" },
  },
  tests = {},
}

local INFO = {
  { left = { first = 6, count = 1, min = 1 }, right = { first = 7, count = 1, min = 1 } },
  { left = { first = 8, count = 1, min = 2 }, right = { first = 9, count = 1, min = 3 } },
  { left = { first = 10, count = 1, min = 4 }, right = { first = 11, count = 1, min = 4 } },
  { left = { first = 12, count = 1, min = 5 }, right = { first = 13, count = 1, min = 6 } },
  { left = { first = 14, count = 3, min = 7 }, right = { first = 17, count = 1, min = 7 } },
  { left = { first = 18, count = 1, min = 8 }, right = { first = 19, count = 1, min = 8 } },
}

local function infoSpreadsAt(level)
  local count = 0
  for _, page in ipairs(INFO) do
    if page.left.min <= level then
      count = count + 1
    end
  end
  return count
end

local function formSpreadsAt(n)
  if n == 0 then
    return 0
  end
  return math.floor((n + 13) / 14)
end

local function range(first, last)
  local forms = {}
  for form = first, last do
    forms[#forms + 1] = form
  end
  return forms
end

local function reversed(first, last)
  local forms = {}
  for form = last, first, -1 do
    forms[#forms + 1] = form
  end
  return forms
end

-- Flattens every form row across the projection's form spreads.
local function displayedForms(projection)
  local forms = {}
  for spread = 0, Drive.formSpreadsOf(projection) - 1 do
    local descriptor = Drive.pageOf(projection, 1 + spread)
    Assert.equal(Drive.kindOf(descriptor), "forms", "form spreads follow the cover")
    for _, row in ipairs(Drive.rowsOf(descriptor)) do
      forms[#forms + 1] = row.formId
    end
  end
  return forms
end

function T.tests.spread_counts_follow_the_retail_arithmetic_at_every_boundary()
  local cases = { 0, 1, 7, 8, 13, 14, 15, 26, 27, 28 }
  for _, level in ipairs({ 0, 1, 2, 3, 4, 5, 6, 7, 8 }) do
    for _, n in ipairs(cases) do
      local caught = {}
      for form = 0, n - 1 do
        caught[#caught + 1] = form
      end
      local projection = Drive.newProjection(caught, level)
      Assert.equal(Drive.countOf(projection), n, "level " .. level .. " n=" .. n .. " keeps the caught count")
      Assert.equal(
        Drive.formSpreadsOf(projection),
        formSpreadsAt(n),
        "level " .. level .. " n=" .. n .. " spreads fourteen forms per page pair"
      )
      Assert.equal(
        Drive.infoSpreadsOf(projection),
        infoSpreadsAt(level),
        "level " .. level .. " unlocks research spreads only past each left threshold"
      )
      Assert.equal(
        Drive.totalOf(projection),
        1 + formSpreadsAt(n) + infoSpreadsAt(level),
        "level " .. level .. " n=" .. n .. " total is cover plus form plus research spreads"
      )
      Assert.equal(Drive.kindOf(Drive.pageOf(projection, 0)), "cover", "every open starts on the cover")
    end
  end
  local debugLevel = Drive.newProjection({}, 9)
  Assert.equal(Drive.infoSpreadsOf(debugLevel), 6, "a debug level above eight never invents a seventh research spread")
  Assert.equal(Drive.totalOf(debugLevel), 7, "an empty debug-level book is cover plus the six research spreads")
end

function T.tests.below_level_four_the_display_is_the_caught_acquisition_order()
  local caught = { 9, 2, 26, 0, 27, 5 }
  local projection = Drive.newProjection(caught, 3)
  Assert.deepEqual(displayedForms(projection), caught, "level three lists forms exactly as they were caught")
  local descriptor = Drive.pageOf(projection, 1)
  local rows = Drive.rowsOf(descriptor)
  Assert.equal(#rows, 6, "one partial form spread carries the six rows")
  for index, row in ipairs(rows) do
    Assert.equal(row.formId, caught[index], "row " .. index .. " keeps acquisition order")
    Assert.equal(row.messageId, 20 + caught[index], "each form names its bank-1 message twenty plus its native id")
    Assert.equal(row.side, index <= 7 and "left" or "right", "the first seven rows fill the left page")
  end
end

function T.tests.at_level_four_the_display_is_the_alphabet_with_caught_punctuation_appended()
  local caught = range(0, 25)
  table.insert(caught, 1, 27)
  table.insert(caught, 3, 26)
  local projection = Drive.newProjection(caught, 4)
  local expected = range(0, 25)
  expected[#expected + 1] = 27
  expected[#expected + 1] = 26
  Assert.deepEqual(
    displayedForms(projection),
    expected,
    "level four sorts the letters and appends punctuation in its caught relative order"
  )
  local complete = Drive.newProjection(reversed(0, 27), 8)
  local expectedComplete = range(0, 27)
  expectedComplete[27], expectedComplete[28] = 27, 26
  Assert.deepEqual(
    displayedForms(complete),
    expectedComplete,
    "level eight with punctuation caught first still appends it after the alphabet"
  )
end

function T.tests.an_inconsistent_high_level_state_renders_the_retail_projection_without_repair()
  -- Retail writes the full alphabet prefix at level four but bounds
  -- the rendered rows by the actual caught count: with three
  -- catches only A, B, C render, and the caught punctuation never
  -- reaches the page. The projection must not invent the missing
  -- catches or suppress the prefix.
  local projection = Drive.newProjection({ 27, 26, 3 }, 4)
  Assert.equal(Drive.countOf(projection), 3, "the inconsistent snapshot keeps the actual count")
  Assert.deepEqual(
    displayedForms(projection),
    { 0, 1, 2 },
    "level four renders the alphabetical prefix truncated to the actual caught count"
  )
  local almost = {}
  for form = 0, 24 do
    almost[#almost + 1] = form
  end
  almost[#almost + 1] = 27
  almost[#almost + 1] = 26
  local rendered = Drive.newProjection(almost, 5)
  local expected = range(0, 25)
  expected[#expected + 1] = 27
  Assert.deepEqual(
    displayedForms(rendered),
    expected,
    "twenty-seven catches at level five render Z (never caught) plus the first caught punctuation"
  )
end

function T.tests.form_spreads_fill_seven_rows_per_page_and_leave_the_tail_blank()
  local projection = Drive.newProjection(reversed(0, 14), 0)
  Assert.equal(Drive.formSpreadsOf(projection), 2, "fifteen forms take two form spreads")
  local first = Drive.pageOf(projection, 1)
  Assert.equal(#Drive.rowsOf(first), 14, "the first form spread is full on both pages")
  local last = Drive.pageOf(projection, 2)
  local rows = Drive.rowsOf(last)
  Assert.equal(#rows, 1, "the tail spread carries only the fifteenth form")
  Assert.deepEqual(
    rows[1],
    { formId = 0, messageId = 20, row = 0, side = "left" },
    "the tail row is the last caught form on the left page's first row"
  )
  local eight = Drive.newProjection(range(0, 7), 0)
  local eightRows = Drive.rowsOf(Drive.pageOf(eight, 1))
  Assert.equal(#eightRows, 8, "eight forms fill the left page and one right row")
  Assert.equal(eightRows[8].side, "right", "the eighth row opens the right page")
  Assert.equal(eightRows[8].row, 0, "the eighth row is the right page's first row")
end

function T.tests.research_spreads_carry_the_exact_source_pairs_and_locked_sides_stay_blank()
  for level = 0, 8 do
    local projection = Drive.newProjection({}, level)
    for spread = 0, Drive.infoSpreadsOf(projection) - 1 do
      local descriptor = Drive.pageOf(projection, 1 + spread)
      Assert.equal(Drive.kindOf(descriptor), "info", "research spreads follow the form spreads at level " .. level)
      local source = INFO[spread + 1]
      for _, sideName in ipairs({ "left", "right" }) do
        local side =
          assert(descriptor[sideName], "research spread " .. spread .. " publishes its " .. sideName .. " side")
        local expected = source[sideName]
        Assert.equal(
          side.firstMessage,
          expected.first,
          "spread " .. spread .. " " .. sideName .. " starts at its source message"
        )
        Assert.equal(
          side.count,
          expected.count,
          "spread " .. spread .. " " .. sideName .. " carries its source message count"
        )
        Assert.equal(
          side.unlocked,
          expected.min <= level,
          "spread "
            .. spread
            .. " "
            .. sideName
            .. " unlocks exactly at level "
            .. expected.min
            .. " (now "
            .. level
            .. ")"
        )
      end
    end
  end
  local levelTwo = Drive.newProjection({}, 2)
  local second = Drive.pageOf(levelTwo, 2)
  Assert.isFalse(second.right.unlocked, "at level two the second spread's right page (needs three) stays blank")
  Assert.isTrue(second.left.unlocked, "at level two the second spread's left page (needs two) is readable")
end

function T.tests.the_snapshot_is_detached_from_the_callers_history_and_its_own_pages()
  local caught = { 4, 1, 9 }
  local projection = Drive.newProjection(caught, 0)
  caught[1] = 26
  caught[#caught + 1] = 27
  Assert.equal(Drive.countOf(projection), 3, "mutating the source list after capture changes no count")
  Assert.deepEqual(displayedForms(projection), { 4, 1, 9 }, "mutating the source list after capture changes no row")
  local rows = Drive.rowsOf(Drive.pageOf(projection, 1))
  rows[1].formId = 26
  Assert.deepEqual(displayedForms(projection), { 4, 1, 9 }, "mutating a returned page cannot rewrite the snapshot")
end

function T.tests.invalid_caught_histories_are_rejected_before_any_spread_exists()
  local Pages = Drive.requirePages()
  local function build(caught)
    return function()
      Pages.new({ caughtForms = caught, level = 0, playerName = "TESTER" })
    end
  end
  Assert.throws(build({ 28 }), "a native form id above 27 is invalid snapshot data")
  Assert.throws(build({ -1 }), "a negative native form id is invalid snapshot data")
  Assert.throws(build({ 3, 3 }), "the authoritative caught history never repeats a form")
  Assert.throws(build({ 1.5 }), "native form ids are integers")
end

function T.tests.the_cover_carries_the_captured_count_and_player_name()
  local projection = Drive.newProjection({ 2, 0 }, 1, "MINT")
  local cover = Drive.pageOf(projection, 0)
  Assert.equal(Drive.kindOf(cover), "cover", "spread zero is the cover")
  Assert.equal(cover.count, 2, "the cover template count is the snapshot count")
  Assert.equal(cover.playerName, "MINT", "the cover signs the captured player name")
  Assert.equal(Drive.countOf(projection), 2, "seen forms never enter the snapshot count")
end

return T
