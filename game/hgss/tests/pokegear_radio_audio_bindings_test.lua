-- Supplied radio audio role bindings: the immutable projection maps every
-- current broadcast role to its canonical sequence symbol, rejects missing,
-- extraneous, malformed, or mechanically conflicting bindings, and keeps an
-- unambiguous inverse over the supplied canonical identity. The record stays
-- detached from its supplier and matches the producer's declared role set.

local Assert = require("tests.support.Assert")
local RadioAudioFixture = require("tests.support.RadioAudioFixture")
local Music = require("game.hgss.src.pokegear.radio.Music")
local Episodes = require("game.hgss.src.pokegear.radio.Episodes")
local Special = require("game.hgss.src.pokegear.radio.Special")

local T = {}

local function requireBindings()
  local loaded, RadioAudioBindings = pcall(require, "game.hgss.src.pokegear.RadioAudioBindings")
  assert(loaded and type(RadioAudioBindings) == "table", "radio audio bindings have no supplied role projection")
  return RadioAudioBindings
end

function T.supplied_binding_projects_every_required_role_to_its_canonical_symbol()
  local RadioAudioBindings = requireBindings()
  local bindings = RadioAudioBindings.new(RadioAudioFixture.binding())
  for _, role in ipairs(RadioAudioFixture.roleKeys()) do
    local canonical = RadioAudioFixture.canonicalFor(role)
    Assert.equal(bindings:symbolForRole(role), canonical, role .. " maps to its supplied canonical sequence")
    Assert.equal(bindings:roleForSymbol(canonical), role, canonical .. " projects back to its supplied role")
  end
  Assert.isNil(bindings:symbolForRole("radio.music.unknown"), "an unbound role names no canonical sequence")
  Assert.isNil(bindings:roleForSymbol("SEQ_UNKNOWN"), "an unrelated canonical symbol projects no role")
  Assert.isNil(bindings:symbolForRole(nil), "an absent role names no canonical sequence")
  Assert.isNil(bindings:roleForSymbol(nil), "an absent canonical symbol projects no role")
end

function T.binding_is_strict_about_missing_extraneous_and_malformed_roles()
  local RadioAudioBindings = requireBindings()
  local missing = RadioAudioFixture.binding()
  missing[Music.MARCH_SEQUENCE] = nil
  local missingErr = Assert.throws(function()
    RadioAudioBindings.new(missing)
  end, "a missing required role must be rejected")
  Assert.isTrue(
    tostring(missingErr):find(Music.MARCH_SEQUENCE, 1, true) ~= nil,
    "the missing-role failure names the role: " .. tostring(missingErr)
  )

  local extraneous = RadioAudioFixture.binding()
  extraneous["radio.music.extra"] = "SEQ_TEST_EXTRA"
  local extraErr = Assert.throws(function()
    RadioAudioBindings.new(extraneous)
  end, "an extraneous role must be rejected")
  Assert.isTrue(
    tostring(extraErr):find("radio.music.extra", 1, true) ~= nil,
    "the extraneous-role failure names the role: " .. tostring(extraErr)
  )

  for _, malformed in ipairs({ false, "SEQ_NOT_A_RECORD", 42 }) do
    Assert.throws(function()
      RadioAudioBindings.new(malformed)
    end, "a non-record binding must be rejected")
  end

  local emptyRef = RadioAudioFixture.binding()
  emptyRef[Music.MARCH_SEQUENCE] = ""
  Assert.throws(function()
    RadioAudioBindings.new(emptyRef)
  end, "an empty canonical reference must be rejected")

  local numericRef = RadioAudioFixture.binding()
  numericRef[Music.MARCH_SEQUENCE] = 42
  Assert.throws(function()
    RadioAudioBindings.new(numericRef)
  end, "a non-string canonical reference must be rejected")
end

function T.shared_canonical_references_require_identical_effect_and_capability()
  local RadioAudioBindings = requireBindings()
  local RadioEffects = require("game.hgss.src.pokegear.PokegearRadioEffects")

  local conflictingEffect = RadioAudioFixture.binding()
  conflictingEffect[Music.LULLABY_SEQUENCE] = conflictingEffect[Music.MARCH_SEQUENCE]
  local effectErr = Assert.throws(function()
    RadioAudioBindings.new(conflictingEffect)
  end, "roles with different effects must not share a canonical sequence")
  Assert.isTrue(
    tostring(effectErr):find(Music.MARCH_SEQUENCE, 1, true) ~= nil
      and tostring(effectErr):find(Music.LULLABY_SEQUENCE, 1, true) ~= nil,
    "the conflict names both roles: " .. tostring(effectErr)
  )

  local alias = RadioAudioFixture.binding()
  alias["radio.music.card.21"] = alias[Music.MARCH_SEQUENCE]
  local bindings = RadioAudioBindings.new(alias)
  local projectedRole = bindings:roleForSymbol(alias[Music.MARCH_SEQUENCE])
  Assert.notNil(projectedRole, "an equivalent alias keeps a mechanical role projection")
  Assert.equal(
    RadioEffects.fromSequence(projectedRole),
    "march",
    "the shared canonical sequence keeps the march effect"
  )

  local conflictingCapability = RadioAudioFixture.binding()
  conflictingCapability[Episodes.JINGLE_SEQUENCE] = conflictingCapability[Special.UNOWN_SEQUENCE]
  local capabilityErr = Assert.throws(function()
    RadioAudioBindings.new(conflictingCapability)
  end, "roles with different finite/continuing capability must not share a canonical sequence")
  Assert.isTrue(
    tostring(capabilityErr):find(Episodes.JINGLE_SEQUENCE, 1, true) ~= nil
      and tostring(capabilityErr):find(Special.UNOWN_SEQUENCE, 1, true) ~= nil,
    "the capability conflict names both roles: " .. tostring(capabilityErr)
  )
end

function T.binding_projection_stays_detached_from_its_supplied_record()
  local RadioAudioBindings = requireBindings()
  local supplied = RadioAudioFixture.binding()
  local canonical = supplied[Music.MARCH_SEQUENCE]
  local bindings = RadioAudioBindings.new(supplied)
  supplied[Music.MARCH_SEQUENCE] = "SEQ_MUTATED_AFTER_BINDING"
  Assert.equal(bindings:symbolForRole(Music.MARCH_SEQUENCE), canonical, "role lookup keeps its construction copy")
  Assert.equal(bindings:roleForSymbol(canonical), Music.MARCH_SEQUENCE, "inverse lookup keeps its construction copy")
end

function T.production_supplied_binding_projects_every_current_playback_role()
  local RadioAudioBindings = requireBindings()
  local PokegearSources = require("romdump.src.config.PokegearSources")
  local RadioEffects = require("game.hgss.src.pokegear.PokegearRadioEffects")
  local required = RadioAudioBindings.requiredRoles()
  for _, versionId in ipairs({ "heartgold", "soulsilver" }) do
    local record, err = PokegearSources.radioAudioRecords(versionId)
    Assert.isNil(err, versionId .. " production binding validates: " .. tostring(err))
    record = assert(record, versionId .. " publishes its production radio binding")
    local bindings = RadioAudioBindings.new(record)
    for _, role in ipairs(required) do
      local canonical = assert(bindings:symbolForRole(role), versionId .. " projects role " .. role)
      local projected =
        assert(bindings:roleForSymbol(canonical), versionId .. " inverts canonical sequence " .. canonical)
      Assert.equal(
        RadioEffects.fromSequence(projected),
        RadioEffects.fromSequence(role),
        versionId .. " keeps the same effect for roles sharing " .. canonical
      )
    end
  end
  local sharedRecord = assert(PokegearSources.radioAudioRecords("heartgold"))
  local sharedRole = RadioAudioBindings.new(sharedRecord):roleForSymbol("SEQ_GS_RADIO_JINGLE")
  Assert.equal(
    RadioEffects.fromSequence(sharedRole),
    "none",
    "the shared radio jingle and commercial cue carry no gameplay effect"
  )
end

function T.supplied_content_role_vocabulary_covers_every_required_role()
  local RadioAudioBindings = requireBindings()
  local PokegearSources = require("romdump.src.config.PokegearSources")
  local declared = assert(PokegearSources.radioAudioRoles, "the producer declares its radio role vocabulary")
  local required = RadioAudioBindings.requiredRoles()
  local declaredSet, requiredSet = {}, {}
  for _, role in ipairs(declared) do
    Assert.isNil(declaredSet[role], "the producer role vocabulary repeats " .. tostring(role))
    declaredSet[role] = true
  end
  for _, role in ipairs(required) do
    Assert.isNil(requiredSet[role], "the required role vocabulary repeats " .. tostring(role))
    requiredSet[role] = true
    Assert.isTrue(
      declaredSet[role] == true,
      "the producer content metadata declares required radio role " .. tostring(role)
    )
  end
  for role in pairs(declaredSet) do
    Assert.isTrue(requiredSet[role] == true, "the producer role vocabulary declares no unused role " .. tostring(role))
  end
end

return { tests = T }
