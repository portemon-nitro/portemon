-- Pokedex source subject inventories: pages that share one subject table
-- must not fuse their draw priorities. Page priority stamping mutates
-- choice entries in place, so shared arrow entries would keep whichever
-- page stamp ran first (pairs order varies between runs) instead of each
-- page's own priority. Pure tables; no ROM access.

local Assert = require("tests.support.Assert")

local T = {}

local function subjects()
  return require("romdump.src.config.PokedexSources").nativeSpriteSubjects
end

local function arrowPriorities(page)
  local priorities = {}
  for _, subject in ipairs({ "arrow-up", "arrow-down" }) do
    local choices = subjects()[page][subject]
    Assert.notNil(choices, page .. " carries " .. subject)
    for choice, entry in pairs(choices) do
      priorities[subject .. ":" .. choice] = entry.priority
    end
  end
  return priorities
end

function T.shared_arrow_subjects_keep_each_pages_priority()
  local expected = {
    grid = 3,
    results = 3,
    ["entry.area"] = 0,
    ["entry.forms"] = 0,
  }
  for page, priority in pairs(expected) do
    for key, actual in pairs(arrowPriorities(page)) do
      Assert.equal(actual, priority, page .. " " .. key .. " keeps its page priority")
    end
  end
end

function T.shared_arrow_subjects_are_independent_tables()
  local all = subjects()
  Assert.isTrue(
    all["entry.area"]["arrow-up"] ~= all.grid["arrow-up"],
    "the area page owns its arrow-up choices instead of sharing the grid table"
  )
  Assert.isTrue(
    all["entry.forms"]["arrow-down"] ~= all.grid["arrow-down"],
    "the forms page owns its arrow-down choices instead of sharing the grid table"
  )
  Assert.isTrue(
    all["entry.area"]["arrow-up"] ~= all["entry.forms"]["arrow-up"],
    "the area and forms pages own separate arrow-up choices"
  )
end

return { tests = T }
