-- Finalize reads: results come back whole, large array results are read
-- element by element across time slices, and each handle opens once.

local Assert = require("tests.support.Assert")
local FinalizeReader = require("romdump.src.build.FinalizeReader")
local WorkQueue = require("romdump.src.build.WorkQueue")

local T = {}

local function walk(value, path)
  for _, key in ipairs(path or {}) do
    if type(value) ~= "table" then
      return nil
    end
    value = value[key]
  end
  return value
end

local function fakeSession(values)
  local opened = {}
  local session = { opened = opened }
  function session.result(_, ref)
    opened[ref.family] = (opened[ref.family] or 0) + 1
    local value = values[ref.family]
    local handle = {}
    function handle.get(_, path)
      return walk(value, path)
    end
    function handle.count(_, path)
      local target = walk(value, path)
      return type(target) == "table" and #target or 0
    end
    function handle.leaf(_, path)
      return { leaf = ref.family, path = path }
    end
    return handle
  end
  return session
end

local fakePlan = {
  reference = function(_, family)
    return { family = family, selector = {} }
  end,
}

local function bank(entries)
  local list = {}
  for index = 1, entries do
    list[index] = { id = index, tokenRecords = { { kind = "text", text = "m" .. index } } }
  end
  return { bankEntryCount = entries, bankSha1 = "abc", bankSize = 10 * entries, entries = list }
end

function T.a_message_bank_reads_back_as_the_whole_result()
  local value = bank(100)
  local reader = FinalizeReader.new(fakeSession({ ["battle-global.message-script"] = value }), fakePlan, {})
  Assert.deepEqual(reader.result("battle-global.message-script"), value, "the layout read rebuilds the result")
end

function T.a_large_array_result_is_read_across_several_slices()
  local value = bank(100)
  local reader = FinalizeReader.new(fakeSession({ ["battle-global.message-script"] = value }), fakePlan, {})
  local now = 0
  local queue = WorkQueue.new(function()
    now = now + 1
    return now
  end)
  local result
  queue:push("read", 0, function()
    result = reader.result("battle-global.message-script")
  end, error)
  local slices = 0
  while queue:count() > 0 do
    queue:run(2)
    slices = slices + 1
  end
  Assert.isTrue(slices > 1, "the fetch suspends between elements")
  Assert.deepEqual(result, value, "the sliced read still rebuilds the whole result")
end

function T.an_adopted_inventory_is_read_across_slices_by_its_layout()
  local pages = {}
  for index = 1, 100 do
    pages[index] = { { naix = index, palette = 0, selectors = { "s" .. index } } }
  end
  local value = { iconPageIds = { 1, 2 }, iconPageCombos = pages, portraitPageIds = {}, portraitPageCombos = pages }
  local handle = fakeSession({ ["mon-layout"] = value }):result({ family = "mon-layout", selector = {} })
  local now = 0
  local queue = WorkQueue.new(function()
    now = now + 1
    return now
  end)
  local result
  queue:push("read", 0, function()
    result = FinalizeReader.readResult(handle, "mon-layout")
  end, error)
  local slices = 0
  while queue:count() > 0 do
    queue:run(2)
    slices = slices + 1
  end
  Assert.isTrue(slices > 1, "the inventory read suspends between element chunks")
  Assert.deepEqual(result, value, "the sliced inventory equals the whole result, empty arrays included")
end

function T.other_results_are_read_whole_and_a_handle_opens_once()
  local value = { entries = { 1, 2, 3 }, name = "plain" }
  local session = fakeSession({ plain = value })
  local reader = FinalizeReader.new(session, fakePlan, {})
  Assert.deepEqual(reader.result("plain"), value, "an unlisted family is read with one whole get")
  Assert.equal(reader.field("plain", { "name" }), "plain", "a field reads one path")
  Assert.equal(reader.count("plain", { "entries" }), 3, "count reads an array length")
  Assert.equal(session.opened.plain, 1, "the handle opens once per reader")
end

return { tests = T }
