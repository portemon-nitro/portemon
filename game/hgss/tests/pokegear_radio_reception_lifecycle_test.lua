-- Broadcast reception across interruption and static display: an interrupted
-- show resumes on the latest current reception rather than the signal it was
-- suspended with, weak reception corrupts whole UTF-8 glyphs instead of raw
-- bytes while preserving glyph count, improving reception restores the
-- original text, and receiver/status reads neither draw randomness nor repeat
-- message or line-emission work. Real provider templates carry the multibyte
-- text; no broadcast prose or ROM data is stored in the repository.

local Assert = require("tests.support.Assert")
local FieldMessageFixture = require("tests.support.FieldMessageFixture")
local PokegearRandom = require("game.hgss.src.pokegear.PokegearRandom")
local RadioProgram = require("game.hgss.src.pokegear.RadioProgram")
local BroadcastFixture = require("tests.support.PokegearBroadcastFixture")
local Utf8Glyphs = require("libs.assets.src.Utf8Glyphs")

local T = {
  metadata = {
    tags = { "pokegear" },
  },
  tests = {},
}

local DRAMA_TITLE = "DRAMA TITLE"
local DRAMA_LINES = { "café", "naïve", "garçon", "résumé" }
local COMMERCIAL_TITLE = "COMMERCIAL TITLE"
local COMMERCIAL_LINES = { "spot one", "spot two" }

local function glyphFactory()
  local codes, nextCode = {}, 0x7000
  return function(text)
    local code = codes[text]
    if code == nil then
      nextCode = nextCode + 1
      code = nextCode
      codes[text] = code
    end
    return FieldMessageFixture.glyph(code, text)
  end
end

---@param glyph fun(text: string): table
---@param text string
---@return table tokens
local function message(glyph, text)
  return { glyph(text), FieldMessageFixture.eos() }
end

---@return table messages, table requests
local function syntheticProvider()
  local glyph = glyphFactory()
  local bank511 = {}
  for id = 0, 4 do
    bank511[id + 1] = message(glyph, id == 1 and COMMERCIAL_TITLE or COMMERCIAL_LINES[id - 1] or "spot extra")
  end
  local bank504 = {}
  for id = 0, 5 do
    local text
    if id == 1 then
      text = DRAMA_TITLE
    elseif id >= 2 and id <= 5 then
      text = DRAMA_LINES[id - 1]
    else
      text = "unused"
    end
    bank504[id + 1] = message(glyph, text)
  end
  local provider = FieldMessageFixture.provider({ [504] = bank504, [511] = bank511 })
  local requests = {}
  local function line(_, bank, entry, params)
    requests[#requests + 1] = { bank = bank, entry = entry, params = params }
    local acquired, acquireErr = provider:acquireBank(bank)
    assert(acquired ~= nil, "message bank is available: " .. tostring(acquireErr))
    local ok, result = pcall(function()
      local template = assert(provider:get(bank, entry), "message entry is available")
      local formatted = provider:format(template, params or {}, {})
      assert(not formatted.hadUnresolvedSubstitutions, "template substitutions resolve")
      return formatted
    end)
    provider:releaseBank(bank)
    if not ok then
      error(result, 0)
    end
    return result
  end
  return { line = line }, requests
end

local function freshProgram(seed, signal)
  local manifest = BroadcastFixture.fixtureManifest()
  local messages, requests = syntheticProvider()
  local civil = BroadcastFixture.newCivilCell({
    year = 2024,
    month = 1,
    day = 8,
    hour = 10,
    minute = 0,
    second = 0,
  })
  local random = PokegearRandom.new(seed, { trace = {}, traceLimit = 8192 })
  local audio = BroadcastFixture.newAudioStandIn()
  local program = RadioProgram.new({
    catalog = manifest.catalog,
    world = {
      observeCivilMoment = function() end,
    },
    clock = civil.clock,
    random = random,
    audio = audio,
    messages = messages,
  })
  program:begin(3, signal)
  return program, civil, random, requests
end

---@param text string
---@return boolean
local function isValidUtf8(text)
  local index = 1
  while index <= #text do
    local byte = text:byte(index)
    local width
    if byte < 0x80 then
      width = 1
    elseif byte >= 0xC2 and byte <= 0xDF then
      width = 2
    elseif byte >= 0xE0 and byte <= 0xEF then
      width = 3
    elseif byte >= 0xF0 and byte <= 0xF4 then
      width = 4
    else
      return false
    end
    if index + width - 1 > #text then
      return false
    end
    for offset = 1, width - 1 do
      local continuation = text:byte(index + offset)
      if continuation == nil or continuation < 0x80 or continuation > 0xBF then
        return false
      end
    end
    index = index + width
  end
  return true
end

---@param text string
---@return string[]
local function glyphs(text)
  local out = {}
  for glyph in Utf8Glyphs.iter(text) do
    out[#out + 1] = glyph
  end
  return out
end

---@param body string[]
---@return string
local function joined(body)
  return table.concat(body, "\n")
end

function T.tests.interrupted_show_resumes_on_the_latest_reception()
  local program, _, random, requests = freshProgram(2, "clear")
  Assert.equal(program:status().show, "radio.commercial", "a seeded commercial interrupts the tuned station")

  -- Reception improves while the interruption owns the display.
  program:setSignal("weak")
  local requestsAtWeak = #requests
  local resumed = false
  for _ = 1, 500 do
    program:updateFixed()
    if program:status().show == "radio.serial-drama" then
      resumed = true
      break
    end
  end
  Assert.isTrue(resumed, "the interrupted station returns after the commercial")
  Assert.equal(#requests, requestsAtWeak + 6, "returning requests the show title, host and four bodies once")
  for _ = 1, 200 do
    program:updateFixed()
    if #program:status().body == #DRAMA_LINES then
      break
    end
  end
  local weakBody = program:status().body
  Assert.equal(#weakBody, #DRAMA_LINES, "the returned show prints all four lines")
  Assert.isTrue(isValidUtf8(joined(weakBody)), "weak reception keeps every returned line valid UTF-8")
  Assert.isTrue(
    joined(weakBody) ~= joined(DRAMA_LINES),
    "the returned show applies the weak reception that arrived during the interruption"
  )

  local requestsAfterReturn = #requests
  local rngBefore = random:capture()
  for _ = 1, 20 do
    local read = program:status()
    Assert.deepEqual(read.body, weakBody, "repeated retained reads stay identical")
  end
  Assert.equal(#requests, requestsAfterReturn, "reading status never requests new lines")
  Assert.deepEqual(random:capture(), rngBefore, "reading status never draws randomness")

  program:setSignal("clear")
  for _ = 1, 5 do
    program:updateFixed()
  end
  Assert.deepEqual(program:status().body, DRAMA_LINES, "clear reception restores the original text exactly")
  Assert.equal(#requests, requestsAfterReturn, "improving reception never re-requests lines")
  Assert.deepEqual(random:capture(), rngBefore, "changing reception never draws randomness")
  program:dispose()
end

function T.tests.weak_static_corrupts_whole_glyphs_and_clear_restores_the_original()
  local program, _, random, requests = freshProgram(1, "weak")
  Assert.equal(program:status().show, "radio.serial-drama", "the tuned station opens directly without interruption")
  for _ = 1, 300 do
    program:updateFixed()
    if #program:status().body == #DRAMA_LINES then
      break
    end
  end
  local weakBody = program:status().body
  Assert.equal(#weakBody, #DRAMA_LINES, "weak reception still prints every line")
  local text = joined(weakBody)
  Assert.isTrue(isValidUtf8(text), "weak reception never splits a UTF-8 glyph into raw bytes")
  local weakGlyphs = glyphs(text)
  local originalGlyphs = glyphs(joined(DRAMA_LINES))
  Assert.equal(#weakGlyphs, #originalGlyphs, "weak reception preserves the exact glyph count")
  local changed = 0
  for index, glyph in ipairs(weakGlyphs) do
    local original = originalGlyphs[index]
    Assert.isTrue(glyph == original or glyph == "*", "weak reception replaces whole glyphs only")
    if glyph ~= original then
      changed = changed + 1
    end
  end
  Assert.isTrue(changed > 0, "weak reception corrupts at least one glyph of the retained display")

  local requestsBefore = #requests
  local rngBefore = random:capture()
  for _ = 1, 25 do
    Assert.deepEqual(program:status().body, weakBody, "weak display reads stay retained")
  end
  Assert.equal(#requests, requestsBefore, "weak display reads request no messages")
  Assert.deepEqual(random:capture(), rngBefore, "weak display reads draw no randomness")

  program:setSignal("clear")
  Assert.deepEqual(program:status().body, DRAMA_LINES, "clear reception restores the uncorrupted original text")
  Assert.equal(#requests, requestsBefore, "clearing reception requests no new lines")
  Assert.deepEqual(random:capture(), rngBefore, "clearing reception draws no randomness")
  program:dispose()
end

return T
