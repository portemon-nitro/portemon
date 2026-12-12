-- Cameron photo acquisition prepares a detached snapshot from live facts and
-- publishes it to the existing album only at the shutter, exactly once.

local Assert = require("tests.support.Assert")
local PhotoAlbum = require("libs.hgss.src.save.PhotoAlbum")

local T = {}

local LOCATIONS = {
  [0] = {
    icon = 5,
    mapSymbol = "MAP_NEW_BARK",
    fieldX = 15,
    fieldZ = 19,
    hiddenPropModels = { false, false },
  },
  [1] = {
    icon = 6,
    mapSymbol = "MAP_CELADON_DEPARTMENT_STORE_4F",
    fieldX = 12,
    fieldZ = 5,
    hiddenPropModels = { false, false },
    subjectSprite = "352",
  },
  [2] = {
    icon = 7,
    mapSymbol = "MAP_CHERRYGROVE",
    fieldX = 7,
    fieldZ = 9,
    hiddenPropModels = { "outdoor:22:abc123def456", false },
  },
  [3] = {
    icon = 8,
    mapSymbol = "MAP_ILEX_FOREST",
    fieldX = 11,
    fieldZ = -12,
    hiddenPropModels = { false, false },
  },
}

local function captureOwner(album, locations)
  local ok, PhotoCapture = pcall(require, "game.hgss.src.pc.PhotoCapture")
  Assert.isTrue(ok, "a Cameron photo acquisition owner prepares snapshots and commits them at the shutter")
  return PhotoCapture.new({ photoAlbum = album, photoLocations = locations or LOCATIONS })
end

local function liveFacts()
  return {
    playerName = "GOLD",
    playerGender = 1,
    avatarState = "walking",
    date = { year = 2026, month = 10, day = 4, weekday = 0 },
    hour = 23,
    minute = 59,
    party = {
      { species = "TOGEPI", form = 0, gender = 1, shiny = false, isEgg = true, currentHp = 10, nickname = "EGG" },
      {
        species = "CHIKORITA",
        form = 0,
        gender = 2,
        shiny = false,
        isEgg = false,
        currentHp = 0,
        nickname = "FAINTY",
      },
      {
        species = "UNOWN",
        form = 7,
        gender = 1,
        shiny = true,
        isEgg = false,
        currentHp = 20,
        nickname = "LEAFY",
      },
    },
  }
end

local function seededRecord(slot)
  return {
    schema = "g4-photo-v2",
    icon = 1,
    playerName = "GOLD",
    playerGender = 0,
    leadNickname = "SEEDED_" .. slot,
    avatarState = "normal",
    mapSymbol = "MAP_NEW_BARK",
    fieldX = 1,
    fieldZ = 2,
    date = { year = 2010, month = 1, day = 2, weekday = 6 },
    hour = 11,
    minute = 24,
    party = { { species = "CHIKORITA", form = 0, gender = 1, shiny = false }, false, false, false, false, false },
    sourcePartyCount = 1,
    hiddenPropModels = { false, false },
  }
end

local function seededAlbum(occupied)
  local album = PhotoAlbum.new()
  if #occupied > 0 then
    local updates = {}
    for _, slot in ipairs(occupied) do
      updates[#updates + 1] = { slot = slot, value = seededRecord(slot) }
    end
    local preparation = assert(album:prepareChanges(album:revision(), updates))
    preparation.publish()
  end
  return album
end

local function shutterSample()
  return { date = { year = 2026, month = 10, day = 5, weekday = 1 }, hour = 0, minute = 1 }
end

function T.ordinary_snapshot_keeps_native_party_slots_eggs_and_first_living_lead()
  local album = seededAlbum({ 0, 1, 3 })
  local before = album:capture()
  local capture = captureOwner(album)
  local facts = liveFacts()

  local token = capture:prepare(0, facts)
  Assert.notNil(token, "an ordinary photo location prepares a snapshot token")
  Assert.equal(token.slot, 2, "preparation selects the lowest empty album slot")
  Assert.isNil(token.record.subjectSprite, "an ordinary location records no special subject")
  Assert.deepEqual(token.record, {
    schema = "g4-photo-v2",
    icon = 5,
    playerName = "GOLD",
    playerGender = 1,
    leadNickname = "LEAFY",
    avatarState = "walking",
    mapSymbol = "MAP_NEW_BARK",
    fieldX = 15,
    fieldZ = 19,
    date = { year = 2026, month = 10, day = 4, weekday = 0 },
    hour = 23,
    minute = 59,
    party = {
      false,
      { species = "CHIKORITA", form = 0, gender = 2, shiny = false },
      { species = "UNOWN", form = 7, gender = 1, shiny = true },
      false,
      false,
      false,
    },
    sourcePartyCount = 3,
    hiddenPropModels = { false, false },
  }, "the snapshot keeps native party order, egg holes, and the first living lead past the fainted slot")

  facts.party[3].species = "MUTATED"
  Assert.equal(token.record.party[3].species, "UNOWN", "the prepared record is detached from the live facts")
  Assert.deepEqual(album:capture(), before, "preparation changes neither the album nor its revision")
end

function T.special_subject_snapshot_keeps_only_the_first_living_lead()
  local album = seededAlbum({})
  local capture = captureOwner(album)

  local token = capture:prepare(1, liveFacts())
  Assert.notNil(token, "a special-subject photo location prepares a snapshot token")
  Assert.deepEqual(token.record, {
    schema = "g4-photo-v2",
    icon = 6,
    playerName = "GOLD",
    playerGender = 1,
    leadNickname = "LEAFY",
    avatarState = "walking",
    mapSymbol = "MAP_CELADON_DEPARTMENT_STORE_4F",
    fieldX = 12,
    fieldZ = 5,
    date = { year = 2026, month = 10, day = 4, weekday = 0 },
    hour = 23,
    minute = 59,
    subjectSprite = "352",
    party = {
      { species = "UNOWN", form = 7, gender = 1, shiny = true },
      false,
      false,
      false,
      false,
      false,
    },
    sourcePartyCount = 1,
    hiddenPropModels = { false, false },
  }, "a special subject records the subject sprite and only the first living lead at position one")
  Assert.equal(album:usedCount(), 0, "preparing a special-subject snapshot writes nothing")
end

function T.preparation_refuses_unknown_photo_and_no_living_lead_without_mutating_album()
  local album = seededAlbum({ 4 })
  local before = album:capture()
  local capture = captureOwner(album)

  local unknown = capture:prepare(99, liveFacts())
  Assert.isNil(unknown, "an unknown photo index never resolves to a snapshot")

  local facts = liveFacts()
  facts.party[3].currentHp = 0
  local leadless = capture:prepare(0, facts)
  Assert.isNil(leadless, "a party with no living lead cannot prepare a photo")
  Assert.deepEqual(album:capture(), before, "refused preparations leave the album unchanged")
end

function T.shutter_commits_once_at_the_lowest_hole_with_the_shutter_timestamp()
  local album = seededAlbum({ 0, 1, 3 })
  local capture = captureOwner(album)
  local token = assert(capture:prepare(0, liveFacts()))
  Assert.equal(token.slot, 2, "the shutter token targets the lowest empty slot")

  local committed = capture:commitAtShutter(token, shutterSample())
  Assert.isTrue(committed, "the shutter commits the prepared snapshot")
  local saved = assert(album:get(2), "the committed photo occupies the lowest hole")
  Assert.deepEqual(saved.date, { year = 2026, month = 10, day = 5, weekday = 1 }, "the shutter resamples the date")
  Assert.equal(saved.hour, 0, "the shutter resamples the hour across midnight")
  Assert.equal(saved.minute, 1, "the shutter resamples the minute")
  Assert.equal(saved.leadNickname, "LEAFY", "the shutter timestamp replaces only the capture time")
  Assert.equal(saved.mapSymbol, "MAP_NEW_BARK", "the committed record keeps its prepared location")
  Assert.deepEqual(album:get(0), seededRecord(0), "committing never overwrites an occupied slot")
  Assert.deepEqual(album:get(3), seededRecord(3), "committing leaves the neighboring slot untouched")
  Assert.equal(album:usedCount(), 4, "one shutter writes exactly one photo")

  local replay = capture:commitAtShutter(token, shutterSample())
  Assert.isNil(replay, "a consumed shutter token never commits twice")
  Assert.equal(album:usedCount(), 4, "a duplicate shutter acknowledgement writes no second photo")
  Assert.deepEqual(album:get(2), saved, "a duplicate shutter leaves the saved photo unchanged")

  capture:cancel(token)
  Assert.deepEqual(album:get(2), saved, "cancelling after the shutter does not roll back the saved photo")
end

function T.stale_and_cancelled_shutters_never_write_and_a_fresh_capture_still_commits()
  local album = seededAlbum({ 0 })
  local capture = captureOwner(album)
  local token = assert(capture:prepare(0, liveFacts()))
  Assert.equal(token.slot, 1, "preparation selects the lowest empty slot")

  local external = album:prepareChanges(album:revision(), { { slot = 1, value = seededRecord(1) } })
  assert(external).publish()
  local stale, staleReason = capture:commitAtShutter(token, shutterSample())
  Assert.isNil(stale, "a shutter whose album revision moved does not publish")
  Assert.equal(staleReason, "stale", "a moved album revision reports the stale shutter")
  Assert.deepEqual(album:get(1), seededRecord(1), "a stale shutter never overwrites the intervening photo")

  local cancelled = assert(capture:prepare(0, liveFacts()))
  capture:cancel(cancelled)
  local cancelledResult = capture:commitAtShutter(cancelled, shutterSample())
  Assert.isNil(cancelledResult, "a cancelled token never commits")
  Assert.isNil(album:get(2), "cancellation before the shutter saves nothing")

  local fresh = assert(capture:prepare(0, liveFacts()))
  Assert.isTrue(capture:commitAtShutter(fresh, shutterSample()), "a new capture after stale and cancelled tokens commits")
  Assert.equal(album:get(2).leadNickname, "LEAFY", "the fresh capture saves into the next lowest hole")
end

function T.negative_local_location_captures_at_the_shutter_and_restores()
  local album = seededAlbum({})
  local capture = captureOwner(album)
  local token = assert(capture:prepare(3, liveFacts()), "a negative-local location prepares a snapshot token")
  Assert.equal(token.record.schema, "g4-photo-v2", "a captured photo carries the current record schema")
  Assert.deepEqual(
    { token.record.fieldX, token.record.fieldZ },
    { 11, -12 },
    "the prepared snapshot keeps the negative chosen-cell local"
  )
  Assert.isTrue(capture:commitAtShutter(token, shutterSample()), "the shutter commits the negative-local snapshot")
  local saved = assert(album:get(0), "the committed photo occupies the first slot")
  local restored = PhotoAlbum.new(album:capture())
  Assert.deepEqual(restored:get(0), saved, "capture and restore round-trip the negative local")
  Assert.deepEqual(restored:capture(), album:capture(), "the restored album captures back to the saved snapshot")
end

function T.full_album_rejects_preparation_and_the_script_full_query_answers_only_at_capacity()
  local ScriptCommands = require("romdump.src.catalog.hgss.script_commands")
  local entry = assert(ScriptCommands.byOpcode[618], "the photo-album-full command is catalogued")
  Assert.equal(entry.feature, "pc", "the full query belongs to the PC command family")
  Assert.equal(entry.disposition, "supported", "the full query has a closed semantic lowering")
  Assert.equal(entry.classification, "continue_same_tick", "the full query continues on the same tick")

  local FieldHandlers = require("romdump.src.digest.script.lowering.FieldHandlers")
  local handler = FieldHandlers[618]
  Assert.isTrue(type(handler) == "function", "source opcode 618 lowers to the photo-album full query")
  local node = handler({ opcode = 618, offset = 0, operands = { { raw = 0x8001 } } })

  local Runtime = require("libs.script.src.Runtime")
  local PcTerminal = require("game.hgss.src.pc.PcTerminal")
  local function executeOn(album)
    local terminal = PcTerminal.new({
      mailbox = {
        usedCount = function()
          return 0
        end,
      },
      hallOfFame = {
        isAvailable = function()
          return false
        end,
        total = function()
          return 0
        end,
      },
      photoAlbum = album,
      walkerAvailable = function()
        return false
      end,
      sourcePolicy = {
        slots = {
          [0] = { role = "terminal.on", playMode = "forward" },
          [1] = { role = "terminal.off", playMode = "forward" },
        },
      },
      resolveTerminalProp = function()
        return nil
      end,
    })
    local writes = {}
    local run = {
      instance = { scriptId = "field.pc", mode = "foreground" },
      services = { pcTerminal = terminal },
      semantics = {
        evaluateValue = function(value)
          return value
        end,
        writeRef = function(ref, value)
          writes[ref.id] = value
        end,
      },
      scheduler = {
        createTask = function()
          return "task-1"
        end,
      },
      tick = 10,
      input = {},
    }
    Assert.equal(Runtime.executeNode(node, run), Runtime.OUTCOME_CONTINUE, "the full query continues on the same tick")
    return writes[0x8001]
  end

  local occupied = {}
  for slot = 0, 34 do
    occupied[#occupied + 1] = slot
  end
  local almostFull = seededAlbum(occupied)
  Assert.equal(executeOn(almostFull), 0, "thirty-five photos do not fill the album")

  local capture = captureOwner(almostFull)
  local lastToken = assert(capture:prepare(0, liveFacts()), "the thirty-sixth photo can still prepare")
  Assert.equal(lastToken.slot, 35, "the last hole is the final slot")
  Assert.isTrue(capture:commitAtShutter(lastToken, shutterSample()), "the thirty-sixth photo commits at the shutter")
  Assert.equal(executeOn(almostFull), 1, "thirty-six used slots fill the album")

  local refused, reason = capture:prepare(0, liveFacts())
  Assert.isNil(refused, "a full album rejects preparation")
  Assert.equal(reason, "full", "a full album reports the full refusal")
end

return { tests = T }
