-- The saved Hall of Fame history: newest-first bounded records, an independent
-- total sequence, and detached by-value snapshots a later party can never
-- rewrite. The owner is a closed save schema: it restores only what it
-- understands, rejects malformed records without repairing them, drops Eggs and
-- empty slots, and resets an unavailable or invalid history when a new record
-- arrives.

local Assert = require("tests.support.Assert")
local HallOfFameState = require("libs.hgss.src.save.HallOfFameState")

local T = { tests = {} }

local SCHEMA = "hgss-hall-of-fame-v1"
local CAPACITY = 30
local TOTAL_CAP = 9999

---@param species string
---@param level integer
---@return table
local function mon(species, level)
  return {
    species = species,
    level = level,
    form = 0,
    personality = 123456789,
    otId = 4242,
    otName = "GOLD",
    nickname = species,
    moves = { "FLAMETHROWER", "EMBER", "TACKLE", "GROWL" },
  }
end

---@param year integer
---@param month integer
---@param day integer
---@return table
local function date(year, month, day)
  return { year = year, month = month, day = day }
end

---@return table
local function team()
  return { date = date(2000, 1, 1), party = { mon("TYPHLOSION", 60), mon("PIDGEOT", 55) } }
end

---@param count integer
---@param firstTotal integer?
---@return table
local function bucket(count, firstTotal)
  local records = {}
  for index = 1, count do
    records[index] = team()
  end
  return {
    schema = SCHEMA,
    stateVersion = 1,
    total = firstTotal or count,
    records = records,
  }
end

function T.tests.empty_history_reports_an_unavailable_owner()
  local state = HallOfFameState.restore(nil)
  Assert.equal(state:count(), 0, "a save with no history retains no record")
  Assert.equal(state:total(), 0, "a save with no history owns no recorded clear")
  Assert.isNil(state:record(0), "an unavailable history answers no record")
  Assert.isTrue(state:isAvailable(), "a missing bucket is the initialized empty chunk, not a corrupt one")
end

function T.tests.valid_empty_bucket_is_available_but_recordless()
  local state = HallOfFameState.restore({ schema = SCHEMA, stateVersion = 1, total = 0, records = {} })
  Assert.isTrue(state:isAvailable(), "an initialized chunk with no clears yet stays available")
  Assert.equal(state:count(), 0, "no clear recorded nothing yet")
  Assert.isTrue(state:record(team()), "the first clear records")
  Assert.equal(state:total(), 1, "the sequence starts at the first recorded clear")
end

function T.tests.all_egg_party_records_an_empty_team_like_the_source()
  local state = HallOfFameState.restore(nil)
  local entry = { date = date(2000, 1, 1), party = {} }
  Assert.isTrue(state:record(entry), "the source records the zeroed team and still increments")
  Assert.equal(state:total(), 1, "the empty-team clear still counts")
  Assert.equal(#state:record(0).party, 0, "the recorded team is empty")
end

function T.tests.roundtrip_keeps_the_stored_records_and_sequence()
  local restored = HallOfFameState.restore(bucket(3))
  Assert.equal(restored:count(), 3, "the restored history keeps its records")
  Assert.equal(restored:total(), 3, "the restored history keeps its sequence")
  local captured = restored:capture()
  Assert.equal(captured.schema, SCHEMA, "the captured history carries its schema")
  Assert.equal(#captured.records, 3, "the captured history keeps every retained record")
  Assert.equal(captured.records[1].party[1].species, "TYPHLOSION", "a record keeps its party by value")
end

function T.tests.newest_record_lands_first_and_older_records_drop_at_the_capacity()
  local state = HallOfFameState.restore(nil)
  for index = 1, CAPACITY + 5 do
    local entry = team()
    entry.party[1].level = index
    state:record(entry)
  end
  Assert.equal(state:count(), CAPACITY, "the history retains only its source capacity")
  Assert.equal(state:total(), CAPACITY + 5, "the sequence counts every recorded clear")
  Assert.equal(state:record(0).party[1].level, CAPACITY + 5, "the newest record answers first")
  Assert.equal(state:record(CAPACITY - 1).party[1].level, 6, "the oldest retained record is the source window's end")
  Assert.isNil(state:record(CAPACITY), "no record survives past the source capacity")
end

function T.tests.sequence_cap_stops_recording()
  local state = HallOfFameState.restore(bucket(CAPACITY, TOTAL_CAP))
  local entry = team()
  entry.party[1].level = 99
  Assert.isFalse(state:record(entry), "a full sequence records nothing")
  Assert.equal(state:total(), TOTAL_CAP, "the sequence stays at its source ceiling")
  Assert.equal(state:count(), CAPACITY, "a full sequence retains what it already stored")
  Assert.equal(state:record(0).party[1].level, 60, "a full sequence leaves its newest record untouched")
end

function T.tests.recording_snapshots_the_party_by_value()
  local state = HallOfFameState.restore(nil)
  local entry = team()
  Assert.isTrue(state:record(entry), "the first record is accepted")
  -- The caller keeps owning its tables: later edits never reach the history.
  entry.party[1].species = "AMPHAROS"
  entry.party[1].level = 1
  entry.party[2] = nil
  entry.date.year = 1999
  local stored = state:record(0)
  Assert.equal(stored.party[1].species, "TYPHLOSION", "a recorded clear keeps the party it captured")
  Assert.equal(stored.party[1].level, 60, "a recorded clear keeps the levels it captured")
  Assert.equal(#stored.party, 2, "a recorded clear keeps its party size")
  Assert.equal(stored.date.year, 2000, "a recorded clear keeps the date it captured")
  -- The detached view the caller reads is a copy, not the saved record.
  stored.party[1].species = "AMPHAROS"
  Assert.equal(state:record(0).party[1].species, "TYPHLOSION", "a read record is a detached snapshot")
end

function T.tests.new_record_resets_an_unavailable_history_but_keeps_a_readable_one()
  local unreadable = HallOfFameState.restore({ schema = SCHEMA, stateVersion = 1, total = 4, records = {} })
  Assert.equal(unreadable:total(), 0, "a history that lost its records is unavailable, not plausible")
  Assert.isFalse(unreadable:isAvailable(), "a history that lost its records reports unavailable")
  Assert.isTrue(unreadable:record(team()), "a new clear still records")
  Assert.equal(unreadable:total(), 1, "the unavailable sequence restarts at the first new clear")

  local readable = HallOfFameState.restore(bucket(2))
  Assert.isTrue(readable:record(team()), "a new clear on a readable history records")
  Assert.equal(readable:total(), 3, "a readable sequence continues from where it was")
  Assert.equal(readable:count(), 3, "a readable history keeps its records")
end

-- The source isolates an unreadable history chunk: LoadHallOfFame reports
-- it invalid, the PC warns, and the next clear reinitializes the chunk
-- (Save_HOF_Init) instead of faulting the save. A malformed bucket restores
-- as unavailable -- never repaired into plausible records, never raised
-- into the boot or ending paths.
function T.tests.malformed_buckets_restore_unavailable_and_reinitialize_on_record()
  local oversized = team()
  for index = 3, 7 do
    oversized.party[index] = mon("PIDGEOT", 55)
  end
  local wideForm = team()
  wideForm.party[1].form = 0x100
  local cases = {
    { schema = "hgss-hall-of-fame-v0", stateVersion = 1, total = 0, records = {} },
    { schema = SCHEMA, stateVersion = 1, total = -1, records = {} },
    { schema = SCHEMA, stateVersion = 1, total = TOTAL_CAP + 1, records = {} },
    { schema = SCHEMA, stateVersion = 1, total = 1, records = "none" },
    { schema = SCHEMA, stateVersion = 1, total = 1, records = { team(), team() } },
    { schema = SCHEMA, stateVersion = 1, total = 0, records = { team() } },
    { schema = SCHEMA, stateVersion = 1, total = 1, records = { oversized } },
    { schema = SCHEMA, stateVersion = 1, total = 1, records = { wideForm } },
    "not a bucket",
  }
  for index, record in ipairs(cases) do
    local state = HallOfFameState.restore(record)
    Assert.isFalse(state:isAvailable(), "malformed history bucket " .. index .. " restores unavailable")
    Assert.equal(state:count(), 0, "malformed history bucket " .. index .. " keeps no records")
    Assert.equal(state:total(), 0, "malformed history bucket " .. index .. " keeps no sequence")
    Assert.isNil(state:record(0), "malformed history bucket " .. index .. " answers no record")
    Assert.isTrue(state:record(team()), "malformed history bucket " .. index .. " reinitializes on the next clear")
    Assert.equal(state:total(), 1, "malformed history bucket " .. index .. " restarts its sequence")
    Assert.isTrue(state:isAvailable(), "malformed history bucket " .. index .. " is available after recording")
  end
end

return T
