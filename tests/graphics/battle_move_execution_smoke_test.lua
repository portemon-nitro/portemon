-- Representative presented-battle smoke: a few moves of each shape run
-- through the production battle runtime and the presented battle
-- envelope of one booted FieldState arena, with every source tick
-- drawn into a native-resolution offscreen canvas. The player batch
-- proves the scripted moves executed on the intended actor and their
-- animations completed, every admitted occurrence retired, drawable
-- particle systems reached primitives, nothing transient survived
-- into the next decision, and the particle move (EMBER) changed real
-- canvas pixels while its animation ran. Opponent-side strikes are
-- covered by the presented field-integration journeys and doubles by
-- the synthetic screen batch suite; neither needs a second full
-- arena boot here.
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

-- Pixel evidence for the particle move: while no animation is live
-- the readable canvas refreshes the baseline idle frame; while EMBER
-- runs, sampled canvas bytes are compared against that baseline. A
-- completion with no pixel change means the credited animation never
-- reached the canvas.
local function emberPixelHook(arena, obs)
  local emberLive = false
  for _, occurrence in ipairs(obs.occurrences) do
    if occurrence.key == "EMBER" and occurrence.phase == nil then
      emberLive = true
    end
  end
  if not emberLive then
    if not obs.emberSeen then
      obs.pixelBaseline = arena.canvas:newImageData():getString()
    end
    return
  end
  obs.emberSeen = true
  if obs.pixelBaseline == nil then
    return
  end
  local data = arena.canvas:newImageData():getString()
  local baseline = obs.pixelBaseline
  local diff = 0
  for index = 1, #data, 16 do
    if data:byte(index) ~= baseline:byte(index) then
      diff = diff + 1
    end
  end
  if diff > (obs.pixelDiff or 0) then
    obs.pixelDiff = diff
  end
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
    frameHook = emberPixelHook,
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
---@return string[] smokeMoves
local function smokeScenarios(arena)
  local catalog = arena.runtime.monService:catalog()
  for _, move in ipairs(PLAYER_MOVES) do
    assert(catalog:move(move), "the smoke names a catalog move: " .. move)
  end
  return { playerScenario(PLAYER_MOVES) }, PLAYER_MOVES
end

-- Runs every smoke scenario for one version. The arena is disposed on
-- every path out of the run: scenario failures, a broken arena reboot,
-- and harness errors alike.
---@param versionId string
---@return string[] failures every failure with version and scenario provenance
local function runVersion(versionId)
  local cacheFs = GeneratedCacheFixture.reader(versionId)
  local failures = {}
  local completed = {}
  local arena = nil
  local ok, err = pcall(function()
    arena = Harness.Arena.boot(versionId, cacheFs)
    local scenarios, smokeMoves = smokeScenarios(arena)
    for _, scenario in ipairs(scenarios) do
      local obs = Harness.runScenario(arena, scenario)
      for _, failure in ipairs(obs.failures) do
        failures[#failures + 1] = versionId .. " " .. scenario.name .. ": " .. failure
      end
      if (obs.pixelDiff or 0) <= 32 then
        failures[#failures + 1] = versionId
          .. " "
          .. scenario.name
          .. ": EMBER changed "
          .. tostring(obs.pixelDiff or 0)
          .. " sampled canvas bytes while live (expected a rendered particle strike)"
      end
      for _, occurrence in ipairs(obs.occurrences) do
        if occurrence.phase == "complete" then
          completed[occurrence.key] = true
        end
      end
      for key in pairs(Harness.CALLS_WITHOUT_OWN_ROOT) do
        if Harness.completedCount(obs, key) > 0 then
          completed[key] = true
        end
      end
      collectgarbage("collect")
      if obs.broken then
        local disposeOk, disposeErr = pcall(arena.dispose, arena)
        if not disposeOk then
          failures[#failures + 1] = versionId
            .. " "
            .. scenario.name
            .. ": arena disposal failed: "
            .. tostring(disposeErr)
        end
        arena = Harness.Arena.boot(versionId, cacheFs)
      end
    end
    for _, key in ipairs(smokeMoves) do
      if not completed[key] then
        failures[#failures + 1] = versionId .. " coverage: " .. key .. " never completed its animation"
      end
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
