-- Fashion Case inventory, gift, and name-buffer script family lowers to
-- closed service operations and executes against the injected Fashion Case
-- service through the script runtime.
-- Source: src/scrcmd_c.c::ScrCmd_GiveAccessory, ScrCmd_CanGiveAccessory,
-- ScrCmd_HasAccessoryCount, ScrCmd_GiveContestBackground, ScrCmd_HasWallpaper,
-- ScrCmd_TakeFashionAccessory, ScrCmd_GetRandomGivableAccessory,
-- ScrCmd_GetRandomGiftAccessory, ScrCmd_CheckGiftAccessoriesFull,
-- ScrCmd_GetRandomMissingBackdrop, ScrCmd_CheckHasAllBackdrops, and
-- src/scrcmd_strbuf.c::ScrCmd_BufferFashionName, ScrCmd_BufferFashionNameIndef.
-- The accessory drawing vendor also rolls through src/scrcmd_c.c::ScrCmd_RandomChance.

local Assert = require("tests.support.Assert")
local CommandCatalog = require("romdump.src.digest.script.CommandCatalog")
local Runtime = require("libs.script.src.Runtime")
local RuntimeValues = require("libs.hgss.src.script.RuntimeValues")
local SemanticLowering = require("romdump.src.digest.script.SemanticLowering")
local ScriptCommands = require("romdump.src.catalog.hgss.script_commands")
local SourceCatalog = require("romdump.src.digest.script.SourceCatalog")
local Verifier = require("romdump.src.digest.script.Verifier")

local T = {}

local function command(opcode, operands)
  local widths = assert(CommandCatalog.widths(opcode))
  local decodedOperands = {}
  for index, width in ipairs(widths) do
    decodedOperands[index] = { raw = operands[index], width = width }
  end
  return { opcode = opcode, operands = decodedOperands, offset = opcode * 4 }
end

local function lower(commands)
  for index, ins in ipairs(commands) do
    ins.offset = index * 4
  end
  local script = { instructions = commands }
  local member = { member = 93, scripts = {}, movements = {} }
  local lowered = SemanticLowering.lowerScript(script, member, { stdCatalog = SourceCatalog.catalog() })
  return script, member, lowered
end

local function worldWith(vars)
  return {
    getVar = function(_, id)
      return vars[id]
    end,
    setVar = function(_, id, value)
      vars[id] = value
    end,
  }
end

local function fashionService()
  local calls = {}
  local service = { calls = calls }
  local function record(name, ...)
    calls[#calls + 1] = { name, ... }
  end
  function service:giveAccessory(accessory, quantity)
    record("giveAccessory", accessory, quantity)
  end
  function service:canGiveAccessory(accessory, quantity)
    record("canGiveAccessory", accessory, quantity)
    return self.canGive == true
  end
  function service:hasAccessoryCount(accessory, quantity)
    record("hasAccessoryCount", accessory, quantity)
    return self.hasCount == true
  end
  function service:giveContestBackground(background)
    record("giveContestBackground", background)
  end
  function service:hasWallpaper(background)
    record("hasWallpaper", background)
    return self.hasBackdrop == true
  end
  function service:takeAccessory(accessory, quantity)
    record("takeAccessory", accessory, quantity)
  end
  function service:getRandomGivableAccessory(rng)
    record("getRandomGivableAccessory", rng)
    return self.givableAccessory or 0xFFFF
  end
  function service:giftAccessoriesFull()
    record("giftAccessoriesFull")
    return self.giftFull == true
  end
  function service:getRandomGiftAccessory(rng)
    record("getRandomGiftAccessory", rng)
    return self.randomGift or 47
  end
  function service:hasAllBackdrops()
    record("hasAllBackdrops")
    return self.allBackdrops == true
  end
  function service:getRandomMissingBackdrop(rng)
    record("getRandomMissingBackdrop", rng)
    return self.missingBackdrop or 1
  end
  return service
end

local function runWith(service, vars, rng)
  local world = worldWith(vars)
  world.rng = rng or {
    nextInt = function()
      error("unexpected RNG draw")
    end,
  }
  return {
    instance = { scriptId = "field.fashion", locals = {}, textArgs = {} },
    services = { fashionCase = service, world = world },
    semantics = RuntimeValues,
  }
end

function T.fashion_commands_are_catalogued_with_source_widths_and_timing()
  local expected = {
    [403] = { widths = { 2, 2 }, classification = "continue_same_tick" },
    [404] = { widths = { 2, 2, 2 }, classification = "continue_same_tick" },
    [405] = { widths = { 2, 2, 2 }, classification = "continue_same_tick" },
    [406] = { widths = { 2 }, classification = "continue_same_tick" },
    [407] = { widths = { 2, 2 }, classification = "continue_same_tick" },
    [516] = { widths = { 1, 2 }, classification = "continue_same_tick" },
    [526] = { widths = { 2 }, classification = "continue_same_tick" },
    [531] = { widths = { 1, 2 } },
    [536] = { widths = { 2, 2 }, classification = "continue_same_tick" },
    [830] = { widths = { 2 }, classification = "continue_same_tick" },
    [831] = { widths = { 2 }, classification = "continue_same_tick" },
    [832] = { widths = { 2 }, classification = "continue_same_tick" },
    [833] = { widths = { 2 }, classification = "continue_same_tick" },
    [848] = { widths = { 1, 2 }, classification = "continue_same_tick" },
  }
  for opcode, entry in pairs(expected) do
    local catalogued = assert(ScriptCommands.byOpcode[opcode], "opcode " .. opcode .. " is catalogued")
    Assert.deepEqual(catalogued.widths, entry.widths, "opcode " .. opcode .. " consumes its source operands")
    Assert.equal(
      catalogued.classification,
      entry.classification,
      "opcode " .. opcode .. " carries its source catalog classification"
    )
    Assert.equal(catalogued.feature, "fashion", "opcode " .. opcode .. " belongs to the Fashion Case feature")
    Assert.equal(catalogued.disposition, "supported", "opcode " .. opcode .. " has a closed semantic lowering")
  end
end

function T.fashion_commands_lower_to_closed_semantics_and_verify_source_operands()
  local script, member, lowered = lower({
    command(403, { 0x8004, 1 }),
    command(404, { 0x8005, 1, 0x8006 }),
    command(405, { 0x8007, 0x8008, 0x8009 }),
    command(406, { 0x800A }),
    command(407, { 0x800B, 0x800C }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local items = lowered.items
  Assert.deepEqual(
    { items[1].op, items[1].accessory, items[1].quantity },
    { "give_accessory", { value = "var", id = 0x8004 }, 1 },
    "GiveAccessory reads its accessory variable and literal quantity"
  )
  Assert.deepEqual(
    { items[2].op, items[2].accessory, items[2].quantity, items[2].result },
    { "can_give_accessory", { value = "var", id = 0x8005 }, 1, { value = "var", id = 0x8006 } },
    "CanGiveAccessory reads both inputs before its result pointer"
  )
  Assert.deepEqual({ items[3].op, items[3].accessory, items[3].quantity, items[3].result }, {
    "has_accessory_count",
    { value = "var", id = 0x8007 },
    { value = "var", id = 0x8008 },
    { value = "var", id = 0x8009 },
  }, "HasAccessoryCount reads its threshold and writes its result pointer")
  Assert.deepEqual(
    { items[4].op, items[4].background },
    { "give_contest_background", { value = "var", id = 0x800A } },
    "GiveContestBackground reads its background variable"
  )
  Assert.deepEqual(
    { items[5].op, items[5].background, items[5].result },
    { "has_wallpaper", { value = "var", id = 0x800B }, { value = "var", id = 0x800C } },
    "HasWallpaper reads its background variable and result pointer"
  )
  Assert.equal(items[6].op, "stop")
  Assert.equal(#lowered.unsupported, 0, "no Fashion Case inventory operation stays unsupported")
  local report = Verifier.verifyScript(items, script, member, lowered.omissions)
  Assert.isTrue(report.ok, "the verifier accepts every translated Fashion Case operand and timing boundary")
  Assert.isTrue(report.complete, "the Fashion Case script verifies complete")
end

function T.lowered_fashion_commands_drive_the_fashion_case_service_in_source_order()
  local _, _, lowered = lower({
    command(403, { 0x8011, 0x8012 }),
    command(404, { 0x8013, 0x8014, 0x8015 }),
    command(405, { 0x8016, 0x8017, 0x8018 }),
    command(406, { 0x8019 }),
    command(407, { 0x801A, 0x801B }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local service = fashionService()
  service.canGive = false
  service.hasCount = true
  service.hasBackdrop = true
  local vars = {
    [0x8011] = 18,
    [0x8012] = 2,
    [0x8013] = 19,
    [0x8014] = 1,
    [0x8016] = 20,
    [0x8017] = 1,
    [0x8019] = 7,
    [0x801A] = 8,
  }
  local run = runWith(service, vars)
  for index = 1, 5 do
    Assert.equal(
      Runtime.executeNode(lowered.items[index], run),
      Runtime.OUTCOME_CONTINUE,
      "lowered Fashion Case step " .. index .. " continues in the same tick"
    )
  end
  Assert.deepEqual(service.calls, {
    { "giveAccessory", 18, 2 },
    { "canGiveAccessory", 19, 1 },
    { "hasAccessoryCount", 20, 1 },
    { "giveContestBackground", 7 },
    { "hasWallpaper", 8 },
  })
  Assert.equal(vars[0x8015], 0, "CanGiveAccessory writes FALSE as zero")
  Assert.equal(vars[0x8018], 1, "HasAccessoryCount writes TRUE as one")
  Assert.equal(vars[0x801B], 1, "HasWallpaper writes TRUE as one")
end

function T.fashion_gift_and_buffer_commands_lower_to_closed_semantics()
  local script, member, lowered = lower({
    command(516, { 0, 0x8004 }),
    command(848, { 1, 0x8005 }),
    command(531, { 2, 0x8006 }),
    command(536, { 0x8007, 0x8008 }),
    command(526, { 0x8009 }),
    command(830, { 0x800A }),
    command(831, { 0x800B }),
    command(832, { 0x800C }),
    command(833, { 0x800D }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local items = lowered.items
  Assert.deepEqual(
    { items[1].op, items[1].slot, items[1].value },
    { "buffer_text", 0, { text = "fashion_name", value = { value = "var", id = 0x8004 } } },
    "BufferFashionName lowers to the shared text buffer descriptor"
  )
  Assert.deepEqual(
    { items[2].op, items[2].slot, items[2].value },
    { "buffer_text", 1, { text = "fashion_name_indefinite", value = { value = "var", id = 0x8005 } } },
    "BufferFashionNameIndef selects the article-bearing accessory text"
  )
  Assert.deepEqual(
    { items[3].op, items[3].slot, items[3].value },
    { "buffer_text", 2, { text = "background_name", value = { value = "var", id = 0x8006 } } },
    "BufferBackgroundName lowers to the shared text buffer descriptor"
  )
  Assert.equal(
    items[4].op,
    "yield_tick",
    "BufferBackgroundName returns TRUE in the source and yields the following tick"
  )
  Assert.deepEqual(
    { items[5].op, items[5].accessory, items[5].quantity },
    { "take_fashion_accessory", { value = "var", id = 0x8007 }, { value = "var", id = 0x8008 } },
    "TakeFashionAccessory reads its accessory and quantity through variables"
  )
  Assert.deepEqual(
    { items[6].op, items[6].result },
    { "get_random_givable_accessory", { value = "var", id = 0x8009 } },
    "GetRandomGivableAccessory writes its result pointer"
  )
  Assert.deepEqual(
    { items[7].op, items[7].result },
    { "check_gift_accessories_full", { value = "var", id = 0x800A } },
    "CheckGiftAccessoriesFull writes its boolean result"
  )
  Assert.deepEqual(
    { items[8].op, items[8].result },
    { "get_random_gift_accessory", { value = "var", id = 0x800B } },
    "GetRandomGiftAccessory writes its chosen accessory"
  )
  Assert.deepEqual(
    { items[9].op, items[9].result },
    { "check_has_all_backdrops", { value = "var", id = 0x800C } },
    "CheckHasAllBackdrops writes its boolean result"
  )
  Assert.deepEqual(
    { items[10].op, items[10].result },
    { "get_random_missing_backdrop", { value = "var", id = 0x800D } },
    "GetRandomMissingBackdrop writes its chosen background"
  )
  Assert.equal(items[11].op, "stop")
  Assert.equal(#lowered.unsupported, 0, "no Fashion Case gift or buffer operation stays unsupported")
  local report = Verifier.verifyScript(items, script, member, lowered.omissions)
  Assert.isTrue(report.ok, "the verifier accepts the Fashion Case gift and buffer operations")
  Assert.isTrue(report.complete, "the Fashion Case gift and buffer script verifies complete")
end

function T.lowered_fashion_gift_and_buffer_commands_drive_the_service_and_world_rng()
  local _, _, lowered = lower({
    command(516, { 0, 0x8004 }),
    command(848, { 1, 0x8005 }),
    command(531, { 2, 0x8006 }),
    command(536, { 0x8007, 0x8008 }),
    command(526, { 0x8009 }),
    command(830, { 0x800A }),
    command(831, { 0x800B }),
    command(832, { 0x800C }),
    command(833, { 0x800D }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local service = fashionService()
  service.givableAccessory = 0xFFFF
  service.giftFull = false
  service.randomGift = 47
  service.allBackdrops = true
  service.missingBackdrop = 6
  local rng = {
    nextInt = function(_, maxExclusive)
      assert(maxExclusive > 0)
      return 0
    end,
  }
  local vars = {
    [0x8007] = 5,
    [0x8008] = 2,
  }
  local run = runWith(service, vars, rng)
  for index = 1, 3 do
    Assert.equal(
      Runtime.executeNode(lowered.items[index], run),
      Runtime.OUTCOME_CONTINUE,
      "lowered Fashion Case step " .. index .. " continues in the same tick"
    )
  end
  Assert.equal(
    Runtime.executeNode(lowered.items[4], run),
    Runtime.OUTCOME_YIELD_TICK,
    "BufferBackgroundName yields the following tick like its source TRUE return"
  )
  for index = 5, 10 do
    Assert.equal(
      Runtime.executeNode(lowered.items[index], run),
      Runtime.OUTCOME_CONTINUE,
      "lowered Fashion Case step " .. index .. " continues in the same tick"
    )
  end
  Assert.deepEqual(run.instance.textArgs[0], { text = "fashion_name", value = { value = "var", id = 0x8004 } })
  Assert.deepEqual(run.instance.textArgs[1], {
    text = "fashion_name_indefinite",
    value = { value = "var", id = 0x8005 },
  })
  Assert.deepEqual(run.instance.textArgs[2], { text = "background_name", value = { value = "var", id = 0x8006 } })

  Assert.equal(service.calls[1][1], "takeAccessory")
  Assert.equal(service.calls[1][2], 5)
  Assert.equal(service.calls[1][3], 2)
  Assert.equal(service.calls[2][1], "getRandomGivableAccessory")
  Assert.isTrue(service.calls[2][2] == rng, "the script world RNG owns the givable draw")
  Assert.equal(service.calls[3][1], "giftAccessoriesFull")
  Assert.equal(service.calls[4][1], "getRandomGiftAccessory")
  Assert.isTrue(service.calls[4][2] == rng, "the script world RNG owns the gift draw")
  Assert.equal(service.calls[5][1], "hasAllBackdrops")
  Assert.equal(service.calls[6][1], "getRandomMissingBackdrop")
  Assert.isTrue(service.calls[6][2] == rng, "the script world RNG owns the missing background draw")

  Assert.equal(vars[0x8009], 0xFFFF, "GetRandomGivableAccessory writes the source none sentinel")
  Assert.equal(vars[0x800A], 0, "CheckGiftAccessoriesFull writes FALSE as zero")
  Assert.equal(vars[0x800B], 47, "GetRandomGiftAccessory writes the chosen accessory id")
  Assert.equal(vars[0x800C], 1, "CheckHasAllBackdrops writes TRUE as one")
  Assert.equal(vars[0x800D], 6, "GetRandomMissingBackdrop writes the chosen background id")
end

function T.fashion_commands_fault_without_the_live_fashion_case_service()
  local _, _, lowered = lower({
    command(403, { 0x8004, 1 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local run = runWith(nil, {})
  local err = Assert.throws(function()
    Runtime.executeNode(lowered.items[1], run)
  end)
  Assert.equal(err.code, "SCRIPT_SERVICE_MISSING", "missing Fashion Case service is an attributed fault")
end

function T.random_chance_lowers_to_the_closed_roll_and_drives_the_world_rng()
  local catalogued = assert(ScriptCommands.byOpcode[553], "opcode 553 is catalogued")
  Assert.deepEqual(catalogued.widths, { 1, 2 }, "RandomChance consumes its byte limit and result pointer")
  Assert.equal(catalogued.classification, "continue_same_tick")
  Assert.equal(catalogued.disposition, "supported", "RandomChance has a closed semantic lowering")

  local script, member, lowered = lower({
    command(553, { 5, 0x8004 }),
    command(553, { 94, 0x8005 }),
    command(553, { 95, 0x8006 }),
    command(553, { 200, 0x8007 }),
    { opcode = 2, operands = {}, offset = 0x4000 },
  })
  local items = lowered.items
  Assert.deepEqual(
    { items[1].op, items[1].chance, items[1].result },
    { "random_chance", 5, { value = "var", id = 0x8004 } },
    "RandomChance reads its byte limit and writes its result pointer"
  )
  Assert.equal(#lowered.unsupported, 0, "no RandomChance step stays unsupported")
  local report = Verifier.verifyScript(items, script, member, lowered.omissions)
  Assert.isTrue(report.ok, "the verifier accepts every translated RandomChance operand")
  Assert.isTrue(report.complete, "the RandomChance script verifies complete")

  local rng = {
    nextInt = function(_, maxExclusive)
      Assert.equal(maxExclusive, 101, "the source roll draws modulo 101")
      return 94
    end,
  }
  local vars = {}
  local run = runWith(fashionService(), vars, rng)
  for index = 1, 4 do
    Assert.equal(
      Runtime.executeNode(items[index], run),
      Runtime.OUTCOME_CONTINUE,
      "lowered RandomChance step " .. index .. " continues in the same tick"
    )
  end
  Assert.equal(vars[0x8004], 0, "a roll above the limit writes FALSE")
  Assert.equal(vars[0x8005], 1, "a roll equal to the limit writes TRUE")
  Assert.equal(vars[0x8006], 1, "a roll below the limit writes TRUE")
  Assert.equal(vars[0x8007], 1, "a limit above 100 clamps to the source maximum")
end

return { tests = T }
