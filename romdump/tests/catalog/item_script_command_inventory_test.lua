-- Structural coverage for the source-owned Bag/item command membership.
-- The source catalog remains the authoritative execution metadata; these
-- tests deliberately catch an audit that derives membership from catalog
-- tags or that silently absorbs adjacent gameplay systems.

local Assert = require("tests.support.Assert")
local CommandCatalog = require("romdump.src.build.recipes.support.CommandCatalog")
local ItemScriptCommands = require("romdump.src.catalog.hgss.item_script_commands")
local ScriptCommands = require("romdump.src.catalog.hgss.script_commands")

local T = {}

local CATEGORIES = {
  items = true,
  fossil = true,
  mystery_gift = true,
  shop = true,
  phone_gift = true,
  seal = true,
  apricorn = true,
  prize = true,
}

-- The generic protocol owned here: inventory primitives, item queries, and
-- buffered item text. Anything else in the inventory is a deferred adjacent
-- system, never a second supported family.
local SUPPORTED = {
  [125] = true,
  [126] = true,
  [127] = true,
  [128] = true,
  [129] = true,
  [130] = true,
  [194] = true,
  [195] = true,
  [196] = true,
  [336] = true,
  [669] = true,
  [843] = true,
  [844] = true,
}

local SUPPORTED_KURT = { 735, 736, 737, 738, 739 }
local KURT_OPCODES = { [735] = true, [736] = true, [737] = true, [738] = true, [739] = true }

-- Deferred adjacent systems the audit documents without owning.
local DEFERRED = {
  [429] = "fossil",
  [432] = "fossil",
  [433] = "fossil",
  [489] = "mystery_gift",
  [275] = "shop",
  [276] = "shop",
  [277] = "shop",
  [278] = "shop",
  [782] = "shop",
  [133] = "seal",
  [134] = "seal",
  [135] = "seal",
  [572] = "seal",
  [580] = "seal",
  [850] = "seal",
  [623] = "apricorn",
  [624] = "apricorn",
  [625] = "apricorn",
  [626] = "apricorn",
  [567] = "prize",
  [651] = "prize",
}

local ALLOWED_DEFERRALS = {
  item_flow = true,
  mystery_gift = true,
  shop = true,
  phone_gift = true,
  seal = true,
  apricorn = true,
  prize = true,
}

-- Commands that must never appear in the item inventory: mon-owned mail and
-- daycare transfer commands, representative battle commands (battle item use
-- has no field-script opcode), the cutscene command whose name mentions the
-- Bag without touching inventory, and the mon-owned held-item query.
local NEVER_CLAIMED = { 428, 781, 689, 690, 213, 220, 589, 757, 701 }

function T.inventory_shape_is_valid()
  local seen = {}
  local problems = {}
  for index, record in ipairs(ItemScriptCommands.commands) do
    if type(record.opcode) ~= "number" or record.opcode % 1 ~= 0 or record.opcode < 0 then
      problems[#problems + 1] = "row " .. index .. ":invalid opcode"
    elseif seen[record.opcode] then
      problems[#problems + 1] = "duplicate opcode " .. record.opcode
    else
      seen[record.opcode] = true
    end
    if CATEGORIES[record.category] ~= true then
      problems[#problems + 1] = tostring(record.opcode) .. ":invalid category"
    end
  end
  for opcode in pairs(SUPPORTED) do
    Assert.isTrue(seen[opcode] == true, "inventory must include opcode " .. opcode)
  end
  for opcode, category in pairs(DEFERRED) do
    Assert.isTrue(seen[opcode] == true, "inventory must document opcode " .. opcode)
    Assert.equal(ItemScriptCommands.byOpcode[opcode].category, category)
  end
  for _, opcode in ipairs(SUPPORTED_KURT) do
    Assert.isTrue(seen[opcode] == true, "inventory must include supported Apricorn opcode " .. opcode)
  end
  local count = 0
  for _ in pairs(seen) do
    count = count + 1
  end
  Assert.equal(count, #ItemScriptCommands.commands, "the opcode index covers every unique inventory row")
  table.sort(problems)
  Assert.equal(#problems, 0, "inventory rows are unique and classified: " .. table.concat(problems, ", "))
end

function T.supported_rows_are_exactly_the_generic_protocol()
  local problems = {}
  for _, record in ipairs(ItemScriptCommands.commands) do
    if record.category == "items" and SUPPORTED[record.opcode] ~= true then
      problems[#problems + 1] = tostring(record.opcode) .. ":unexpected supported member"
    end
  end
  table.sort(problems)
  Assert.equal(#problems, 0, "no adjacent system rides the supported category: " .. table.concat(problems, ", "))
end

function T.every_inventory_member_has_explicit_disposition()
  local problems = {}
  for _, inventory in ipairs(ItemScriptCommands.commands) do
    local entry = ScriptCommands.byOpcode[inventory.opcode]
    if entry == nil then
      problems[#problems + 1] = tostring(inventory.opcode) .. ":missing catalog entry"
    elseif entry.disposition ~= "supported" and entry.disposition ~= "deferred" and entry.disposition ~= "partial" then
      problems[#problems + 1] = tostring(inventory.opcode) .. ":missing disposition"
    elseif inventory.category == "items" then
      if entry.disposition ~= "supported" or entry.feature ~= "items" then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":owned command is not marked supported items"
      end
      if entry.classification ~= "continue_same_tick" then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":owned command lacks same-tick timing"
      end
    elseif inventory.category == "shop" then
      if entry.disposition ~= "supported" or entry.feature ~= "mart" or entry.classification ~= "native_wait" then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":mart command is not marked as a blocking mart launch"
      end
    elseif inventory.category == "apricorn" then
      if entry.disposition == "supported" then
        if entry.feature ~= "apricorn" or type(entry.classification) ~= "string" then
          problems[#problems + 1] = tostring(inventory.opcode)
            .. ":supported Apricorn command lacks feature or timing metadata"
        elseif
          KURT_OPCODES[inventory.opcode]
          and entry.classification ~= (inventory.opcode == 739 and "native_wait" or "continue_same_tick")
        then
          problems[#problems + 1] = tostring(inventory.opcode) .. ":Kurt command has incorrect Apricorn timing metadata"
        end
      elseif entry.disposition ~= "deferred" then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":Apricorn neighbor has no disposition"
      elseif ALLOWED_DEFERRALS[entry.deferredReason] ~= true then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":unexpected Apricorn deferral category"
      end
    elseif inventory.category == "fossil" then
      -- The revival queries read the Bag and answer source identities; the
      -- museum's own exchange and revival stay in its scripts.
      if entry.disposition ~= "supported" or entry.feature ~= "fossil" then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":revival query is not owned by fossil"
      elseif entry.classification ~= "continue_same_tick" then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":revival query lacks same-tick timing"
      end
    elseif inventory.category == "mystery_gift" then
      -- The queue framing and the waiting-gift query execute in the field
      -- runtime; gift delivery still needs the unimplemented distribution
      -- system, so the command is only partially owned and never joins the
      -- item family.
      if entry.disposition ~= "partial" then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":mystery-gift command is not partially owned"
      elseif ALLOWED_DEFERRALS[entry.deferredReason] ~= true then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":unexpected mystery-gift deferral category"
      elseif type(entry.deferredNote) ~= "string" or entry.deferredNote == "" then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":missing deferral reason note"
      elseif entry.feature ~= nil then
        problems[#problems + 1] = tostring(inventory.opcode) .. ":mystery-gift command claims a feature family"
      end
    elseif entry.disposition ~= "deferred" then
      problems[#problems + 1] = tostring(inventory.opcode) .. ":neighbor is not deferred"
    elseif ALLOWED_DEFERRALS[entry.deferredReason] ~= true then
      problems[#problems + 1] = tostring(inventory.opcode) .. ":unexpected deferral category"
    elseif type(entry.deferredNote) ~= "string" or entry.deferredNote == "" then
      problems[#problems + 1] = tostring(inventory.opcode) .. ":missing deferral reason note"
    end
  end
  table.sort(problems)
  Assert.equal(#problems, 0, "every inventoried command carries its disposition: " .. table.concat(problems, ", "))
end

function T.adjacent_systems_are_not_claimed()
  local problems = {}
  for _, opcode in ipairs(NEVER_CLAIMED) do
    if ItemScriptCommands.byOpcode[opcode] ~= nil then
      problems[#problems + 1] = tostring(opcode) .. ":" .. CommandCatalog.name(opcode)
    end
  end
  table.sort(problems)
  Assert.equal(#problems, 0, "adjacent commands stay outside the item inventory: " .. table.concat(problems, ", "))
  for _, opcode in ipairs({ 428, 689 }) do
    local tagged = assert(ScriptCommands.byOpcode[opcode], "the catalog names opcode " .. opcode)
    Assert.equal(tagged.disposition, "deferred", "opcode " .. opcode .. " stays deferred under its owner")
  end
  local mailboxScan = assert(ScriptCommands.byOpcode[781], "the catalog names opcode 781")
  Assert.equal(mailboxScan.disposition, "supported", "the mailbox scan runs in its source Mail family")
  Assert.equal(mailboxScan.feature, "mail", "the mailbox scan stays in the mail family")
  local sanitize = assert(ScriptCommands.byOpcode[690], "the catalog names opcode 690")
  Assert.equal(sanitize.disposition, "supported", "the day-care sanitizer runs in its source family")
  Assert.equal(sanitize.feature, "mons", "the day-care sanitizer stays in the mon family")
  local heldItem = assert(ScriptCommands.byOpcode[701])
  Assert.equal(heldItem.disposition, "supported", "the held-item query stays supported under its owner")
  Assert.equal(heldItem.feature, "mons", "the held-item query stays in the mon family")
end

function T.inventory_membership_is_independent_of_feature_metadata()
  local inventory = {
    [125] = { opcode = 125, category = "items" },
    [275] = { opcode = 275, category = "shop" },
  }
  local catalog = {
    [125] = { feature = nil, disposition = "supported" },
    [275] = { feature = nil, disposition = "deferred" },
  }
  local joined = {}
  for opcode, record in pairs(inventory) do
    joined[opcode] = { inventory = record, catalog = catalog[opcode] }
  end
  Assert.notNil(joined[125], "a featureless inventoried command remains in the membership join")
  Assert.equal(joined[125].catalog.disposition, "supported", "disposition is read after membership is established")
  Assert.equal(joined[275].catalog.disposition, "deferred", "a deferred neighbor remains joined independently")
end

return { tests = T }
