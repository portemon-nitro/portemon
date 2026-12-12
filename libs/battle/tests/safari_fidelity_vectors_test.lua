-- Source-derived Safari battle vectors: the thirteen native catch-rate
-- stage pairs scaling the species rate, the shake threshold each stage
-- stages at full health, and the thirteen flee-rate pairs scaling the
-- species marsh rate against a modulo-0xFF roll. Expected pairs are
-- transcribed from the native tables (the catch stages beside the
-- safari ball calculation and the flee pairs in the opponent
-- controller data); the integer arithmetic around them is the shared
-- native catch law both sides already implement.

local Assert = require("tests.support.Assert")
local Capture = require("libs.battle.src.gen4.Capture")
local CaptureContext = require("libs.battle.src.gen4.CaptureContext")
local CaptureFormats = require("libs.battle.src.gen4.formats.CaptureFormats")
local HgssOpponentControllers = require("libs.hgss.src.battle.HgssOpponentControllers")

local T = {}

-- Native numerator/denominator pairs for catch stages 0..12 and flee
-- stages 0..12 (the two tables carry the same thirteen pairs).
local STAGE_PAIRS = {
  { 10, 40 },
  { 10, 35 },
  { 10, 30 },
  { 10, 25 },
  { 10, 20 },
  { 10, 15 },
  { 10, 10 },
  { 15, 10 },
  { 20, 10 },
  { 25, 10 },
  { 30, 10 },
  { 35, 10 },
  { 40, 10 },
}

---@param value integer fixed draw every check spends
---@return table stream recording its draws
local function fixedStream(value)
  local used = 0
  return {
    nextU16 = function(self, label, cause)
      assert(self ~= nil and type(label) == "string" and type(cause) == "table", "shake draws are labeled")
      used = used + 1
      return value
    end,
    capture = function()
      return { used = used }
    end,
  }
end

---@param stage integer safari catch-rate stage 0..12
---@return table target facts at full health
local function targetFacts()
  return {
    catchRate = 45,
    maxHp = 100,
    hp = 100,
    status = "healthy",
    species = "PIKACHU",
    types = { "electric" },
    level = 20,
    weight = 60,
    baseSpeed = 90,
    gender = "male",
  }
end

---@param stage integer safari catch-rate stage 0..12
---@return table staged safari ball context
local function safariContext(stage)
  return CaptureContext.forBall("SAFARI_BALL", targetFacts(), {
    mode = "safari",
    turns = 0,
    pokedexCaught = false,
    attackerLevel = 20,
    attackerSpecies = "PIDGEY",
    attackerGender = "female",
    method = "land",
    fished = false,
    timeOfDay = "day",
    inCave = false,
    backdrop = "field",
    safariBalls = 30,
    safariCatchRateStage = stage,
  })
end

-- The native shake threshold law over staged odds.
---@param odds integer
---@return integer
local function expectedThreshold(odds)
  if odds <= 0 then
    return 0
  end
  local inner = math.floor(0xFF0000 / odds)
  local first = math.floor(math.sqrt(inner))
  local second = math.floor(math.sqrt(first))
  return math.floor(0xFFFF0 / second)
end

-- Every catch stage scales the species rate by its native pair before
-- the safari ball's 15/10 multiplier and the full-health third, so the
-- staged odds for a rate-45 target are pinned stage by stage.
function T.catch_stage_pairs_stage_the_native_odds_and_thresholds()
  for stage = 0, 12 do
    local pair = STAGE_PAIRS[stage + 1]
    local stagedRate = math.floor(pair[1] * 45 / pair[2])
    local expectedOdds = math.floor(math.floor(stagedRate * 15 / 10) / 3)
    local calculation = Capture.calculate({}, safariContext(stage), fixedStream(65535))
    Assert.equal(calculation.odds, expectedOdds, "catch stage " .. stage .. " stages its native odds")
    Assert.equal(
      calculation.threshold,
      expectedThreshold(expectedOdds),
      "catch stage " .. stage .. " stages its native shake threshold"
    )
    Assert.isFalse(calculation.success, "a maximum draw breaks free at catch stage " .. stage)
  end
end

-- The threshold is the boundary at the opening, middle, and closing
-- stages: a draw at the threshold breaks free before any visible
-- shake, a draw below it passes every check and lands the catch.
function T.catch_stage_threshold_boundaries_decide_the_first_shake()
  for _, stage in ipairs({ 0, 6, 12 }) do
    local pair = STAGE_PAIRS[stage + 1]
    local stagedRate = math.floor(pair[1] * 45 / pair[2])
    local threshold = expectedThreshold(math.floor(math.floor(stagedRate * 15 / 10) / 3))
    local broke = Capture.calculate({}, safariContext(stage), fixedStream(threshold))
    Assert.isFalse(broke.success, "stage " .. stage .. " breaks free at its threshold")
    Assert.equal(broke.shakes, 0, "stage " .. stage .. " shows no shake at its threshold")
    local landed = Capture.calculate({}, safariContext(stage), fixedStream(threshold - 1))
    Assert.isTrue(landed.success, "stage " .. stage .. " catches below its threshold")
    Assert.equal(landed.shakes, 3, "stage " .. stage .. " shows three shakes on the catch")
  end
end

-- The flee roll scales the species marsh rate by the stage pair with
-- integer division and flees when the draw modulo 0xFF does not exceed
-- the scaled chance: the boundary draw itself flees at every stage
-- whose chance fits the roll, and one past it does not.
function T.flee_stage_pairs_scale_the_marsh_rate()
  for stage = 0, 12 do
    local pair = STAGE_PAIRS[stage + 1]
    local chance = math.floor(pair[1] * 200 / pair[2])
    Assert.isTrue(
      HgssOpponentControllers.safariFoeFlees(stage, 200, chance % 0xFF),
      "flee stage " .. stage .. " flees at its scaled chance"
    )
    if chance + 1 < 0xFF then
      Assert.isFalse(
        HgssOpponentControllers.safariFoeFlees(stage, 200, chance + 1),
        "flee stage " .. stage .. " stays at one past its scaled chance"
      )
    end
  end
  Assert.isTrue(
    HgssOpponentControllers.safariFoeFlees(12, 255, 254),
    "the closing flee stage flees on every residue at full marsh rate"
  )
  Assert.isFalse(
    HgssOpponentControllers.safariFoeFlees(0, 0, 1),
    "a zero marsh rate stays at any nonzero residue"
  )
  Assert.isTrue(HgssOpponentControllers.safariFoeFlees(0, 0, 0), "a zero chance flees only on residue zero")
end

-- Safari battles open on the native stage state: catch stage six with
-- six run attempts before any bait or rock lands.
function T.safari_battles_open_at_the_native_stage_state()
  Assert.deepEqual(
    CaptureFormats.initialState("safari"),
    { safariCatchRateStage = 6, safariRunAttempts = 6 },
    "safari battles open at catch stage six with six run attempts"
  )
end

return { tests = T }
