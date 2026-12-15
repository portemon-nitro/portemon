-- Photo Album trusted restore: a Continue-time snapshot reproduces its saved
-- photo slots through ownership copies, while explicit validation still
-- rejects malformed snapshots and stale preparations still refuse.

local Assert = require("tests.support.Assert")
local Errors = require("libs.errors.src.Errors")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")

local T = {}

local function photoRecord(leadNickname, schema, fieldX, fieldZ)
  return {
    schema = schema or "g4-photo-v2",
    icon = 0,
    playerName = "GOLD",
    playerGender = 0,
    leadNickname = leadNickname,
    avatarState = "walking",
    mapSymbol = "MAP_NEW_BARK_TOWN",
    fieldX = fieldX or 1,
    fieldZ = fieldZ or 2,
    date = { year = 2026, month = 10, day = 4, weekday = 0 },
    hour = 12,
    minute = 30,
    party = { { species = "CHIKORITA", form = 0, gender = 0, shiny = false }, false, false, false, false, false },
    sourcePartyCount = 1,
    hiddenPropModels = { false, false },
  }
end

local function populatedSnapshot()
  local album = PhotoAlbum.new()
  local preparation = album:prepareChanges(album:revision(), {
    { slot = 0, value = photoRecord("CHIKORITA") },
    { slot = 35, value = photoRecord("EEVEE") },
  })
  Assert.notNil(preparation)
  preparation.publish()
  return album:capture()
end

function T.trusted_restore_reproduces_saved_photos_without_explicit_preflight()
  local snapshot = populatedSnapshot()
  local calls = 0
  local original = PhotoAlbum.validate
  PhotoAlbum.validate = function(...)
    calls = calls + 1
    return original(...)
  end
  local ok, restored = pcall(PhotoAlbum.new, snapshot)
  PhotoAlbum.validate = original
  Assert.isTrue(ok, "trusted photo restore succeeds")
  Assert.equal(calls, 0, "trusted photo restore must not route through the explicit preflight")
  Assert.deepEqual(restored:capture(), snapshot, "restored photos capture back to the snapshot")
  Assert.equal(restored:usedCount(), 2)
  Assert.equal(restored:get(0).leadNickname, "CHIKORITA")
  Assert.equal(restored:get(35).leadNickname, "EEVEE")
  Assert.isNil(restored:get(1), "holes stay empty through the trusted restore")
end

function T.explicit_photo_validation_still_rejects_malformed_snapshots()
  local snapshot = populatedSnapshot()
  local function codeOf(fn)
    local err = Assert.throws(fn)
    Assert.isTrue(Errors.is(err))
    return err.code
  end
  local drifted = populatedSnapshot()
  drifted.schema = "g4-photo-album-v0"
  Assert.equal(
    codeOf(function()
      PhotoAlbum.validate(drifted)
    end),
    "GAME_SAVE_BUCKET_INVALID"
  )
  local sparse = populatedSnapshot()
  sparse.slots[36] = nil
  Assert.equal(
    codeOf(function()
      PhotoAlbum.validate(sparse)
    end),
    "GAME_SAVE_BUCKET_INVALID"
  )
  local tampered = populatedSnapshot()
  tampered.slots[1].hour = 24
  Assert.equal(
    codeOf(function()
      PhotoAlbum.validate(tampered)
    end),
    "GAME_SAVE_BUCKET_INVALID"
  )
  Assert.isTrue(PhotoAlbum.validate(snapshot), "explicit validation still accepts the saved snapshot")
  Assert.throws(function()
    PhotoAlbum.new(drifted)
  end, "an explicitly invalid snapshot never becomes a live album")
end

local function legacySnapshot()
  local slots = {}
  for index = 1, PhotoAlbum.CAPACITY do
    slots[index] = false
  end
  slots[1] = photoRecord("CHIKORITA", "g4-photo-v1")
  slots[36] = photoRecord("EEVEE", "g4-photo-v1")
  return { schema = "g4-photo-album-v1", slots = slots }
end

function T.legacy_v1_album_migrates_to_v2_with_values_unchanged()
  local legacy = legacySnapshot()
  local migrated = PhotoAlbum.migrateV1(legacy)
  Assert.equal(migrated.schema, "g4-photo-album-v2", "the migrated bucket carries the current album schema")
  Assert.equal(legacy.slots[1].schema, "g4-photo-v1", "migration never mutates the predecessor snapshot")
  local expectedFirst = photoRecord("CHIKORITA", "g4-photo-v2")
  local expectedLast = photoRecord("EEVEE", "g4-photo-v2")
  Assert.deepEqual(migrated.slots[1], expectedFirst, "the first v1 record migrates with its values unchanged")
  Assert.deepEqual(migrated.slots[36], expectedLast, "the last v1 record migrates with its values unchanged")
  Assert.isTrue(PhotoAlbum.validate(legacy), "explicit validation accepts a migratable legacy snapshot")
  local restored = PhotoAlbum.new(legacy)
  Assert.deepEqual(restored:capture(), migrated, "trusted restore migrates a legacy snapshot to the current schema")
  Assert.equal(restored:get(0).fieldX, 1, "migrated locals keep their stored values")
  Assert.equal(restored:get(35).fieldZ, 2, "migrated locals keep their stored values")
end

function T.malformed_legacy_and_out_of_range_current_photos_are_rejected()
  local function bucketCode(fn)
    local err = Assert.throws(fn)
    Assert.isTrue(Errors.is(err))
    return err.code
  end
  local malformedLegacy = legacySnapshot()
  malformedLegacy.slots[1].hour = 24
  Assert.equal(
    bucketCode(function()
      PhotoAlbum.migrateV1(malformedLegacy)
    end),
    "GAME_SAVE_BUCKET_INVALID",
    "a malformed v1 record cannot migrate"
  )
  local negativeLegacy = legacySnapshot()
  negativeLegacy.slots[1].fieldZ = -1
  Assert.equal(
    bucketCode(function()
      PhotoAlbum.new(negativeLegacy)
    end),
    "GAME_SAVE_BUCKET_INVALID",
    "a v1 record outside the unsigned local domain cannot migrate"
  )
  local tooHigh = populatedSnapshot()
  tooHigh.slots[1].fieldX = 65536
  Assert.equal(
    bucketCode(function()
      PhotoAlbum.validate(tooHigh)
    end),
    "GAME_SAVE_BUCKET_INVALID",
    "a v2 local above the signed domain is rejected"
  )
  local tooLow = populatedSnapshot()
  tooLow.slots[1].fieldZ = -65536
  Assert.equal(
    bucketCode(function()
      PhotoAlbum.new(tooLow)
    end),
    "GAME_SAVE_BUCKET_INVALID",
    "a v2 local below the signed domain is rejected"
  )
  local album = PhotoAlbum.new()
  Assert.throws(function()
    album:prepareChanges(album:revision(), { { slot = 0, value = photoRecord("CHIKORITA", "g4-photo-v2", 1, 65536) } })
  end, "an out-of-range v2 record cannot be prepared into the album")
end

function T.negative_local_photo_round_trips_through_capture_and_restore()
  local album = PhotoAlbum.new()
  local record = photoRecord("CHIKORITA", "g4-photo-v2", 11, -12)
  local preparation = assert(album:prepareChanges(album:revision(), { { slot = 0, value = record } }))
  preparation.publish()
  local snapshot = album:capture()
  Assert.equal(snapshot.slots[1].fieldZ, -12, "capture keeps the negative chosen-cell local")
  local restored = PhotoAlbum.new(snapshot)
  Assert.deepEqual(restored:get(0), record, "the restored photo keeps the negative chosen-cell local")
  Assert.deepEqual(restored:capture(), snapshot, "capture and restore round-trip a negative local")
end

local function snapshotWith(record)
  local slots = {}
  for index = 1, PhotoAlbum.CAPACITY do
    slots[index] = false
  end
  slots[1] = record
  return { schema = "g4-photo-album-v2", slots = slots }
end

local function chikorita()
  return { species = "CHIKORITA", form = 0, gender = 0, shiny = false }
end

-- A record whose stored party count, subjects, special-subject identity, or
-- hidden model keys cannot describe a real capture is refused atomically:
-- neither trusted restore nor a staged batch may publish it, and a legal
-- egg-hole ordinary record stays valid beside the refused shapes.
function T.impossible_party_and_subject_combinations_are_refused_atomically()
  local function refused(record, message)
    local err = Assert.throws(function()
      PhotoAlbum.new(snapshotWith(record))
    end, message)
    Assert.isTrue(Errors.is(err), message .. " carries a structured save error")
    Assert.equal(err.code, "GAME_SAVE_BUCKET_INVALID", message .. " names the bucket owner")
    local album = PhotoAlbum.new()
    local before = album:capture()
    Assert.throws(function()
      album:prepareChanges(album:revision(), { { slot = 0, value = record } })
    end, message .. " cannot be staged")
    Assert.deepEqual(album:capture(), before, message .. " leaves the album untouched")
  end

  local zeroCount = photoRecord("CHIKORITA")
  zeroCount.sourcePartyCount = 0
  refused(zeroCount, "a zero party count with a subject is impossible")

  local emptyParty = photoRecord("CHIKORITA")
  emptyParty.party = { false, false, false, false, false, false }
  emptyParty.sourcePartyCount = 0
  refused(emptyParty, "an ordinary record with no subject is impossible")

  local outsideCount = photoRecord("CHIKORITA")
  outsideCount.party[2] = chikorita()
  outsideCount.sourcePartyCount = 1
  refused(outsideCount, "a subject outside the recorded party count is impossible")

  local twoLeads = photoRecord("CHIKORITA")
  twoLeads.subjectSprite = "352"
  twoLeads.sourcePartyCount = 2
  refused(twoLeads, "a special-subject record carries exactly one party member")

  local specialExtra = photoRecord("CHIKORITA")
  specialExtra.subjectSprite = "352"
  specialExtra.party[2] = chikorita()
  refused(specialExtra, "a special-subject record rejects a second subject")

  for _, subject in ipairs({ "0352", "352x", "0", "" }) do
    local record = photoRecord("CHIKORITA")
    record.subjectSprite = subject
    refused(record, "special subject '" .. subject .. "' is not a canonical positive decimal sprite")
  end

  local emptyModel = photoRecord("CHIKORITA")
  emptyModel.hiddenPropModels = { "", false }
  refused(emptyModel, "an empty hidden model key is not a normalized model key")

  local extraModel = photoRecord("CHIKORITA")
  extraModel.hiddenPropModels = { false, false, "hidden-extra" }
  refused(extraModel, "more than two hidden model selectors exceed the saved shape")

  local extraParty = photoRecord("CHIKORITA")
  extraParty.party[7] = chikorita()
  extraParty.sourcePartyCount = 6
  refused(extraParty, "a seventh party entry exceeds the fixed six-entry snapshot")

  local eggHoles = photoRecord("CHIKORITA")
  eggHoles.party = { chikorita(), false, chikorita(), false, false, false }
  eggHoles.sourcePartyCount = 3
  local album = PhotoAlbum.new(snapshotWith(eggHoles))
  Assert.deepEqual(album:get(0), eggHoles, "false egg holes inside the recorded count stay valid")

  local special = photoRecord("CHIKORITA")
  special.subjectSprite = "352"
  Assert.deepEqual(
    PhotoAlbum.new(snapshotWith(special)):get(0),
    special,
    "a canonical special-subject record stays valid"
  )

  local mixed = PhotoAlbum.new()
  local before = mixed:capture()
  Assert.throws(function()
    mixed:prepareChanges(mixed:revision(), {
      { slot = 0, value = eggHoles },
      { slot = 1, value = outsideCount },
    })
  end, "a batch holding an impossible record is refused whole")
  Assert.deepEqual(mixed:capture(), before, "a refused batch publishes no member")
end

function T.stale_photo_preparations_still_refuse_without_publication()
  local album = PhotoAlbum.new(populatedSnapshot())
  local revision = album:revision()
  local before = album:capture()
  local preparation, reason = album:prepareChanges(revision + 1, { { slot = 1, value = photoRecord("CHIKORITA") } })
  Assert.isNil(preparation)
  Assert.equal(reason, "stale")
  Assert.deepEqual(album:capture(), before, "a stale photo preparation mutates nothing live")
end

return { tests = T }
