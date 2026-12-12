-- The durable Baoba changed-area payload in the phone owner: an atomic
-- ordered area list coupled to trigger six only at publication, strict
-- validation with no silent normalization, the version-two to
-- version-three migration that clears only the stale trigger bit, and
-- the live arrangement read resolving stored type ids through the
-- message provider. All state runs through the real companion owner;
-- only the message bank is a recording double shaped like the
-- production provider.

local Assert = require("tests.support.Assert")
local PokegearState = require("libs.hgss.src.save.PokegearState")

local T = {}

local BAOBA_KEY = "custom.baoba"
local TRIGGER_6 = "gear.trigger.6"
local TRIGGER_9 = "gear.trigger.9"

---@return table catalog reference record for the state doubles
local function catalogRefs()
  return { catalog = { contacts = { { key = BAOBA_KEY } }, locations = {} } }
end

---@return table a fresh companion state over the fixture catalog
local function freshState()
  local state = PokegearState.new({ seed = 7 }, catalogRefs())
  state:registerContact(BAOBA_KEY)
  return state
end

-- Publishing replaces the stored list and trigger six in one owner
-- mutation: a repeat of the same list spends no revision, a new list
-- replaces (never unions), an empty list clears both, reads are
-- detached, and the caller's input list is copied.
function T.publishing_replaces_the_payload_and_trigger_atomically()
  local state = freshState()
  Assert.equal(state:revision(), 1, "contact registration is the only opening mutation")
  Assert.deepEqual(state:readPhone().safariAreas, {}, "a fresh phone carries an empty changed-area list")

  local ids = { 3, 1 }
  state:replaceSafariArrangement(ids)
  ids[1] = 9
  Assert.deepEqual(state:readPhone().safariAreas, { 3, 1 }, "the stored list is a copy of the published ids")
  Assert.equal(state:readPhone().triggers[TRIGGER_6], true, "a nonempty publication raises trigger six")
  Assert.equal(state:revision(), 2, "the publication advances the revision once")

  state:replaceSafariArrangement({ 3, 1 })
  Assert.equal(state:revision(), 2, "republishing the identical list changes nothing")

  local detached = state:readPhone()
  detached.safariAreas[1] = 11
  Assert.deepEqual(state:readPhone().safariAreas, { 3, 1 }, "phone reads never alias the stored list")

  state:replaceSafariArrangement({ 2 })
  Assert.deepEqual(state:readPhone().safariAreas, { 2 }, "a later publication replaces rather than unions")
  Assert.equal(state:revision(), 3, "the replacement advances the revision once more")

  state:replaceSafariArrangement({})
  Assert.deepEqual(state:readPhone().safariAreas, {}, "an empty eligible publication clears the list")
  Assert.isNil(state:readPhone().triggers[TRIGGER_6], "an empty eligible publication clears trigger six")
  Assert.equal(state:revision(), 4, "the clearing publication advances the revision once")

  state:replaceSafariArrangement({ 4 })
  state:setTrigger(TRIGGER_6, false)
  Assert.deepEqual(state:readPhone().safariAreas, { 4 }, "consuming the trigger bit alone keeps the payload")
end

-- Malformed publications refuse before anything moves: duplicates,
-- holes, out-of-range or fractional ids, overlong lists, and non-lists
-- leave the stored list, the trigger, and the revision untouched.
function T.malformed_publications_refuse_without_mutation()
  local state = freshState()
  state:replaceSafariArrangement({ 5, 2 })
  local revision = state:revision()
  local holey = {}
  holey[1] = 1
  holey[3] = 2
  local attempts = {
    { 1, 1 },
    { 12 },
    { -1 },
    { 1.5 },
    { 0, 1, 2, 3, 4, 5, 6 },
    holey,
    "plains",
  }
  for index, bad in ipairs(attempts) do
    Assert.throws(function()
      state:replaceSafariArrangement(bad)
    end, "malformed publication " .. index .. " refuses")
    Assert.deepEqual(state:readPhone().safariAreas, { 5, 2 }, "a refused publication keeps the stored list")
    Assert.equal(state:readPhone().triggers[TRIGGER_6], true, "a refused publication keeps trigger six")
    Assert.equal(state:revision(), revision, "a refused publication spends no revision")
  end
end

-- The generic trigger switch never creates trigger six over an empty
-- payload: only the arrangement publication raises the pair, and a
-- refused switch spends no revision.
function T.the_generic_switch_refuses_trigger_six_without_a_payload()
  local state = freshState()
  local revision = state:revision()
  Assert.throws(function()
    state:setTrigger(TRIGGER_6, true)
  end, "raising trigger six over an empty payload refuses")
  Assert.isNil(state:readPhone().triggers[TRIGGER_6], "the refused switch leaves trigger six clear")
  Assert.equal(state:revision(), revision, "the refused switch spends no revision")
end

-- The incoming-call façade forwards an eligible scan to the same owner
-- operation: a nonempty list raises trigger six through the published
-- entry point and an empty list clears it, with no other call state
-- moving.
function T.incoming_calls_publish_through_the_phone_owner()
  local IncomingCalls = require("game.hgss.src.pokegear.IncomingCalls")
  local state = freshState()
  local calls = IncomingCalls.new({
    state = state,
    catalog = { contacts = {}, callTriggers = {} },
    calendar = { observeField = function() end },
    random = {
      mt = function()
        return 0
      end,
      lc = function()
        return 0
      end,
    },
    world = {},
    startCallScript = function()
      return "scene"
    end,
    mapReceivesCalls = function()
      return true
    end,
  })
  calls:publishSafariArrangement({ 5, 2 })
  Assert.deepEqual(state:readPhone().safariAreas, { 5, 2 }, "the facade stores the published list")
  Assert.equal(state:readPhone().triggers[TRIGGER_6], true, "the facade raises trigger six")
  calls:publishSafariArrangement({})
  Assert.deepEqual(state:readPhone().safariAreas, {}, "an empty scan clears the stored list through the facade")
  Assert.isNil(state:readPhone().triggers[TRIGGER_6], "an empty scan clears trigger six through the facade")
  calls:dispose()
end

-- Version-two records migrate by adding the empty list and clearing
-- only the stale trigger-six bit (no payload was ever recorded to
-- recover); every other trigger survives and the input bucket is not
-- mutated.
function T.version_two_records_migrate_clearing_only_the_stale_bit()
  local state = freshState()
  state:replaceSafariArrangement({ 0 })
  state:setTrigger(TRIGGER_9, true)
  local bucket = state:capture()
  bucket.schema = "hgss-pokegear-v2"
  bucket.stateVersion = 2
  bucket.phone.safariAreas = nil

  local restored = PokegearState.restore(bucket, catalogRefs())
  Assert.equal(restored:capture().schema, "hgss-pokegear-v3", "restored records write the current schema")
  Assert.equal(restored:capture().stateVersion, 3, "restored records write the current version")
  Assert.deepEqual(restored:readPhone().safariAreas, {}, "migration seeds an empty changed-area list")
  Assert.isNil(restored:readPhone().triggers[TRIGGER_6], "the stale bit without a payload clears")
  Assert.equal(restored:readPhone().triggers[TRIGGER_9], true, "unrelated pending triggers survive migration")

  Assert.equal(bucket.schema, "hgss-pokegear-v2", "migration never mutates the input bucket schema")
  Assert.isNil(bucket.phone.safariAreas, "migration never writes into the input bucket")
  Assert.equal(bucket.phone.triggers[TRIGGER_6], true, "migration never clears bits in the input bucket")
end

-- Version-one records chain through the history migration into
-- version two and then into the current version, keeping the migrated
-- caller journal alongside the new empty payload.
function T.version_one_records_chain_through_both_migrations()
  local state = freshState()
  state:replaceSafariArrangement({ 0 })
  local bucket = state:capture()
  bucket.schema = "hgss-pokegear-v1"
  bucket.stateVersion = 1
  bucket.phone.safariAreas = nil
  bucket.phone.history = { [BAOBA_KEY] = true }

  local restored = PokegearState.restore(bucket, catalogRefs())
  Assert.deepEqual(
    restored:readPhone().history,
    { [0] = { BAOBA_KEY }, {}, {} },
    "the flat version-one journal migrates into its chunk lists"
  )
  Assert.equal(restored:capture().stateVersion, 3, "the record lands on the current version")
  Assert.deepEqual(restored:readPhone().safariAreas, {}, "the chained migration seeds the empty payload")
  Assert.isNil(restored:readPhone().triggers[TRIGGER_6], "the chained migration clears the stale bit")
end

-- Current records validate strictly: a trigger bit raised over an
-- empty payload and any malformed list refuse restoration, while a
-- nonempty payload whose bit was already consumed at call launch is a
-- valid resting state.
function T.current_records_reject_inconsistent_payloads()
  local state = freshState()
  state:replaceSafariArrangement({ 3, 1 })

  local consumed = state:capture()
  consumed.phone.triggers[TRIGGER_6] = nil
  local restored = PokegearState.restore(consumed, catalogRefs())
  Assert.deepEqual(restored:readPhone().safariAreas, { 3, 1 }, "a consumed bit with its payload restores")

  local function corrupt(mutate, why)
    local bucket = state:capture()
    mutate(bucket)
    Assert.throws(function()
      return PokegearState.restore(bucket, catalogRefs())
    end, why)
  end
  corrupt(function(bucket)
    bucket.phone.safariAreas = {}
  end, "trigger six over an empty payload refuses")
  corrupt(function(bucket)
    bucket.phone.safariAreas = { 3, 3 }
  end, "a duplicated area id refuses")
  corrupt(function(bucket)
    bucket.phone.safariAreas = { 12 }
  end, "an out-of-range area id refuses")
  corrupt(function(bucket)
    bucket.phone.safariAreas = nil
  end, "a missing payload refuses")
end

-- A recording double shaped like the production message provider: the
-- area-name bank read by entry, formatted to plain text.
---@return table provider
local function areaNameProvider()
  local function nameFor(bankId, entry)
    Assert.equal(bankId, 428, "area names resolve through the native area-name bank")
    return "area-name-" .. tostring(entry)
  end
  return {
    acquireBank = function(_, _bankId)
      return true
    end,
    get = function(_, bankId, entry)
      return { text = nameFor(bankId, entry) }
    end,
    format = function(_, template, _subs, _opts)
      return { text = template.text, hadUnresolvedSubstitutions = false }
    end,
    releaseBank = function() end,
    line = function(_, bankId, entry)
      return nameFor(bankId, entry)
    end,
  }
end

-- The live arrangement read comes from the injected companion state
-- alone: stored type ids resolve to localized names in stored order
-- (never re-derived from any layout), and the read still answers after
-- the trigger bit was consumed at launch.
function T.arrangement_reads_resolve_stored_ids_through_the_provider()
  local PhoneWorldContext = require("game.hgss.src.pokegear.PhoneWorldContext")
  local state = freshState()
  state:replaceSafariArrangement({ 5, 2 })
  local provider = areaNameProvider()
  local flags = {
    getVar = function()
      return 0
    end,
    isFlagSet = function()
      return false
    end,
  }
  local world = PhoneWorldContext.new({
    state = state,
    runtime = { messageProvider = provider, eventState = flags },
    flags = flags,
    messages = provider,
  })
  Assert.deepEqual(
    world:read("safari.arrangement"),
    { count = 2, names = { "area-name-5", "area-name-2" } },
    "stored ids resolve to names in stored order"
  )
  state:setTrigger(TRIGGER_6, false)
  Assert.deepEqual(
    world:read("safari.arrangement"),
    { count = 2, names = { "area-name-5", "area-name-2" } },
    "the arrangement still reads after its trigger bit was consumed"
  )
  state:replaceSafariArrangement({})
  Assert.deepEqual(
    world:read("safari.arrangement"),
    { count = 0, names = {} },
    "an emptied payload reads as the zero arrangement"
  )
end

return { tests = T }
