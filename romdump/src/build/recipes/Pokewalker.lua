-- Pure recipe declarations for walker course text: the ordinary course
-- names and descriptions selected from the cartridge message bank. The
-- raw monochrome route motifs and walker icon payloads are not ordinary
-- G2D art and stay with the specialized walker compiler; this leaf only
-- declares the supported message selection.

local UiAssets = require("romdump.src.build.recipes.UiAssets")

local PokewalkerRecipe = {}

local MESSAGES_FAMILY = "pokewalker.course-text"

---@param value unknown
---@return boolean
local function isInteger(value)
  return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0
end

local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local copied = {}
  for key, entry in pairs(value) do
    copied[key] = deepCopy(entry)
  end
  return copied
end

-- Declares the name and description messages for the ordinary courses.
---@param versionId string
---@param sources PokewalkerSourceEntry
---@return table<string, unknown>[] descriptors for the legacy executor
function PokewalkerRecipe.descriptors(versionId, sources)
  local messageIds = {}
  for courseId = 0, sources.ordinaryCourseCount - 1 do
    messageIds[#messageIds + 1] = sources.courseNameMessageBase + courseId
    messageIds[#messageIds + 1] = sources.courseDescriptionMessageBase + courseId
  end
  return {
    UiAssets.messages(MESSAGES_FAMILY, {
      bank = UiAssets.member(versionId, sources.messageArchiveAlias, sources.messageBank),
    }, { messageIds = messageIds }),
  }
end

-- Projects executor results to detached token streams keyed by message id.
---@param results table<string, unknown>
---@return table<integer, table<integer, unknown>> tokens by message id
function PokewalkerRecipe.assemble(results)
  assert(type(results) == "table", "walker text assembly requires executor results")
  local result = results[MESSAGES_FAMILY]
  assert(type(result) == "table", "walker text assembly is missing its message projection")
  assert(type(result.entries) == "table" and #result.entries > 0, "walker text assembly requires message entries")
  local tokensByMessageId = {}
  for _, entry in ipairs(result.entries) do
    assert(isInteger(entry.messageId), "walker text entry names its message")
    assert(type(entry.tokens) == "table", "walker text entry carries tokens")
    tokensByMessageId[entry.messageId] = deepCopy(entry.tokens)
  end
  return tokensByMessageId
end

PokewalkerRecipe.MESSAGES_FAMILY = MESSAGES_FAMILY

return PokewalkerRecipe
