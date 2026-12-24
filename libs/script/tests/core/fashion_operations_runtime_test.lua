-- Fashion Case inventory operations execute through the injected
-- Fashion Case service in node order: mutations delegate once with
-- evaluated operands, boolean queries write 1 or 0, random gift and
-- backdrop draws publish the service result, and every operation
-- completes in the same tick (OUTCOME_CONTINUE, never a block).
-- Source commands: ScrCmd_GiveAccessory, ScrCmd_CanGiveAccessory,
-- ScrCmd_HasAccessoryCount, ScrCmd_GiveContestBackground,
-- ScrCmd_HasWallpaper, ScrCmd_TakeFashionAccessory,
-- ScrCmd_GetRandomGivableAccessory, ScrCmd_GetRandomGiftAccessory,
-- ScrCmd_CheckGiftAccessoriesFull, ScrCmd_GetRandomMissingBackdrop,
-- ScrCmd_CheckHasAllBackdrops, and ScrCmd_RandomChance
-- (src/scrcmd_c.c). The accessory name-buffer text family is covered
-- by libs/hgss/tests/script_dialogue_host_test.lua.

local Assert = require("tests.support.Assert")
local Runtime = require("libs.script.src.Runtime")
local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")
local Compiler = require("libs.script.src.Compiler")
local Dsl = require("libs.script.src.Dsl")

local T = {}

local function harness()
  local values = { [0x8000] = 7, [0x8001] = 2 }
  local calls = {}
  local rolls = { 30, 80 }
  local run = {
    instance = { scriptId = "common.fashion_case", trigger = {}, textArgs = {} },
    services = {
      world = {
        getVar = function(_, id)
          return values[id]
        end,
        setVar = function(_, id, value)
          values[id] = value
        end,
        rng = {
          nextInt = function(_, maxExclusive)
            calls[#calls + 1] = { "nextInt", maxExclusive }
            return table.remove(rolls, 1) or 0
          end,
        },
      },
      fashionCase = {
        giveAccessory = function(_, accessory, quantity)
          calls[#calls + 1] = { "giveAccessory", accessory, quantity }
        end,
        canGiveAccessory = function(_, accessory, quantity)
          calls[#calls + 1] = { "canGiveAccessory", accessory, quantity }
          return true
        end,
        hasAccessoryCount = function(_, accessory, quantity)
          calls[#calls + 1] = { "hasAccessoryCount", accessory, quantity }
          return false
        end,
        giveContestBackground = function(_, background)
          calls[#calls + 1] = { "giveContestBackground", background }
        end,
        hasWallpaper = function(_, background)
          calls[#calls + 1] = { "hasWallpaper", background }
          return true
        end,
        takeAccessory = function(_, accessory, quantity)
          calls[#calls + 1] = { "takeAccessory", accessory, quantity }
        end,
        getRandomGivableAccessory = function(_, rng)
          local roll = rng:nextInt(100)
          calls[#calls + 1] = { "getRandomGivableAccessory", roll }
          return 42
        end,
        giftAccessoriesFull = function(_)
          calls[#calls + 1] = { "giftAccessoriesFull" }
          return false
        end,
        getRandomGiftAccessory = function(_, rng)
          local roll = rng:nextInt(100)
          calls[#calls + 1] = { "getRandomGiftAccessory", roll }
          return 9
        end,
        hasAllBackdrops = function(_)
          calls[#calls + 1] = { "hasAllBackdrops" }
          return true
        end,
        getRandomMissingBackdrop = function(_, rng)
          local roll = rng:nextInt(18)
          calls[#calls + 1] = { "getRandomMissingBackdrop", roll }
          return 3
        end,
      },
    },
    semantics = RuntimeValues,
    scheduler = {
      createTask = function(_, ...)
        calls[#calls + 1] = { "createTask", ... }
        return "task:unexpected"
      end,
    },
    tick = 1,
    input = {},
  }
  return run, values, calls
end

local function var(id)
  return { value = "var", id = id }
end

function T.fashion_inventory_operations_delegate_in_order_and_write_results()
  local run, values, calls = harness()
  local nodes = {
    { op = "give_accessory", accessory = var(0x8000), quantity = var(0x8001) },
    { op = "can_give_accessory", accessory = 7, quantity = 1, result = var(0x8002) },
    { op = "has_accessory_count", accessory = 7, quantity = 5, result = var(0x8003) },
    { op = "take_fashion_accessory", accessory = 7, quantity = 1 },
    { op = "give_contest_background", background = 4 },
    { op = "has_wallpaper", background = 4, result = var(0x8004) },
  }
  for _, node in ipairs(nodes) do
    Assert.equal(
      Runtime.executeNode(node, run),
      Runtime.OUTCOME_CONTINUE,
      node.op .. " completes in the same tick without blocking"
    )
  end
  Assert.equal(values[0x8002], 1, "can-give publishes source TRUE as 1")
  Assert.equal(values[0x8003], 0, "has-count publishes source FALSE as 0")
  Assert.equal(values[0x8004], 1, "has-wallpaper publishes source TRUE as 1")
  Assert.deepEqual(calls, {
    { "giveAccessory", 7, 2 },
    { "canGiveAccessory", 7, 1 },
    { "hasAccessoryCount", 7, 5 },
    { "takeAccessory", 7, 1 },
    { "giveContestBackground", 4 },
    { "hasWallpaper", 4 },
  }, "the service sees exactly one call per node, in source order, with evaluated operands")
end

function T.fashion_random_operations_publish_service_results_through_the_world_rng()
  local run, values, calls = harness()
  local nodes = {
    { op = "get_random_givable_accessory", result = var(0x8010) },
    { op = "check_gift_accessories_full", result = var(0x8011) },
    { op = "get_random_gift_accessory", result = var(0x8012) },
    { op = "check_has_all_backdrops", result = var(0x8013) },
    { op = "get_random_missing_backdrop", result = var(0x8014) },
  }
  for _, node in ipairs(nodes) do
    Assert.equal(Runtime.executeNode(node, run), Runtime.OUTCOME_CONTINUE, node.op .. " never blocks")
  end
  Assert.equal(values[0x8010], 42, "the givable draw publishes the service result")
  Assert.equal(values[0x8011], 0, "gift-full publishes source FALSE as 0")
  Assert.equal(values[0x8012], 9, "the gift draw publishes the service result")
  Assert.equal(values[0x8013], 1, "has-all-backdrops publishes source TRUE as 1")
  Assert.equal(values[0x8014], 3, "the missing-backdrop draw publishes the service result")
  Assert.deepEqual(calls, {
    { "nextInt", 100 },
    { "getRandomGivableAccessory", 30 },
    { "giftAccessoriesFull" },
    { "nextInt", 100 },
    { "getRandomGiftAccessory", 80 },
    { "hasAllBackdrops" },
    { "nextInt", 18 },
    { "getRandomMissingBackdrop", 0 },
  }, "random draws consume the world RNG in node order before delegating")
end

function T.random_chance_writes_the_clamped_modulo_verdict()
  local run, values = harness()
  Assert.equal(
    Runtime.executeNode({ op = "random_chance", chance = 50, result = var(0x8020) }, run),
    Runtime.OUTCOME_CONTINUE
  )
  Assert.equal(values[0x8020], 1, "a roll at most the chance limit writes 1")
  Assert.equal(
    Runtime.executeNode({ op = "random_chance", chance = 150, result = var(0x8021) }, run),
    Runtime.OUTCOME_CONTINUE
  )
  Assert.equal(values[0x8021], 1, "the chance limit clamps at 100, so every roll writes 1")
end

function T.fashion_operations_fault_without_the_live_service()
  local run = harness()
  run.services.fashionCase = nil
  local err = Assert.throws(function()
    Runtime.executeNode({ op = "give_accessory", accessory = 1, quantity = 1 }, run)
  end, "inventory work without the Fashion Case service faults instead of inventing state")
  Assert.isTrue(
    tostring(err):find("fashionCase", 1, true) ~= nil,
    "the fault names the missing service: " .. tostring(err)
  )
end

function T.fashion_constructors_compile_with_exact_result_shapes()
  local result = Dsl.var("VAR_RESULT")
  local script = Dsl.script({
    api = 1,
    id = "test.fashion_commands",
    steps = {
      Dsl.giveAccessory({ accessory = 1, quantity = 1 }),
      Dsl.canGiveAccessory({ accessory = 1, quantity = 1, result = result }),
      Dsl.hasAccessoryCount({ accessory = 1, quantity = 1, result = result }),
      Dsl.takeFashionAccessory({ accessory = 1, quantity = 1 }),
      Dsl.giveContestBackground({ background = 1 }),
      Dsl.hasWallpaper({ background = 1, result = result }),
      Dsl.getRandomGivableAccessory({ result = result }),
      Dsl.checkGiftAccessoriesFull({ result = result }),
      Dsl.getRandomGiftAccessory({ result = result }),
      Dsl.checkHasAllBackdrops({ result = result }),
      Dsl.getRandomMissingBackdrop({ result = result }),
      Dsl.randomChance({ chance = 25, result = result }),
    },
  })
  local graph, err = Compiler.compile(script)
  Assert.notNil(graph, "every Fashion Case constructor compiles: " .. tostring(err))
  local malformed = Compiler.compile(Dsl.script({
    api = 1,
    id = "test.fashion_bad_give",
    steps = { Dsl.giveAccessory({ accessory = 1 }) },
  }))
  Assert.isNil(malformed, "give requires both accessory and quantity operands")
end

return { tests = T }
