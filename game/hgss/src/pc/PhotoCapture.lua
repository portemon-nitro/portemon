-- Prepares one detached Cameron photo snapshot from live field facts and
-- publishes it to the existing album only at the actual shutter, once.
-- The token carries the prepared record and its chosen slot; no live
-- field or viewer state enters the snapshot, and preparation alone
-- writes nothing.

---@class PhotoCapture
---@field _photoAlbum table<string, unknown>
---@field _photoLocations table<integer, table<string, unknown>>
---@field _activeToken table<string, unknown>?
local PhotoCapture = {}
PhotoCapture.__index = PhotoCapture

local function copyValue(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, child in pairs(value) do
    result[key] = copyValue(child)
  end
  return result
end

local function copyMon(mon)
  return { species = mon.species, form = mon.form, gender = mon.gender, shiny = mon.shiny }
end

local function firstLivingLead(party)
  for _, mon in ipairs(party) do
    if type(mon) == "table" and not mon.isEgg and (mon.currentHp or 0) > 0 then
      return mon
    end
  end
  return nil
end

---@param options { photoAlbum: table<string, unknown>, photoLocations: table<integer, table<string, unknown>> }
---@return PhotoCapture
function PhotoCapture.new(options)
  assert(type(options) == "table", "photo capture requires its album and locations")
  local album = assert(options.photoAlbum, "photo capture borrows the saved photo album")
  assert(
    type(album.usedCount) == "function"
      and type(album.get) == "function"
      and type(album.revision) == "function"
      and type(album.prepareChanges) == "function",
    "photo capture borrows the saved photo album"
  )
  assert(type(options.photoLocations) == "table", "photo capture requires the compiled photo locations")
  return setmetatable({
    _photoAlbum = album,
    _photoLocations = options.photoLocations,
    _activeToken = nil,
  }, PhotoCapture)
end

local function lowestEmptySlot(album)
  local capacity = album.CAPACITY
  assert(type(capacity) == "number", "the photo album carries its capacity")
  for slot = 0, capacity - 1 do
    if album:get(slot) == nil then
      return slot
    end
  end
  return nil
end

-- Snapshots the live facts for one source photo index. Facts are the
-- already-read projections of the profile, avatar, party, and clock
-- owners in native party slot order. Returns a single-use token or a
-- refusal reason; a full album and a missing living lead refuse without
-- touching the album.
function PhotoCapture:prepare(photoId, facts)
  local location = self._photoLocations[photoId]
  if location == nil then
    return nil, "unknown_photo"
  end
  if self._activeToken ~= nil then
    return nil, "busy"
  end
  assert(type(facts) == "table" and type(facts.party) == "table", "photo facts carry the live party in slot order")
  local lead = firstLivingLead(facts.party)
  if lead == nil then
    return nil, "no_living_lead"
  end
  local slot = lowestEmptySlot(self._photoAlbum)
  if slot == nil then
    return nil, "full"
  end

  local special = location.subjectSprite ~= nil
  local party = { false, false, false, false, false, false } ---@type (boolean|table<string, unknown>)[]
  if special then
    party[1] = copyMon(lead)
  else
    for index, mon in ipairs(facts.party) do
      if index <= 6 and type(mon) == "table" and not mon.isEgg then
        party[index] = copyMon(mon)
      end
    end
  end
  local record = {
    schema = "g4-photo-v2",
    icon = location.icon,
    playerName = facts.playerName,
    playerGender = facts.playerGender,
    leadNickname = lead.nickname,
    avatarState = facts.avatarState,
    mapSymbol = location.mapSymbol,
    fieldX = location.fieldX,
    fieldZ = location.fieldZ,
    date = copyValue(facts.date),
    hour = facts.hour,
    minute = facts.minute,
    party = party,
    sourcePartyCount = special and 1 or #facts.party,
    hiddenPropModels = copyValue(location.hiddenPropModels),
  }
  if special then
    record.subjectSprite = location.subjectSprite
  end

  local token = {
    record = record,
    slot = slot,
    _owner = self,
    _revision = self._photoAlbum:revision(),
    _state = "prepared",
  }
  self._activeToken = token
  return token
end

-- The actual shutter: resamples the capture time into the prepared
-- record and publishes it through the album's revision-checked staging,
-- exactly once. A stale revision, a cancelled token, or a repeated
-- shutter writes nothing; a token consumed by the shutter stays saved
-- even if cancelled afterwards.
function PhotoCapture:commitAtShutter(token, clockSample)
  if type(token) ~= "table" or token._owner ~= self or token._state ~= "prepared" then
    return nil, "invalid_token"
  end
  local function retire(reason)
    token._state = "retired"
    if self._activeToken == token then
      self._activeToken = nil
    end
    return nil, reason
  end
  if self._photoAlbum:revision() ~= token._revision then
    return retire("stale")
  end
  assert(type(clockSample) == "table", "the shutter resamples the authoritative clock")
  local record = copyValue(token.record)
  record.date = copyValue(clockSample.date)
  record.hour = clockSample.hour
  record.minute = clockSample.minute
  local preparation = self._photoAlbum:prepareChanges(token._revision, { { slot = token.slot, value = record } })
  if preparation == nil then
    return retire("stale")
  end
  if not preparation:isCurrent() then
    return retire("stale")
  end
  token._state = "committed"
  if self._activeToken == token then
    self._activeToken = nil
  end
  preparation.publish()
  return true
end

-- Retires an uncommitted token; cancelling after the shutter never
-- rolls back the saved record.
function PhotoCapture:cancel(token)
  if type(token) ~= "table" or token._owner ~= self or token._state ~= "prepared" then
    return
  end
  token._state = "cancelled"
  if self._activeToken == token then
    self._activeToken = nil
  end
end

return PhotoCapture
