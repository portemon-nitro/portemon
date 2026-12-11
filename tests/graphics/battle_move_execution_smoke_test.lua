-- Representative presented-battle smoke: a few moves of each shape run
-- through the production battle runtime and the presented battle
-- envelope of one booted FieldState arena, with every source tick
-- drawn into a native-resolution offscreen canvas. The player batch
-- proves the scripted moves executed on the intended actor and their
-- exact execution moments completed, every admitted occurrence
-- retired, drawable particle systems reached primitives, and nothing
-- transient survived into the next decision. Opponent-side strikes
-- are covered by the presented field-integration journeys and doubles
-- by the synthetic screen batch suite; neither needs a second full
-- arena boot here. Pixel-level proof for specific effects lives with
-- the controlled source-effect pixel suites, not a whole-canvas diff
-- here.
--
-- Exhaustive per-move proof stays with the manual census gate:
-- tests/graphics/battle_move_execution_census_test.lua runs every
-- move through this same harness, and
-- tests/rom/battle_effect_closure_census_test.lua compiles every
-- semantic root. This smoke exists only for inexpensive composed
-- presented-path coverage during routine development.

local Assert = require("tests.support.Assert")
local BattleMoveExecutionHarness = require("tests.support.BattleMoveExecutionHarness")
local GameVersion = require("romdump.src.source.GameVersion")
local GeneratedCacheFixture = require("tests.support.GeneratedCacheFixture")
local GraphicsSmoke = require("tests.support.GraphicsSmoke")
local RomImporter = require("romdump.src.source.RomImporter")

local T = {}

local Harness = BattleMoveExecutionHarness

-- The representative shapes: a plain strike, a particle strike and a
-- stat-drop status move. Every executed route is staged in the suite
-- metadata.
local PLAYER_MOVES = { "TACKLE", "EMBER", "GROWL" }

-- Default battlers. A level-100 user never gains experience (no learn
-- or evolution detours); the pure-Psychic foe is immune to no move type
-- and its Synchronize only mirrors status back.
local DEFAULT_USER = { species = "SMEARGLE", level = 100 }
local DEFAULT_FOE = { species = "MEW", level = 100 }
local FOE_FILLER = "SPLASH"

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

-- Player-side wild battle: the representative moves run batched on one
-- level-100 user (it never gains experience, so no learn or evolution
-- detours) against a filler-only foe, and the battle ends with a flight
-- attempt from the Smoke Ball holder.
---@param moves string[]
---@return table scenario
local function playerScenario(moves)
  local plan = {}
  for index, move in ipairs(moves) do
    plan[index] = { user = 1, move = move }
  end
  return {
    name = "player:" .. table.concat(moves, ","),
    format = "single",
    party = { patched(DEFAULT_USER, { item = "SMOKE_BALL", moves = moves }) },
    foes = { patched(DEFAULT_FOE, { moves = { FOE_FILLER } }) },
    plan = plan,
    expect = moves,
    ending = "run",
  }
end

local function readyVersion()
  for _, versionId in ipairs(GameVersion.ORDER) do
    if RomImporter.isReady(versionId) and GeneratedCacheFixture.isPrepared(versionId) then
      return versionId
    end
  end
  return nil
end

---@param arena table
---@return table[] scenarios
local function smokeScenarios(arena)
  local catalog = arena.runtime.monService:catalog()
  for _, move in ipairs(PLAYER_MOVES) do
    assert(catalog:move(move), "the smoke names a catalog move: " .. move)
  end
  return { playerScenario(PLAYER_MOVES) }
end

-- Runs the smoke scenario for one version on one arena. The single
-- scenario needs no reboot machinery: a broken arena records its
-- failures and the arena still disposes on every path out.
---@param versionId string
---@return string[] failures every failure with version and scenario provenance
local function runVersion(versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local failures = {}
  local arena = nil
  local ok, err = pcall(function()
    arena = Harness.Arena.boot(versionId, cacheFs)
    local scenarios = smokeScenarios(arena)
    for _, scenario in ipairs(scenarios) do
      local obs = Harness.runScenario(arena, scenario)
      for _, failure in ipairs(obs.failures) do
        failures[#failures + 1] = versionId .. " " .. scenario.name .. ": " .. failure
      end
      collectgarbage("collect")
    end
  end)
  if arena ~= nil then
    local disposeOk, disposeErr = pcall(arena.dispose, arena)
    arena = nil
    if not disposeOk then
      failures[#failures + 1] = versionId .. " arena disposal failed: " .. tostring(disposeErr)
    end
  end
  if not ok then
    failures[#failures + 1] = versionId .. " harness raised: " .. tostring(err)
  end
  return failures
end

function T.representative_moves_execute_and_render()
  local versionId = assert(readyVersion(), "the smoke needs a ready version with its derived cache")
  Harness.Probe.install()
  local ok, failures = pcall(runVersion, versionId)
  Harness.Probe.uninstall()
  if not ok then
    error(failures, 0)
  end
  Assert.equal(#failures, 0, "presented battle smoke failures:\n" .. table.concat(failures, "\n"))
end

local suite = GraphicsSmoke.suite(T, {
  capabilities = { "graphics", "rom_dump", "derived_assets" },
  tags = { "battle", "animation" },
})
suite.metadata.derivedAssets = {
  "field-runtime",
  "battle-presentation:global",
  "battle-scene:building_1/building/day",
  "battle-trainer-picture:back-PKMN_TRAINER_ETHAN",
  "battle-ball:POKE_BALL",
  "mon-catalog:global",
  "map-data:61",
  "map:61",
  "mon-portrait-page:128",
  "mon-portrait-page:190",
  "mon-icon-page:17",
  "mon-icon-page:25",
  "audio-bank:702",
  "audio-bank:720",
  "audio-bank:721",
  "audio-bank:751",
  "audio-bank:1",
  "audio-bank:10",
  -- The send-out cries: Smeargle (235) for the batch user, Mew (151)
  -- for the default foe.
  "audio-bank:235",
  "audio-bank:151",
  -- Every executed route stages its program: the player batch
  -- (TACKLE, EMBER, GROWL, the SPLASH filler) plus the stat-drop
  -- feedback root GROWL raises.
  "battle-effect:TACKLE",
  "battle-effect:EMBER",
  "battle-effect:GROWL",
  "battle-effect:SPLASH",
  "battle-effect:BATTLE_ANIMATION_STAT_DROP",
}
return suite
