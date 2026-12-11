-- One capture owner holds at most one prepared shutter token, and the
-- prepared record stays detached from the live facts and compiled
-- location it was snapshotted from.

local Assert = require("tests.support.Assert")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")
local PhotoCapture = require("game.hgss.src.pc.PhotoCapture")

local T = {}

local function locations()
  return {
    [0] = {
      icon = 3,
      mapSymbol = "MAP_PHOTO_TEST",
      fieldX = 4,
      fieldZ = 6,
      hiddenPropModels = { "outdoor:22:abc123def456", false },
    },
  }
end

local function facts()
  return {
    playerName = "GOLD",
    playerGender = 0,
    avatarState = "normal",
    date = { year = 2026, month = 10, day = 4, weekday = 0 },
    hour = 12,
    minute = 30,
    party = {
      {
        species = "CHIKORITA",
        form = 0,
        gender = 1,
        shiny = false,
        isEgg = false,
        currentHp = 20,
        nickname = "LEAF",
      },
    },
  }
end

local function sample()
  return { date = { year = 2026, month = 10, day = 4, weekday = 0 }, hour = 12, minute = 31 }
end

function T.one_active_token_per_capture_and_foreign_tokens_never_write()
  local album = PhotoAlbum.new()
  local foreignAlbum = PhotoAlbum.new()
  local capture = PhotoCapture.new({ photoAlbum = album, photoLocations = locations() })
  local foreign = PhotoCapture.new({ photoAlbum = foreignAlbum, photoLocations = locations() })

  local token = assert(capture:prepare(0, facts()))
  local busy, busyReason = capture:prepare(0, facts())
  Assert.isNil(busy, "a capture owner with a live token refuses a second preparation")
  Assert.equal(busyReason, "busy", "the live-token refusal reports busy")

  local foreignToken = assert(foreign:prepare(0, facts()))
  Assert.isNil(capture:commitAtShutter(foreignToken, sample()), "another owner's token never commits here")
  Assert.equal(album:usedCount(), 0, "a foreign shutter writes nothing")
  Assert.equal(foreignAlbum:usedCount(), 0, "a foreign shutter writes nothing in its own album either")
  foreign:cancel(foreignToken)

  capture:cancel(token)
  local fresh = assert(capture:prepare(0, facts()), "cancelling frees the capture owner for a new token")
  Assert.isTrue(capture:commitAtShutter(fresh, sample()), "the fresh token commits after cancellation")
  Assert.equal(album:usedCount(), 1, "exactly the fresh shutter saved")
end

function T.prepared_record_is_detached_from_facts_and_location()
  local album = PhotoAlbum.new()
  local compiled = locations()
  local capture = PhotoCapture.new({ photoAlbum = album, photoLocations = compiled })
  local live = facts()
  local token = assert(capture:prepare(0, live))

  live.date.day = 25
  live.party[1].species = "MUTATED"
  compiled[0].hiddenPropModels[1] = "mutated"
  compiled[0].fieldX = 99

  Assert.equal(token.record.date.day, 4, "the snapshot date is detached from the live clock facts")
  Assert.equal(token.record.party[1].species, "CHIKORITA", "the snapshot party is detached from the live party")
  Assert.equal(
    token.record.hiddenPropModels[1],
    "outdoor:22:abc123def456",
    "the snapshot hidden props are detached from the compiled location"
  )
  Assert.equal(token.record.fieldX, 4, "the snapshot location is detached from the compiled location")
  capture:cancel(token)
end

-- The shutter token is an opaque identity: editing its published
-- projection (slot or record) or copying it cannot steer the capture
-- onto an occupied slot or a fabricated record, and the genuine token
-- still commits exactly once into the prepared hole.
function T.edited_or_copied_token_cannot_overwrite_an_occupied_slot()
  local album = PhotoAlbum.new()
  local capture = PhotoCapture.new({ photoAlbum = album, photoLocations = locations() })
  -- Occupy slot 0 through a first committed capture, leaving slot 1 the hole.
  local first = assert(capture:prepare(0, facts()))
  Assert.isTrue(capture:commitAtShutter(first, sample()), "the first capture commits")
  local kept = album:get(0)
  Assert.notNil(kept, "slot zero is occupied")

  local token = assert(capture:prepare(0, facts()))
  Assert.equal(token.slot, 1, "preparation selects the lowest empty slot")
  local copy = { record = token.record, slot = token.slot }
  token.slot = 0
  token.record.leadNickname = "FORGED"
  Assert.isNil(capture:commitAtShutter(copy, sample()), "a copied token never commits")
  Assert.deepEqual(album:get(0), kept, "the copied token overwrites nothing")
  Assert.isTrue(capture:commitAtShutter(token, sample()), "the genuine token commits despite projection edits")
  Assert.equal(album:get(1).leadNickname, "LEAF", "the committed record is the owner's snapshot, not the edit")
  Assert.deepEqual(album:get(0), kept, "the occupied slot survives the edited token")
  Assert.isNil(capture:commitAtShutter(token, sample()), "a consumed token never commits twice")
end

return { tests = T }
