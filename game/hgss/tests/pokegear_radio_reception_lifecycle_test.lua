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
local DRAMA_LINES = { "café", "naïve", "résumé" }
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

---@param dramaLines string[]?
---@return table messages, table requests
local function syntheticProvider(dramaLines)
  local lines = dramaLines or DRAMA_LINES
  local glyph = glyphFactory()
  local bank412 = {}
  for id = 0, 40 do
    bank412[id + 1] = message(glyph, id == 0 and COMMERCIAL_TITLE or "spot " .. id)
  end
  local bank413 = {}
  for id = 0, 25 do
    local text
    if id == 0 then
      text = DRAMA_TITLE
    elseif id == 1 then
      text = "DRAMA HOST"
    elseif id == 2 then
      text = lines[1]
    elseif id == 3 then
      text = lines[3]
    elseif id >= 4 then
      text = lines[2]
    else
      text = "unused"
    end
    bank413[id + 1] = message(glyph, text)
  end
  local provider = FieldMessageFixture.provider({ [413] = bank413, [412] = bank412 })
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

---@param seed integer
---@param signal string
---@param dramaLines string[]?
local function freshProgram(seed, signal, dramaLines)
  local manifest = BroadcastFixture.fixtureManifest()
  local messages, requests = syntheticProvider(dramaLines)
  local civil = BroadcastFixture.newCivilCell({
    year = 2024,
    month = 1,
    day = 8,
    hour = 10,
    minute = 0,
    second = 0,
  })
  local trace = {}
  local random = PokegearRandom.new(seed, { trace = trace, traceLimit = 8192 })
  local audio = BroadcastFixture.newAudioStandIn()
  local program = RadioProgram.new({
    catalog = manifest.catalog,
    world = {
      observeCivilMoment = function() end,
      flagSet = function()
        return false
      end,
      flypointVisited = function()
        return false
      end,
      hasBadge = function()
        return false
      end,
      badgeCount = function()
        return 0
      end,
      hasPokedex = function()
        return false
      end,
      region = function()
        return "johto"
      end,
    },
    clock = civil.clock,
    random = random,
    audio = audio,
    messages = messages,
    glyphAdvance = BroadcastFixture.glyphAdvance,
  })
  program:begin(3, signal)
  return program, civil, random, requests, audio, trace
end

-- The MT draws recorded under the static label, in draw order.
---@param trace table
---@return integer[]
local function staticDraws(trace)
  local draws = {}
  for _, record in ipairs(trace) do
    if record.stream == "mt" and record.label == "radio_static" then
      draws[#draws + 1] = record.value
    end
  end
  return draws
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
  local program, _, random, requests, audio = freshProgram(2, "clear")
  Assert.equal(program:status().show, "radio.serial-drama", "the tuned drama opens directly")

  -- Run the episode to its outro jingle, then let the commercial own the
  -- display while reception drops to weak.
  local function drive(budget)
    for _ = 1, budget do
      program:updateFixed()
      if audio.latch == "radio.talk.jingle" and audio.playing == true then
        audio:complete()
      end
    end
  end
  local commercial = false
  for _ = 1, 2000 do
    program:updateFixed()
    if audio.latch == "radio.talk.jingle" and audio.playing == true then
      audio:complete()
    end
    if program:status().show == "radio.commercial" then
      commercial = true
      break
    end
  end
  Assert.isTrue(commercial, "the completed episode reaches its commercial")
  program:setSignal("weak")
  local requestsAtWeak = #requests
  local resumed = false
  for _ = 1, 2000 do
    program:updateFixed()
    if audio.latch == "radio.talk.jingle" and audio.playing == true then
      audio:complete()
    end
    if program:status().show == "radio.serial-drama" then
      resumed = true
      break
    end
  end
  Assert.isTrue(resumed, "the interrupted station returns after the commercial")
  Assert.equal(#requests, requestsAtWeak + 5, "returning requests the show title, host and three bodies once")
  for _ = 1, 200 do
    program:updateFixed()
    if #program:status().body == #DRAMA_LINES then
      break
    end
  end
  local weakBody = program:status().body
  Assert.equal(#weakBody, #DRAMA_LINES, "the returned show prints all three lines")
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

  -- Clearing reception never rewrites what already printed.
  program:setSignal("clear")
  for _ = 1, 5 do
    program:updateFixed()
  end
  Assert.deepEqual(program:status().body, weakBody, "clear reception leaves printed garble in place")
  Assert.equal(#requests, requestsAfterReturn, "improving reception never re-requests lines")
  Assert.deepEqual(random:capture(), rngBefore, "changing reception never draws randomness")
  program:dispose()
end

function T.tests.weak_static_corrupts_whole_glyphs_at_emission_clear_never_rewrites()
  local program, _, random, requests, _, trace = freshProgram(1, "weak")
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
    Assert.isTrue(
      glyph == original or glyph == "…" or glyph == "‥" or glyph == "․",
      "weak reception replaces whole glyphs with dot-tier glyphs only"
    )
    if glyph ~= original then
      changed = changed + 1
    end
  end
  Assert.isTrue(changed > 0, "weak reception corrupts at least one glyph of the retained display")

  -- One MT draw per non-space glyph of every emitted line, and the seeded
  -- draws corrupt exactly the glyphs their tier formula selects.
  local draws = staticDraws(trace)
  local expectedDraws = 0
  for _, line in ipairs(DRAMA_LINES) do
    for glyph in Utf8Glyphs.iter(line) do
      if glyph ~= " " then
        expectedDraws = expectedDraws + 1
      end
    end
  end
  Assert.equal(#draws, expectedDraws, "weak reception draws once per non-space glyph")
  Assert.deepEqual(
    weakBody,
    { "c…f…", "naï…e", "r……u……" },
    "the seeded MT stream corrupts each line by glyph-width tier"
  )

  local requestsBefore = #requests
  local rngBefore = random:capture()
  for _ = 1, 25 do
    Assert.deepEqual(program:status().body, weakBody, "weak display reads stay retained")
  end
  Assert.equal(#requests, requestsBefore, "weak display reads request no messages")
  Assert.deepEqual(random:capture(), rngBefore, "weak display reads draw no randomness")

  program:setSignal("clear")
  Assert.deepEqual(program:status().body, weakBody, "clear reception never rewrites already-printed lines")
  Assert.equal(#requests, requestsBefore, "clearing reception requests no new lines")
  Assert.deepEqual(random:capture(), rngBefore, "clearing reception draws no randomness")
  program:dispose()
end

function T.tests.clear_signal_consumes_no_static_draws_and_corrupts_nothing()
  local program, _, _, _, _, trace = freshProgram(1, "clear")
  Assert.equal(program:status().show, "radio.serial-drama", "the clear scenario opens the same drama")
  for _ = 1, 300 do
    program:updateFixed()
    if #program:status().body == #DRAMA_LINES then
      break
    end
  end
  Assert.deepEqual(program:status().body, DRAMA_LINES, "clear reception prints every line pristine")
  Assert.equal(#staticDraws(trace), 0, "clear reception draws no static randomness")
  program:dispose()
end

function T.tests.weak_static_tiers_glyphs_by_width_and_skips_spaces()
  local lines = { "fi", "il", "a f" }
  local program, _, _, _, _, trace = freshProgram(2, "weak", lines)
  Assert.equal(program:status().show, "radio.serial-drama", "the tier scenario opens the same drama")
  for _ = 1, 300 do
    program:updateFixed()
    if #program:status().body == #lines then
      break
    end
  end
  Assert.deepEqual(
    program:status().body,
    { "‥․", "․‥", "… ‥" },
    "wide glyphs become ellipses, mid glyphs two dots, narrow glyphs one dot"
  )
  Assert.equal(#staticDraws(trace), 6, "spaces draw no static randomness")
  program:dispose()
end

return T
