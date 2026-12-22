-- Pure inventory-local action menu projection: toss follows the source
-- toss metadata, move follows manual ordering, registration
-- follows the two-slot state machine, the menu never leaves the
-- inventory-local set, and an empty selection offers only the way out.
-- Literal semantic facts only; no service, no catalog, no love.

local Assert = require("tests.support.Assert")
local BagActionPolicy = require("libs.hgss.src.ui.BagActionPolicy")

local T = {}

local function facts(overrides)
  local record = {
    itemKey = "POTION",
    pocket = "items",
    preventToss = false,
    registerable = false,
    registered = false,
    pocketOrdering = "manual",
    pocketCount = 2,
    registeredCount = 0,
  }
  for key, value in pairs(overrides or {}) do
    record[key] = value
  end
  return record
end

local function ids(actions)
  local out = {}
  for index, action in ipairs(actions) do
    assert(type(action.id) == "string" and action.id ~= "", "menu actions carry a semantic id")
    Assert.isTrue(action.enabled == true, "offered actions stay enabled")
    out[index] = action.id
  end
  return out
end

local function slots(actions)
  local out = {}
  for index, action in ipairs(actions) do
    Assert.equal(type(action.slot), "number", "dynamic actions carry a physical slot")
    out[index] = action.slot
  end
  return out
end

local function has(actions, id)
  for _, action in ipairs(actions) do
    if action.id == id then
      return true
    end
  end
  return false
end

function T.toss_follows_the_source_toss_metadata()
  Assert.isTrue(has(BagActionPolicy.actionsFor(facts()), "toss"), "a tossable item offers to toss")
  Assert.isFalse(
    has(BagActionPolicy.actionsFor(facts({ preventToss = true })), "toss"),
    "a protected item never offers to toss"
  )
  Assert.isFalse(
    has(BagActionPolicy.actionsFor(facts({ pocket = "tmhm", pocketOrdering = "native_id" })), "toss"),
    "the TM/HM pocket withholds toss even when the item allows it"
  )
end

function T.move_follows_manual_ordering_regardless_of_occupancy()
  Assert.isTrue(has(BagActionPolicy.actionsFor(facts()), "move"), "a manual pocket with two items offers to move")
  Assert.isTrue(
    has(BagActionPolicy.actionsFor(facts({ pocketCount = 1 })), "move"),
    "a lone item in a manual pocket still offers to move"
  )
  Assert.isFalse(
    has(BagActionPolicy.actionsFor(facts({ pocketOrdering = "native_id" })), "move"),
    "a canonical-order pocket never offers to move"
  )
  Assert.isFalse(
    has(BagActionPolicy.actionsFor(facts({ pocketOrdering = "native_id", pocketCount = 1 })), "move"),
    "a lone item in a canonical-order pocket never offers to move"
  )
end

function T.registration_offers_exactly_one_direction()
  Assert.isTrue(
    has(BagActionPolicy.actionsFor(facts({ registerable = true })), "register"),
    "an unregistered registerable item offers to register"
  )
  Assert.isFalse(
    has(BagActionPolicy.actionsFor(facts({ registerable = true })), "unregister"),
    "an unregistered item never offers to unregister"
  )
  local registered = facts({ registerable = true, registered = true, registeredCount = 1 })
  Assert.isTrue(has(BagActionPolicy.actionsFor(registered), "unregister"), "a registered item offers to unregister")
  Assert.isFalse(has(BagActionPolicy.actionsFor(registered), "register"), "a registered item never registers again")
  Assert.isFalse(
    has(BagActionPolicy.actionsFor(facts({ registerable = false })), "register"),
    "an ordinary item never offers to register"
  )
  Assert.isFalse(
    has(BagActionPolicy.actionsFor(facts({ registerable = false })), "unregister"),
    "an ordinary item never offers to unregister"
  )
end

function T.full_registration_omits_register_without_a_replacement()
  local full = facts({ registerable = true, registeredCount = 2 })
  Assert.isFalse(has(BagActionPolicy.actionsFor(full), "register"), "a full registration leaves no register path")
  Assert.isFalse(
    has(BagActionPolicy.actionsFor(full), "unregister"),
    "an unregistered item still offers no unregister when full"
  )
end

function T.dynamic_actions_use_retail_slots_and_never_include_cancel()
  local ordinary = BagActionPolicy.actionsFor(facts())
  Assert.deepEqual(slots(ordinary), { 1, 3 }, "toss and move occupy their source slots")
  Assert.isFalse(has(ordinary, "cancel"), "fixed cancel is not a dynamic policy action")
  local registered = BagActionPolicy.actionsFor(
    facts({ registerable = true, registered = true, registeredCount = 1, pocketOrdering = "native_id" })
  )
  Assert.deepEqual(slots(registered), { 1 }, "deselect owns the registration slot")
  Assert.equal(registered[1].id, "unregister")
  local registerable = BagActionPolicy.actionsFor(facts({ registerable = true, pocketOrdering = "native_id" }))
  Assert.deepEqual(slots(registerable), { 1 }, "register owns the registration slot")
  Assert.equal(registerable[1].id, "register")
  local empty = facts()
  empty.itemKey = nil
  Assert.deepEqual(ids(BagActionPolicy.actionsFor(empty)), {}, "no selection has no dynamic inventory action")
end

function T.menus_stay_inside_the_inventory_local_set()
  local allowed = { toss = true, move = true, register = true, unregister = true }
  local cases = {
    facts(),
    facts({ preventToss = true }),
    facts({ pocketOrdering = "native_id" }),
    facts({ pocketCount = 1 }),
    facts({ registerable = true }),
    facts({ registerable = true, registered = true, registeredCount = 1 }),
    facts({ registerable = true, registeredCount = 2 }),
  }
  local empty = facts()
  empty.itemKey = nil
  cases[#cases + 1] = empty
  for _, case in ipairs(cases) do
    for _, id in ipairs(ids(BagActionPolicy.actionsFor(case))) do
      Assert.isTrue(allowed[id] == true, "the menu stays inventory-local: " .. tostring(id))
    end
  end
end

-- Field-context facts ride semantic catalog metadata, never runtime
-- service discovery: the item key plus its party-use kind, holdability,
-- HM identity, and any deferred feature reason.
local function fieldFacts(overrides)
  local record = {
    itemKey = "POTION",
    useKind = "medicine",
    fieldUseFunc = 1,
    directUse = nil,
    canHold = true,
    isHm = false,
    isJohtoBall = false,
    pocket = "medicine",
    featureReason = nil,
    preventToss = false,
    registerable = false,
    registered = false,
    pocketOrdering = "manual",
    pocketCount = 2,
    registeredCount = 0,
  }
  for key, value in pairs(overrides or {}) do
    record[key] = value
  end
  return record
end

function T.field_use_and_give_ride_the_source_slots()
  local actions = BagActionPolicy.actionsForField(fieldFacts())
  local at = {}
  for _, action in ipairs(actions) do
    at[action.id] = action.slot
  end
  Assert.equal(at.use, 0, "Use rides the source slot zero")
  Assert.equal(at.give, 2, "Give rides the source slot two")
end

function T.field_inventory_slots_survive_beside_use_and_give()
  local actions = BagActionPolicy.actionsForField(fieldFacts())
  Assert.isTrue(has(actions, "toss"), "the toss slot survives in field context")
  Assert.isTrue(has(actions, "move"), "the move slot survives in field context")
  Assert.isFalse(has(actions, "cancel"), "fixed cancel is not a dynamic policy action")
end

function T.field_use_requires_party_effect_metadata()
  Assert.isFalse(
    has(BagActionPolicy.actionsForField(fieldFacts({ useKind = "none" })), "use"),
    "an effect-free item offers no Use"
  )
  Assert.isTrue(
    has(BagActionPolicy.actionsForField(fieldFacts({ useKind = "deferred" })), "use"),
    "a deferred item still offers Use and reports later"
  )
  Assert.isTrue(
    has(BagActionPolicy.actionsForField(fieldFacts({ useKind = "machine" })), "use"),
    "a machine offers Use into compatibility"
  )
end

-- Direct in-place field uses (repels, flutes, honey) never target a party
-- member: the bag offers USE even with an empty party, and the flow
-- consumes or applies the item without opening the party picker. Retail
-- asks no pokemon for these items (bag_app.c BagApp_TryUseItemInPlace).
function T.field_direct_use_offers_use_without_party_targets()
  for _, directUse in ipairs({
    { kind = "repel", steps = 100 },
    { kind = "flute", flute = "black" },
    { kind = "honey" },
  }) do
    local actions = BagActionPolicy.actionsForField(fieldFacts({
      itemKey = "REPEL",
      useKind = "medicine",
      fieldUseFunc = 19,
      directUse = directUse,
      partyEmpty = true,
    }))
    Assert.isTrue(has(actions, "use"), "a direct field use offers Use with an empty party")
  end
end

-- Field USE needs a source field use: effect-free or field-unusable
-- items never offer it, even when the party-use record maps to a
-- flagged-but-effectless medicine shape (shards, dolls, X items).
function T.field_use_requires_a_source_field_use()
  Assert.isFalse(
    has(BagActionPolicy.actionsForField(fieldFacts({ useKind = "medicine", fieldUseFunc = 0 })), "use"),
    "a party effect with no field use offers no Use"
  )
  Assert.isFalse(
    has(BagActionPolicy.actionsForField(fieldFacts({ useKind = "deferred", fieldUseFunc = 0 })), "use"),
    "a deferred effect with no field use offers no Use"
  )
  Assert.isTrue(
    has(BagActionPolicy.actionsForField(fieldFacts({ useKind = "medicine", fieldUseFunc = 1 })), "use"),
    "a party effect with a field use keeps Use"
  )
end

-- The Unown Report is a direct in-place book: like the Escape Rope
-- it offers Use with no party target and no party effect, even
-- with an empty party, and it is never consumed by that offer.
function T.field_unown_report_offers_use_without_a_party_target()
  local empty = BagActionPolicy.actionsForField(fieldFacts({
    itemKey = "UNOWN_REPORT",
    useKind = "none",
    fieldUseFunc = 0,
    partyEmpty = true,
  }))
  Assert.isTrue(has(empty, "use"), "the Report offers Use with an empty party")
  local slot = nil
  for _, action in ipairs(empty) do
    if action.id == "use" then
      slot = action.slot
    end
  end
  Assert.equal(slot, 0, "the Report Use rides the source slot zero")
  Assert.isFalse(has(empty, "give"), "the Report is never offered as Give")
  local stocked = BagActionPolicy.actionsForField(fieldFacts({
    itemKey = "UNOWN_REPORT",
    useKind = "none",
    fieldUseFunc = 0,
    partyEmpty = false,
  }))
  Assert.isTrue(has(stocked, "use"), "the Report offers Use with a party too")
end

-- The Berry Pots key item is a direct in-place application like the
-- Report: it offers Use with no party target and no party effect,
-- even with an empty party, at the source slot zero, and it is never
-- offered as Give. This is the ordinary field Bag route only; the
-- restricted planter excursion has its own choice rows.
function T.field_berry_pots_offers_use_without_a_party_target()
  local empty = BagActionPolicy.actionsForField(fieldFacts({
    itemKey = "BERRY_POTS",
    useKind = "none",
    fieldUseFunc = 0,
    canHold = false,
    pocket = "key_items",
    registerable = true,
    partyEmpty = true,
  }))
  Assert.isTrue(has(empty, "use"), "the planter key item offers Use with an empty party")
  local slot = nil
  for _, action in ipairs(empty) do
    if action.id == "use" then
      slot = action.slot
    end
  end
  Assert.equal(slot, 0, "the planter Use rides the source slot zero")
  Assert.isFalse(has(empty, "give"), "the planter key item is never offered as Give")
  local stocked = BagActionPolicy.actionsForField(fieldFacts({
    itemKey = "BERRY_POTS",
    useKind = "none",
    fieldUseFunc = 0,
    canHold = false,
    pocket = "key_items",
    registerable = true,
    partyEmpty = false,
  }))
  Assert.isTrue(has(stocked, "use"), "the planter offers Use with a party too")
end

function T.field_escape_rope_offers_use_without_party_targets()
  Assert.isTrue(has(BagActionPolicy.actionsForField(fieldFacts({ itemKey = "ESCAPE_ROPE", useKind = "none" })), "use"))
  Assert.isTrue(
    has(
      BagActionPolicy.actionsForField(fieldFacts({ itemKey = "ESCAPE_ROPE", useKind = "none", partyEmpty = true })),
      "use"
    ),
    "the rope needs no party target"
  )
end

function T.field_empty_party_hides_target_requiring_entries_only()
  local actions = BagActionPolicy.actionsForField(fieldFacts({ partyEmpty = true }))
  Assert.isFalse(has(actions, "use"), "an empty party offers no Use without targets")
  Assert.isFalse(has(actions, "give"), "an empty party offers no Give without targets")
  Assert.isTrue(has(actions, "toss"), "inventory actions survive an empty party")
  Assert.isTrue(has(actions, "move"), "inventory actions survive an empty party")
  local offered = BagActionPolicy.actionsForField(fieldFacts({ partyEmpty = false }))
  Assert.isTrue(has(offered, "use"), "an owned party keeps Use")
  Assert.isTrue(has(offered, "give"), "an owned party keeps Give")
  local defaulted = BagActionPolicy.actionsForField(fieldFacts())
  Assert.isTrue(has(defaulted, "use"), "an absent party flag keeps the historical entries")
  Assert.isTrue(has(defaulted, "give"), "an absent party flag keeps the historical entries")
end

-- The Bicycle and the fishing rods are used in the field, so their Use
-- needs no party target either.
function T.field_use_key_items_need_no_party_target()
  for _, itemKey in ipairs({ "BICYCLE", "OLD_ROD", "GOOD_ROD", "SUPER_ROD" }) do
    local actions = BagActionPolicy.actionsForField(fieldFacts({
      itemKey = itemKey,
      useKind = "none",
      canHold = false,
      pocket = "key_items",
      registerable = true,
      partyEmpty = true,
    }))
    Assert.isTrue(has(actions, "use"), itemKey .. " offers Use")
    Assert.isFalse(has(actions, "give"), itemKey .. " cannot be given")
  end
end

function T.field_apricorn_box_use_needs_no_party_target()
  local actions = BagActionPolicy.actionsForField(fieldFacts({
    itemKey = "APRICORN_BOX",
    useKind = "none",
    canHold = false,
    pocket = "key_items",
    registerable = true,
    partyEmpty = true,
  }))
  local slotsById = {}
  for _, action in ipairs(actions) do
    slotsById[action.id] = action.slot
  end
  Assert.equal(slotsById.use, 0, "the Box opens without a party target")
  Assert.isFalse(slotsById.give ~= nil, "the Box cannot be given to a party member")
  Assert.equal(slotsById.register, 1, "Box registration remains available")
  Assert.isFalse(
    has(
      BagActionPolicy.actionsForField(fieldFacts({
        itemKey = "POTION",
        partyEmpty = true,
      })),
      "use"
    ),
    "ordinary party uses remain blocked without a target"
  )
end

function T.field_give_needs_holdable_non_hm_item_or_stationery()
  Assert.isFalse(
    has(BagActionPolicy.actionsForField(fieldFacts({ canHold = false })), "give"),
    "an unholdable item offers no Give"
  )
  Assert.isFalse(
    has(BagActionPolicy.actionsForField(fieldFacts({ isHm = true })), "give"),
    "a hidden machine offers no Give"
  )
  Assert.isTrue(
    has(BagActionPolicy.actionsForField(fieldFacts({ pocket = "mail", canHold = false })), "give"),
    "stationery offers Give through the narrow Mail rule with a party present"
  )
  Assert.isFalse(
    has(BagActionPolicy.actionsForField(fieldFacts({ pocket = "mail", canHold = false, partyEmpty = true })), "give"),
    "stationery offers no Give without a party member to target"
  )
  Assert.isTrue(
    has(BagActionPolicy.actionsForField(fieldFacts({ useKind = "machine", isHm = false })), "give"),
    "an ordinary teachable disk stays giveable"
  )
  Assert.isFalse(
    has(BagActionPolicy.actionsForField(fieldFacts({ pocket = "balls", isBall = true, isJohtoBall = true })), "give"),
    "a Johto Ball is never offered as Give"
  )
  Assert.isTrue(
    has(BagActionPolicy.actionsForField(fieldFacts({ pocket = "balls", isBall = true, isJohtoBall = false })), "give"),
    "an ordinary Ball remains giveable"
  )
end

function T.pick_held_marks_eligibility_without_nested_actions()
  Assert.isTrue(BagActionPolicy.isPickable(fieldFacts()), "an ordinary holdable item is pickable")
  Assert.isFalse(BagActionPolicy.isPickable(fieldFacts({ isHm = true })), "a hidden machine is not pickable")
  Assert.isFalse(BagActionPolicy.isPickable(fieldFacts({ canHold = false })), "key items are not pickable")
  Assert.isFalse(
    BagActionPolicy.isPickable(fieldFacts({ pocket = "mail", canHold = false })),
    "stationery stays unpickable without the explicit composition capability"
  )
  Assert.isTrue(
    BagActionPolicy.isPickable(fieldFacts({ pocket = "mail", canHold = false }), true),
    "stationery composes only through the explicit Mail capability"
  )
  Assert.isTrue(
    BagActionPolicy.isPickable(fieldFacts({ useKind = "machine", isHm = false })),
    "an ordinary teachable disk stays pickable"
  )
end

return { tests = T }
