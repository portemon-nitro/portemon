-- Exhaustive battle move execution census. Every Generation IV move
-- runs through the production battle runtime and the presented battle
-- envelope of one booted FieldState arena per version, driven by the
-- shared harness in tests/support/BattleMoveExecutionHarness.lua: the
-- real launch transition, battle screen, animation player, native
-- effect tasks, particle simulation, staged assets and renderer, with
-- every source tick drawn into a native-resolution offscreen canvas.
-- Battles are configured through the production scenario factory
-- (party records, foe records, environment) and decisions are answered
-- programmatically from the runtime's own legal choice fragments. Per
-- scenario the census proves the scripted moves executed on their
-- intended actors and the exact producer execution moments behind
-- them completed under their event/action/actor identity, every
-- admitted occurrence retired, drawable particle systems reached
-- primitives in the pump that published them, nothing transient
-- survived into the next decision, and the battle returned to the
-- field inside its source-tick and wall-clock budgets. Coverage is
-- accounted in three separate sets -- credited move actions, literal
-- completed animation roots, and task kinds actually constructed per
-- context (player/foe/double) -- and only the first asserts. Non-move
-- roots no battle scenario reaches are reported as a limitation, not
-- played directly. Failures are collected across the corpus and
-- reported per ROM version, with each scenario's seed in its log line
-- so a focused rerun reproduces it exactly.
--
-- This suite is manually gated behind the runner's full-corpus census
-- tier (scripts/test.sh --full-corpus-census); it never runs in the
-- routine suites. The cheap compiler/closure census in
-- tests/rom/battle_effect_closure_census_test.lua protects the
-- distinct static invariant and stays.
--
-- Rerun only the scenarios whose name contains a substring (a move key
-- selects the batch carrying it):
--   PORTEMON_MOVE_CENSUS=EMBER scripts/test.sh --full-corpus-census --filter battle_move_execution

local Assert = require("tests.support.Assert")
local BattleAnimationSources = require("romdump.src.config.BattleAnimationSources")
local BattleMoveExecutionHarness = require("tests.support.BattleMoveExecutionHarness")
local BattlePresentationCache = require("libs.assets.src.battle.BattlePresentationCache")
local GameVersion = require("romdump.src.source.GameVersion")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local RomImporter = require("romdump.src.source.RomImporter")

local T = {}

local Harness = BattleMoveExecutionHarness
local emit = Harness.emit
local residentMiB = Harness.residentMiB

local FILTER = os.getenv("PORTEMON_MOVE_CENSUS")
-- Runs only the first N selected scenarios (leak and smoke diagnostics).
local LIMIT = tonumber(os.getenv("PORTEMON_MOVE_CENSUS_LIMIT") or "")

-- Native move range bits (include/constants/moves.h) that change who a
-- move can address in a double battle.
local DOUBLES_RANGES = {
  [2] = "random opponent",
  [4] = "adjacent opponents",
  [8] = "all adjacent",
  [256] = "ally",
  [512] = "user or ally",
}
local ALLY_RANGES = { [256] = true, [512] = true }

-- Scenario registry
---------------------------------------------------------------------------

-- Default battlers. A level-100 user never gains experience (no learn or
-- evolution detours); the pure-Psychic foe is immune to no move type and
-- its Synchronize only mirrors status back. Batch users hold a Smoke Ball
-- so the closing escape never needs retries.
local DEFAULT_USER = { species = "SMEARGLE", level = 100 }
local DEFAULT_FOE = { species = "MEW", level = 100 }
local FOE_FILLER = "SPLASH"
local USERS_PER_BATCH = 3

-- Setup a move needs before its source behavior runs. Fields:
--   user / foe   battler patches (level, item, status, hpFraction, species)
--   reserve      a second player party member
--   before       moves the user executes first
--   after        moves the user executes afterwards (delayed effects)
--   foeMove      the foe's move instead of the filler
--   extraMoves   unscripted siblings beside the scripted move (draw pools)
--   weather      launch weather
--   struggle     every move slot starts without PP
local OVERRIDES = {}

local function override(keys, spec)
  for _, key in ipairs(keys) do
    OVERRIDES[key] = spec
  end
end

override({ "FISSURE", "GUILLOTINE", "HORN_DRILL", "SHEER_COLD" }, { foe = { level = 40 } })
override({ "EXPLOSION", "SELFDESTRUCT", "MEMENTO", "HEALING_WISH", "LUNAR_DANCE" }, {
  reserve = { species = "SMEARGLE", level = 100 },
})
override({ "DREAM_EATER", "NIGHTMARE", "WAKE_UP_SLAP" }, { foe = { status = "sleep" } })
override({ "SNORE" }, { user = { status = "sleep" } })
-- Sleep Talk draws from its own moveset, so its user carries siblings
-- beside the scripted move.
override({ "SLEEP_TALK" }, { user = { status = "sleep" }, extraMoves = { "TACKLE", "SPLASH" } })
override({ "SMELLING_SALT" }, { foe = { status = "paralysis" } })
override({ "REFRESH", "PSYCHO_SHIFT", "HEAL_BELL", "AROMATHERAPY" }, { user = { status = "poison" } })
override(
  {
    "REST",
    "RECOVER",
    "SOFTBOILED",
    "MILK_DRINK",
    "SLACK_OFF",
    "ROOST",
    "MORNING_SUN",
    "SYNTHESIS",
    "MOONLIGHT",
    "HEAL_ORDER",
  },
  { user = { hpFraction = 0.5 } }
)
override({ "COUNTER", "BIDE", "METAL_BURST", "REVENGE", "AVALANCHE", "PAYBACK", "SUCKER_PUNCH" }, {
  foeMove = "TACKLE",
})
-- Me First copies the target's intended move, so it must move first:
-- the fast default Mew would act before the copy can read its move.
-- Snorlax (base Speed 30) against Smeargle (80) guarantees the order.
override({ "ME_FIRST" }, { foeMove = "TACKLE", foe = { species = "SNORLAX", level = 100 } })
override({ "MIRROR_COAT" }, { foeMove = "EMBER" })
override({ "MIRROR_MOVE", "COPYCAT", "MIMIC", "SKETCH", "DISABLE", "ENCORE", "SPITE", "CONVERSION_2" }, {
  foeMove = "TACKLE",
})
override({ "FLING", "NATURAL_GIFT" }, { user = { item = "ORAN_BERRY" } })
-- Attract and Captivate require opposite genders, which the genderless
-- default foe can never satisfy: stage a male-only user against a
-- female-only foe so the infatuation has a legal target.
override({ "ATTRACT", "CAPTIVATE" }, {
  user = { species = "TAUROS", level = 100 },
  foe = { species = "CHANSEY", level = 100 },
})
override({ "TRICK", "SWITCHEROO" }, { user = { item = "ORAN_BERRY" }, foe = { item = "LEFTOVERS" } })
override({ "COVET", "THIEF", "KNOCK_OFF", "EMBARGO" }, { foe = { item = "LEFTOVERS" } })
override({ "PLUCK", "BUG_BITE" }, { foe = { item = "ORAN_BERRY" } })
override({ "RECYCLE" }, { user = { item = "ORAN_BERRY" }, before = { "FLING" } })
override({ "SPIT_UP", "SWALLOW" }, { before = { "STOCKPILE" }, user = { hpFraction = 0.5 } })
override({ "SNATCH" }, { foeMove = "SWORDS_DANCE" })
override({ "MAGIC_COAT" }, { foeMove = "GROWL" })
override({ "BATON_PASS", "U_TURN" }, { reserve = { species = "SMEARGLE", level = 100 } })
-- Imprison seals only moves its user shares with a foe: the user opens
-- with the foe's filler so the seal has a legal target.
override({ "IMPRISON" }, { foeMove = "SPLASH", before = { "SPLASH" } })
override({ "FUTURE_SIGHT", "DOOM_DESIRE", "YAWN" }, { after = { "SPLASH", "SPLASH" } })
-- Wish restores the recipient a turn later; against a healthy user
-- there is nothing to restore, so the user starts damaged and the
-- delayed restoration branch is the one that runs.
override({ "WISH" }, { after = { "SPLASH", "SPLASH" }, user = { hpFraction = 0.5 } })
-- Curse's Ghost branch (halved HP cost and the opponent's curse
-- drain) needs a Ghost user; the default Normal user would only
-- exercise the stat-drop branch.
override({ "CURSE" }, { user = { species = "GENGAR", level = 100 } })
override({ "PERISH_SONG" }, {
  after = { "SPLASH", "SPLASH", "SPLASH" },
  reserve = { species = "SMEARGLE", level = 100 },
})
override({ "FEINT" }, { foeMove = "PROTECT" })
override({ "LAST_RESORT" }, { before = { "SPLASH" } })
override({ "WEATHER_BALL" }, { weather = "rain" })
override({ "STRUGGLE" }, { struggle = true })

-- Moves that end the battle, faint or replace the user, or change its
-- identity run in their own battle instead of ending a batch early.
-- PERISH_SONG joins them so its countdown cannot faint a doubles
-- batch mid-plan; the doubles finisher uses it deliberately.
local ALONE = {}
for _, key in ipairs({
  "ROAR",
  "WHIRLWIND",
  "TELEPORT",
  "DESTINY_BOND",
  "TRANSFORM",
  "PERISH_SONG",
}) do
  ALONE[key] = true
end

-- Moves that need an ally on the field can never execute in the
-- singles format; their doubles pass covers them.
local SINGLES_SKIP = { HELPING_HAND = true }

-- Sleeping moves fail against already-statused foes, so in doubles
-- they lead their user's steps ahead of any paralyzing, burning, or
-- poisoning move that could block them.
local SLEEP_LEADS = {
  SPORE = true,
  SLEEP_POWDER = true,
  HYPNOSIS = true,
  LOVELY_KISS = true,
  SING = true,
  GRASS_WHISTLE = true,
  DARK_VOID = true,
}

local function filtered(name)
  return FILTER == nil or FILTER == "" or name:find(FILTER, 1, true) ~= nil
end

local function semanticRoots(kind)
  local keys = {}
  for _, root in ipairs(BattleAnimationSources.listSemanticRoots()) do
    if (kind == "move") == (root.kind == "move") then
      keys[#keys + 1] = root.key
    end
  end
  return keys
end

local function patched(base, patch)
  local out = {}
  for key, value in pairs(base) do
    out[key] = value
  end
  for key, value in pairs(patch or {}) do
    out[key] = value
  end
  return out
end

local function unique(list)
  local out, seen = {}, {}
  for _, key in ipairs(list) do
    if not seen[key] then
      seen[key] = true
      out[#out + 1] = key
    end
  end
  return out
end

-- One move in its own wild battle with the setup it needs.
---@param move string
---@param prefix string scenario name prefix
---@return table scenario
local function aloneScenario(move, prefix)
  local spec = OVERRIDES[move] or {}
  local turns = {}
  for _, key in ipairs(spec.before or {}) do
    turns[#turns + 1] = key
  end
  turns[#turns + 1] = spec.struggle and "STRUGGLE" or move
  for _, key in ipairs(spec.after or {}) do
    turns[#turns + 1] = key
  end
  local user = patched(DEFAULT_USER, spec.user)
  user.moves = spec.struggle and { "TACKLE" } or unique(turns)
  -- Callers that draw from the moveset (Sleep Talk) need siblings
  -- beside the scripted move; extras never enter the plan.
  for _, key in ipairs(spec.extraMoves or {}) do
    user.moves[#user.moves + 1] = key
  end
  user.noPp = spec.struggle == true
  assert(#user.moves <= 4, move .. " setup fits one move set")
  local party = { user }
  -- A fainted lead still answers its replacement: the reserve only
  -- enters when the lead falls, so it never disturbs the scripted
  -- plan but keeps a bad damage roll from stalling the battle on an
  -- unanswerable prompt.
  party[2] = patched(spec.reserve or { species = "SMEARGLE", level = 100 }, { moves = { "SPLASH" } })
  local plan = {}
  for _, key in ipairs(turns) do
    plan[#plan + 1] = { user = 1, move = key }
  end
  return {
    name = prefix .. move,
    format = "single",
    party = party,
    foes = { patched(patched(DEFAULT_FOE, spec.foe), { moves = { spec.foeMove or FOE_FILLER } }) },
    weather = spec.weather,
    plan = plan,
    expect = { move },
    ending = "run",
  }
end

-- Player-side single battles: plain moves batch twelve per wild battle
-- in native order, four on each of three users the plan switches
-- between; the batch keeps every earlier move's persistent state, and a
-- move that cannot complete there retries alone. Overridden and
-- battle-ending moves run alone with their setup.
---@param moves string[]
---@return table[]
local function playerScenarios(moves)
  local scenarios = {}
  local batch = {}
  local function flush()
    if #batch == 0 then
      return
    end
    local party, plan = {}, {}
    for index, move in ipairs(batch) do
      local user = math.floor((index - 1) / 4) + 1
      party[user] = party[user] or patched(DEFAULT_USER, { item = "SMOKE_BALL", moves = {} })
      party[user].moves[#party[user].moves + 1] = move
      plan[#plan + 1] = { user = user, move = move }
    end
    scenarios[#scenarios + 1] = {
      name = "player:" .. table.concat(batch, ","),
      format = "single",
      party = party,
      foes = { patched(DEFAULT_FOE, { moves = { FOE_FILLER } }) },
      plan = plan,
      expect = batch,
      retryAlone = true,
      ending = "run",
    }
    batch = {}
  end
  for _, move in ipairs(moves) do
    if SINGLES_SKIP[move] then
      -- Ally-dependent moves never execute in the singles format;
      -- their doubles pass covers them.
    elseif OVERRIDES[move] == nil and not ALONE[move] then
      batch[#batch + 1] = move
      if #batch == 4 * USERS_PER_BATCH then
        flush()
      end
    else
      scenarios[#scenarios + 1] = aloneScenario(move, "player:")
    end
  end
  flush()
  return scenarios
end

-- Opponent-side trainer battles: up to six level-5 foes each know one
-- census move. The player idles each fresh foe's first turn so its move
-- executes, then knocks it out with a low-priority certain hit; three
-- reserves absorb foe moves that faint or force out the lead.
---@param moves string[]
---@return table[]
local function foeScenarios(moves)
  local scenarios = {}
  for first = 1, #moves, 6 do
    local batch, foes = {}, {}
    for index = first, math.min(first + 5, #moves) do
      batch[#batch + 1] = moves[index]
      foes[#foes + 1] = { species = "MEW", level = 5, moves = { moves[index] } }
    end
    local party = {}
    for _ = 1, 3 do
      party[#party + 1] = { species = "SMEARGLE", level = 100, moves = { "SPLASH", "VITAL_THROW" } }
    end
    scenarios[#scenarios + 1] = {
      name = "foe:" .. table.concat(batch, ","),
      format = "trainer",
      party = party,
      foes = foes,
      plan = {},
      expectFoe = batch,
      ending = "cycle",
    }
  end
  return scenarios
end

-- Double battles: two users run three census moves each against two
-- bulky trainer foes, then finish both foes with a level-scaled one-hit
-- knock-out. Ally-range moves address the partner.
---@param moves string[]
---@param ranges table<string, integer> native range by move
---@return table[]
local function doubleScenarios(moves, ranges)
  local scenarios = {}
  for first = 1, #moves, 6 do
    local batch, plan = {}, {}
    local party = {
      { species = "SMEARGLE", level = 100, moves = {} },
      { species = "SMEARGLE", level = 100, moves = {} },
    }
    for index = first, math.min(first + 5, #moves) do
      local move = moves[index]
      local user = (index - first) % 2 + 1
      batch[#batch + 1] = move
      party[user].moves[#party[user].moves + 1] = move
      plan[#plan + 1] = { user = user, move = move }
    end
    -- Fake Out only runs on its user's first turn out, and sleeping
    -- moves fail against already-statused foes: both lead their user's
    -- steps so the flinch lands before any other step advances that
    -- user's turn count and sleep lands before another status can
    -- block it.
    local led, rest = {}, {}
    for _, step in ipairs(plan) do
      if step.move == "FAKE_OUT" or SLEEP_LEADS[step.move] == true then
        led[#led + 1] = step
      else
        rest[#rest + 1] = step
      end
    end
    plan = {}
    for _, step in ipairs(led) do
      plan[#plan + 1] = step
    end
    for _, step in ipairs(rest) do
      plan[#plan + 1] = step
    end
    local allyTarget = {}
    for _, move in ipairs(batch) do
      allyTarget[move] = ALLY_RANGES[ranges[move]] == true
    end
    -- The finisher is Perish Song, appended once per user: its
    -- countdown faints both foes together with no accuracy roll and
    -- no finite-PP dependence, unlike repeated one-hit rolls.
    -- Reserves stand behind the users because the countdown faints
    -- them too; the battle is already won by then either way.
    for _, user in ipairs(party) do
      local hasFinisher = false
      for _, move in ipairs(user.moves) do
        hasFinisher = hasFinisher or move == "PERISH_SONG"
      end
      if not hasFinisher then
        user.moves[#user.moves + 1] = "PERISH_SONG"
      end
    end
    party[#party + 1] = { species = "SMEARGLE", level = 100, moves = { "SPLASH" } }
    party[#party + 1] = { species = "SMEARGLE", level = 100, moves = { "SPLASH" } }
    scenarios[#scenarios + 1] = {
      name = "double:" .. table.concat(batch, ","),
      format = "double",
      party = party,
      -- Level-100 foes outlast the whole census batch: focused
      -- 2-5-strike and fixed-damage moves can drop a frailer foe
      -- mid-batch and strand later single-target moves, while the
      -- filler never threatens the users in return.
      foes = {
        { species = "MEW", level = 100, moves = { FOE_FILLER } },
        { species = "MEW", level = 100, moves = { FOE_FILLER } },
      },
      plan = plan,
      expect = batch,
      allyTarget = allyTarget,
      ending = "finisher",
      finisher = "PERISH_SONG",
    }
  end
  return scenarios
end

-- Greedy cover of every native task kind the moves' compiled programs
-- declare: the declared target set derives from the complete move
-- inventory (not only the plain batch), while the representative
-- moves the opponent-side and double passes actually run are greedy
-- picks from the plain subset -- overridden moves need their setups
-- to execute at all, so forcing one into a default foe/double batch
-- would strand its siblings. The cover is only the initial plan:
-- actual executed task kinds are accounted per context from the
-- scenarios themselves, and kinds no selected scenario constructs
-- stay reported gaps rather than claimed coverage.
---@param cacheFs table
---@param moves string[] complete move inventory (declared-kind source)
---@param eligible string[] moves the foe/double passes may run without setup
---@return string[] chosen representative moves
---@return table<string, boolean> declared task kinds across the whole inventory
local function taskKindCover(cacheFs, moves, eligible)
  local kindsByMove = {}
  local declared = {}
  for _, move in ipairs(moves) do
    local effect = assert(BattlePresentationCache.loadEffect(cacheFs, move), move .. " has a staged effect")
    local kinds = {}
    for _, kind in ipairs(effect.program.taskKinds or {}) do
      kinds[kind] = true
      declared[kind] = true
    end
    kindsByMove[move] = kinds
  end
  local uncovered = {}
  for _, kind in pairs(declared) do
    uncovered[kind] = true
  end
  local chosen = {}
  while next(uncovered) ~= nil do
    local best, bestCount = nil, 0
    for _, move in ipairs(eligible) do
      local count = 0
      for kind in pairs(kindsByMove[move]) do
        if uncovered[kind] then
          count = count + 1
        end
      end
      if count > bestCount then
        best, bestCount = move, count
      end
    end
    if best == nil then
      -- Remaining declared kinds belong only to setup-dependent
      -- moves: they stay uncovered-by-plan and report as gaps.
      break
    end
    chosen[#chosen + 1] = best
    for kind in pairs(kindsByMove[best]) do
      uncovered[kind] = nil
    end
  end
  return chosen, declared
end

---------------------------------------------------------------------------
-- Census
---------------------------------------------------------------------------

local function readyVersions()
  local versions = {}
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      versions[#versions + 1] = versionId
    end
  end
  return versions
end

-- The census plan: every move on the player side, plus representative
-- opponent-side and double-battle passes over a task-kind cover and
-- every move whose range changes in a double battle.
local function censusScenarios(arena, cacheFs)
  local moves = semanticRoots("move")
  local catalog = arena.runtime.monService:catalog()
  local known = {}
  for _, move in ipairs(moves) do
    known[move] = true
  end
  for _, registry in ipairs({ OVERRIDES, ALONE, SINGLES_SKIP }) do
    for move in pairs(registry) do
      assert(known[move], "census setup names a canonical move: " .. move)
    end
  end
  local plain, ranges = {}, {}
  for _, move in ipairs(moves) do
    ranges[move] = catalog:move(move).range
    if OVERRIDES[move] == nil and not ALONE[move] then
      plain[#plain + 1] = move
    end
  end
  local cover, declaredKinds = taskKindCover(cacheFs, moves, plain)
  local doubles, seen = {}, {}
  for _, move in ipairs(cover) do
    doubles[#doubles + 1] = move
    seen[move] = true
  end
  for _, move in ipairs(plain) do
    if DOUBLES_RANGES[ranges[move]] ~= nil and not seen[move] then
      doubles[#doubles + 1] = move
    end
  end
  local scenarios = {}
  for _, list in ipairs({ playerScenarios(moves), foeScenarios(cover), doubleScenarios(doubles, ranges) }) do
    for _, scenario in ipairs(list) do
      if filtered(scenario.name) and (LIMIT == nil or #scenarios < LIMIT) then
        scenarios[#scenarios + 1] = scenario
      end
    end
  end
  return scenarios, moves, cover, doubles, declaredKinds
end

-- Runs the whole census for one version. The arena is disposed on
-- every path out of the run — scenario failures, a broken-arena
-- reboot, harness errors — and a failed reboot ends the version's run
-- as a recorded failure instead of escaping the census.
---@param versionId string
---@return table report
local function runVersion(versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local report = {
    versionId = versionId,
    scenarios = 0,
    failures = {},
    gaps = {},
    retried = {},
    credited = {},
    completedRoots = {},
    taskKinds = {},
    taskKindsByContext = { player = {}, foe = {}, double = {} },
    frames = 0,
    started = love.timer.getTime(),
  }
  local arena = nil
  local ok, err = pcall(function()
    arena = Harness.Arena.boot(versionId, cacheFs)
    local scenarios, moves, cover, doubles, declaredKinds = censusScenarios(arena, cacheFs)
    Assert.isTrue(#scenarios > 0, "the census selection names at least one scenario: " .. tostring(FILTER))
    report.cover, report.doubles = #cover, #doubles
    report.moves = moves
    report.declaredKinds = declaredKinds
    local index = 0
    while index < #scenarios do
      index = index + 1
      local scenario = scenarios[index]
      local obs = Harness.runScenario(arena, scenario)
      report.scenarios = report.scenarios + 1
      for _, failure in ipairs(obs.failures) do
        report.failures[#report.failures + 1] = versionId .. " " .. scenario.name .. ": " .. failure
      end
      for _, key in ipairs(obs.gaps or {}) do
        report.gaps[#report.gaps + 1] = "foe-side " .. key .. " (" .. scenario.name .. ")"
      end
      for _, key in ipairs(obs.retry or {}) do
        report.retried[#report.retried + 1] = key
        scenarios[#scenarios + 1] = aloneScenario(key, "player-retry:")
      end
      for key in pairs(obs.completedRoots) do
        report.completedRoots[key] = true
      end
      for key in pairs(obs.credited) do
        report.credited[key] = true
      end
      local context = scenario.format == "trainer" and "foe"
        or scenario.format == "double" and "double"
        or "player"
      for kind, count in pairs(obs.taskKinds) do
        report.taskKinds[kind] = (report.taskKinds[kind] or 0) + count
        report.taskKindsByContext[context][kind] = true
      end
      collectgarbage("collect")
      emit(
        string.format(
          "census %s %d/%d %s: %d failures, %.1fs, %d ticks, %.0f MiB Lua heap, %.0f MiB resident%s, seed %d",
          versionId,
          index,
          #scenarios,
          scenario.name,
          #obs.failures,
          obs.seconds,
          obs.tick,
          collectgarbage("count") / 1024,
          residentMiB(),
          obs.retry ~= nil and (", retrying alone: " .. table.concat(obs.retry, ",")) or "",
          obs.seed
        )
      )
      for _, failure in ipairs(obs.failures) do
        emit("  " .. failure)
      end
      if obs.broken then
        report.frames = report.frames + arena.frames
        local disposeOk, disposeErr = pcall(arena.dispose, arena)
        arena = nil
        if not disposeOk then
          report.failures[#report.failures + 1] = versionId
            .. " "
            .. scenario.name
            .. ": arena disposal failed: "
            .. tostring(disposeErr)
        end
        arena = Harness.Arena.boot(versionId, cacheFs)
      end
    end
  end)
  if arena ~= nil then
    report.frames = report.frames + arena.frames
    local disposeOk, disposeErr = pcall(arena.dispose, arena)
    arena = nil
    if not disposeOk then
      report.failures[#report.failures + 1] = versionId .. " arena disposal failed: " .. tostring(disposeErr)
    end
  end
  if not ok then
    report.failures[#report.failures + 1] = versionId .. " harness raised: " .. tostring(err)
  end
  report.seconds = love.timer.getTime() - report.started
  -- Coverage authority is the credited-action set: a move counts
  -- only when its own selected producer execution completed under
  -- its exact event/action/actor identity somewhere in the run.
  -- Literal completed roots (ancillary playback included) and
  -- actually-constructed task kinds are reported separately below
  -- and never laundered into credited moves.
  if (FILTER == nil or FILTER == "") and report.moves ~= nil then
    for _, key in ipairs(report.moves) do
      if not report.credited[key] then
        report.failures[#report.failures + 1] = versionId .. " coverage: " .. key .. " never completed a credited execution"
      end
    end
    -- Declared task kinds no foe-side or doubles scenario actually
    -- constructed stay explicit gaps: the greedy cover planned them,
    -- but planned is not executed.
    if report.declaredKinds ~= nil then
      local unresolved = {}
      for kind in pairs(report.declaredKinds) do
        if not report.taskKindsByContext.foe[kind] then
          unresolved[#unresolved + 1] = "foe-side task kind never executed: " .. kind
        end
        if not report.taskKindsByContext.double[kind] then
          unresolved[#unresolved + 1] = "doubles task kind never executed: " .. kind
        end
      end
      table.sort(unresolved)
      for _, gap in ipairs(unresolved) do
        report.gaps[#report.gaps + 1] = gap
      end
    end
  end
  return report
end

function T.every_move_executes_and_renders()
  local versions = readyVersions()
  Assert.isTrue(#versions > 0, "the census needs a ready version with its complete derived cache")
  Harness.Probe.install()
  local reports = {}
  local ok, err = pcall(function()
    for _, versionId in ipairs(versions) do
      reports[#reports + 1] = runVersion(versionId)
    end
  end)
  Harness.Probe.uninstall()
  if not ok then
    error(err, 0)
  end
  local failures = {}
  for _, report in ipairs(reports) do
    local completed, credited, kinds = 0, 0, 0
    for _ in pairs(report.completedRoots) do
      completed = completed + 1
    end
    for _ in pairs(report.credited) do
      credited = credited + 1
    end
    for _ in pairs(report.taskKinds) do
      kinds = kinds + 1
    end
    print(
      string.format(
        "census %s: %d scenarios (%d-move task-kind cover, %d doubles moves), %d moves credited, %d animation roots completed literally, %d task kinds, %d frames, %d failures, %d gaps, %d batch retries, %.0fs",
        report.versionId,
        report.scenarios,
        report.cover or 0,
        report.doubles or 0,
        credited,
        completed,
        kinds,
        report.frames,
        #report.failures,
        #report.gaps,
        #report.retried,
        report.seconds
      )
    )
    -- Limitation, stated plainly: non-move roots are compiled by the
    -- closure census but only played when a battle reaches them;
    -- this suite credits no direct playback for roots no scenario
    -- reached.
    local unreached = {}
    for _, key in ipairs(semanticRoots("battle-animation")) do
      if not report.completedRoots[key] then
        unreached[#unreached + 1] = key
      end
    end
    if #unreached > 0 then
      print(
        "  limitation: "
          .. #unreached
          .. " non-move animation roots never played by a census scenario: "
          .. table.concat(unreached, ",")
      )
    end
    for _, gap in ipairs(report.gaps) do
      print("  gap: " .. gap)
    end
    for _, key in ipairs(report.retried) do
      print("  batch retry: " .. key)
    end
    for _, failure in ipairs(report.failures) do
      failures[#failures + 1] = failure
    end
  end
  Assert.equal(#failures, 0, "battle move census failures:\n" .. table.concat(failures, "\n"))
end

local suite = GraphicsSmoke.suite(T, {
  capabilities = { "graphics", "rom_dump", "complete_derived_cache" },
  tags = { "census", "battle" },
})
suite.metadata.fullCorpus = true
-- Battle effects compile on demand per semantic root, outside the
-- complete closure: the census stages every root it can reach.
local derivedAssets = {
  "complete",
  "field-runtime",
  "battle-presentation:global",
  "battle-scene:building_1/building/day",
  "battle-trainer-picture:back-PKMN_TRAINER_ETHAN",
  "battle-trainer-picture:front-BUG_CATCHER",
  "battle-ball:POKE_BALL",
}
for _, root in ipairs(BattleAnimationSources.listSemanticRoots()) do
  derivedAssets[#derivedAssets + 1] = "battle-effect:" .. root.key
end
suite.metadata.derivedAssets = derivedAssets
return suite
