-- The Unown Report's detached snapshot projection: the retail book
-- arithmetic over one immutable capture of the caught-form history,
-- the report level, and the player name. The cover is spread zero,
-- caught forms fill fourteen rows per spread (seven per page), and
-- the six research spreads unlock by their left-page thresholds,
-- each side gated by its own minimum level. Below level four the
-- display is the acquisition order; at level four and above the
-- retail projection writes the full alphabet prefix, appends the
-- caught punctuation in its relative acquisition order, and bounds
-- the rendered rows by the actual caught count -- an inconsistent
-- legacy state keeps that projection instead of being repaired.
-- Pages are pure data: no progression, no dex mutation, no setters.

---@class UnownReportPages
---@field count integer caught forms in the snapshot
---@field formSpreads integer form spreads after the cover
---@field infoSpreads integer unlocked research spreads
---@field total integer total spreads including the cover
---@field level integer captured report level
---@field playerName string captured player name
---@field _pages table<integer, table<string, unknown>> detached spread descriptors by one-based position
local UnownReportPages = {}
UnownReportPages.__index = UnownReportPages

-- The six retail research spreads (left/right first message, message
-- count, minimum report level per side), in source order.
local INFO_PAGES = {
  { left = { firstMessage = 6, count = 1, minLevel = 1 }, right = { firstMessage = 7, count = 1, minLevel = 1 } },
  { left = { firstMessage = 8, count = 1, minLevel = 2 }, right = { firstMessage = 9, count = 1, minLevel = 3 } },
  { left = { firstMessage = 10, count = 1, minLevel = 4 }, right = { firstMessage = 11, count = 1, minLevel = 4 } },
  { left = { firstMessage = 12, count = 1, minLevel = 5 }, right = { firstMessage = 13, count = 1, minLevel = 6 } },
  { left = { firstMessage = 14, count = 3, minLevel = 7 }, right = { firstMessage = 17, count = 1, minLevel = 7 } },
  { left = { firstMessage = 18, count = 1, minLevel = 8 }, right = { firstMessage = 19, count = 1, minLevel = 8 } },
}

local FORMS_PER_SPREAD = 14
local ROWS_PER_PAGE = 7

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value % 1 == 0 and value == value and value ~= math.huge and value ~= -math.huge
end

---@param row table<string, unknown>
---@return table<string, unknown>
local function copyRow(row)
  return {
    formId = row.formId,
    messageId = row.messageId,
    side = row.side,
    row = row.row,
  }
end

---@param side table<string, unknown>
---@return table<string, unknown>
local function copySide(side)
  return {
    firstMessage = side.firstMessage,
    count = side.count,
    minLevel = side.minLevel,
    unlocked = side.unlocked,
  }
end

---@class UnownReportPages.Snapshot
---@field caughtForms integer[] native Unown form ids 0..27 in acquisition order
---@field level integer report level (debug values above eight stay finite)
---@field playerName string player name signed on the cover

---@param snapshot UnownReportPages.Snapshot
---@return UnownReportPages
function UnownReportPages.new(snapshot)
  assert(type(snapshot) == "table", "the Report snapshot requires its captured facts")
  local caughtInput = assert(snapshot.caughtForms, "the Report snapshot requires its caught history")
  assert(type(caughtInput) == "table", "the Report snapshot caught history is a list")
  local level = snapshot.level
  assert(isInteger(level) and level >= 0, "the Report snapshot level is a non-negative integer")
  local playerName = snapshot.playerName
  assert(type(playerName) == "string", "the Report snapshot requires its player name")

  -- Detach and validate: native ids only, each form at most once,
  -- exactly as the authoritative caught history publishes them.
  local caught = {}
  local seen = {}
  for index, form in ipairs(caughtInput) do
    assert(isInteger(form) and form >= 0 and form <= 27, "caught form " .. index .. " is not a native Unown form id")
    assert(not seen[form], "the caught history never repeats a form")
    seen[form] = true
    caught[index] = form
  end
  local count = #caught

  local displayed = {}
  if level >= 4 then
    for form = 0, 25 do
      displayed[#displayed + 1] = form
    end
    for _, form in ipairs(caught) do
      if form >= 26 then
        displayed[#displayed + 1] = form
      end
    end
    while #displayed > count do
      displayed[#displayed] = nil
    end
  else
    for index, form in ipairs(caught) do
      displayed[index] = form
    end
  end

  local formSpreads = 0
  if count > 0 then
    formSpreads = math.floor((count + FORMS_PER_SPREAD - 1) / FORMS_PER_SPREAD)
  end

  local infoSpreads = 0
  for _, page in ipairs(INFO_PAGES) do
    if page.left.minLevel > level then
      break
    end
    infoSpreads = infoSpreads + 1
  end

  local pages = {}
  pages[1] = { kind = "cover", count = count, playerName = playerName }
  for spread = 0, formSpreads - 1 do
    local rows = {}
    for within = 0, FORMS_PER_SPREAD - 1 do
      local global = spread * FORMS_PER_SPREAD + within
      if global < count then
        local form = displayed[global + 1]
        rows[#rows + 1] = {
          formId = form,
          messageId = 20 + form,
          side = within < ROWS_PER_PAGE and "left" or "right",
          row = within % ROWS_PER_PAGE,
        }
      end
    end
    pages[#pages + 1] = { kind = "forms", rows = rows }
  end
  for index = 1, infoSpreads do
    local source = INFO_PAGES[index]
    local function sideOf(block)
      return {
        firstMessage = block.firstMessage,
        count = block.count,
        minLevel = block.minLevel,
        unlocked = block.minLevel <= level,
      }
    end
    pages[#pages + 1] = {
      kind = "info",
      left = sideOf(source.left),
      right = sideOf(source.right),
    }
  end

  return setmetatable({
    count = count,
    formSpreads = formSpreads,
    infoSpreads = infoSpreads,
    total = 1 + formSpreads + infoSpreads,
    level = level,
    playerName = playerName,
    _pages = pages,
  }, UnownReportPages)
end

-- One detached spread descriptor by zero-based index. Every call
-- copies, so a caller mutating a returned page can never rewrite
-- the snapshot.
---@param index integer zero-based spread index
---@return table<string, unknown>
function UnownReportPages:page(index)
  assert(
    type(index) == "number" and index % 1 == 0 and index >= 0 and index < self.total,
    "Report spread index is out of range"
  )
  local stored = self._pages[index + 1]
  if stored.kind == "cover" then
    return { kind = "cover", count = stored.count, playerName = stored.playerName }
  elseif stored.kind == "forms" then
    local rows = {}
    for position, row in ipairs(stored.rows) do
      rows[position] = copyRow(row)
    end
    return { kind = "forms", rows = rows }
  end
  return {
    kind = "info",
    left = copySide(stored.left),
    right = copySide(stored.right),
  }
end

return UnownReportPages
