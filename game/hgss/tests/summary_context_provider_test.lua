-- The live summary display context carries each party member's own juice
-- row, read fresh from the mon service on every provision: a row change
-- in the party reaches the next context, rows are detached copies, and
-- detached box subjects are never supplied here.

local Assert = require("tests.support.Assert")
local FieldMenuCompositionCoordinator = require("game.hgss.src.field.FieldMenuCompositionCoordinator")

local T = {}

local function runtimeWith(rows)
  local state = { rows = rows }
  local monService = {
    partyCount = function()
      return #state.rows
    end,
    partyAprijuice = function(_, slot0)
      local juiceRow = assert(state.rows[slot0 + 1], "party rows stay inside the occupied set")
      return {
        power = juiceRow.power,
        stamina = juiceRow.stamina,
        skill = juiceRow.skill,
        jump = juiceRow.jump,
        speed = juiceRow.speed,
      }
    end,
  }
  local runtime = {
    playerData = { profile = { trainerId = 12345, name = "GOLD", gender = 0 } },
    localClock = {
      nowLocal = function()
        return { day = 13 }
      end,
    },
    eventState = {
      isFlagSet = function()
        return true
      end,
    },
    monService = monService,
    dexKnowledge = {
      hasNationalDex = function()
        return false
      end,
    },
  }
  return runtime, state
end

local function manifest()
  local specials = {}
  for slot = 1, 14 do
    specials[slot] = "special description " .. slot
  end
  return {
    performance = {
      zeroAprijuice = { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
    },
    ribbons = { initialSpecialDescriptions = specials },
  }
end

function T.summary_context_supplies_live_party_rows_fresh_each_provision()
  local rows = {
    { power = 40, stamina = -20, skill = 15, jump = 3, speed = -7 },
    { power = 0, stamina = 0, skill = 0, jump = 0, speed = 0 },
  }
  local runtime, state = runtimeWith(rows)
  Assert.isTrue(
    type(FieldMenuCompositionCoordinator.summaryContextProvider) == "function",
    "the menu composition must expose its summary context provider"
  )
  local provide = FieldMenuCompositionCoordinator.summaryContextProvider(runtime, manifest())

  local context = provide()
  Assert.equal(context.dayOfMonth, 13)
  Assert.equal(context.performanceEnabled, true)
  Assert.deepEqual(context.aprijuiceBySlot, rows, "each occupied slot carries its live party row, not zeros")

  context.aprijuiceBySlot[1].power = 127
  Assert.deepEqual(provide().aprijuiceBySlot, rows, "provisioned rows are detached from later caller edits")

  state.rows[1] = { power = -5, stamina = 6, skill = -7, jump = 8, speed = -9 }
  Assert.deepEqual(provide().aprijuiceBySlot[1], state.rows[1], "a changed party row reaches the next provision")
end

return { tests = T }
