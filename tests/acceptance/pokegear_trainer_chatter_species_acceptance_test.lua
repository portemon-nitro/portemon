-- Trainer chatter species through the production field composition:
-- repeated incoming calls from Ralph (a fisherman whose chatter lines
-- name both his party species and a wild encounter species) publish
-- real species names in every slot. The encounter slot reads the
-- caller's own map encounter table, so a wild-name line must never
-- carry the empty-species placeholder.

local Assert = require("tests.support.Assert")
local Fixture = require("tests.support.PokegearJourneyFixture")
local LocalClock = require("game.src.LocalClock")
local PokegearSources = require("romdump.src.config.PokegearSources")

local DERIVED_ASSETS = {}
for _, key in ipairs(Fixture.JOURNEY_ASSETS) do
  DERIVED_ASSETS[#DERIVED_ASSETS + 1] = key
end
for _, bankId in ipairs({ 271, 279, 280, 640, 664, 675, 716, 730 }) do
  DERIVED_ASSETS[#DERIVED_ASSETS + 1] = "message-bank:" .. tostring(bankId)
end
for _, bankId in ipairs(PokegearSources.phoneMessageBankIds()) do
  DERIVED_ASSETS[#DERIVED_ASSETS + 1] = "message-bank:" .. tostring(bankId)
end

local T = {
  metadata = {
    capabilities = { "rom_dump" },
    derivedAssets = DERIVED_ASSETS,
    tags = { "pokegear" },
  },
  tests = {},
}

function T.tests.incoming_trainer_chatter_names_real_species()
  local clock = LocalClock.new(function()
    return { year = 2024, month = 1, day = 8, hour = 10, minute = 0, second = 0 }
  end)
  Fixture.withGame(Fixture.TOWN, function(game)
    local catalog = assert(game.runtime.pokegearCatalog, "the field runtime owns the ROM-derived phone catalog")
    local state = assert(game.runtime.pokegearState, "the field runtime owns the phonebook state")
    local ralph = nil
    for _, contact in ipairs(catalog.contacts) do
      if contact.id == 11 then
        ralph = contact
      end
    end
    ralph = assert(ralph, "the fisherman caller exists in the compiled phonebook")
    state:registerContact(ralph.key)
    local host = assert(game.runtime.pokegearApplications, "the runtime owns the real script host")
    local haystack = {}
    local sawPartySpecies, sawEncounterSpecies = false, false
    -- Five answered rings walk the deterministic gate rolls across both
    -- chatter branches: the party line and the wild-encounter lines.
    for attempt = 1, 5 do
      local handle = host:open({
        mode = "call",
        request = {
          id = "chatter-ralph-" .. attempt,
          contact = ralph.key,
          direction = "incoming",
          kind = "incoming",
        },
        parentOwner = "script:chatter-proof",
      })
      local call = nil
      for _ = 1, 40 do
        local status = host:status()
        local view = status and status.view
        call = view and view.call
        if call ~= nil and call.stage == "message" and call.lines ~= nil and #call.lines > 0 then
          break
        end
        host:step(handle, { { type = "advance" } })
      end
      call = assert(call, "every answered ring publishes its conversation")
      for _, page in ipairs(call.lines) do
        haystack[#haystack + 1] = tostring(page.text)
      end
      host:close(handle)
    end
    local joined = table.concat(haystack, "\n")
    local partyMonCatalog = assert(game.runtime.monCatalog, "the field runtime owns its mon catalog")
    local flat = joined:gsub("%s+", " ")
    for species in flat:gmatch("with my ([A-Z][A-Z0-9]*) than") do
      local ok, record = pcall(function()
        return partyMonCatalog:species(species)
      end)
      if ok and type(record) == "table" and record.name == species then
        sawPartySpecies = true
      end
    end
    -- The wild slot draws from the caller map's encounter table at
    -- the RTC-seeded stream, so any real species name may speak; the
    -- assertion is that the named species resolves in the mon catalog
    -- rather than one fixed draw.
    local monCatalog = assert(game.runtime.monCatalog, "the field runtime owns its mon catalog")
    for species in flat:gmatch("wild ([A-Z][A-Z0-9]*)") do
      local ok, record = pcall(function()
        return monCatalog:species(species)
      end)
      if ok and type(record) == "table" and record.name == species then
        sawEncounterSpecies = true
      end
    end
    Assert.isTrue(sawPartySpecies, "the party chatter line names the caller's own species, got:\n" .. joined)
    Assert.isTrue(
      sawEncounterSpecies,
      "the wild chatter lines name a real encounter species from the caller's map, got:\n" .. joined
    )
    Assert.isFalse(
      joined:find("-----", 1, true) ~= nil,
      "no chatter line carries the empty-species placeholder, got:\n" .. joined
    )
  end, { localClock = clock })
end

return T
