-- The field-scoped contest script host: native action dispatch into
-- the runtime admission boundary, contestant registration queries over
-- the live session, winner buffer formatting from judged records, the
-- native judging identities, the held-mon nickname buffer, and the
-- time-left reading. The host owns formatting only; every contest
-- rule stays in the session owner behind it.

local Assert = require("tests.support.Assert")

local T = {}

local function requireHost()
  local ok, host = pcall(require, "game.hgss.src.field.BugContestScriptHost")
  Assert.isTrue(
    ok and host ~= nil,
    "a field-scoped contest script host exists at game.hgss.src.field.BugContestScriptHost"
  )
  return host
end

local function fakeSession(overrides)
  local session = {
    contestantsList = { { id = 3 }, { id = 5 } },
    held = nil,
    partyCount = 4,
    left = 13,
  }
  function session:contestants()
    return self.contestantsList
  end
  function session:heldMon()
    return self.held
  end
  function session:originalPartyCount()
    return self.partyCount
  end
  function session:timeLeft()
    return self.left
  end
  function session:judge()
    return self.judgeResult
  end
  function session:winner(rank)
    return self.winnerRecords[rank]
  end
  for key, value in pairs(overrides or {}) do
    session[key] = value
  end
  return session
end

local function fakeRuntime(session)
  local calls = {}
  local catalog = {
    species = function(_, key)
      return { nativeId = 9000 + #tostring(key), name = "SPECIES_" .. tostring(key) }
    end,
    item = function(_, key)
      return { nativeId = key == "EVERSTONE" and 9042 or 7000 }
    end,
  }
  local runtime = {
    bugContest = session,
    playerData = { profile = { name = "GOLD" } },
    monService = {
      catalog = function()
        return catalog
      end,
    },
    itemCatalog = catalog,
    bagService = {
      catalog = function()
        return catalog
      end,
    },
    messageProvider = nil,
  }
  runtime.messageProvider = {
    acquireBank = function(_, bank)
      return { bank = bank }
    end,
    get = function(_, bank, messageId)
      return { text = "MSG" .. bank .. ":" .. messageId }
    end,
    releaseBank = function() end,
  }
  function runtime:beginBugContest(weekday)
    calls[#calls + 1] = { "begin", weekday }
  end
  function runtime:finishBugContest()
    calls[#calls + 1] = { "finish" }
  end
  return runtime, calls
end

function T.actions_dispatch_into_the_runtime_admission_boundary()
  local Host = requireHost()
  local runtime, calls = fakeRuntime(fakeSession())
  local host = Host.new(runtime)
  host:action(0, 2)
  host:action(1, 0)
  host:action(2, 6)
  Assert.deepEqual(
    calls,
    { { "begin", 2 }, { "finish" }, { "finish" } },
    "every nonzero action reaches the finish boundary, exactly like the native else"
  )
end

function T.registration_queries_read_the_live_session_contestants()
  local Host = requireHost()
  local host = Host.new(fakeRuntime(fakeSession()))
  Assert.isTrue(host:isRegistered(3), "a drawn contestant answers registered")
  Assert.isTrue(host:isRegistered(5), "the second drawn contestant answers registered")
  Assert.isFalse(host:isRegistered(4), "an undrawn identity answers unregistered")
end

function T.time_left_reads_the_session_and_defaults_to_one_without_an_owner()
  local Host = requireHost()
  local withOwner = Host.new(fakeRuntime(fakeSession()))
  Assert.equal(withOwner:timeLeft(), 13, "time left reads the live session")
  local withoutOwner = Host.new(fakeRuntime(nil))
  Assert.equal(withoutOwner:timeLeft(), 1, "time left without an owner reads the native floor")
end

function T.judging_maps_the_session_result_to_native_identities()
  local Host = requireHost()
  local session = fakeSession({
    judgeResult = { placement = 1, prizeKey = "EVERSTONE", speciesKey = "EEVEE" },
  })
  local host = Host.new(fakeRuntime(session))
  local judged = host:judge()
  Assert.equal(judged.placement, 1, "judging reports the native placement")
  Assert.equal(judged.prize, 9042, "judging reports the prize native item identity")
  Assert.equal(judged.species, 9005, "judging reports the held species native identity")
end

function T.judging_without_a_catch_reports_species_zero()
  local Host = requireHost()
  local session = fakeSession({
    judgeResult = { placement = 3, prizeKey = "SHED_SHELL", speciesKey = nil },
  })
  local host = Host.new(fakeRuntime(session))
  Assert.equal(host:judge().species, 0, "no catch judges to the native species zero")
end

function T.winner_buffers_format_npc_and_player_records_from_judged_winners()
  local Host = requireHost()
  local session = fakeSession({
    winnerRecords = {
      [0] = { isPlayer = false, id = 3, species = "EEVEE", score = 42 },
      [1] = { isPlayer = true, species = "EEVEE", score = 7 },
    },
  })
  local host = Host.new(fakeRuntime(session))
  local npc = host:winner(0)
  Assert.equal(npc[0], "MSG246:81", "the opponent name reads its contest bank message by identity")
  Assert.equal(npc[1], "SPECIES_EEVEE", "the opponent species buffers through the mon catalog")
  Assert.equal(npc[2], "MSG730:20", "the opponent trainer class reads its contest-bank message by mapped class")
  Assert.equal(npc[3], "42 ", "the opponent score fills the three-wide left-aligned field")

  local player = host:winner(1)
  Assert.equal(player[0], "GOLD", "the player winner buffers the profile name")
  Assert.equal(player[1], "SPECIES_EEVEE", "the player winner buffers the held species")
  Assert.isNil(player[2], "the player winner omits the trainer class record")
  Assert.equal(player[3], "7  ", "the player score fills the three-wide left-aligned field")
end

function T.nickname_buffer_reports_only_a_held_catch_and_the_original_party_fullness()
  local Host = requireHost()
  local empty = Host.new(fakeRuntime(fakeSession()))
  local absent = empty:nicknameBuffer()
  Assert.isNil(absent.text, "no held catch buffers no nickname text")
  Assert.isFalse(absent.fullParty, "no held catch never reports a full party")

  local heldMon = { species = "EEVEE", form = 0, nickname = "BUGGY", personality = 77 }
  local session = fakeSession({ held = heldMon, partyCount = 6 })
  local full = Host.new(fakeRuntime(session)):nicknameBuffer()
  Assert.equal(full.text, "BUGGY", "the held nickname buffers")
  Assert.isTrue(full.fullParty, "a six-mon original party reports full")

  session.partyCount = 4
  local notFull = Host.new(fakeRuntime(session)):nicknameBuffer()
  Assert.equal(notFull.text, "BUGGY", "the held nickname still buffers")
  Assert.isFalse(notFull.fullParty, "a reduced original party reports not full")
end

-- Without a session owner the registration and nickname queries refuse
-- loudly like the native unconditional dereference; only time-left
-- keeps its native floor default.
function T.queries_without_an_owner_refuse_instead_of_answering_plausibly()
  local Host = requireHost()
  local host = Host.new(fakeRuntime(nil))
  Assert.throws(function()
    return host:isRegistered(3)
  end, "registration without an owner refuses")
  Assert.throws(function()
    return host:nicknameBuffer()
  end, "the nickname buffer without an owner refuses")
  Assert.equal(host:timeLeft(), 1, "time left keeps the native no-owner floor")
end

return { tests = T }
