-- The derived-cache job vocabulary is one closed literal set shared by the
-- generation session, the compiler workers, and the common batch client. A
-- kind outside the set is rejected at the validation boundary; there is no
-- runtime registration surface that could let producers diverge.

local Assert = require("tests.support.Assert")
local ArtifactJobs = require("romdump.src.build.ArtifactJobs")
local ArtifactState = require("romdump.src.build.ArtifactState")
local AudioCompiler = require("romdump.src.digest.audio.AudioCompiler")
local AudioCacheWriter = require("romdump.src.digest.audio.AudioCacheWriter")
local AudioCache = require("libs.assets.src.audio.AudioCache")
local AudioCacheValidator = require("libs.assets.src.audio.AudioCacheValidator")
local DerivedCacheAudit = require("romdump.src.DerivedCacheAudit")
local PreparedArtifact = require("romdump.src.build.PreparedArtifact")
local Hashing = require("romdump.src.digest.Hashing")
local CacheFs = require("libs.storage.src.CacheFs")
local FakeCache = require("tests.support.FakeCache")
local Errors = require("libs.errors.src.Errors")
local StorageErrors = require("libs.storage.src.errors")
local MenuProtocol = require("libs.assets.src.MenuProtocol")
local SdatFixture = require("tests.support.SdatFixture")
local SseqFixture = require("tests.support.SseqFixture")
local SbnkFixture = require("tests.support.SbnkFixture")
local SwarFixture = require("tests.support.SwarFixture")
local Swav = require("libs.nds.src.nitro.sound.Swav")
local AudioFixture = require("tests.support.AudioFixture")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local ResidentArtifactFixture = require("tests.support.ResidentArtifactFixture")

local T = {}

-- Canonical selectors keyed exactly as the worker channel addresses each
-- family. Coarse families and summaries use the global key; paged and
-- per-member families use their canonical selectors.
local CANONICAL_KEYS = {
  ["world-catalog"] = "global",
  ["field-cell-index"] = "global",
  ["field-camera"] = "global",
  ["field-weather"] = "global",
  ["field-effects"] = "global",
  ["field-emotes"] = "global",
  ["field-ui"] = "global",
  ["field-entry"] = "global",
  ["field-move-cut-in-banner"] = "global",
  ["field-font"] = "global",
  ["intro"] = "global",
  ["new-game-init"] = "global",
  ["actors"] = "global",
  ["starter-choice"] = "global",
  ["items"] = "global",
  ["follower-interactions"] = "global",
  mart = "global",
  ["bag"] = "global",
  ["pokegear"] = "global",
  ["mon-catalog"] = "global",
  ["mon-layout"] = "global",
  ["mon-icon-page"] = "3",
  ["mon-portrait-page"] = "12",
  ["mon-summary"] = "global",
  ["message-bank"] = "219",
  ["message-summary"] = "global",
  ["audio-bank"] = "7",
  ["audio-catalog"] = "global",
  ["audio-summary"] = "global",
  ["script-member"] = "149",
  ["script-summary"] = "global",
  ["map-data"] = "7",
  ["field-cell"] = "12-5",
  ["map"] = "7",
}

function T.every_family_key_shape_resolves_to_its_canonical_fact_identity()
  for kind, key in pairs(CANONICAL_KEYS) do
    Assert.equal(ArtifactState.key(kind, key), kind .. ":" .. key)
  end
end

function T.mart_is_registered_for_field_runtime_and_uses_existing_catalog_dependencies()
  Assert.isTrue(ArtifactState.KINDS.mart == true, "mart is a recognized generated family")

  local runtimeSet = {}
  for _, job in ipairs(ArtifactJobs.fieldRuntimeJobs()) do
    runtimeSet[job.kind .. ":" .. job.key] = true
  end
  Assert.isTrue(runtimeSet["mart:global"] == true, "field runtime prepares the mart family")

  local dependencies, complete = ArtifactJobs.dependencies("mart", "global", {})
  Assert.isFalse(complete, "mart audio dependencies remain unresolved until the catalog is adopted")
  local dependencySet = {}
  for _, job in ipairs(dependencies) do
    dependencySet[job.kind .. ":" .. job.key] = true
  end
  Assert.isTrue(dependencySet["items:global"] == true, "mart prices depend on the shared item catalog")
  Assert.isTrue(dependencySet["audio-catalog:global"] == true, "mart cues depend on the shared audio catalog")
end

-- An incomplete plan waits for source adoption, and a session discovers the
-- source only through scope intent or a declared edge. A lone on-demand
-- request (a battle scene during a wild encounter on an attested cache)
-- carries no scope intent, so every family whose plan stays incomplete
-- before adoption must reach the source plan through its own edges, or it
-- waits forever.
function T.incomplete_plans_reach_the_source_plan_through_declared_edges()
  local function reachesSource(kind, key, seen)
    if kind == "source-plan" then
      return true
    end
    local jobKey = kind .. ":" .. key
    if seen[jobKey] then
      return false
    end
    seen[jobKey] = true
    local dependencies = ArtifactJobs.dependencies(kind, key, {})
    for _, dependency in ipairs(dependencies) do
      if reachesSource(dependency.kind, dependency.key, seen) then
        return true
      end
    end
    return false
  end
  local keys = { ["battle-scene"] = "general/grass/day", ["battle-effect"] = "fixture" }
  for kind, key in pairs(CANONICAL_KEYS) do
    keys[kind] = keys[kind] or key
  end
  for kind in pairs(ArtifactState.KINDS) do
    local key = keys[kind] or "global"
    -- Summaries over adopted member lists are requested only after
    -- adoption and refuse planning without their members.
    local planned, _, complete = pcall(ArtifactJobs.dependencies, kind, key, {})
    if planned and not complete then
      Assert.isTrue(reachesSource(kind, key, {}), kind .. " waits for adoption without an edge to the source plan")
    end
  end
end

-- The shared battle core carries no audio-bank closure: even with a fully
-- adopted audio index it settles with no music or voice bank edges, while
-- effects keep planning on top of the global core alone. Selected bank
-- audio stays addressable through its own audio demand.
function T.battle_presentation_global_carries_no_audio_bank_closure()
  local AnimationSources = require("romdump.src.config.BattleAnimationSources")
  local bankBySymbol = {}
  for index, bankSymbol in ipairs(AnimationSources.EFFECT_SOUND_BANKS) do
    bankBySymbol[bankSymbol] = 750 + index
  end
  -- Every battle music reference resolves onto one music bank.
  local sequenceBySymbol = setmetatable({}, {
    __index = function()
      return 1
    end,
  })
  local index = {
    version = "heartgold",
    bankBySymbol = bankBySymbol,
    sequenceBySymbol = sequenceBySymbol,
    sequences = { [1] = { bankId = 720 } },
  }
  local dependencies, complete =
    ArtifactJobs.dependencies("battle-presentation", "global", { audioPlan = { index = index, bankPlans = {} } })
  Assert.isTrue(complete, "the adopted audio index completes the global plan")
  Assert.deepEqual(dependencies, {}, "the global carries no audio-bank closure")
  local effectDependencies, effectComplete = ArtifactJobs.dependencies("battle-effect", "TACKLE", {})
  Assert.isTrue(effectComplete, "an effect plans on top of the global catalog alone")
  Assert.deepEqual(
    effectDependencies,
    { { kind = "battle-presentation", key = "global" } },
    "effects reach the shared core, never audio banks"
  )
end

-- The minimized global core stages only shared battle presentation: its
-- plan completes with a fully adopted audio index or with no plans at
-- all, and it never edges to music or effect banks, so compiling those
-- banks is never a prerequisite of the shared core.
function T.battle_presentation_global_settles_without_audio_dependencies()
  local AnimationSources = require("romdump.src.config.BattleAnimationSources")
  local bankBySymbol = {}
  for index, bankSymbol in ipairs(AnimationSources.EFFECT_SOUND_BANKS) do
    bankBySymbol[bankSymbol] = 750 + index
  end
  -- Every battle music reference resolves onto one music bank.
  local sequenceBySymbol = setmetatable({}, {
    __index = function()
      return 1
    end,
  })
  local index = {
    version = "heartgold",
    bankBySymbol = bankBySymbol,
    sequenceBySymbol = sequenceBySymbol,
    sequences = { [1] = { bankId = 720 } },
  }
  local dependencies, complete =
    ArtifactJobs.dependencies("battle-presentation", "global", { audioPlan = { index = index, bankPlans = {} } })
  Assert.isTrue(complete, "the shared core settles without waiting on adopted audio")
  for _, dependency in ipairs(dependencies) do
    Assert.isTrue(
      dependency.kind ~= "audio-bank",
      "the core never compiles a music bank: " .. dependency.kind .. ":" .. dependency.key
    )
    Assert.isTrue(
      dependency.kind ~= "audio-catalog",
      "the core never waits on the audio catalog: " .. dependency.kind .. ":" .. dependency.key
    )
  end
  local bareDependencies, bareComplete = ArtifactJobs.dependencies("battle-presentation", "global", {})
  Assert.isTrue(bareComplete, "the shared core needs no adopted audio plan")
  for _, dependency in ipairs(bareDependencies) do
    Assert.isTrue(
      dependency.kind ~= "audio-bank" and dependency.kind ~= "audio-catalog",
      "a bare core request carries no audio edges: " .. dependency.kind .. ":" .. dependency.key
    )
  end
end

-- One trainer picture, one ball, and the evolution bundle are independent
-- generated families beside the shared core: each registers its normal
-- worker lane, resolves its safe keyed receipt, and rejects unsafe
-- selectors before any receipt path exists. Leaf demands never fan out
-- to sibling leaves, scenes, effects, or audio banks.
function T.selective_battle_leaves_register_safe_keyed_jobs()
  for _, kind in ipairs({ "battle-trainer-picture", "battle-ball", "battle-evolution" }) do
    Assert.isTrue(ArtifactState.KINDS[kind] == true, kind .. " is a registered generated family")
    Assert.equal(ArtifactJobs.sizeClass(kind), "normal", kind .. " jobs share the normal worker lane")
  end
  Assert.equal(
    ArtifactJobs.jobKey("battle-trainer-picture", "front-YOUNGSTER"),
    "battle-trainer-picture:front-YOUNGSTER",
    "a trainer job key carries its safe class key"
  )
  Assert.equal(
    ArtifactState.key("battle-trainer-picture", "back-PKMN_TRAINER_ETHAN"),
    "battle-trainer-picture:back-PKMN_TRAINER_ETHAN",
    "a back-picture fact keeps its safe class key"
  )
  Assert.equal(
    ArtifactJobs.jobKey("battle-ball", "POKE_BALL"),
    "battle-ball:POKE_BALL",
    "a ball job key carries its safe item key"
  )
  Assert.equal(
    ArtifactState.key("battle-ball", "POKE_BALL"),
    "battle-ball:POKE_BALL",
    "a ball fact carries its safe item key"
  )
  Assert.equal(
    ArtifactJobs.jobKey("battle-evolution", "global"),
    "battle-evolution:global",
    "evolution stays one global-keyed job"
  )
  Assert.equal(
    ArtifactState.key("battle-evolution", "global"),
    "battle-evolution:global",
    "the evolution fact carries its global key"
  )
  for _, badKey in ipairs({ "front:YOUNGSTER", "front-YOUNGSTER/extra", "../evil", "", "global" }) do
    Assert.isFalse(
      pcall(ArtifactState.key, "battle-trainer-picture", badKey),
      "a trainer key with separators or the global key never resolves: " .. tostring(badKey)
    )
  end
  for _, badKey in ipairs({ "ball:POKE_BALL", "POKE_BALL/extra", "../evil", "" }) do
    Assert.isFalse(
      pcall(ArtifactState.key, "battle-ball", badKey),
      "a ball key with separators never resolves: " .. tostring(badKey)
    )
  end
  Assert.isFalse(
    pcall(ArtifactState.key, "battle-evolution", "front-YOUNGSTER"),
    "evolution never resolves a per-selector key"
  )
  for _, leaf in ipairs({
    { kind = "battle-trainer-picture", key = "front-YOUNGSTER" },
    { kind = "battle-ball", key = "POKE_BALL" },
    { kind = "battle-evolution", key = "global" },
  }) do
    local dependencies = assert(ArtifactJobs.dependencies(leaf.kind, leaf.key, {}))
    for _, dependency in ipairs(dependencies) do
      local siblingLeaf = dependency.kind == "battle-trainer-picture"
        or dependency.kind == "battle-ball"
        or dependency.kind == "battle-evolution"
      Assert.isFalse(
        siblingLeaf and dependency.key ~= leaf.key,
        leaf.kind .. " never enumerates a sibling leaf: " .. dependency.kind .. ":" .. dependency.key
      )
      Assert.isFalse(
        dependency.kind == "audio-bank" or dependency.kind == "audio-catalog",
        leaf.kind .. " carries no audio edges: " .. dependency.kind .. ":" .. dependency.key
      )
    end
  end
end

-- Selected battle music stays independently sourced: the shared core
-- settles while unused battle banks stay unadopted, and a selected bank
-- keeps its own canonical job outside the core.
function T.battle_core_settles_without_unused_audio_banks()
  local AnimationSources = require("romdump.src.config.BattleAnimationSources")
  local bankBySymbol = {}
  for index, bankSymbol in ipairs(AnimationSources.EFFECT_SOUND_BANKS) do
    if index > 1 then
      bankBySymbol[bankSymbol] = 750 + index
    end
  end
  local sequenceBySymbol = setmetatable({}, {
    __index = function(symbol)
      if symbol == "SEQ_GS_VS_RIVAL" then
        return nil
      end
      return 1
    end,
  })
  local index = {
    version = "heartgold",
    bankBySymbol = bankBySymbol,
    sequenceBySymbol = sequenceBySymbol,
    sequences = { [1] = { bankId = 720 } },
  }
  local dependencies, complete =
    ArtifactJobs.dependencies("battle-presentation", "global", { audioPlan = { index = index, bankPlans = {} } })
  Assert.isTrue(complete, "the core settles while unused battle banks stay unadopted")
  for _, dependency in ipairs(dependencies) do
    Assert.isTrue(
      dependency.kind ~= "audio-bank" and dependency.kind ~= "audio-catalog",
      "an unadopted bank never reappears as a core edge: " .. dependency.kind .. ":" .. dependency.key
    )
  end
  Assert.isTrue(ArtifactState.KINDS["audio-bank"] == true, "selected banks stay independently addressable")
  Assert.equal(
    ArtifactJobs.jobKey("audio-bank", "720"),
    "audio-bank:720",
    "a selected bank keeps its canonical job key outside the core"
  )
end

function T.field_move_cut_in_banner_runs_as_a_standalone_global_route()
  local deps, complete = ArtifactJobs.dependencies("field-move-cut-in-banner", "global", {})
  Assert.isTrue(complete, "the standalone banner route plans without prerequisites")
  Assert.deepEqual(deps, {}, "the standalone banner route carries no child edges")
  local cache = CacheFs.forVersion("heartgold", FakeCache.new())
  local ready =
    ArtifactJobs.validate(cache, ArtifactState.new("route-generation"), "field-move-cut-in-banner", "global", {})
  Assert.isFalse(ready, "an absent banner receipt is a normal cache miss")
end

function T.unknown_kinds_are_rejected_before_planning()
  for _, kind in ipairs({ "world", "field-map-data", "portrait", "maps", "", "MAP" }) do
    local ok = pcall(ArtifactState.key, kind, "global")
    Assert.isFalse(ok, "kind must be rejected: " .. tostring(kind))
  end
end

function T.malformed_keys_are_rejected_for_their_kind()
  local cases = {
    { kind = "map", key = "" },
    { kind = "map", key = "1-2" },
    { kind = "map", key = "seven" },
    { kind = "field-cell", key = "12" },
    { kind = "field-cell", key = "abc" },
    { kind = "field-cell", key = "1-2-3" },
    { kind = "mon-icon-page", key = "3-4" },
    { kind = "message-bank", key = "bank" },
    { kind = "script-member", key = "-1" },
    { kind = "audio-bank", key = "01" },
  }
  for _, case in ipairs(cases) do
    local ok = pcall(ArtifactState.key, case.kind, case.key)
    Assert.isFalse(ok, "key must be rejected: " .. case.kind .. "/" .. tostring(case.key))
  end
end

function T.vocabulary_has_no_runtime_registration_surface()
  -- Both the accepted vocabulary and the job dispatcher are closed by
  -- construction; read them as open maps to prove no registration
  -- surface exists.
  ---@type table<string, unknown>
  local vocabulary = ArtifactState
  Assert.isNil(vocabulary.register)
  Assert.isNil(vocabulary.extend)
  Assert.isNil(vocabulary.addKind)
  ---@type table<string, unknown>
  local dispatcher = ArtifactJobs
  Assert.isNil(dispatcher.register)
  Assert.isNil(dispatcher.extend)
  Assert.isNil(dispatcher.addKind)
end

-- Unknown dynamic membership is incomplete, never an empty final list;
-- known-empty lists are complete. Callers may record and wake from
-- incomplete edges but never dispatch a parent from them.
function T.dependencies_report_completeness_for_unknown_and_known_empty_membership()
  local mapOk, mapDeps, mapComplete = pcall(ArtifactJobs.dependencies, "map", "7", {})
  Assert.isTrue(mapOk, "unknown map membership reports instead of raising")
  Assert.isFalse(mapComplete, "unknown map membership is incomplete")
  Assert.isTrue(type(mapDeps) == "table", "incomplete planning still reports its known edges")
  local mapSet = {}
  for _, dep in ipairs(assert(mapDeps, "incomplete planning reports known edges")) do
    mapSet[dep.kind .. ":" .. dep.key] = true
  end
  Assert.isTrue(mapSet["world-catalog:global"] == true, "incomplete map planning keeps its catalog edge")
  Assert.isTrue(mapSet["field-cell-index:global"] == true, "incomplete map planning keeps its index edge")

  local summaryDeps, summaryComplete =
    ArtifactJobs.dependencies("mon-summary", "global", { iconPageIds = {}, portraitPageIds = {} })
  Assert.isTrue(summaryComplete, "known-empty page membership is complete")
  local summarySet = {}
  for _, dep in ipairs(assert(summaryDeps, "complete planning reports its edges")) do
    summarySet[dep.kind .. ":" .. dep.key] = true
  end
  Assert.isTrue(summarySet["mon-catalog:global"] == true, "the complete summary keeps its catalog edge")
  Assert.isTrue(summarySet["mon-layout:global"] == true, "the complete summary keeps its layout edge")

  local messageDeps, messageComplete = ArtifactJobs.dependencies("message-summary", "global", { messageBankIds = {} })
  Assert.isTrue(messageComplete, "a known-empty bank closure is complete")
  Assert.deepEqual(messageDeps, {}, "a known-empty closure carries no child edges")

  local scriptOk, _, scriptComplete = pcall(ArtifactJobs.dependencies, "script-summary", "global", {})
  Assert.isTrue(scriptOk, "unknown script membership reports instead of raising")
  Assert.isFalse(scriptComplete, "unknown script membership is incomplete")

  local audioOk, _, audioComplete = pcall(ArtifactJobs.dependencies, "audio-summary", "global", {})
  Assert.isTrue(audioOk, "unknown audio membership reports instead of raising")
  Assert.isFalse(audioComplete, "unknown audio membership is incomplete")
end

-- The audio catalog is a heavy closed job: it plans the normalized index
-- without compiling banks and stages only the runtime index plus its
-- catalog completion.
function T.audio_catalog_maps_to_the_heavy_lane()
  Assert.equal(ArtifactJobs.sizeClass("audio-catalog"), "heavy")
  Assert.equal(ArtifactState.key("audio-catalog", "global"), "audio-catalog:global")
end

local function oakAudioPlan()
  return {
    index = {
      sequences = {
        [2] = { id = 2, bankId = 10 },
        [100] = { id = 100, symbol = "SEQ_GS_STARTING", bankId = 20 },
        [101] = { id = 101, symbol = "SEQ_GS_STARTING2", bankId = 20 },
        [102] = { id = 102, symbol = "SEQ_SE_DP_BOWA2", bankId = 30 },
        [103] = { id = 103, symbol = "SEQ_SE_DP_SELECT", bankId = 30 },
        [104] = { id = 104, symbol = "SEQ_SE_GS_HERO_SHUKUSHOU", bankId = 40 },
      },
      sequenceBySymbol = {
        SEQ_GS_STARTING = 100,
        SEQ_GS_STARTING2 = 101,
        SEQ_SE_DP_BOWA2 = 102,
        SEQ_SE_DP_SELECT = 103,
        SEQ_SE_GS_HERO_SHUKUSHOU = 104,
      },
    },
  }
end

-- Final New Game intro membership is exactly the static Oak closure plus
-- the deduplicated audio-bank closures behind the six semantic sequence
-- references and the direct Marill cry bank: unrelated banks, the full
-- audio summary, and field geometry never join.
function T.new_game_intro_membership_resolves_only_exact_oak_audio_closures()
  local jobs, complete = ArtifactJobs.newGameIntroJobs(oakAudioPlan())
  Assert.isTrue(complete, "resolved audio membership is final")
  local set = {}
  for _, job in ipairs(jobs) do
    local key = job.kind .. ":" .. job.key
    Assert.isNil(set[key], "intro membership carries no duplicate: " .. key)
    set[key] = true
  end
  for _, expected in ipairs({
    "source-plan:global",
    "field-ui:global",
    "field-font:global",
    "intro:global",
    "new-game-init:global",
    "mon-catalog:global",
    "items:global",
    "message-bank:219",
    "audio-catalog:global",
    "audio-bank:10",
    "audio-bank:20",
    "audio-bank:30",
    "audio-bank:40",
    "audio-bank:184",
  }) do
    Assert.isTrue(set[expected] == true, "intro membership carries " .. expected)
  end
  Assert.isNil(set["audio-bank:999"], "unrelated banks stay out of the intro closure")
  Assert.isNil(set["audio-summary:global"], "the full audio summary stays out of the intro closure")
  Assert.isNil(set["actors:global"], "field actors stay out of the intro closure")
end

-- Without source audio membership the roster stays unresolved: static
-- members plus the source-plan owner, never final.
function T.new_game_intro_without_source_audio_is_unresolved()
  local jobs, complete = ArtifactJobs.newGameIntroJobs(nil)
  Assert.isFalse(complete, "unresolved audio membership is unresolved")
  local set = {}
  for _, job in ipairs(jobs) do
    set[job.kind .. ":" .. job.key] = true
  end
  Assert.isTrue(set["source-plan:global"] == true, "the unresolved roster keeps its source owner")
  Assert.isTrue(set["audio-catalog:global"] == true, "the unresolved roster keeps the catalog")
  Assert.isNil(set["audio-bank:184"], "no bank closure is final before source adoption")
end

-- The complete inventory enumerates incrementally through one canonical
-- iterator: draining it covers exactly the materialized list, each job
-- exactly once, under canonical identity. The interactive session consumes
-- the same iterator a bounded chunk at a time instead of materializing
-- the whole corpus in one update.
local function sweepPlans()
  local matrices = {}
  for matrixMemberId = 1, 3 do
    local cells = {}
    for index = 0, 9 do
      cells[#cells + 1] = { matrixMemberId = matrixMemberId, index = index }
    end
    matrices[#matrices + 1] = { matrixMemberId = matrixMemberId, cells = cells }
  end
  return {
    messageBankIds = { 1, 219 },
    audioBankIds = { 3, 7 },
    scriptMemberIds = { 5, 149 },
    iconPageIds = { 0, 1 },
    portraitPageIds = { 0 },
    mapDataIds = { 2, 4 },
    indexBundle = { index = { matrices = matrices }, indexMarker = "sweep-index-marker" },
    mapIds = { 7, 9 },
  }
end

function T.complete_inventory_drains_the_incremental_enumerator()
  local plans = sweepPlans()
  local expected = ArtifactJobs.completeJobs(plans)
  Assert.isTrue(#expected > 40, "the sweep fixture spans dozens of jobs")
  local iterate = ArtifactJobs.completeIterator(plans)
  Assert.isTrue(type(iterate) == "function", "the producer inventory enumerates incrementally")
  local seen = {}
  local count = 0
  while true do
    local job = iterate()
    if job == nil then
      break
    end
    count = count + 1
    Assert.isNil(seen[job.jobKey], "the enumerator visits each job once: " .. tostring(job.jobKey))
    seen[job.jobKey] = true
    Assert.equal(job.jobKey, job.kind .. ":" .. job.key, "enumerated identities stay canonical")
  end
  Assert.equal(count, #expected, "the enumerator covers the complete inventory")
  for _, job in ipairs(expected) do
    Assert.isTrue(seen[job.jobKey] == true, "the enumerator visits " .. job.jobKey)
  end
end

-- Speculative admission is size-aware without inventing membership: the
-- canonical enumerator still decides what exists and in what family order, a
-- bounded lookahead window only lets a later small job go before an earlier
-- heavy one, and same-class candidates keep their canonical order. Aggregate
-- summaries stay last.
function T.speculative_priority_prefers_cheaper_candidates_within_a_bounded_window()
  local plans = sweepPlans()
  local canonical = {}
  do
    local iterate = ArtifactJobs.completeIterator(plans)
    while true do
      local job = iterate()
      if job == nil then
        break
      end
      canonical[#canonical + 1] = job
    end
  end
  local prioritised = {}
  do
    local iterate = ArtifactJobs.priorityIterator(plans, 8)
    while true do
      local job = iterate()
      if job == nil then
        break
      end
      prioritised[#prioritised + 1] = job
    end
  end
  Assert.equal(#prioritised, #canonical, "speculative admission keeps the exact canonical membership")
  local positionOf = {}
  for index, job in ipairs(prioritised) do
    Assert.isNil(positionOf[job.jobKey], "each canonical job is admitted once: " .. tostring(job.jobKey))
    positionOf[job.jobKey] = index
  end

  local firstHeavyIndex, firstHeavy
  for index, job in ipairs(canonical) do
    if ArtifactJobs.sizeClass(job.kind) ~= "normal" then
      firstHeavyIndex, firstHeavy = index, job
      break
    end
  end
  Assert.notNil(firstHeavy, "the fixture has an earlier heavy candidate")
  local cheaperLater
  for index = firstHeavyIndex + 1, math.min(#canonical, firstHeavyIndex + 8) do
    if ArtifactJobs.sizeClass(canonical[index].kind) == "normal" then
      cheaperLater = canonical[index]
      break
    end
  end
  Assert.notNil(cheaperLater, "a cheaper candidate follows the heavy one inside the window")
  Assert.isTrue(
    positionOf[cheaperLater.jobKey] < positionOf[firstHeavy.jobKey],
    "the later small job is admitted before the earlier heavy one"
  )
  Assert.isTrue(
    positionOf["field-camera:global"] < positionOf["field-weather:global"],
    "same-class candidates keep their canonical order"
  )
  local trailer = {}
  for index = #prioritised - 3, #prioritised do
    trailer[#trailer + 1] = prioritised[index].kind
  end
  Assert.deepEqual(
    trailer,
    { "mon-summary", "message-summary", "audio-summary", "script-summary" },
    "aggregate summaries still close the speculative enumeration"
  )
end

-- The background sweep enrolls the finite battle leaf inventory exactly
-- once behind the shared core: the core and the single evolution job open
-- the run, every source-declared trainer front/back class and ball item
-- follows in sorted order, and no selector repeats. Cardinalities stay
-- unsnapshotted; only presence, contiguity, order, and uniqueness are
-- pinned, so an ordinary global request still enrolls no leaf.
function T.complete_inventory_enumerates_battle_leaves_once_in_order()
  local plans = sweepPlans()
  local function drain()
    local iterate = ArtifactJobs.completeIterator(plans)
    local jobs = {}
    while true do
      local job = iterate()
      if job == nil then
        break
      end
      jobs[#jobs + 1] = job
    end
    return jobs
  end
  local first = drain()
  local second = drain()
  Assert.equal(#first, #second, "the leaf inventory drains deterministically")
  for index, job in ipairs(first) do
    Assert.equal(job.jobKey, second[index].jobKey, "the leaf inventory keeps its order: " .. tostring(job.jobKey))
  end
  local seen = {}
  local positionOf = {}
  for index, job in ipairs(first) do
    Assert.isNil(seen[job.jobKey], "the enumerator visits each job once: " .. tostring(job.jobKey))
    seen[job.jobKey] = true
    positionOf[job.jobKey] = index
  end
  local globalAt = positionOf["battle-presentation:global"]
  local evolutionAt = positionOf["battle-evolution:global"]
  Assert.notNil(globalAt, "the sweep enrolls the shared battle core")
  Assert.notNil(evolutionAt, "the sweep enrolls the single evolution bundle")
  Assert.isTrue(globalAt < evolutionAt, "the shared core precedes its leaves")
  Assert.notNil(
    positionOf["battle-trainer-picture:front-YOUNGSTER"],
    "the sweep enrolls one front picture per source class"
  )
  Assert.notNil(
    positionOf["battle-trainer-picture:back-PKMN_TRAINER_ETHAN"],
    "the sweep enrolls the sourced back pictures"
  )
  Assert.notNil(positionOf["battle-ball:POKE_BALL"], "the sweep enrolls one job per source ball")
  local trainers, balls = {}, {}
  local trainerFirst, trainerLast, ballFirst, ballLast = nil, nil, nil, nil
  for index, job in ipairs(first) do
    if job.kind == "battle-trainer-picture" then
      Assert.isTrue(
        job.key:find(":", 1, true) == nil and job.key:find("/", 1, true) == nil,
        "trainer receipt keys stay colon-free and path-free: " .. tostring(job.key)
      )
      trainers[#trainers + 1] = job.key
      trainerFirst = trainerFirst or index
      trainerLast = index
    elseif job.kind == "battle-ball" then
      balls[#balls + 1] = job.key
      ballFirst = ballFirst or index
      ballLast = index
    end
  end
  Assert.isTrue(#trainers > 0, "the sweep enrolls trainer pictures")
  Assert.isTrue(#balls > 0, "the sweep enrolls ball presentations")
  for index = 2, #trainers do
    Assert.isTrue(trainers[index - 1] < trainers[index], "trainer leaves enumerate in sorted order")
  end
  for index = 2, #balls do
    Assert.isTrue(balls[index - 1] < balls[index], "ball leaves enumerate in sorted order")
  end
  Assert.equal(trainerLast - trainerFirst + 1, #trainers, "trainer leaves enumerate in one contiguous run")
  Assert.equal(ballLast - ballFirst + 1, #balls, "ball leaves enumerate in one contiguous run")
  Assert.isTrue(evolutionAt < trainerFirst, "evolution precedes the trainer run")
  Assert.isTrue(trainerLast < ballFirst, "the trainer run precedes the ball run")
  local dependencies = assert(ArtifactJobs.dependencies("battle-presentation", "global", {}))
  Assert.deepEqual(dependencies, {}, "an ordinary global request enrolls no leaf inventory")
end

-- Mon and battle execution share the dispatcher-owned failure path even when
-- their compilers fail: the failure escapes with its cause and publishes no
-- payload and no completion fact.
function T.mon_and_battle_compile_failures_use_the_central_artifact_wrapper()
  local MonCatalogCompiler = require("romdump.src.digest.mons.MonCatalogCompiler")
  local BattleDataCompiler = require("romdump.src.digest.battle.BattleDataCompiler")
  local originalMonCompile = MonCatalogCompiler.compileCatalog
  local originalBattleCompile = BattleDataCompiler.compileFromDump
  local ok, failure = pcall(function()
    local cases = {
      {
        kind = "mon-catalog",
        key = "global",
        message = "injected mon compilation failure",
        context = { romFs = {} },
        inject = function()
          MonCatalogCompiler.compileCatalog = function()
            return nil, "injected mon compilation failure"
          end
        end,
      },
      {
        kind = "battle-data",
        key = "global",
        message = "injected battle compilation failure",
        context = { romFs = {}, versionId = "heartgold" },
        inject = function()
          BattleDataCompiler.compileFromDump = function()
            return nil, "injected battle compilation failure"
          end
        end,
      },
    }
    for _, case in ipairs(cases) do
      local backend = FakeCache.new()
      local cacheFs = CacheFs.forVersion("heartgold", backend)
      case.context.cacheFs = cacheFs
      case.inject()
      local publishedBefore = {}
      for payloadPath in pairs(backend.files) do
        publishedBefore[#publishedBefore + 1] = payloadPath
      end
      table.sort(publishedBefore)
      local executeOk, executeFailure = pcall(ArtifactJobs.execute, {
        kind = case.kind,
        key = case.key,
        generationId = "d10-generation",
        producerFingerprint = "d10-producer",
        epoch = 1,
        artifactFacts = ArtifactState.new("d10-generation"),
      }, case.context)
      Assert.isFalse(executeOk, "the injected family compiler failure escapes")
      Assert.isTrue(
        tostring(executeFailure):find(case.message, 1, true) ~= nil,
        "the family failure keeps its cause: " .. tostring(executeFailure)
      )
      local publishedAfter = {}
      for payloadPath in pairs(backend.files) do
        publishedAfter[#publishedAfter + 1] = payloadPath
      end
      table.sort(publishedAfter)
      Assert.deepEqual(publishedAfter, publishedBefore, "a compiler failure publishes no payload")
    end
  end)
  MonCatalogCompiler.compileCatalog = originalMonCompile
  BattleDataCompiler.compileFromDump = originalBattleCompile
  if not ok then
    error(failure, 0)
  end
end

-- A committed message-bank fact answers the worker's reuse decision without a
-- source reader: the fact map is generation-scoped, and a key it does not
-- carry is a plain miss.
function T.worker_fact_identity_decides_reuse_without_source()
  local generation = "worker-validation-generation"
  local facts = ArtifactState.new(generation)
  facts.records["message-bank:219"] = {
    kind = "message-bank",
    key = "219",
    marker = "worker-warm-marker-219",
    dependencies = {},
    ownedRoots = {},
    sharedPaths = {},
    files = {},
  }
  local fact = ArtifactState.read(facts, "message-bank", "219")
  Assert.notNil(fact, "a published bank carries a current fact")
  Assert.equal(fact.marker, "worker-warm-marker-219", "the fact carries the published marker")
  Assert.isNil(ArtifactState.read(facts, "message-bank", "220"), "a missing bank carries no current fact")
end

-- The worker-local source-plan memo reads the published inventory once
-- per worker generation: two lookups share one read, an identity change
-- re-reads, and a mismatched identity is rejected without poisoning
-- the memo.
local function warmSourceCache(generation, producerId)
  local SourcePlan = require("romdump.src.build.SourcePlan")
  local cacheFs = CacheFs.forVersion("heartgold", FakeCache.new())
  cacheFs:writeLua(SourcePlan.PATH, {
    schema = SourcePlan.SCHEMA,
    versionId = "heartgold",
    romSha1 = string.rep("b", 40),
    generationId = generation,
    producerId = producerId,
    world = { maps = { { id = 7 } }, analysis = { excluded = {} } },
    fieldCellIndexBundle = { index = { matrices = {} }, indexMarker = "memo-index-marker" },
    scriptPlan = { members = { { memberId = 1 } }, generationKey = "memo-script-generation" },
    audioPlan = { index = { version = "heartgold" }, bankPlans = {} },
    audioIdentity = { romSha1 = string.rep("b", 40), sdatSha1 = string.rep("e", 40), sdatFileId = 11 },
    mapCellKeys = { [7] = {} },
  })
  return cacheFs
end

function T.worker_source_plan_memo_reads_once_per_generation()
  local SourcePlan = require("romdump.src.build.SourcePlan")
  local producerId = "d" .. string.rep("3", 64)
  local generation = "memo-generation"
  local cacheFs = warmSourceCache(generation, producerId)
  local reads = 0
  local realRead = SourcePlan.read
  SourcePlan.read = function(cache, identity)
    reads = reads + 1
    return realRead(cache, identity)
  end
  local ok, failure = pcall(function()
    local context = { cacheFs = cacheFs, versionId = "heartgold" }
    local identity = { versionId = "heartgold", generationId = generation, producerId = producerId }
    local first = assert(ArtifactJobs.sourcePlanForContext(context, identity))
    local second = assert(ArtifactJobs.sourcePlanForContext(context, identity))
    Assert.isTrue(first == second, "the same generation memoizes its record")
    Assert.equal(reads, 1, "two source-plan-dependent lookups read once")
    local stale = { versionId = "heartgold", generationId = generation, producerId = "d" .. string.rep("9", 64) }
    local rejected, reason = ArtifactJobs.sourcePlanForContext(context, stale)
    Assert.isNil(rejected, "a mismatched producer identity is rejected")
    Assert.notNil(reason, "the rejection names its cause")
    local rotatedGeneration = "memo-generation-next"
    local rotatedCache = warmSourceCache(rotatedGeneration, producerId)
    context.cacheFs = rotatedCache
    local rotated = { versionId = "heartgold", generationId = rotatedGeneration, producerId = producerId }
    Assert.notNil(ArtifactJobs.sourcePlanForContext(context, rotated), "a replaced generation reads its own record")
    Assert.equal(reads, 3, "identity changes re-read through the validating reader")
  end)
  SourcePlan.read = realRead
  if not ok then
    error(failure, 0)
  end
end

-- The worker memo shares one base projection per generation: repeated
-- lookups return the same projected view, a failed read carries no
-- projection but repairs under the same identity, and an identity
-- change reads and projects its own record.
function T.worker_source_plan_context_shares_one_base_projection()
  local SourcePlan = require("romdump.src.build.SourcePlan")
  local producerId = "d" .. string.rep("3", 64)
  local generation = "projection-memo-generation"
  local cacheFs = warmSourceCache(generation, producerId)
  local context = { cacheFs = cacheFs, versionId = "heartgold" }
  local identifier = { versionId = "heartgold", generationId = generation, producerId = producerId }
  local first, firstReason, firstBase = ArtifactJobs.sourcePlanForContext(context, identifier)
  Assert.notNil(first, "the warmed inventory resolves")
  Assert.isNil(firstReason, "the warmed resolution names no rejection")
  Assert.notNil(firstBase, "the warmed resolution carries its base projection")
  Assert.deepEqual(firstBase.audioBankIds, {}, "the projection carries the warmed audio membership")
  Assert.deepEqual(firstBase.scriptMemberIds, { 1 }, "the projection carries the warmed script membership")
  Assert.deepEqual(firstBase.mapIds, { 7 }, "the projection carries the warmed visual maps")
  Assert.isNil(firstBase.iconPageIds, "page membership stays unknown until adoption")
  Assert.isNil(firstBase.portraitPageIds, "page membership stays unknown until adoption")
  Assert.isNil(firstBase.presentation, "page membership stays unknown until adoption")
  local second, _, secondBase = ArtifactJobs.sourcePlanForContext(context, identifier)
  Assert.isTrue(second == first, "the memo shares its record")
  Assert.isTrue(secondBase == firstBase, "the memo shares its projection without rereading")
  local fresh = { cacheFs = CacheFs.forVersion("heartgold", FakeCache.new()), versionId = "heartgold" }
  fresh.cacheFs:writeLua(SourcePlan.PATH, { bogus = true })
  local broken, brokenReason, brokenBase = ArtifactJobs.sourcePlanForContext(fresh, identifier)
  Assert.isNil(broken, "a corrupted inventory stays cold")
  Assert.notNil(brokenReason, "the corrupted read names its cause")
  Assert.isNil(brokenBase, "a failed read carries no projection")
  fresh.cacheFs = cacheFs
  local repaired, _, repairedBase = ArtifactJobs.sourcePlanForContext(fresh, identifier)
  Assert.notNil(repaired, "the repaired inventory resolves under the same identity")
  Assert.notNil(repairedBase, "the repaired read carries its base projection")
  Assert.deepEqual(repairedBase.mapIds, { 7 }, "the repair projects the current record")
  local rotatedCache = warmSourceCache("projection-memo-next", producerId)
  fresh.cacheFs = rotatedCache
  local rotatedIdentifier = { versionId = "heartgold", generationId = "projection-memo-next", producerId = producerId }
  local rotated, _, rotatedBase = ArtifactJobs.sourcePlanForContext(fresh, rotatedIdentifier)
  Assert.notNil(rotated, "a replaced generation reads its own record")
  Assert.isTrue(rotated ~= repaired, "an identity change never borrows the previous record")
  Assert.notNil(rotatedBase, "an identity change projects its own view")
  Assert.isTrue(rotatedBase ~= repairedBase, "an identity change never borrows the previous projection")
end

-- A missing Oak audio reference fails loudly naming the semantic
-- reference instead of silently omitting its bank.
function T.new_game_intro_names_its_missing_audio_reference()
  local plan = oakAudioPlan()
  plan.index.sequenceBySymbol.SEQ_SE_DP_SELECT = nil
  local ok, err = pcall(ArtifactJobs.newGameIntroJobs, plan)
  Assert.isFalse(ok, "a missing Oak sequence reference fails membership")
  Assert.isTrue(
    tostring(err):find("SEQ_SE_DP_SELECT", 1, true) ~= nil,
    "the failure names the missing semantic reference: " .. tostring(err)
  )
end

-- The flip presentation waits for the shared field families and
-- the audio catalog plus exactly the deduplicated banks behind its
-- real cue catalog: every catalog entry is a named sequence (never
-- a scene or bank identity), no unrelated bank joins, an absent
-- audio plan is incomplete, and a missing real cue fails by name.
function T.voltorb_flip_dependencies_resolve_exact_deduplicated_real_cue_banks()
  local VoltorbFlipSources = require("romdump.src.config.VoltorbFlipSources")
  local sequences, sequenceBySymbol = {}, {}
  for position, symbol in ipairs(VoltorbFlipSources.audio.sequences) do
    Assert.isTrue(
      symbol:sub(1, 4) == "SEQ_",
      "every flip cue catalog entry is a real sequence symbol: " .. tostring(symbol)
    )
    local sequenceId = 1000 + position
    sequences[sequenceId] = { id = sequenceId, symbol = symbol, bankId = 10 + (position % 3) }
    sequenceBySymbol[symbol] = sequenceId
  end
  local plan = { index = { sequences = sequences, sequenceBySymbol = sequenceBySymbol } }
  local dependencies, complete = ArtifactJobs.dependencies("voltorb-flip", "global", { audioPlan = plan })
  Assert.isTrue(complete, "the flip audio closure is final once every real cue resolves")
  local seen, bankEdges = {}, 0
  for _, job in ipairs(assert(dependencies, "flip dependencies asserted above")) do
    local jobKey = job.kind .. ":" .. job.key
    Assert.isNil(seen[jobKey], "flip dependencies carry no duplicate: " .. jobKey)
    seen[jobKey] = true
    if job.kind == "audio-bank" then
      bankEdges = bankEdges + 1
    end
  end
  for _, expected in ipairs({
    "field-ui:global",
    "field-font:global",
    "audio-catalog:global",
    "audio-bank:10",
    "audio-bank:11",
    "audio-bank:12",
  }) do
    Assert.isTrue(seen[expected] == true, "flip dependencies carry exactly " .. expected)
  end
  Assert.equal(bankEdges, 3, "flip cues deduplicate onto their three distinct banks with no unrelated bank")
  Assert.isNil(seen["audio-summary:global"], "flip dependencies never enroll the full audio summary")
  for _, bankId in ipairs({ 10, 11, 12 }) do
    local bankDependencies, bankComplete = ArtifactJobs.dependencies("audio-bank", tostring(bankId), {})
    Assert.isTrue(bankComplete, "each required flip bank settles through the source plan")
    Assert.deepEqual(
      bankDependencies,
      { { kind = "source-plan", key = "global" } },
      "each required flip bank carries only its source-plan dependency"
    )
  end

  local absent, absentComplete = ArtifactJobs.dependencies("voltorb-flip", "global", {})
  Assert.isFalse(absentComplete, "without the adopted audio index the flip closure cannot read ready")
  for _, job in ipairs(absent) do
    Assert.isTrue(job.kind ~= "audio-bank", "an unresolved flip closure demands no bank before adoption")
  end

  local missingPlan = { index = { sequences = sequences, sequenceBySymbol = {} } }
  for symbol, sequenceId in pairs(sequenceBySymbol) do
    missingPlan.index.sequenceBySymbol[symbol] = sequenceId
  end
  missingPlan.index.sequenceBySymbol.SEQ_SE_GS_COIN_PAYOUT_LAST = nil
  local ok, err = pcall(ArtifactJobs.dependencies, "voltorb-flip", "global", { audioPlan = missingPlan })
  Assert.isFalse(ok, "a missing real payout cue fails the flip closure instead of reading ready")
  Assert.isTrue(
    tostring(err):find("SEQ_SE_GS_COIN_PAYOUT_LAST", 1, true) ~= nil,
    "the failure names the missing real cue: " .. tostring(err)
  )
end

-- Both Safari applications wait for the shared field families, the
-- audio catalog, and exactly the deduplicated banks behind their real
-- effect catalogs: the decoration app keeps its object-model
-- prerequisite, no unrelated bank joins, an absent audio plan reads
-- incomplete, and a missing real cue fails by name.
function T.safari_dependencies_resolve_exact_deduplicated_real_cue_banks()
  local cases = {
    {
      kind = "safari-area-customizer",
      sources = require("romdump.src.config.SafariAreaCustomizerSources"),
      sequences = {
        "SEQ_SE_DP_SELECT",
        "SEQ_SE_DP_BUTTON3",
        "SEQ_SE_DP_SELECT5",
        "SEQ_SE_DP_SYU02",
        "SEQ_SE_DP_BUTTON9",
      },
      banks = { 20, 21, 20, 22, 20 },
      prerequisites = { "field-ui:global", "field-font:global" },
      missing = "SEQ_SE_DP_SYU02",
    },
    {
      kind = "safari-decoration",
      sources = require("romdump.src.config.SafariDecorationSources"),
      sequences = {
        "SEQ_SE_DP_BUTTON3",
        "SEQ_SE_DP_SELECT",
        "SEQ_SE_DP_BOX03",
        "SEQ_SE_DP_SELECT5",
        "SEQ_SE_DP_BUTTON9",
      },
      banks = { 30, 30, 31, 32, 30 },
      prerequisites = { "field-ui:global", "field-font:global", "safari-object-models:global" },
      missing = "SEQ_SE_DP_BOX03",
    },
  }
  for _, case in ipairs(cases) do
    local sequences, sequenceBySymbol = {}, {}
    for position, symbol in ipairs(case.sequences) do
      local sequenceId = 2000 + position
      sequences[sequenceId] = { id = sequenceId, symbol = symbol, bankId = case.banks[position] }
      sequenceBySymbol[symbol] = sequenceId
    end
    local plan = { index = { sequences = sequences, sequenceBySymbol = sequenceBySymbol } }
    local dependencies, complete = ArtifactJobs.dependencies(case.kind, "global", { audioPlan = plan })
    Assert.isTrue(
      complete,
      case.kind .. " audio closure is final once every real cue resolves against the adopted plan"
    )
    local seen, bankEdges = {}, 0
    for _, job in ipairs(assert(dependencies, case.kind .. " dependencies asserted above")) do
      local jobKey = job.kind .. ":" .. job.key
      Assert.isNil(seen[jobKey], case.kind .. " dependencies carry no duplicate: " .. jobKey)
      seen[jobKey] = true
      if job.kind == "audio-bank" then
        bankEdges = bankEdges + 1
      end
    end
    local expectedBanks = {}
    for _, bankId in ipairs(case.banks) do
      expectedBanks[bankId] = true
    end
    for _, expected in ipairs(case.prerequisites) do
      Assert.isTrue(seen[expected] == true, case.kind .. " dependencies carry exactly " .. expected)
    end
    Assert.isTrue(seen["audio-catalog:global"] == true, case.kind .. " dependencies carry the shared audio catalog")
    local distinctBanks = 0
    for bankId in pairs(expectedBanks) do
      distinctBanks = distinctBanks + 1
      Assert.isTrue(
        seen["audio-bank:" .. tostring(bankId)] == true,
        case.kind .. " dependencies carry the resolved bank " .. tostring(bankId)
      )
    end
    Assert.equal(
      bankEdges,
      distinctBanks,
      case.kind .. " cues deduplicate onto their distinct banks with no unrelated bank"
    )
    local total = 0
    for _ in pairs(seen) do
      total = total + 1
    end
    Assert.equal(
      total,
      #case.prerequisites + 1 + distinctBanks,
      case.kind .. " dependencies carry no job beyond prerequisites, catalog, and resolved cue banks"
    )
    Assert.isNil(seen["audio-summary:global"], case.kind .. " dependencies never enroll the full audio summary")

    local absent, absentComplete = ArtifactJobs.dependencies(case.kind, "global", {})
    Assert.isFalse(absentComplete, "without the adopted audio index the " .. case.kind .. " closure cannot read ready")
    for _, job in ipairs(absent) do
      Assert.isTrue(
        job.kind ~= "audio-bank",
        "an unresolved " .. case.kind .. " closure demands no bank before adoption"
      )
    end

    local missingPlan = {
      index = {
        sequences = sequences,
        sequenceBySymbol = {},
      },
    }
    for symbol, sequenceId in pairs(sequenceBySymbol) do
      missingPlan.index.sequenceBySymbol[symbol] = sequenceId
    end
    missingPlan.index.sequenceBySymbol[case.missing] = nil
    local ok, err = pcall(ArtifactJobs.dependencies, case.kind, "global", { audioPlan = missingPlan })
    Assert.isFalse(ok, "a missing real " .. case.kind .. " cue fails the closure instead of reading ready")
    Assert.isTrue(
      tostring(err):find(case.missing, 1, true) ~= nil,
      "the failure names the missing real cue: " .. tostring(err)
    )

    local audio = case.sources.audio
    Assert.notNil(audio, case.kind .. " source config declares its real effect sequence catalog")
    assert(audio ~= nil, "audio catalog asserted above")
    local declared = {}
    for _, symbol in ipairs(assert(audio.sequences, case.kind .. " catalog carries its sequence list")) do
      Assert.isTrue(
        type(symbol) == "string" and symbol:sub(1, 4) == "SEQ_",
        case.kind .. " catalog entry is a real sequence symbol: " .. tostring(symbol)
      )
      Assert.isNil(declared[symbol], case.kind .. " catalog declares no duplicate: " .. tostring(symbol))
      declared[symbol] = true
    end
    for _, symbol in ipairs(case.sequences) do
      Assert.isTrue(declared[symbol] == true, case.kind .. " catalog declares its real cue " .. symbol)
    end
    local declaredCount = 0
    for _ in pairs(declared) do
      declaredCount = declaredCount + 1
    end
    Assert.equal(declaredCount, #case.sequences, case.kind .. " catalog declares no cue beyond its real effect set")
  end
end

-- The pokedex presentation waits for its presentation prerequisites, the
-- audio catalog, and exactly the deduplicated banks behind every cue the
-- browser can emit: the cover decide tone is the only cue on its bank, so
-- dropping it loses that bank edge outright. Without the adopted audio
-- plan the closure reads incomplete and demands no bank; a missing cue
-- fails the closure by name.
function T.pokedex_dependencies_resolve_exact_deduplicated_real_cue_banks()
  local PokedexAssetCompiler = require("romdump.src.digest.ui.PokedexAssetCompiler")
  local sequences = {
    { symbol = "SEQ_SE_GS_BUTTON01", bankId = 99 },
    { symbol = "SEQ_SE_GS_GEARCANCEL", bankId = 10 },
    { symbol = "SEQ_SE_GS_ZKN03", bankId = 11 },
    { symbol = "SEQ_SE_GS_ZKN04", bankId = 10 },
    { symbol = "SEQ_SE_GS_ZKN_BUTTON8", bankId = 11 },
    { symbol = "SEQ_SE_GS_ZUKAN06", bankId = 10 },
    { symbol = "SEQ_SE_DP_Z_SEARCH", bankId = 11 },
    { symbol = "SEQ_SE_DP_CUSTOM06", bankId = 10 },
    { symbol = "SEQ_SE_GS_ZUKAN01", bankId = 11 },
    { symbol = "SEQ_SE_GS_ZUKAN02", bankId = 10 },
    { symbol = "SEQ_SE_GS_ZUKAN03", bankId = 11 },
    { symbol = "SEQ_SE_GS_ZUKAN04", bankId = 10 },
    { symbol = "SEQ_SE_GS_RAKKA01", bankId = 11 },
  }
  local indexSequences, sequenceBySymbol = {}, {}
  for position, cue in ipairs(sequences) do
    local sequenceId = 3000 + position
    indexSequences[sequenceId] = { id = sequenceId, symbol = cue.symbol, bankId = cue.bankId }
    sequenceBySymbol[cue.symbol] = sequenceId
  end
  local plan = { index = { sequences = indexSequences, sequenceBySymbol = sequenceBySymbol } }
  local dependencies, complete = ArtifactJobs.dependencies("pokedex", "global", { audioPlan = plan })
  Assert.isTrue(complete, "the pokedex audio closure is final once every real cue resolves")
  local seen, bankEdges = {}, 0
  for _, job in ipairs(assert(dependencies, "pokedex dependencies asserted above")) do
    local jobKey = job.kind .. ":" .. job.key
    Assert.isNil(seen[jobKey], "pokedex dependencies carry no duplicate: " .. jobKey)
    seen[jobKey] = true
    if job.kind == "audio-bank" then
      bankEdges = bankEdges + 1
    end
  end
  local presentation = PokedexAssetCompiler.presentationDependencies()
  for _, job in ipairs(presentation) do
    local jobKey = job.kind .. ":" .. job.key
    Assert.isTrue(seen[jobKey] == true, "pokedex dependencies carry the presentation prerequisite " .. jobKey)
  end
  Assert.isTrue(seen["audio-catalog:global"] == true, "pokedex dependencies carry the shared audio catalog")
  for _, bankId in ipairs({ 99, 10, 11 }) do
    Assert.isTrue(
      seen["audio-bank:" .. tostring(bankId)] == true,
      "pokedex dependencies carry the resolved bank " .. tostring(bankId)
    )
  end
  Assert.equal(bankEdges, 3, "pokedex cues deduplicate onto their three distinct banks with no unrelated bank")
  local total = 0
  for _ in pairs(seen) do
    total = total + 1
  end
  Assert.equal(
    total,
    #presentation + 1 + 3,
    "pokedex dependencies carry no job beyond presentation prerequisites, catalog, and resolved cue banks"
  )

  local absent, absentComplete = ArtifactJobs.dependencies("pokedex", "global", {})
  Assert.isFalse(absentComplete, "without the adopted audio index the pokedex closure cannot read ready")
  local absentSeen = {}
  for _, job in ipairs(absent) do
    Assert.isTrue(job.kind ~= "audio-bank", "an unresolved pokedex closure demands no bank before adoption")
    absentSeen[job.kind .. ":" .. job.key] = true
  end
  Assert.isTrue(
    absentSeen["pokedex-data:global"] == true,
    "an unresolved pokedex closure still carries its presentation prerequisites"
  )

  local missingPlan = { index = { sequences = indexSequences, sequenceBySymbol = {} } }
  for symbol, sequenceId in pairs(sequenceBySymbol) do
    missingPlan.index.sequenceBySymbol[symbol] = sequenceId
  end
  missingPlan.index.sequenceBySymbol.SEQ_SE_GS_BUTTON01 = nil
  local ok, err = pcall(ArtifactJobs.dependencies, "pokedex", "global", { audioPlan = missingPlan })
  Assert.isFalse(ok, "a missing real decide cue fails the pokedex closure instead of reading ready")
  Assert.isTrue(
    tostring(err):find("SEQ_SE_GS_BUTTON01", 1, true) ~= nil,
    "the failure names the missing real cue: " .. tostring(err)
  )
end

-- A one-bank synthetic archive with real decodable payloads: one used
-- sequence on bank zero backed by one wave archive member.
local function leafSourceBytes()
  local spec = {
    sequences = { [0] = { bankId = 0, volume = 120, channelPriority = 127, playerPriority = 64, playerId = 0 } },
    banks = { [0] = { waveArchives = { 0, 0xFFFF, 0xFFFF, 0xFFFF } } },
    waveArchives = { [0] = {} },
    players = { [0] = { maxSequences = 2, channelMask = 0xC000, heapSize = 0x5E88 } },
    extraFiles = 0,
  }
  local _, layout = SdatFixture.build(spec)
  spec.payloads = {
    [layout.fileIds.sequences[0]] = SseqFixture.build({ { op = "fin" } }),
    [layout.fileIds.banks[0]] = SbnkFixture.build({
      {
        type = 1,
        param = {
          swav = 0,
          swarSlot = 0,
          rootKey = 60,
          attack = 120,
          decay = 60,
          sustain = 80,
          release = 100,
          pan = 64,
        },
      },
    }),
    [layout.fileIds.waveArchives[0]] = SwarFixture.build({
      SwarFixture.pcm8({ -128, -64, 0, 64, 127, -1, 1, 2 }, { sampleRate = 16000 }),
    }),
  }
  return SdatFixture.build(spec)
end

local function leafRomFs(bytes)
  return {
    readSourcePath = function(_, path)
      Assert.equal(path, "data/sound/gs_sound_data.sdat")
      return bytes
    end,
    metadata = function()
      return { sha1 = string.rep("c", 40) }
    end,
    version = function()
      return "heartgold"
    end,
    fileIdForPath = function(_, _)
      return 7
    end,
  }
end

-- Two used banks over one shared wave archive and one shared looping wave
-- member: each closure publishes independently while referencing the same
-- source sample. Returns the archive bytes and the raw wave member.
local function twoBankAudioSource()
  local spec = {
    sequences = {
      [0] = { bankId = 0, volume = 120, channelPriority = 127, playerPriority = 64, playerId = 0 },
      [1] = { bankId = 7, volume = 100, channelPriority = 64, playerPriority = 64, playerId = 0 },
    },
    banks = {
      [0] = { waveArchives = { 0, 0xFFFF, 0xFFFF, 0xFFFF } },
      [7] = { waveArchives = { 0, 0xFFFF, 0xFFFF, 0xFFFF } },
    },
    waveArchives = { [0] = {} },
    players = { [0] = { maxSequences = 2, channelMask = 0xC000, heapSize = 0x5E88 } },
    extraFiles = 0,
  }
  local _, layout = SdatFixture.build(spec)
  local looping = SwarFixture.pcm16(
    { -32768, -1000, 0, 1000, 32767, 0, 128, -129 },
    { loopFlag = 1, pnt = 0, len = 4, sampleRate = 32000 }
  )
  local instrument = {
    type = 1,
    param = { swav = 0, swarSlot = 0, rootKey = 60, attack = 120, decay = 60, sustain = 80, release = 100, pan = 64 },
  }
  spec.payloads = {
    [layout.fileIds.sequences[0]] = SseqFixture.build({ { op = "fin" } }),
    [layout.fileIds.sequences[1]] = SseqFixture.build({ { op = "fin" } }),
    [layout.fileIds.banks[0]] = SbnkFixture.build({ instrument }),
    [layout.fileIds.banks[7]] = SbnkFixture.build({ instrument }),
    [layout.fileIds.waveArchives[0]] = SwarFixture.build({ looping }),
  }
  return SdatFixture.build(spec), looping
end

-- The generation source inventory an audio leaf job resolves: data only and
-- bound to the exact sound identity the archive in hand hashes to.
local function publishGenerationSourcePlan(cacheFs, generation, producerId, audioPlan, audioIdentity)
  local SourcePlan = require("romdump.src.build.SourcePlan")
  cacheFs:writeLua(SourcePlan.PATH, {
    schema = SourcePlan.SCHEMA,
    versionId = "heartgold",
    romSha1 = audioIdentity.romSha1,
    generationId = generation,
    producerId = producerId,
    world = { maps = {}, analysis = { excluded = {} } },
    fieldCellIndexBundle = { index = { matrices = {} }, indexMarker = "synthetic-index-marker" },
    scriptPlan = { members = {}, generationKey = "synthetic-script-generation" },
    audioPlan = { index = audioPlan.index, bankPlans = audioPlan.bankPlans },
    audioIdentity = audioIdentity,
    mapCellKeys = {},
  })
end

-- Runs one audio artifact job through the worker job executor, mirrors its
-- sealed output into the test cache, and commits the completion fact the
-- controller commits with it.
local function executeAndPublish(cacheFs, facts, context, identity, kind, key)
  local job = {
    kind = kind,
    key = key,
    generationId = identity.generation,
    producerFingerprint = identity.producer,
    epoch = 1,
    artifactFacts = facts,
  }
  local outcome = assert(ArtifactJobs.execute(job, context))
  Assert.equal(outcome.status, "prepared", kind .. " seals without deferred images")
  ResidentArtifactFixture.mirror(cacheFs, outcome.sealed)
  ResidentArtifactFixture.commitFact(facts, outcome.sealed)
  return outcome.sealed.marker
end

-- Collector for the sample payloads a prepared action reads from the cache.
local function traceSamplePayloadReads(backend, action)
  local reads = {}
  local originalRead = backend.read
  backend.read = function(self, path)
    if type(path) == "string" and path:sub(-#".pcm16le") == ".pcm16le" then
      reads[#reads + 1] = path
    end
    return originalRead(self, path)
  end
  local ok, result = pcall(action)
  backend.read = originalRead
  if not ok then
    error(result, 0)
  end
  return result, reads
end

local function pcm16Frame(pcm, frame)
  local low, high = pcm:byte(frame * 2 + 1, frame * 2 + 2)
  local value = low + high * 256
  if value >= 32768 then
    value = value - 65536
  end
  return value
end

-- Leaf audio jobs consume the published generation source plan instead of
-- re-planning the archive: bank, catalog, and summary executions all route
-- through the worker source-plan memo while the standalone planners stay
-- silent, and an unknown bank fails with its own identity.
function T.audio_leaf_jobs_consume_the_published_generation_plan()
  local SourcePlan = require("romdump.src.build.SourcePlan")
  local bytes = leafSourceBytes()
  local romFs = leafRomFs(bytes)
  local catalog = assert(AudioCompiler.plan(romFs))
  local generation = "leaf-generation"
  local producerId = "d" .. string.rep("3", 64)
  local identity = { romSha1 = string.rep("c", 40), sdatSha1 = Hashing.sha1hex(bytes), sdatFileId = 7 }
  local cacheFs = CacheFs.forVersion("heartgold", FakeCache.new())
  cacheFs:writeLua(SourcePlan.PATH, {
    schema = SourcePlan.SCHEMA,
    versionId = "heartgold",
    romSha1 = string.rep("c", 40),
    generationId = generation,
    producerId = producerId,
    world = { maps = { { id = 7 } }, analysis = { excluded = {} } },
    fieldCellIndexBundle = { index = { matrices = {} }, indexMarker = "leaf-index-marker" },
    scriptPlan = { members = {}, generationKey = "leaf-script-generation" },
    audioPlan = { index = catalog.index, bankPlans = catalog.bankPlans },
    audioIdentity = identity,
    mapCellKeys = { [7] = {} },
  })
  -- Every planned closure and the catalog are already current jobs, so the
  -- family summary's fact preconditions hold exactly as they do for a worker
  -- generation that compiled them.
  local facts = ArtifactState.new(generation)
  local liveContext = { cacheFs = cacheFs, romFs = romFs, versionId = "heartgold" }
  local liveIdentity = { generation = generation, producer = producerId }
  for _, bankPlan in ipairs(catalog.bankPlans) do
    executeAndPublish(cacheFs, facts, liveContext, liveIdentity, "audio-bank", tostring(bankPlan.bankId))
  end
  executeAndPublish(cacheFs, facts, liveContext, liveIdentity, "audio-catalog", "global")
  local planCalls, identityCalls = 0, 0
  local realPlan, realSoundIdentity = AudioCompiler.plan, AudioCompiler.soundIdentity
  AudioCompiler.plan = function(source)
    planCalls = planCalls + 1
    return realPlan(source)
  end
  AudioCompiler.soundIdentity = function(source)
    identityCalls = identityCalls + 1
    return realSoundIdentity(source)
  end
  local ok, failure = pcall(function()
    local context = { cacheFs = cacheFs, romFs = romFs, versionId = "heartgold" }
    local function execute(kind, key)
      return ArtifactJobs.execute({
        kind = kind,
        key = key,
        generationId = generation,
        producerFingerprint = producerId,
        epoch = 1,
        artifactFacts = facts,
      }, context)
    end
    local bank = execute("audio-bank", "0")
    Assert.notNil(bank.sealed.marker, "the planned bank stages its marker")
    local staged = execute("audio-catalog", "global")
    Assert.notNil(staged.sealed.marker, "the planned catalog stages its marker")
    local summary = execute("audio-summary", "global")
    Assert.notNil(summary.sealed.marker, "the planned summary stages its marker")
    local unknown, unknownErr = pcall(execute, "audio-bank", "7")
    Assert.isFalse(unknown, "a bank outside the published membership fails")
    Assert.isTrue(
      tostring(unknownErr):find("7", 1, true) ~= nil,
      "the failure names the requested bank: " .. tostring(unknownErr)
    )
    Assert.equal(planCalls, 0, "leaf jobs never re-plan the archive")
    Assert.equal(identityCalls, 0, "leaf jobs never re-derive the sound identity")
  end)
  AudioCompiler.plan, AudioCompiler.soundIdentity = realPlan, realSoundIdentity
  if not ok then
    error(failure, 0)
  end
end

-- The bounded field runtime keeps the icon layout/catalog prerequisites but
-- never blanket icon pages (its exact roster pins this); the complete mon
-- summary still covers every declared page for batch.
function T.mon_summary_covers_every_declared_page_for_batch()
  local summaryDeps = ArtifactJobs.dependencies("mon-summary", "global", {
    iconPageIds = { 3, 4 },
    portraitPageIds = { 5 },
  })
  local summary = {}
  for _, dep in ipairs(summaryDeps) do
    summary[dep.kind .. ":" .. dep.key] = true
  end
  Assert.isTrue(summary["mon-icon-page:3"] == true, "the complete summary still covers page 3")
  Assert.isTrue(summary["mon-icon-page:4"] == true, "the complete summary still covers page 4")
end

-- The bounded field runtime guarantees both synchronously consumed menu
-- protocol banks without widening to whole-family message/audio summaries.
function T.field_runtime_covers_both_menu_protocol_banks_without_family_summaries()
  local set = {}
  for _, job in ipairs(ArtifactJobs.fieldRuntimeJobs()) do
    set[job.kind .. ":" .. job.key] = true
  end
  Assert.isTrue(
    set["message-bank:" .. tostring(MenuProtocol.STANDARD_MESSAGE_BANK)] == true,
    "field runtime carries the standard list-menu bank"
  )
  Assert.isTrue(
    set["message-bank:" .. tostring(MenuProtocol.START_MENU_MESSAGE_BANK)] == true,
    "field runtime carries the start menu bank"
  )
  Assert.isTrue(set["message-bank:40"] == true, "field runtime carries follower reaction messages")
  Assert.isTrue(set["message-bank:265"] == true, "field runtime carries follower reaction messages")
  Assert.isTrue(set["follower-interactions:global"] == true, "field runtime carries the interaction catalog")
  Assert.isTrue(set["field-entry:global"] == true, "field runtime carries the generated field-entry class")
  Assert.isTrue(set["message-bank:279"] == true, "field runtime carries the region-map bank")
  -- Word-command and local-center text reads its code-addressed banks
  -- through the script host: the fixed-phrase pair, the raw Frontier
  -- intro, the plain and article-bearing trainer classes, the Union
  -- language bank, and the common-center text both journeys resolve.
  Assert.isTrue(set["message-bank:46"] == true, "field runtime carries the common-center bank")
  Assert.isTrue(set["message-bank:202"] == true, "field runtime carries the fixed-phrase bank")
  Assert.isTrue(set["message-bank:723"] == true, "field runtime carries the Frontier intro bank")
  Assert.isTrue(set["message-bank:730"] == true, "field runtime carries the trainer-class bank")
  Assert.isTrue(set["message-bank:731"] == true, "field runtime carries the article trainer-class bank")
  Assert.isTrue(set["message-bank:738"] == true, "field runtime carries the Union language bank")
  Assert.isNil(set["message-summary:global"], "field runtime enrolls no message summary")
  Assert.isNil(set["audio-summary:global"], "field runtime enrolls no audio summary")
  for key in pairs(set) do
    local bank = key:match("^message%-bank:(.+)$")
    if bank ~= nil then
      Assert.isTrue(
        bank == tostring(MenuProtocol.STANDARD_MESSAGE_BANK)
          or bank == tostring(MenuProtocol.START_MENU_MESSAGE_BANK)
          or bank == "40"
          or bank == "46"
          or bank == "265"
          or bank == "279"
          or bank == "202"
          or bank == "723"
          or bank == "730"
          or bank == "731"
          or bank == "738",
        "field runtime carries only synchronously addressed message banks: " .. key
      )
    end
  end
end

-- Fixture seeding for the non-world record audit below: every family the

-- Supported field records are enumerated from the authoritative source
-- rule, never narrowed to the visual world: a supported record absent
-- from a small synthetic world is still scheduled through both the
-- materialized inventory and the incremental enumerator.
function T.complete_inventory_covers_supported_records_absent_from_the_world()
  local SourcePlan = require("romdump.src.build.SourcePlan")
  local FieldMessageCompiler = require("romdump.src.digest.ui.FieldMessageCompiler")
  local FieldMapDataCompiler = require("romdump.src.digest.field.FieldMapDataCompiler")
  local supported = FieldMapDataCompiler.supportedMapIds()
  Assert.isTrue(#supported >= 2, "the source rule keeps supported records")
  local outside = nil
  for _, mapId in ipairs(supported) do
    if mapId ~= 7 and mapId ~= 9 then
      outside = mapId
      break
    end
  end
  Assert.notNil(outside, "some supported record lives outside the small world")
  outside = assert(outside, "some supported record lives outside the small world")
  local generation = "slim-world-generation"
  local producerId = "d" .. string.rep("3", 64)
  local recordIdentity = { versionId = "heartgold", generationId = generation, producerId = producerId }
  local recordCache = CacheFs.forVersion("heartgold", FakeCache.new())
  recordCache:writeLua(SourcePlan.PATH, {
    schema = "g4-source-plan-v3",
    versionId = "heartgold",
    romSha1 = string.rep("a", 40),
    generationId = generation,
    producerId = producerId,
    world = {
      maps = { { id = 7 }, { id = 9 } },
      analysis = { excluded = { { id = 3, reason = "placeholder header" } } },
    },
    fieldCellIndexBundle = { index = { matrices = {} }, indexMarker = "synthetic-index-marker" },
    scriptPlan = { members = {}, generationKey = "synthetic-generation" },
    audioPlan = { index = { version = "heartgold" }, bankPlans = {} },
    audioIdentity = { romSha1 = string.rep("a", 40), sdatSha1 = string.rep("e", 40), sdatFileId = 11 },
    mapCellKeys = { [7] = {}, [9] = {} },
  })
  local accepted, acceptReason = ArtifactJobs.sourcePlanForContext({ cacheFs = recordCache }, recordIdentity)
  Assert.notNil(accepted, "the slim inventory is accepted: " .. tostring(acceptReason))
  local record = assert(accepted, "the slim inventory is accepted")
  local schedulerPlans = {
    indexBundle = record.fieldCellIndexBundle,
    scriptPlan = record.scriptPlan,
    audioPlan = record.audioPlan,
    messageBankIds = FieldMessageCompiler.requiredBankIds(),
    audioBankIds = {},
    scriptMemberIds = {},
    iconPageIds = {},
    portraitPageIds = {},
    mapDataIds = FieldMapDataCompiler.supportedMapIds(),
    mapIds = { 7, 9 },
    mapCellKeys = record.mapCellKeys,
    world = record.world,
  }
  Assert.deepEqual(schedulerPlans.mapDataIds, supported, "scheduler records cover the authoritative universe")
  Assert.deepEqual(schedulerPlans.mapIds, { 7, 9 }, "the visual world stays narrow")
  local seen = {}
  for _, job in ipairs(ArtifactJobs.completeJobs(schedulerPlans)) do
    seen[job.jobKey] = true
  end
  Assert.isTrue(seen["map-data:" .. tostring(outside)] == true, "the canonical inventory covers the non-world record")
  Assert.isNil(seen["map:" .. tostring(outside)], "the visual world never gains the non-world record")
  local iterate = ArtifactJobs.completeIterator(schedulerPlans)
  local iterated = {}
  while true do
    local job = iterate()
    if job == nil then
      break
    end
    iterated[job.jobKey] = true
  end
  Assert.isTrue(
    iterated["map-data:" .. tostring(outside)] == true,
    "the incremental enumerator covers the non-world record"
  )
end

-- An absent completion fact is an ordinary cache miss during an explicit
-- readiness audit, and a fact without its payload stays cold; neither result
-- publishes or repairs cache data.
function T.unusable_facts_remain_cache_misses()
  local generationId = "artifact-readiness-generation"
  local backend = FakeCache.new()
  local cache = CacheFs.forVersion("heartgold", backend)
  local facts = ArtifactState.new(generationId)

  local function publishedPaths()
    local paths = {}
    for path in pairs(backend.files) do
      paths[#paths + 1] = path
    end
    table.sort(paths)
    return paths
  end
  local before = publishedPaths()
  local missingOk, missingReady = pcall(ArtifactJobs.validate, cache, facts, "field-camera", "global", {})
  Assert.isTrue(missingOk, "an absent fact is a normal readiness result")
  Assert.isFalse(missingReady, "an absent fact is not ready")
  Assert.deepEqual(publishedPaths(), before, "auditing an absent fact publishes nothing")

  local FieldCameraCache = require("libs.assets.src.field.FieldCameraCache")
  facts.records["field-camera:global"] = {
    kind = "field-camera",
    key = "global",
    marker = "field-camera-marker",
    dependencies = {},
    ownedRoots = {},
    sharedPaths = {},
    files = {},
  }
  local coldOk, coldReady = pcall(ArtifactJobs.validate, cache, facts, "field-camera", "global", {})
  Assert.isTrue(coldOk, "a fact without its payload is a normal readiness result")
  Assert.isFalse(coldReady, "a fact without its payload is not ready")
  Assert.deepEqual(publishedPaths(), before, "auditing a fact without payload publishes nothing")

  cache:write(FieldCameraCache.markerPath(), "field-camera-marker")
  cache:write(FieldCameraCache.profilesPath(), "profiles")
  cache:write(FieldCameraCache.provenancePath(), "provenance")
  local ready, plan = ArtifactJobs.validate(cache, facts, "field-camera", "global", {})
  Assert.isTrue(ready, "a committed fact over a usable payload is ready")
  Assert.isNil(plan, "normal-family readiness does not return a source plan")
end

-- The receipt reader's structured storage failure must escape both the
-- direct artifact check and a summary's child receipt check.
function T.cache_read_faults_escape_artifact_and_child_readiness()
  local generationId = "artifact-readiness-generation"
  local fault = Errors.new(StorageErrors.CACHE_READ_FAILED, "backend read fault", { path = "payload.lua" })
  local directFacts = ArtifactState.new(generationId)
  directFacts.records["field-camera:global"] = {
    kind = "field-camera",
    key = "global",
    marker = "field-camera-marker",
    dependencies = {},
    ownedRoots = {},
    sharedPaths = {},
    files = {},
  }
  local directCache = {
    versionId = "heartgold",
    resolveAsset = function()
      return nil
    end,
    -- Resident readiness probes borrow the payload first, so the fixture
    -- reader exposes the same capability and fails at the same boundary.
    readData = function()
      error(fault, 0)
    end,
    read = function()
      error(fault, 0)
    end,
  }
  local directOk, directFailure = pcall(ArtifactJobs.validate, directCache, directFacts, "field-camera", "global", {})
  local FieldMessageCache = require("libs.assets.src.field.FieldMessageCache")
  local FieldMessageFixture = require("tests.support.FieldMessageFixture")
  local childBankBytes = FieldMessageFixture.encode(FieldMessageFixture.bank(219, { { FieldMessageFixture.eos() } }))
    :getString()
  local childFacts = ArtifactState.new(generationId)
  childFacts.records["message-summary:global"] = {
    kind = "message-summary",
    key = "global",
    marker = "message-summary-marker",
    dependencies = {},
    ownedRoots = {},
    sharedPaths = {},
    files = {},
  }
  childFacts.records["message-bank:219"] = {
    kind = "message-bank",
    key = "219",
    marker = "message-bank-marker",
    dependencies = {},
    ownedRoots = {},
    sharedPaths = {},
    files = {},
  }
  local childCache = {
    versionId = "heartgold",
    resolveAsset = function()
      return nil
    end,
    readData = function(_, path)
      if path == FieldMessageCache.bankPath(219) then
        error(fault, 0)
      end
      return nil
    end,
    read = function(_, path)
      if path == FieldMessageCache.bankPath(219) then
        error(fault, 0)
      end
      return nil
    end,
    loadLua = function(_, path)
      if path == FieldMessageCache.indexPath() then
        return { schema = FieldMessageCache.INDEX_SCHEMA, version = "heartgold", bankIds = { 219 } }
      end
      error("unexpected message-summary read: " .. path)
    end,
  }
  local childOk, childFailure =
    pcall(ArtifactJobs.validate, childCache, childFacts, "message-summary", "global", { messageBankIds = { 219 } })
  Assert.isTrue(
    not directOk
      and Errors.is(directFailure)
      and directFailure.code == StorageErrors.CACHE_READ_FAILED
      and not childOk
      and Errors.is(childFailure)
      and childFailure.code == StorageErrors.CACHE_READ_FAILED,
    "direct and child readiness propagate CACHE_READ_FAILED; direct="
      .. tostring(directFailure)
      .. ", child="
      .. tostring(childFailure)
  )
end

-- A family validator's unrelated exception is terminal and cannot be
-- converted to not-ready or mutate the published store.
function T.unexpected_family_validator_fault_escapes_without_mutation()
  local generationId = "artifact-readiness-generation"
  local facts = ArtifactState.new(generationId)
  facts.records["field-camera:global"] = {
    kind = "field-camera",
    key = "global",
    marker = "field-camera-marker",
    dependencies = {},
    ownedRoots = {},
    sharedPaths = {},
    files = {},
  }
  local factBefore = facts.records["field-camera:global"]
  local fault = "unexpected camera cache access"
  local readCount = 0
  local cache = {
    versionId = "heartgold",
    read = function()
      readCount = readCount + 1
      error(fault, 0)
    end,
  }

  local ok, failure = pcall(ArtifactJobs.validate, cache, facts, "field-camera", "global", {})
  Assert.isFalse(ok, "a family validator fault is terminal")
  Assert.equal(failure, fault, "the original family validator fault escapes")
  Assert.equal(readCount, 1, "the family validator is called once")
  Assert.equal(facts.records["field-camera:global"], factBefore, "the committed fact remains unchanged")
end

function T.easy_chat_registers_two_bounded_global_scopes()
  for _, kind in ipairs({ "easy-chat-data", "easy-chat" }) do
    Assert.isTrue(ArtifactState.KINDS[kind] == true, kind .. " is a recognized generated family")
    Assert.equal(ArtifactState.key(kind, "global"), kind .. ":global", kind .. " resolves to its global fact")
    Assert.isFalse(pcall(ArtifactState.key, kind, "1"), kind .. " carries no paged keys")
    local classes = { normal = true, heavy = true, jumbo = true }
    Assert.isTrue(classes[ArtifactJobs.sizeClass(kind)] == true, kind .. " resolves to a known size class")
  end
  Assert.isFalse(pcall(ArtifactState.key, "pokegear-word-entry", "global"), "the retired word-entry family is gone")

  local runtimeSet = {}
  for _, job in ipairs(ArtifactJobs.fieldRuntimeJobs()) do
    runtimeSet[job.kind .. ":" .. job.key] = true
  end
  Assert.isTrue(runtimeSet["easy-chat-data:global"] == true, "field runtime prepares the easy chat data scope")
  Assert.isNil(runtimeSet["easy-chat:global"], "the presentation scope stays on demand")

  local dataDependencies, dataComplete = ArtifactJobs.dependencies("easy-chat-data", "global", {})
  Assert.isTrue(dataComplete, "the data closure is statically bounded")
  local dataSet = {}
  for _, job in ipairs(dataDependencies) do
    dataSet[job.kind .. ":" .. job.key] = true
  end
  Assert.isTrue(dataSet["mon-catalog:global"] == true, "the data closure joins the resolved mon catalog")

  local uiDependencies, uiComplete = ArtifactJobs.dependencies("easy-chat", "global", {})
  Assert.isFalse(uiComplete, "the presentation audio closure waits for the adopted audio plan")
  local uiSet = {}
  for _, job in ipairs(uiDependencies) do
    uiSet[job.kind .. ":" .. job.key] = true
  end
  Assert.isTrue(uiSet["easy-chat-data:global"] == true, "the presentation scope waits for semantic data")
  Assert.isTrue(uiSet["field-ui:global"] == true, "the presentation scope waits for the field UI family")
  Assert.isTrue(uiSet["field-font:global"] == true, "the presentation scope waits for the field fonts")
  Assert.isTrue(uiSet["audio-catalog:global"] == true, "the presentation scope waits for the audio catalog")
end

-- The explicit audit over the published audio family alone: the canonical
-- inventory is narrowed to those jobs so the family payload walk is the only
-- subject, matching the controlled audits elsewhere.
---@param cacheFs CacheFs
---@param facts ArtifactState
---@param generation string
---@param plans ArtifactJobs.Plans
---@return boolean
local function audioFamilyAudit(cacheFs, facts, generation, plans)
  local realCompleteJobs = ArtifactJobs.completeJobs
  ArtifactJobs.completeJobs = function()
    local jobs = {}
    for _, bankId in ipairs(assert(plans.audioBankIds, "the controlled audit needs the bank closures")) do
      jobs[#jobs + 1] = { kind = "audio-bank", key = tostring(bankId), jobKey = "audio-bank:" .. bankId }
    end
    jobs[#jobs + 1] = { kind = "audio-catalog", key = "global", jobKey = "audio-catalog:global" }
    return jobs
  end
  local ok, available = pcall(DerivedCacheAudit.isAvailable, cacheFs, facts, {
    versionId = "heartgold",
    generationId = generation,
    producerId = "controlled-audio-audit",
  }, plans)
  ArtifactJobs.completeJobs = realCompleteJobs
  Assert.isTrue(ok, "the controlled audio audit resolves: " .. tostring(available))
  return available == true
end

-- Audio bank, catalog and summary jobs commit current-generation facts and no
-- separate completion or provenance files. Warm family readiness trusts those
-- facts without reading sample payloads, the summary never rereads the bank
-- closures, and the explicit audit still reports a corrupt or missing payload.
function T.audio_family_readiness_trusts_current_job_facts()
  local bytes = assert(twoBankAudioSource())
  local romFs = leafRomFs(bytes)
  local audio = assert(AudioCompiler.planSource(romFs))
  local generation = "fact-audio-generation"
  local producerId = "d" .. string.rep("5", 64)
  local identity = { generation = generation, producer = producerId }
  local backend = FakeCache.new()
  local cacheFs = CacheFs.forVersion("heartgold", backend)
  publishGenerationSourcePlan(cacheFs, generation, producerId, audio.plan, audio.identity)
  local context = { cacheFs = cacheFs, romFs = romFs, versionId = "heartgold" }
  local plans = { audioBankIds = { 0, 7 } }
  local facts = ArtifactState.new(generation)

  executeAndPublish(cacheFs, facts, context, identity, "audio-catalog", "global")
  Assert.notNil(ArtifactState.read(facts, "audio-catalog", "global"), "the catalog job commits its current fact")
  for _, bankId in ipairs({ 0, 7 }) do
    local key = tostring(bankId)
    executeAndPublish(cacheFs, facts, context, identity, "audio-bank", key)
    Assert.notNil(ArtifactState.read(facts, "audio-bank", key), "the bank job commits its current fact")
  end

  local _, summaryReads = traceSamplePayloadReads(backend, function()
    executeAndPublish(cacheFs, facts, context, identity, "audio-summary", "global")
  end)
  Assert.equal(
    #summaryReads,
    0,
    "the family summary never rereads sample payloads: " .. table.concat(summaryReads, ", ")
  )
  Assert.notNil(ArtifactState.read(facts, "audio-summary", "global"), "the summary job publishes its current receipt")
  Assert.isTrue(
    ArtifactJobs.validate(cacheFs, facts, "audio-summary", "global", plans),
    "the published family reads ready from current receipts"
  )

  -- The receipt is the only completion proof: no bank/catalog/family marker
  -- and no provenance record may exist beside the runtime audio payloads.
  local forbidden = {
    { fragment = "/data/generated/audio/bank-complete/", label = "bank completion file" },
    { fragment = "/data/generated/audio/catalog.complete", label = "catalog completion file" },
    { fragment = "/data/generated/audio/provenance.lua", label = "provenance file" },
    { suffix = "/data/generated/audio/complete", label = "family completion marker" },
  }
  for path in pairs(backend.files) do
    for _, rule in ipairs(forbidden) do
      local found = rule.fragment ~= nil and path:find(rule.fragment, 1, true) ~= nil
        or rule.suffix ~= nil and path:sub(-#rule.suffix) == rule.suffix
      Assert.isFalse(found, "the audio family publishes no " .. rule.label .. " beside its payloads: " .. path)
    end
  end

  local warmReady, warmReads = traceSamplePayloadReads(backend, function()
    return ArtifactJobs.validate(cacheFs, facts, "audio-summary", "global", plans)
  end)
  Assert.isTrue(warmReady, "warm family readiness succeeds from current facts")
  Assert.equal(#warmReads, 0, "warm readiness never reads a sample payload: " .. table.concat(warmReads, ", "))

  -- Explicit audit remains exhaustive: a corrupt payload is reported there,
  -- while ordinary warm reuse keeps trusting the facts that committed it.
  local bankAsset = assert(cacheFs:loadLua(AudioCache.bankPath(0)))
  local sampleKey = bankAsset.instruments[0].voice.generator.sample
  local payload = assert(cacheFs:read(AudioCache.samplePath(sampleKey)))
  cacheFs:write(AudioCache.samplePath(sampleKey), payload:sub(1, #payload - 2))
  Assert.notNil(AudioCacheValidator.validate(cacheFs), "the explicit validator reports the corrupt sample payload")
  Assert.isFalse(
    audioFamilyAudit(cacheFs, facts, generation, plans),
    "the explicit audit reports the corrupt sample payload"
  )
  Assert.isTrue(ArtifactJobs.validate(cacheFs, facts, "audio-bank", "0", plans), "warm bank readiness stays fact-based")
  Assert.isTrue(
    ArtifactJobs.validate(cacheFs, facts, "audio-summary", "global", plans),
    "warm family readiness is not an exhaustive payload walk"
  )
  cacheFs:write(AudioCache.samplePath(sampleKey), payload)
  Assert.isTrue(audioFamilyAudit(cacheFs, facts, generation, plans), "restoring the payload makes the audit pass again")
  cacheFs:remove(AudioCache.samplePath(sampleKey))
  Assert.isFalse(
    audioFamilyAudit(cacheFs, facts, generation, plans),
    "the explicit audit reports a missing sample payload"
  )
  cacheFs:write(AudioCache.samplePath(sampleKey), payload)

  -- One missing bank fact breaks family readiness even though every payload
  -- is present, and the explicit validator still accepts the bytes.
  facts.records["audio-bank:7"] = nil
  Assert.isNil(AudioCacheValidator.validate(cacheFs), "the remaining payloads are complete")
  Assert.isFalse(
    ArtifactJobs.validate(cacheFs, facts, "audio-summary", "global", plans),
    "the family summary requires every current bank fact"
  )
  Assert.isFalse(ArtifactJobs.validate(cacheFs, facts, "audio-bank", "7", plans), "a missing bank fact is not ready")
end

-- A bank stage failure publishes no fact and no partial quiet state: the
-- sibling bank stays current, a clean retry commits the whole closure, and the
-- runtime provider reads the source wave's timing, loop window and PCM frames.
function T.failed_audio_bank_stage_keeps_siblings_and_retry_restores_playback()
  local bytes, loopingMember = twoBankAudioSource()
  local romFs = leafRomFs(bytes)
  local audio = assert(AudioCompiler.planSource(romFs))
  local generation = "failing-audio-generation"
  local producerId = "d" .. string.rep("6", 64)
  local identity = { generation = generation, producer = producerId }
  local backend = FakeCache.new()
  local cacheFs = CacheFs.forVersion("heartgold", backend)
  publishGenerationSourcePlan(cacheFs, generation, producerId, audio.plan, audio.identity)
  local context = { cacheFs = cacheFs, romFs = romFs, versionId = "heartgold" }
  local plans = { audioBankIds = { 0, 7 } }
  local facts = ArtifactState.new(generation)
  executeAndPublish(cacheFs, facts, context, identity, "audio-catalog", "global")
  executeAndPublish(cacheFs, facts, context, identity, "audio-bank", "0")
  local healthyFact = assert(ArtifactState.read(facts, "audio-bank", "0"))

  -- Bank 7's own stage rejects the closure, so the job produces no sealed
  -- output and no completion fact.
  local AudioCacheWriter = require("romdump.src.digest.audio.AudioCacheWriter")
  local realStageBank = AudioCacheWriter.stageBank
  AudioCacheWriter.stageBank = function(artifact, source, bankPlan)
    if type(bankPlan) == "table" and bankPlan.bankId == 7 then
      error("injected bank stage failure")
    end
    return realStageBank(artifact, source, bankPlan)
  end
  local ok = pcall(function()
    executeAndPublish(cacheFs, facts, context, identity, "audio-bank", "7")
  end)
  AudioCacheWriter.stageBank = realStageBank
  Assert.isFalse(ok, "the rejected bank stage fails the bank job")
  Assert.isNil(ArtifactState.read(facts, "audio-bank", "7"), "a failed bank job commits no current fact")
  Assert.isFalse(ArtifactJobs.validate(cacheFs, facts, "audio-bank", "7", plans), "the failed bank is not ready")
  Assert.equal(
    assert(ArtifactState.read(facts, "audio-bank", "0")).marker,
    healthyFact.marker,
    "the failed sibling keeps its current fact"
  )
  Assert.isTrue(ArtifactJobs.validate(cacheFs, facts, "audio-bank", "0", plans), "the healthy sibling stays ready")
  Assert.isFalse(
    ArtifactJobs.validate(cacheFs, facts, "audio-summary", "global", plans),
    "the family summary refuses while a bank fact is missing"
  )

  -- Retry publishes the whole closure; the runtime provider then reads the
  -- exact playback timing, loop window and PCM frames of the source wave.
  executeAndPublish(cacheFs, facts, context, identity, "audio-bank", "7")
  Assert.notNil(ArtifactState.read(facts, "audio-bank", "7"), "the retry commits the current fact")
  Assert.isTrue(ArtifactJobs.validate(cacheFs, facts, "audio-bank", "7", plans), "the retried bank reads ready")

  local AudioAssetProvider = require("libs.hgss.src.audio.AudioAssetProvider")
  -- The installed epoch's resident view over the just-published stage: the
  -- runtime provider reads the retried closure exactly as gameplay does.
  local resident = GeneratedCacheFixture.fromCache(cacheFs)
  local provider = AudioAssetProvider.new(resident.reader, { acquireSource = AudioFixture.acquireSource() })
  local bank = provider:bank(7)
  Assert.equal(bank.id, 7, "the runtime provider reads the retried bank")
  Assert.equal(provider:sequence(1).bankId, 7, "the retried closure publishes its sequence")
  local instrument = bank.instruments[0]
  Assert.deepEqual(
    instrument.voice.envelope,
    { attack = 120, decay = 60, sustain = 80, release = 100 },
    "the runtime bank keeps the source envelope"
  )
  Assert.equal(instrument.voice.pan, 64, "the runtime bank keeps the source pan")
  Assert.equal(instrument.voice.originalKey, 60, "the runtime bank keeps the source original key")
  local decoded = assert(Swav.decode(loopingMember, "fixture"))
  local sampleKey = instrument.voice.generator.sample
  Assert.equal(type(sampleKey), "string", "the runtime bank names its sample")
  local sampleLease = provider:acquireSample(sampleKey)
  local sample = assert(sampleLease.value)
  Assert.equal(sample.metadata.frames, decoded.frames, "the runtime sample keeps the decoded frame count")
  Assert.equal(sample.metadata.baseTimer, decoded.baseTimer, "the runtime sample keeps the source base timer")
  Assert.equal(sample.metadata.loopEnabled, decoded.loopEnabled, "the runtime sample keeps the loop flag")
  Assert.deepEqual(sample.metadata.loop, decoded.loop, "the runtime sample keeps the loop window")
  Assert.equal(sample.pcm.frames, decoded.frames, "the packed runtime sample carries every frame")
  for frame = 0, decoded.frames - 1 do
    Assert.equal(
      sample.pcm:read(frame),
      pcm16Frame(decoded.pcm16le, frame),
      "the runtime sample keeps source frame " .. frame
    )
  end
  local missingOk = pcall(function()
    provider:acquireSample("0" .. string.rep("0", 39))
  end)
  Assert.isFalse(missingOk, "a missing sample is a failure, never silence")
  sampleLease:release()
  GeneratedCacheFixture.close(resident)
end

return { metadata = { capabilities = {} }, tests = T }
