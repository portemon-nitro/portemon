-- Owns the fixed thirty-six-slot saved field-photo bucket.
local Errors = require("libs.errors.src.Errors")
local GameSaveErrors = require("libs.hgss.src.save.GameSaveErrors")

local PhotoAlbum = {}
PhotoAlbum.__index = PhotoAlbum
PhotoAlbum.SCHEMA = "g4-photo-album-v2"
PhotoAlbum.LEGACY_SCHEMA = "g4-photo-album-v1"
PhotoAlbum.RECORD_SCHEMA = "g4-photo-v2"
PhotoAlbum.LEGACY_RECORD_SCHEMA = "g4-photo-v1"
PhotoAlbum.CAPACITY = 36
-- Chosen-cell locals are a source global coordinate minus the map record's
-- chosen-cell world origin: the difference of two unsigned 16-bit field
-- coordinates, so the signed domain is -65535..65535 and a point just
-- outside the chosen cell stays representable as a negative local.
PhotoAlbum.FIELD_COORD_MIN = -65535
PhotoAlbum.FIELD_COORD_MAX = 65535

local function invalid(message)
  Errors.raise(GameSaveErrors.GAME_SAVE_BUCKET_INVALID, message, { bucket = "photoAlbum" })
end

local function copy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, child in pairs(value) do
    result[key] = copy(child)
  end
  return result
end

local function integer(value, low, high)
  return type(value) == "number" and value % 1 == 0 and value >= low and value <= high
end

local function nonEmptyString(value)
  return type(value) == "string" and value ~= ""
end

local function checkMon(mon, context)
  if
    type(mon) ~= "table"
    or not nonEmptyString(mon.species)
    or not integer(mon.form, 0, 31)
    or not integer(mon.gender, 0, 2)
    or type(mon.shiny) ~= "boolean"
  then
    invalid("photo party subject is invalid")
  end
  if context and context.monCatalog then
    local ok = pcall(context.monCatalog.form, context.monCatalog, mon.species, mon.form)
    if not ok then
      invalid("photo party subject is invalid")
    end
  end
end

local function checkRecord(photo, context, schema, coordLow, coordHigh)
  if type(photo) ~= "table" or photo.schema ~= schema then
    invalid("photo schema is invalid")
  end
  local date = photo.date
  if
    not integer(photo.icon, 0, 127)
    or type(photo.playerName) ~= "string"
    or type(photo.leadNickname) ~= "string"
    or not integer(photo.playerGender, 0, 1)
    or type(photo.avatarState) ~= "string"
    or not nonEmptyString(photo.mapSymbol)
    or not integer(photo.fieldX, coordLow, coordHigh)
    or not integer(photo.fieldZ, coordLow, coordHigh)
    or type(date) ~= "table"
    or not integer(date.year, 2000, 2255)
    or not integer(date.month, 1, 12)
    or not integer(date.day, 1, 31)
    or not integer(date.weekday, 0, 6)
    or not integer(photo.hour, 0, 23)
    or not integer(photo.minute, 0, 59)
    or (photo.subjectSprite ~= nil and not nonEmptyString(photo.subjectSprite))
    or not integer(photo.sourcePartyCount, 1, 6)
  then
    invalid("photo identity, location, or time is invalid")
  end
  if type(photo.party) ~= "table" or type(photo.hiddenPropModels) ~= "table" then
    invalid("photo party snapshot is invalid")
  end
  -- The saved snapshot is a fixed-shape record: exactly six party entries
  -- (false for holes) and exactly two hidden-model selectors (false for
  -- none). A missing or extra entry cannot describe a real capture.
  local partyEntries = 0
  for key in pairs(photo.party) do
    partyEntries = partyEntries + 1
    if not integer(key, 1, 6) then
      invalid("photo party snapshot is invalid")
    end
  end
  if partyEntries ~= 6 then
    invalid("photo party snapshot is invalid")
  end
  local modelEntries = 0
  for key in pairs(photo.hiddenPropModels) do
    modelEntries = modelEntries + 1
    if not integer(key, 1, 2) then
      invalid("photo prop model is invalid")
    end
  end
  if modelEntries ~= 2 then
    invalid("photo prop model is invalid")
  end
  for index = 1, 6 do
    local mon = photo.party[index]
    if mon ~= false then
      checkMon(mon, context)
    end
  end
  for index = 1, 2 do
    local model = photo.hiddenPropModels[index]
    if model ~= false and not nonEmptyString(model) then
      invalid("photo prop model is invalid")
    end
  end
  -- The stored party count bounds the subjects a capture could carry: no
  -- subject stands outside it, and an ordinary capture carries at least
  -- one non-egg subject inside it. A named-subject capture carries
  -- exactly the first living lead beside its subject sprite, which is a
  -- canonical positive decimal actor identity.
  if photo.subjectSprite ~= nil then
    if
      type(photo.subjectSprite) ~= "string"
      or photo.subjectSprite:match("^[1-9][0-9]*$") == nil
      or tonumber(photo.subjectSprite) > 65535
    then
      invalid("photo subject sprite is invalid")
    end
    if photo.sourcePartyCount ~= 1 or photo.party[1] == false then
      invalid("photo party snapshot is invalid")
    end
    for index = 2, 6 do
      if photo.party[index] ~= false then
        invalid("photo party snapshot is invalid")
      end
    end
  else
    local subjects = 0
    for index = 1, 6 do
      if photo.party[index] ~= false then
        if index > photo.sourcePartyCount then
          invalid("photo party snapshot is invalid")
        end
        subjects = subjects + 1
      end
    end
    if subjects == 0 then
      invalid("photo party snapshot is invalid")
    end
  end
end

-- Pure v1 -> v2 migration: every stored record field is preserved exactly
-- and only the bucket and record schema identities advance. A predecessor
-- record validates under its own unsigned local domain first, so a malformed
-- legacy record is rejected here rather than silently repaired.
function PhotoAlbum.migrateV1(snapshot, context)
  if type(snapshot) ~= "table" or snapshot.schema ~= PhotoAlbum.LEGACY_SCHEMA or type(snapshot.slots) ~= "table" then
    invalid("photo album schema is invalid")
  end
  local slots = {}
  for index = 1, PhotoAlbum.CAPACITY do
    local photo = snapshot.slots[index]
    if photo ~= false then
      checkRecord(photo, context, PhotoAlbum.LEGACY_RECORD_SCHEMA, 0, 65535)
      local migrated = copy(photo)
      migrated.schema = PhotoAlbum.RECORD_SCHEMA
      slots[index] = migrated
    else
      slots[index] = false
    end
  end
  return { schema = PhotoAlbum.SCHEMA, slots = slots }
end

local function validate(snapshot, context)
  if type(snapshot) == "table" and snapshot.schema == PhotoAlbum.LEGACY_SCHEMA then
    snapshot = PhotoAlbum.migrateV1(snapshot, context)
  end
  if type(snapshot) ~= "table" or snapshot.schema ~= PhotoAlbum.SCHEMA or type(snapshot.slots) ~= "table" then
    invalid("photo album schema is invalid")
  end
  local result = {}
  for index = 1, PhotoAlbum.CAPACITY do
    local photo = snapshot.slots[index]
    if photo ~= false then
      checkRecord(photo, context, PhotoAlbum.RECORD_SCHEMA, PhotoAlbum.FIELD_COORD_MIN, PhotoAlbum.FIELD_COORD_MAX)
      result[index] = copy(photo)
    else
      result[index] = false
    end
  end
  return result
end

function PhotoAlbum.new(snapshot, context)
  local slots = {}
  if snapshot == nil then
    for index = 1, PhotoAlbum.CAPACITY do
      slots[index] = false
    end
  else
    slots = validate(snapshot, context)
  end
  return setmetatable({ _slots = slots, _revision = 0 }, PhotoAlbum)
end

function PhotoAlbum:revision()
  return self._revision
end
function PhotoAlbum:count()
  return PhotoAlbum.CAPACITY
end
function PhotoAlbum:usedCount()
  local count = 0
  for _, photo in ipairs(self._slots) do
    if photo ~= false then
      count = count + 1
    end
  end
  return count
end
function PhotoAlbum:isFull()
  return self:usedCount() >= PhotoAlbum.CAPACITY
end

function PhotoAlbum:get(slot)
  if not integer(slot, 0, PhotoAlbum.CAPACITY - 1) then
    invalid("photo slot is out of range")
  end
  local value = self._slots[slot + 1]
  if value == false then
    return nil
  end
  return copy(value)
end
function PhotoAlbum:capture()
  return copy({ schema = PhotoAlbum.SCHEMA, slots = self._slots })
end

local function deepEqual(left, right)
  if left == right then
    return true
  end
  if type(left) ~= "table" or type(right) ~= "table" then
    return false
  end
  for key, value in pairs(left) do
    if not deepEqual(value, right[key]) then
      return false
    end
  end
  for key in pairs(right) do
    if left[key] == nil then
      return false
    end
  end
  return true
end

function PhotoAlbum:prepareChanges(expectedRevision, updates)
  assert(type(updates) == "table", "photo updates must be an array")
  if expectedRevision ~= self._revision then
    return nil, "stale"
  end
  local candidate, changed, seen = copy(self._slots), false, {}
  for _, update in ipairs(updates) do
    if type(update) ~= "table" or not integer(update.slot, 0, PhotoAlbum.CAPACITY - 1) then
      invalid("photo update slot is invalid")
    end
    if seen[update.slot] then
      invalid("photo slot is written twice")
    end
    seen[update.slot] = true
    local value = update.value
    if value ~= false then
      checkRecord(value, nil, PhotoAlbum.RECORD_SCHEMA, PhotoAlbum.FIELD_COORD_MIN, PhotoAlbum.FIELD_COORD_MAX)
      value = copy(value)
    end
    if not deepEqual(candidate[update.slot + 1], value) then
      candidate[update.slot + 1], changed = copy(value), true
    end
  end
  local revision, consumed = self._revision + (changed and 1 or 0), false
  local function isCurrent()
    return self._revision == expectedRevision
  end
  local function publish()
    assert(not consumed, "photo preparation publishes exactly once")
    consumed = true
    if changed then
      self._slots, self._revision = candidate, revision
    end
  end
  return { changed = changed, isCurrent = isCurrent, publish = publish }
end

function PhotoAlbum.validate(snapshot, context)
  validate(snapshot, context)
  return true
end

return PhotoAlbum
