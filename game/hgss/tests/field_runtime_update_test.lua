-- FieldRuntime scheduling coverage uses recording collaborators at the
-- coordinator boundary, without constructing a cache-backed field session.

local SourceTick = require("libs.hgss.src.field.SourceTick")
local Assert = require("tests.support.Assert")
local FieldRuntimeFixture = require("tests.support.FieldRuntimeFixture")
local FieldRuntime = require("game.hgss.src.field.FieldRuntime")
local FieldSession = require("libs.hgss.src.field.FieldSession")
local PlayTime = require("libs.hgss.src.save.PlayTime")

local T = {
  metadata = {
    tags = { "field", "transition", "scheduler" },
  },
  tests = {},
}

-- The production script screen-fade controller is always composed and
-- advances from the same post-field source-frame stage as the ordinary
-- transition fade; this fake records its own call marker so tests can prove
-- its timeline is identical regardless of audio composition.
local function screenFadeFake(calls)
  return {
    fadeDone = function()
      return true
    end,
    updateSourceFrame = function()
      calls[#calls + 1] = "screen_fade"
    end,
  }
end

local function runtimeWithNoBattle(fields)
  local runtime = setmetatable(fields, FieldRuntime)
  runtime.battleCoordinator = {
    reconcileBattleGate = function() end,
    shouldPumpFromHost = function()
      return false
    end,
    prefetchEncounterScene = function() end,
  }
  return runtime
end

local function runtimeWithAudio(calls, options)
  options = options or {}
  local transition = {
    beginHostUpdate = function() end,
    phase = "idle",
    error = nil,
    updateSourceFrame = function()
      calls[#calls + 1] = "presentation"
    end,
    consumeCompleted = function() end,
  }
  local audio = {
    updateSoundFrame = function()
      calls[#calls + 1] = "audio"
    end,
  }
  local runtime = FieldRuntimeFixture.withApricornDateOwner(runtimeWithNoBattle({
    audio = audio,
    audioSink = options.audioSink,
    session = {
      accumulator = options.accumulator == nil and FieldSession.FIXED_DT - 1 / 60 or options.accumulator,
      setBattleActive = function() end,
      updateFixed = function()
        calls[#calls + 1] = "field"
        transition.phase = "fade_out"
      end,
    },
    transition = transition,
    scentTint = { updateSourceFrame = function() end },
    fishingHost = { updateFixed = function() end, notice = function() end },
    screenFade = screenFadeFake(calls),
    scripts = {},
    applicationHost = {
      error = function()
        return nil
      end,
    },
  }))
  return runtime
end

local function runtimeWithoutAudio(calls)
  local transition = {
    beginHostUpdate = function() end,
    phase = "idle",
    error = nil,
    updateSourceFrame = function()
      calls[#calls + 1] = "presentation"
    end,
    consumeCompleted = function() end,
  }
  local runtime = FieldRuntimeFixture.withApricornDateOwner(runtimeWithNoBattle({
    session = {
      accumulator = FieldSession.FIXED_DT - 1 / 60,
      setBattleActive = function() end,
      updateFixed = function()
        calls[#calls + 1] = "field"
        transition.phase = "fade_out"
      end,
    },
    transition = transition,
    scentTint = { updateSourceFrame = function() end },
    fishingHost = { updateFixed = function() end, notice = function() end },
    screenFade = screenFadeFake(calls),
    scripts = {},
    applicationHost = {
      error = function()
        return nil
      end,
    },
  }))
  return runtime
end

local function runtimeForSemanticCatchUp(counters)
  local playTime = PlayTime.new(0.9)
  playTime:start()
  local currentMap = {}
  return FieldRuntimeFixture.withApricornDateOwner(runtimeWithNoBattle({
    audio = {
      updateSoundFrame = function()
        counters.audio = counters.audio + 1
      end,
    },
    playTime = playTime,
    actors = { activeMap = function() return currentMap end },
    fieldReflections = { clear = function() end, updateField = function() end },
    session = {
      accumulator = 0,
      currentMap = currentMap,
      setBattleActive = function() end,
      updateFixed = function()
        counters.field = counters.field + 1
      end,
    },
    transition = {
      beginHostUpdate = function() end,
      phase = "idle",
      error = nil,
      updateSourceFrame = function()
        counters.presentation = counters.presentation + 1
      end,
      consumeCompleted = function() end,
    },
    scentTint = { updateSourceFrame = function() end },
    fishingHost = { updateFixed = function() end, notice = function() end },
    screenFade = {
      fadeDone = function()
        return true
      end,
      updateSourceFrame = function()
        counters.screenFade = counters.screenFade + 1
      end,
    },
    scripts = {},
    applicationHost = {
      error = function()
        return nil
      end,
    },
  }))
end

function T.tests.large_host_delta_is_bounded_to_fixed_source_frames()
  local counters = { field = 0, presentation = 0, screenFade = 0, audio = 0 }
  local runtime = runtimeForSemanticCatchUp(counters)

  runtime:update(10)

  Assert.equal(counters.field, FieldSession.MAX_CATCH_UP_TICKS)
  Assert.equal(counters.presentation, FieldSession.MAX_CATCH_UP_TICKS)
  Assert.equal(counters.screenFade, FieldSession.MAX_CATCH_UP_TICKS)
  Assert.equal(counters.audio, FieldSession.MAX_CATCH_UP_TICKS)
  Assert.equal(runtime.playTime:seconds(), 1)
  Assert.isTrue(runtime.session.accumulator < FieldSession.FIXED_DT)
end

function T.tests.field_move_presenter_advances_once_per_source_tick_across_host_batching()
  local function runUpdates(parts)
    local counters = { field = 0, presentation = 0, screenFade = 0, audio = 0, cue = 0, effect = 0 }
    local runtime = runtimeForSemanticCatchUp(counters)
    runtime.scripts.fieldMoveCue = {
      updateFixed = function()
        counters.cue = counters.cue + 1
      end,
    }
    runtime.fieldMoveEffectStep = function()
      counters.effect = counters.effect + 1
    end
    for _, part in ipairs(parts) do
      runtime:update(part)
    end
    return counters
  end

  local batched = runUpdates({ FieldSession.FIXED_DT * 4 })
  local split =
    runUpdates({ FieldSession.FIXED_DT, FieldSession.FIXED_DT, FieldSession.FIXED_DT, FieldSession.FIXED_DT })
  Assert.deepEqual(batched, split, "cue and model clocks share each source tick across host batch sizes")
  Assert.equal(batched.cue, 4)
  Assert.equal(batched.effect, 4)
end

function T.tests.discarded_host_lag_is_not_replayed_on_the_next_update()
  local counters = { field = 0, presentation = 0, screenFade = 0, audio = 0 }
  local runtime = runtimeForSemanticCatchUp(counters)

  runtime:update(10)
  counters.field = 0
  counters.presentation = 0
  counters.screenFade = 0
  counters.audio = 0

  runtime:update(1 / 60)

  Assert.equal(counters.field, 0)
  Assert.equal(counters.presentation, 0)
  Assert.equal(counters.screenFade, 0)
  Assert.equal(counters.audio, 0)
  Assert.isTrue(runtime.session.accumulator < FieldSession.FIXED_DT)
end

function T.tests.transition_start_receives_post_field_source_frame()
  local calls = {}
  local runtime = runtimeWithoutAudio(calls)

  runtime:update(1 / 60)
  Assert.deepEqual(calls, { "field", "presentation", "screen_fade" })
  Assert.equal(runtime.transition.phase, "fade_out")

  runtime:update(1 / 60)
  Assert.deepEqual(calls, { "field", "presentation", "screen_fade" })
end

function T.tests.application_host_failure_propagates_from_the_field_update()
  local calls = {}
  local runtime = runtimeWithoutAudio(calls)
  runtime.applicationHost.error = function()
    return "message bank 146 is unavailable in the generated cache"
  end

  local ok, err = pcall(function()
    runtime:update(SourceTick.DT)
  end)

  Assert.isFalse(ok, "a fatal application failure must reach LÖVE's callback error handler")
  Assert.isTrue(
    tostring(err):find("message bank 146 is unavailable in the generated cache", 1, true) ~= nil,
    "the propagated failure retains its original diagnostic"
  )
end

function T.tests.asset_needs_advance_once_per_host_update_after_the_field_ticks()
  local calls = {}
  local runtime = runtimeWithoutAudio(calls)
  runtime.session.accumulator = 0
  runtime.assetNeeds = {
    step = function(_, budget)
      calls[#calls + 1] = "asset_needs"
      Assert.isTrue(budget > 0, "the slice has a positive budget")
    end,
  }

  runtime:update(2 * FieldSession.FIXED_DT)

  local steps, fieldTicks, lastStep, lastField = 0, 0, 0, 0
  for index, call in ipairs(calls) do
    if call == "asset_needs" then
      steps, lastStep = steps + 1, index
    elseif call == "field" then
      fieldTicks, lastField = fieldTicks + 1, index
    end
  end
  Assert.equal(fieldTicks, 2, "both caught-up ticks ran")
  Assert.equal(steps, 1, "the registry steps once per host update, not per tick")
  Assert.isTrue(lastStep > lastField, "the registry steps after the field ticks")
end

function T.tests.audio_follows_post_field_presentation_stage()
  local calls = {}
  local runtime = runtimeWithAudio(calls)

  runtime:update(1 / 60)
  Assert.deepEqual(
    calls,
    { "field", "presentation", "screen_fade", "audio" },
    "post-field source-frame stages must run in source order"
  )

  runtime:update(1 / 60)
  Assert.deepEqual(calls, { "field", "presentation", "screen_fade", "audio" })
end

function T.tests.semantic_audio_tracks_field_ticks_while_sink_tracks_host_updates()
  local combinedCalls = {}
  local combinedSinkUpdates = 0
  local combined = runtimeWithAudio(combinedCalls, {
    accumulator = 0,
    audioSink = {
      update = function()
        combinedSinkUpdates = combinedSinkUpdates + 1
      end,
    },
  })
  local splitCalls = {}
  local splitSinkUpdates = 0
  local split = runtimeWithAudio(splitCalls, {
    accumulator = 0,
    audioSink = {
      update = function()
        splitSinkUpdates = splitSinkUpdates + 1
      end,
    },
  })

  combined:update(2 * FieldSession.FIXED_DT)
  split:update(FieldSession.FIXED_DT)
  split:update(FieldSession.FIXED_DT)

  Assert.deepEqual(combinedCalls, splitCalls, "dt chunking must not change semantic audio state")
  Assert.deepEqual(combinedCalls, {
    "field",
    "presentation",
    "screen_fade",
    "audio",
    "field",
    "presentation",
    "screen_fade",
    "audio",
  })
  Assert.equal(combinedSinkUpdates, 1, "the output sink pumps once for the combined host update")
  Assert.equal(splitSinkUpdates, 2, "the output sink still follows host update calls")
end

-- The script screen-fade source-frame cadence must not depend on whether an
-- audio service is composed: strip the interleaved "audio" markers from the
-- audio-present run and the two timelines must be identical.
function T.tests.screen_fade_source_frame_timeline_is_identical_with_and_without_audio()
  local withAudioCalls = {}
  local withoutAudioCalls = {}
  local withAudio = runtimeWithAudio(withAudioCalls)
  local withoutAudio = runtimeWithoutAudio(withoutAudioCalls)

  for _ = 1, 4 do
    withAudio:update(1 / 60)
    withoutAudio:update(1 / 60)
  end

  local filteredWithAudio = {}
  for _, call in ipairs(withAudioCalls) do
    if call ~= "audio" then
      filteredWithAudio[#filteredWithAudio + 1] = call
    end
  end
  Assert.deepEqual(
    filteredWithAudio,
    withoutAudioCalls,
    "the screen-fade/transition presentation timeline must not depend on audio composition"
  )
end

function T.tests.zero_delta_does_not_advance_any_clock()
  local calls = {}
  local runtime = FieldRuntimeFixture.withApricornDateOwner(runtimeWithNoBattle({
    session = {
      accumulator = 0,
      setBattleActive = function() end,
      updateFixed = function()
        calls[#calls + 1] = "field"
      end,
    },
    transition = {
      beginHostUpdate = function() end,
      phase = "idle",
      error = nil,
      updateSourceFrame = function()
        calls[#calls + 1] = "presentation"
      end,
      consumeCompleted = function() end,
    },
    scentTint = { updateSourceFrame = function() end },
    fishingHost = { updateFixed = function() end, notice = function() end },
    screenFade = screenFadeFake(calls),
    scripts = {},
    applicationHost = {
      error = function()
        return nil
      end,
    },
  }))

  runtime:update(0)
  Assert.deepEqual(calls, {})
  Assert.equal(runtime.session.accumulator, 0)
end

-- The fixed-tick composition drives the follower controller with no
-- presentation policy: stationary animation is owned by the actor visuals,
-- so the coordinator passes no idle-presentation option at all, regardless
-- of dialogue state. A missing dialogue controller changes nothing.
local function runtimeWithFollowerPresentation(updateOptions, modal)
  local runtime = FieldRuntimeFixture.withApricornDateOwner(runtimeWithNoBattle({
    session = {
      accumulator = 0,
      currentMap = { mapId = 61 },
      setBattleActive = function() end,
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      updateFixed = function() end,
      emitCommittedActorSteps = function() end,
    },
    actors = { currentMapId = 61 },
    transition = {
      beginHostUpdate = function() end,
      phase = "idle",
      error = nil,
      updateSourceFrame = function() end,
      consumeCompleted = function() end,
    },
    scentTint = { updateSourceFrame = function() end },
    fishingHost = { updateFixed = function() end, notice = function() end },
    screenFade = {
      fadeDone = function()
        return true
      end,
      updateSourceFrame = function() end,
    },
    scripts = {},
    applicationHost = {
      error = function()
        return nil
      end,
    },
    playerAvatar = {
      durableState = function()
        return "walking"
      end,
    },
    followingMon = {
      setStowed = function() end,
      update = function(_, options)
        updateOptions.calls = updateOptions.calls + 1
        updateOptions.last = options
        updateOptions.seenNil = updateOptions.seenNil or options == nil
      end,
    },
    dialogue = modal == nil and nil or {
      isModal = function()
        return modal
      end,
    },
  }))
  return runtime
end

local function runtimeForFollowerCoherence(logicalMapId, actorMapId, entryActive, calls)
  return FieldRuntimeFixture.withApricornDateOwner(runtimeWithNoBattle({
    session = {
      accumulator = 0,
      currentMap = { mapId = logicalMapId },
      setBattleActive = function() end,
      mapEntryController = {
        isActive = function()
          return entryActive
        end,
      },
      updateFixed = function() end,
      emitCommittedActorSteps = function() end,
    },
    actors = { currentMapId = actorMapId },
    playerAvatar = {
      durableState = function()
        return "walking"
      end,
    },
    followingMon = {
      setStowed = function() end,
      update = function()
        calls.count = calls.count + 1
      end,
    },
    transition = {
      beginHostUpdate = function() end,
      phase = "idle",
      error = nil,
      updateSourceFrame = function() end,
      consumeCompleted = function() end,
    },
    scentTint = { updateSourceFrame = function() end },
    fishingHost = { updateFixed = function() end, notice = function() end },
    screenFade = {
      fadeDone = function()
        return true
      end,
      updateSourceFrame = function() end,
    },
    scripts = {},
    applicationHost = {
      error = function()
        return nil
      end,
    },
  }))
end

function T.tests.follower_update_carries_no_presentation_policy()
  local openOptions = { calls = 0 }
  runtimeWithFollowerPresentation(openOptions, false):update(FieldSession.FIXED_DT)
  Assert.equal(openOptions.calls, 1, "an open field still ticks the follower once")
  Assert.isNil(openOptions.last, "the follower update carries no presentation option on an open field")

  local modalOptions = { calls = 0 }
  runtimeWithFollowerPresentation(modalOptions, true):update(FieldSession.FIXED_DT)
  Assert.equal(modalOptions.calls, 1, "modal dialogue still ticks the follower once")
  Assert.isNil(modalOptions.last, "modal dialogue adds no presentation option to the follower update")

  local missingOptions = { calls = 0 }
  runtimeWithFollowerPresentation(missingOptions, nil):update(FieldSession.FIXED_DT)
  Assert.equal(missingOptions.calls, 1, "a missing dialogue controller still ticks the follower once")
  Assert.isNil(missingOptions.last, "a missing dialogue controller adds no presentation option")
end

local function stowedForAvatarState(state)
  local stowed = {}
  local runtime = FieldRuntimeFixture.withApricornDateOwner(runtimeWithNoBattle({
    session = {
      accumulator = 0,
      currentMap = { mapId = 61 },
      setBattleActive = function() end,
      mapEntryController = {
        isActive = function()
          return false
        end,
      },
      updateFixed = function() end,
      emitCommittedActorSteps = function() end,
    },
    actors = { currentMapId = 61 },
    transition = {
      beginHostUpdate = function() end,
      phase = "idle",
      error = nil,
      updateSourceFrame = function() end,
      consumeCompleted = function() end,
    },
    scentTint = { updateSourceFrame = function() end },
    fishingHost = { updateFixed = function() end, notice = function() end },
    screenFade = {
      fadeDone = function()
        return true
      end,
      updateSourceFrame = function() end,
    },
    scripts = {},
    applicationHost = {
      error = function()
        return nil
      end,
    },
    playerAvatar = {
      durableState = function()
        return state
      end,
    },
    followingMon = {
      setStowed = function(_, value)
        stowed[#stowed + 1] = value
      end,
      update = function() end,
    },
  }))
  runtime:update(FieldSession.FIXED_DT)
  return stowed
end

function T.tests.follower_stays_stowed_while_surfing_like_cycling()
  Assert.deepEqual(stowedForAvatarState("walking"), { false }, "walking leaves the follower out")
  Assert.deepEqual(stowedForAvatarState("cycling"), { true }, "cycling stows the follower for the ride")
  Assert.deepEqual(stowedForAvatarState("surfing"), { true }, "surfing stows the follower so it never trails into water")
end

function T.tests.follower_update_requires_actor_manager()
  local calls = { count = 0 }
  local runtime = runtimeForFollowerCoherence(61, 61, false, calls)
  runtime.actors = nil

  local ok, err = pcall(function()
    runtime:update(FieldSession.FIXED_DT)
  end)

  Assert.isFalse(ok, "follower reconciliation requires an actor manager")
  Assert.isTrue(tostring(err):find("field actor manager is required", 1, true) ~= nil)
  Assert.equal(calls.count, 0, "follower reconciliation does not run without its actor manager")
end

function T.tests.follower_update_waits_for_actor_publication_during_map_entry()
  local calls = { count = 0 }
  local runtime = runtimeForFollowerCoherence(61, 60, true, calls)

  runtime:update(FieldSession.FIXED_DT)

  Assert.equal(calls.count, 0, "follower reconciliation waits for destination actor publication")
end

function T.tests.follower_update_waits_when_actor_map_is_not_published()
  local calls = { count = 0 }
  local runtime = runtimeForFollowerCoherence(61, nil, true, calls)

  runtime:update(FieldSession.FIXED_DT)

  Assert.equal(calls.count, 0, "follower reconciliation waits for actor map publication")
end

function T.tests.follower_update_rejects_unknown_actor_identity_after_map_entry()
  local calls = { count = 0 }
  local runtime = runtimeForFollowerCoherence(61, nil, false, calls)

  local ok, err = pcall(function()
    runtime:update(FieldSession.FIXED_DT)
  end)

  Assert.isFalse(ok, "stable unknown actor identity must fail loudly")
  Assert.isTrue(tostring(err):find("field actor map identity is required", 1, true) ~= nil)
  Assert.equal(calls.count, 0, "follower reconciliation does not run with unknown ownership")
end

function T.tests.follower_update_resumes_when_map_ownership_matches()
  local calls = { count = 0 }
  local runtime = runtimeForFollowerCoherence(61, 61, true, calls)

  runtime:update(FieldSession.FIXED_DT)

  Assert.equal(calls.count, 1, "follower reconciliation resumes for coherent ownership")
end

-- The follower commits its own step after the session tick, so the runtime
-- publishes that step in the same tick: its grass lands with its feet instead
-- of one tick later.
function T.tests.follower_step_publication_follows_its_update_in_the_same_tick()
  local order = {}
  local runtime = runtimeWithFollowerPresentation({ calls = 0 }, false)
  runtime.followingMon.update = function()
    order[#order + 1] = "follower update"
  end
  runtime.session.emitCommittedActorSteps = function()
    order[#order + 1] = "actor step publication"
  end

  runtime:update(FieldSession.FIXED_DT)

  Assert.deepEqual(
    order,
    { "follower update", "actor step publication" },
    "the follower's own step publishes in its tick"
  )
end

local function runtimeWithPartyWarmup(hostCalls, revisionOf)
  local calls = {}
  local runtime = runtimeWithoutAudio(calls)
  runtime.monService = {
    partyCount = function()
      return 1
    end,
    partyRevision = function()
      return revisionOf.revision
    end,
    partyMon = function()
      return {
        species = "PIKACHU",
        form = 0,
        personality = 1,
        isEgg = false,
        moves = {},
        origin = { trainerId = 1 },
      }
    end,
    catalog = function()
      return {
        species = function()
          return { nativeId = 25, genderRatio = 0 }
        end,
        form = function()
          return { portrait = "PIKACHU/f0/male/plain" }
        end,
        iconSelection = function()
          return "PIKACHU/f0"
        end,
        move = function(_, key)
          error("unknown move " .. tostring(key), 0)
        end,
      }
    end,
  }
  runtime.cacheFs = {
    loadLua = function()
      return nil
    end,
  }
  -- Mirrors the runtime-asset binding that pairs a cache view with its
  -- retained party warmup manifests.
  runtime._partyPrefetchManifests = {}
  runtime.derivedAssets = {
    requestIconPage = function(pageId, urgency)
      hostCalls[#hostCalls + 1] = { kind = "icon", id = pageId, urgency = urgency }
      return true
    end,
    requestMonPortraitPage = function(pageId, urgency)
      hostCalls[#hostCalls + 1] = { kind = "portrait", id = pageId, urgency = urgency }
      return true
    end,
    requestAudioBank = function(bankId, urgency)
      hostCalls[#hostCalls + 1] = { kind = "audio", id = bankId, urgency = urgency }
      return true
    end,
    requestBattleEffect = function(effectKey, urgency)
      hostCalls[#hostCalls + 1] = { kind = "effect", id = effectKey, urgency = urgency }
      return true
    end,
  }
  return runtime
end

function T.tests.party_warmup_enrolls_near_demands_on_revision_change()
  local hostCalls = {}
  local revisionOf = { revision = 7 }
  local runtime = runtimeWithPartyWarmup(hostCalls, revisionOf)

  runtime:update(1 / 60)
  local warmed = false
  for _, call in ipairs(hostCalls) do
    if call.kind == "audio" and call.id == 25 and call.urgency == "near" then
      warmed = true
    end
  end
  Assert.isTrue(warmed, "the first update warms the party cry bank as near")

  local count = #hostCalls
  runtime:update(1 / 60)
  Assert.equal(#hostCalls, count, "an unchanged party enrolls nothing more")

  revisionOf.revision = 8
  runtime:update(1 / 60)
  Assert.isTrue(#hostCalls > count, "a party change rewarms the party assets")
end

function T.tests.party_warmup_refresh_rewarms_without_a_party_change()
  local hostCalls = {}
  local revisionOf = { revision = 7 }
  local runtime = runtimeWithPartyWarmup(hostCalls, revisionOf)

  runtime:update(1 / 60)
  local count = #hostCalls
  runtime:update(1 / 60)
  Assert.equal(#hostCalls, count, "a settled party enrolls nothing more")

  runtime:refreshPartyWarmup()
  runtime:update(1 / 60)
  Assert.isTrue(#hostCalls > count, "battle admission refreshes the bench near demands without a party change")
  local nearAudio = false
  for index = count + 1, #hostCalls do
    local call = hostCalls[index]
    if call.kind == "audio" and call.urgency == "near" then
      nearAudio = true
    end
  end
  Assert.isTrue(nearAudio, "the refresh round re-enrolls cry banks below foreground urgency")
end

function T.tests.follower_update_rejects_stable_map_ownership_drift()
  local calls = { count = 0 }
  local runtime = runtimeForFollowerCoherence(61, 60, false, calls)

  local ok, err = pcall(function()
    runtime:update(FieldSession.FIXED_DT)
  end)

  Assert.isFalse(ok, "stable ownership drift must fail loudly")
  Assert.isTrue(tostring(err):find("field actor map ownership drifted outside map entry", 1, true) ~= nil)
  Assert.equal(calls.count, 0, "follower reconciliation does not run after ownership drift")
end

function T.tests.walker_overlay_duck_follows_the_active_pc_child()
  local calls = {}
  local runtime = runtimeWithAudio(calls)
  local open = false
  local states = {}
  runtime.audio.setPokewalkerOpen = function(_, value)
    states[#states + 1] = value
  end
  runtime.pcApplicationHost = {
    isActive = function()
      return open
    end,
    status = function()
      return { app = "pokewalker" }
    end,
  }

  runtime:update(1 / 60)
  open = true
  runtime:update(1 / 60)
  open = false
  runtime:update(1 / 60)

  Assert.deepEqual(states, { false, true, false }, "the field BGM duck tracks the walker child lifetime")
end


return T
