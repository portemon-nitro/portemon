-- The Pokegear presentation is one closed cache family with a single global
-- key, prepared with the ordinary field runtime and never with Oak-only
-- bootstrap. Its worker closure stays bounded: the family compiles from the
-- dump alone and never requests the complete corpus.

local Assert = require("tests.support.Assert")
local ArtifactState = require("romdump.src.build.ArtifactState")
local ArtifactJobs = require("romdump.src.build.ArtifactJobs")

local T = {}

function T.pokegear_family_fact_uses_only_the_global_key()
  local accepted, identity = pcall(ArtifactState.key, "pokegear", "global")
  Assert.isTrue(accepted, "the pokegear cache family must admit its global fact")
  Assert.equal(identity, "pokegear:global")

  local acceptedNonGlobalKey = pcall(ArtifactState.key, "pokegear", "0")
  Assert.isFalse(acceptedNonGlobalKey, "the pokegear cache family must reject non-global keys")
end

function T.pokegear_is_required_by_field_runtime_and_not_new_game_intro()
  local fieldRuntime = false
  for _, job in ipairs(ArtifactJobs.fieldRuntimeJobs()) do
    fieldRuntime = fieldRuntime or (job.kind == "pokegear" and job.key == "global")
  end
  Assert.isTrue(fieldRuntime, "field runtime prepares the pokegear presentation family")

  local intro, complete = ArtifactJobs.newGameIntroJobs(nil)
  Assert.isFalse(complete, "the intro closure remains unresolved without its audio plan")
  for _, job in ipairs(intro) do
    Assert.isFalse(job.kind == "pokegear", "Oak-only preparation does not pull the pokegear presentation family")
  end
end

function T.pokegear_worker_closure_waits_for_the_radio_audio_catalog()
  local dependencies, complete = ArtifactJobs.dependencies("pokegear", "global", {})
  Assert.isFalse(complete, "the pokegear closure waits for its adopted radio audio plan")
  Assert.deepEqual(
    dependencies,
    { { kind = "audio-catalog", key = "global" } },
    "the pending pokegear closure declares the shared catalog but no bank before adoption"
  )
end

-- The Pokegear presentation closure resolves its supplied radio role binding
-- against the adopted audio plan: every current broadcast role contributes its
-- canonical sequence's bank exactly once, an unrelated bank or summary is
-- never enrolled, the pending closure demands no banks before adoption, and
-- missing supplied roles or unknown canonical references fail by name without
-- polluting the canonical audio index.
function T.pokegear_radio_audio_dependencies_resolve_exact_deduplicated_banks()
  local RadioAudioFixture = require("tests.support.RadioAudioFixture")
  local binding = RadioAudioFixture.binding()
  local plan = { index = RadioAudioFixture.index() }

  RadioAudioFixture.withBinding(binding, function()
    local pending, pendingComplete = ArtifactJobs.dependencies("pokegear", "global", {})
    Assert.isFalse(
      pendingComplete,
      "the pokegear closure stays incomplete until its adopted audio plan resolves the radio banks"
    )
    for _, job in ipairs(pending) do
      Assert.isTrue(job.kind ~= "audio-bank", "the pending pokegear closure demands no bank before audio adoption")
    end

    local dependencies, complete = ArtifactJobs.dependencies("pokegear", "global", { audioPlan = plan })
    Assert.isTrue(
      complete,
      "the pokegear audio closure is final once the supplied binding resolves against the adopted index"
    )
    local seen = {}
    for _, job in ipairs(dependencies) do
      local jobKey = job.kind .. ":" .. job.key
      Assert.isNil(seen[jobKey], "pokegear dependencies carry no duplicate: " .. jobKey)
      seen[jobKey] = true
    end
    Assert.isTrue(seen["audio-catalog:global"] == true, "pokegear dependencies carry the shared audio catalog")

    local expectedBanks = {}
    for _, role in ipairs(RadioAudioFixture.roleKeys()) do
      local canonical = binding[role]
      local sequenceId = assert(
        plan.index.sequenceBySymbol[canonical],
        "the synthetic index resolves the canonical sequence for " .. role
      )
      local bankId =
        assert(plan.index.sequences[sequenceId].bankId, "the synthetic sequence for " .. role .. " names its bank")
      expectedBanks[bankId] = true
    end
    local expectedBankCount = 0
    for bankId in pairs(expectedBanks) do
      expectedBankCount = expectedBankCount + 1
      Assert.isTrue(
        seen["audio-bank:" .. tostring(bankId)] == true,
        "pokegear dependencies carry the required radio bank " .. tostring(bankId)
      )
    end
    Assert.isTrue(expectedBankCount >= 3, "the synthetic radio content spans several distinct banks")
    local actualBankCount = 0
    for jobKey in pairs(seen) do
      if jobKey:sub(1, #"audio-bank:") == "audio-bank:" then
        actualBankCount = actualBankCount + 1
      end
    end
    Assert.equal(actualBankCount, expectedBankCount, "pokegear dependencies deduplicate onto the required banks only")
    Assert.isNil(
      seen["audio-bank:" .. tostring(RadioAudioFixture.FIELD_MUSIC_BANK_ID)],
      "an unrelated field-music bank is never required by the radio closure"
    )
    Assert.isNil(seen["audio-summary:global"], "pokegear dependencies never enroll the full audio summary")

    for _, role in ipairs(RadioAudioFixture.roleKeys()) do
      Assert.isNil(plan.index.sequenceBySymbol[role], "the canonical audio index carries no role alias for " .. role)
    end
    Assert.equal(
      plan.index.sequenceBySymbol[RadioAudioFixture.FIELD_MUSIC_SYMBOL],
      RadioAudioFixture.FIELD_MUSIC_ID,
      "unrelated canonical ids stay untouched"
    )

    local incompleteBinding = RadioAudioFixture.binding()
    incompleteBinding["radio.music.march"] = nil
    RadioAudioFixture.withBinding(incompleteBinding, function()
      local ok, err = pcall(ArtifactJobs.dependencies, "pokegear", "global", { audioPlan = plan })
      Assert.isFalse(ok, "a missing supplied role fails the pokegear closure instead of dropping its bank")
      Assert.isTrue(
        tostring(err):find("radio.music.march", 1, true) ~= nil,
        "the missing role failure names the role: " .. tostring(err)
      )
    end)

    local unknownBinding = RadioAudioFixture.binding()
    unknownBinding["radio.music.march"] = "SEQ_TEST_RADIO_MISSING"
    RadioAudioFixture.withBinding(unknownBinding, function()
      local ok, err = pcall(ArtifactJobs.dependencies, "pokegear", "global", { audioPlan = plan })
      Assert.isFalse(ok, "an unknown canonical radio reference fails the pokegear closure")
      Assert.isTrue(
        tostring(err):find("SEQ_TEST_RADIO_MISSING", 1, true) ~= nil,
        "the unknown reference failure names the canonical symbol: " .. tostring(err)
      )
    end)
  end)
end

function T.common_session_compiles_pokegear_through_the_single_dispatcher()
  local CacheFs = require("libs.storage.src.CacheFs")
  local FakeCache = require("tests.support.FakeCache")
  local compilerPath = "romdump.src.digest.ui.PokegearAssetCompiler"
  local writerPath = "romdump.src.digest.ui.PokegearCacheWriter"
  local compiled = { marker = "pokegear-marker" }
  local stagedBundle = nil
  local savedCompiler, savedWriter = package.loaded[compilerPath], package.loaded[writerPath]
  package.loaded[compilerPath] = {
    compile = function()
      return compiled
    end,
  }
  package.loaded[writerPath] = {
    stage = function(artifact, bundle)
      stagedBundle = bundle
      artifact:addOwnedRoot("data/generated/pokegear")
      return bundle.marker
    end,
  }
  local ok, outcome = pcall(ArtifactJobs.execute, {
    kind = "pokegear",
    key = "global",
    generationId = "test-generation",
    epoch = 1,
    artifactFacts = ArtifactState.new("test-generation"),
  }, {
    romFs = {},
    versionId = "heartgold",
    cacheFs = CacheFs.forVersion("heartgold", FakeCache.new()),
  })
  package.loaded[compilerPath] = savedCompiler
  package.loaded[writerPath] = savedWriter
  Assert.isTrue(ok, "the single dispatcher runs the pokegear family: " .. tostring(outcome))
  Assert.equal(outcome.sealed.marker, compiled.marker)
  Assert.equal(stagedBundle, compiled, "the dispatcher stages the family compiler bundle")
  Assert.equal(ArtifactJobs.sizeClass("pokegear"), "normal")
  local dependencies, complete = ArtifactJobs.dependencies("pokegear", "global", {})
  Assert.isFalse(complete, "the dispatcher closure still waits for its adopted radio audio plan")
  Assert.deepEqual(
    dependencies,
    { { kind = "audio-catalog", key = "global" } },
    "the dispatcher stages the family while the radio banks wait for the adopted audio plan"
  )
end

return { tests = T }
