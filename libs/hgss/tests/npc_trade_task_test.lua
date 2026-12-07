-- The NPC trade application task fails fast before mutating anything: the
-- exchange receipt, the screen fade, and the overworld leave all happen
-- after the trade picture animations validate, so a stale cache faults
-- with the field intact instead of stranding it black after the leave.
-- Only the named task shape, the validation order, and the no-receipt
-- failure contract live here; the exchange math itself belongs to the
-- NPC trade service suite and the full journey belongs to acceptance.

local Assert = require("tests.support.Assert")
local NpcTradeTask = require("libs.hgss.src.script.tasks.NpcTradeTask")

local T = {}

local function speciesRecord(name, nativeId)
  return {
    name = name,
    nativeId = nativeId,
    genderRatio = 127,
    flip = false,
  }
end

local function openService()
  local calls = { exchanges = 0 }
  local catalog = {
    BELLSPROUT = speciesRecord("BELLSPROUT", 69),
    ONIX = speciesRecord("ONIX", 95),
  }
  local mons = {
    party = {},
  }
  function mons:catalog()
    return {
      species = function(_, key)
        return assert(catalog[key], "the fixture catalog carries " .. tostring(key))
      end,
    }
  end
  function mons:partyMon(slot0)
    return self.party[slot0 + 1]
  end
  function mons:partyCount()
    return #self.party
  end
  return mons, calls, catalog
end

local function give(mons, species, personality)
  mons.party[#mons.party + 1] = {
    species = species,
    form = 0,
    nickname = species,
    personality = personality or 1234,
    origin = { trainerId = 7, trainerName = "GOLD", trainerGender = 0, language = "english", game = "heartgold" },
  }
end

local function npcTradeDouble(calls, mons, offeredSpecies)
  local npcTrade = {}
  function npcTrade:tradeIdentity(tradeId)
    Assert.equal(tradeId, 0, "the task validates the requested trade identity")
    return { offeredSpecies = offeredSpecies or "ONIX" }
  end
  function npcTrade:exchange(tradeId, slot0)
    calls.exchanges = calls.exchanges + 1
    local outgoing = mons:partyMon(slot0)
    return {
      outgoing = outgoing,
      incoming = {
        species = offeredSpecies or "ONIX",
        form = 0,
        nickname = "Rocky",
        personality = 9711,
        origin = { trainerId = 48926, trainerName = "Rudy", trainerGender = 0, language = "english", game = "heartgold" },
      },
    }
  end
  return npcTrade
end

local function careDouble(calls, behaviour)
  local care = {}
  function care:assertTradeAnimations(outgoingKey, incomingKey)
    calls.validated = calls.validated or {}
    calls.validated[#calls.validated + 1] = { outgoingKey, incomingKey }
    if behaviour == "stale" then
      error("trade manifest unavailable: stale cache", 0)
    end
  end
  return care
end

local function context(mons, npcTrade, care)
  return {
    services = {
      mons = mons,
      npcTrade = npcTrade,
      pokemonCare = care,
      timeOfDay = {
        currentCode = function()
          return 0
        end,
      },
      screen = {},
      overworld = {},
    },
    instance = { scriptId = "test-trade", locals = {} },
  }
end

function T.create_validates_animations_before_committing_the_receipt()
  local mons, calls = openService()
  give(mons, "BELLSPROUT")
  local npcTrade = npcTradeDouble(calls, mons, "ONIX")
  local careCalls = {}
  local care = careDouble(careCalls, "stale")
  local ok, err = pcall(NpcTradeTask.create, { tradeId = 0, slot = 0 }, context(mons, npcTrade, care))
  Assert.isFalse(ok, "a stale trade cache faults the trade application")
  Assert.isTrue(err ~= nil, "the fault carries its cause")
  Assert.equal(calls.exchanges, 0, "no receipt is committed before the animations validate")
  Assert.equal(#careCalls.validated, 1, "the task validates exactly once before exchanging")
  Assert.equal(careCalls.validated[1][1], "BELLSPROUT", "validation names the outgoing species")
  Assert.equal(careCalls.validated[1][2], "ONIX", "validation names the offered species")
end

function T.create_exchanges_once_the_animations_validate()
  local mons, calls = openService()
  give(mons, "BELLSPROUT")
  local npcTrade = npcTradeDouble(calls, mons, "ONIX")
  local careCalls = {}
  local care = careDouble(careCalls, "ready")
  local state = NpcTradeTask.create({ tradeId = 0, slot = 0 }, context(mons, npcTrade, care))
  Assert.equal(calls.exchanges, 1, "a validated trade commits its receipt exactly once")
  Assert.equal(#careCalls.validated, 1, "validation runs before the exchange")
  Assert.equal(state.tradeId, 0, "the task carries its trade identity")
  Assert.equal(state.slot, 0, "the task carries its party position")
  Assert.equal(state.stage, "fade_out", "the validated task starts at the source fade-out")
  Assert.notNil(state.request, "the validated task carries its scene request")
end

return { tests = T }
