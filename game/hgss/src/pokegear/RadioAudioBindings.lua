-- Supplied radio audio role bindings: the immutable projection between the
-- broadcast programs' semantic playback roles and the canonical sequence
-- symbols in the normalized audio index. Validation requires every current
-- playback role, rejects unknown or malformed entries, and allows two roles
-- to share one canonical sequence only when they carry the same gameplay
-- effect and the same finite/continuing playback behavior. Pure record: no
-- playback, file access, or runtime state.

local Errors = require("libs.errors.src.Errors")
local Episodes = require("game.hgss.src.pokegear.radio.Episodes")
local Music = require("game.hgss.src.pokegear.radio.Music")
local PokegearRadioEffects = require("game.hgss.src.pokegear.PokegearRadioEffects")
local Special = require("game.hgss.src.pokegear.radio.Special")

local CARD_SELECTION_ENTRIES = 25

local REQUIRED_ROLES = {
  Music.MARCH_SEQUENCE,
  Music.LULLABY_SEQUENCE,
  Music.HOENN_SEQUENCE,
  Music.SINNOH_SEQUENCE,
  Episodes.JINGLE_SEQUENCE,
  Episodes.TALK_PROGRAM_SEQUENCE,
  Episodes.SEARCH_PARTY_PROGRAM_SEQUENCE,
  Episodes.SERIAL_DRAMA_PROGRAM_SEQUENCE,
  Episodes.BUENA_PROGRAM_SEQUENCE,
  Episodes.TRAINER_PROFILES_PROGRAM_SEQUENCE,
  Episodes.TOWN_PEOPLE_PROGRAM_SEQUENCE,
  Special.FLUTE_SEQUENCE,
  Special.UNOWN_SEQUENCE,
  Special.ROCKET_SEQUENCE,
  Special.MAHOGANY_SEQUENCE,
}
for index = 1, CARD_SELECTION_ENTRIES do
  REQUIRED_ROLES[#REQUIRED_ROLES + 1] = string.format("radio.music.card.%02d", index)
end

local REQUIRED_ROLE_SET = {}
for _, role in ipairs(REQUIRED_ROLES) do
  REQUIRED_ROLE_SET[role] = true
end

-- The finite cue is the shared episodic outro jingle, whose natural
-- completion ends a broadcast episode; every other role is a continuing
-- track. Commercials are silent and bind no role.
local FINITE_ROLES = {
  [Episodes.JINGLE_SEQUENCE] = true,
}

---@class RadioAudioBindings
---@field private _symbolByRole table<string, string>
---@field private _roleBySymbol table<string, string>
local RadioAudioBindings = {}
RadioAudioBindings.__index = RadioAudioBindings

RadioAudioBindings.ERROR = {
  BINDING_INVALID = "POKEGEAR_RADIO_AUDIO_BINDING_INVALID",
}

---@param message string
---@param context Errors.Context
---@return Errors.Error
local function invalid(message, context)
  return Errors.new(RadioAudioBindings.ERROR.BINDING_INVALID, message, context)
end

---@param role unknown
---@return boolean
function RadioAudioBindings.isFiniteRole(role)
  return type(role) == "string" and FINITE_ROLES[role] == true
end

---@return string[] the complete ordered semantic playback role vocabulary
function RadioAudioBindings.requiredRoles()
  local roles = {}
  for index, role in ipairs(REQUIRED_ROLES) do
    roles[index] = role
  end
  return roles
end

---@param record table<string, unknown>|nil supplied role-to-canonical-symbol map
---@return RadioAudioBindings
function RadioAudioBindings.new(record)
  if type(record) ~= "table" then
    error(invalid("the supplied radio audio role binding is missing", {}), 0)
  end
  for role in pairs(record) do
    if type(role) ~= "string" or role == "" then
      error(invalid("radio audio binding roles must be nonempty strings", { role = tostring(role) }), 0)
    end
    if not REQUIRED_ROLE_SET[role] then
      error(invalid("radio audio binding names an unexpected role " .. role, { role = role }), 0)
    end
  end
  local symbolByRole, rolesBySymbol = {}, {}
  for _, role in ipairs(REQUIRED_ROLES) do
    local canonical = record[role]
    if type(canonical) ~= "string" or canonical == "" then
      error(invalid("radio audio role " .. role .. " has no canonical audio symbol", { role = role }), 0)
    end
    symbolByRole[role] = canonical
    local group = rolesBySymbol[canonical]
    if group == nil then
      group = {}
      rolesBySymbol[canonical] = group
    end
    group[#group + 1] = role
  end
  local roleBySymbol = {}
  for symbol, roles in pairs(rolesBySymbol) do
    local first = roles[1]
    local effect = PokegearRadioEffects.fromSequence(first)
    local finite = FINITE_ROLES[first] == true
    for index = 2, #roles do
      local other = roles[index]
      if PokegearRadioEffects.fromSequence(other) ~= effect or (FINITE_ROLES[other] == true) ~= finite then
        error(
          invalid(
            "radio roles "
              .. first
              .. " and "
              .. other
              .. " share canonical audio symbol "
              .. symbol
              .. " with conflicting effect or playback behavior",
            { first = first, second = other, symbol = symbol }
          ),
          0
        )
      end
    end
    roleBySymbol[symbol] = first
  end
  return setmetatable({
    _symbolByRole = symbolByRole,
    _roleBySymbol = roleBySymbol,
  }, RadioAudioBindings)
end

---@param role unknown
---@return string? canonicalSymbol
function RadioAudioBindings:symbolForRole(role)
  if type(role) ~= "string" then
    return nil
  end
  return self._symbolByRole[role]
end

---@param canonicalSymbol unknown
---@return string? role
function RadioAudioBindings:roleForSymbol(canonicalSymbol)
  if type(canonicalSymbol) ~= "string" then
    return nil
  end
  return self._roleBySymbol[canonicalSymbol]
end

return RadioAudioBindings
