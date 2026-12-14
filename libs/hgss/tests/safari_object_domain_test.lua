-- Safari object domain rules beyond the encounter regressions: the
-- trainer-digit available list, the independent native placement bit
-- (water affinity is not surf placement), unavailable-id and
-- missing-height refusals at the zone owner, detached placement and
-- removal candidates, and facing lookup over every footprint cell.
-- The catalog fixture is the real compiled object table.

local Assert = require("tests.support.Assert")
local SafariZone = require("libs.hgss.src.field.SafariZone")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")
local SafariZoneCompiler = require("romdump.src.digest.encounters.SafariZoneCompiler")

local T = {}

---@param unlockLevel integer
---@param trainerId integer
---@return table zone
local function newZone(unlockLevel, trainerId)
  local bucket = SafariZoneSave.initial(trainerId)
  bucket.unlockLevel = unlockLevel
  return SafariZone.new({
    saved = bucket,
    encounterData = { areas = {} },
    objectData = SafariZoneCompiler.objectData(),
    trainerId = trainerId,
  })
end

---@param overrides table?
---@return table placement facts for one resolved anchor cell
local function anchorFacts(overrides)
  local facts = {
    areaIndex = 0,
    x = 5,
    z = 5,
    y = 7,
    terrain = "land",
    surfing = false,
    elevationMatches = true,
    fits = true,
    onSafariMap = true,
    systemActive = true,
    trainerId = 1000,
  }
  for key, value in pairs(overrides or {}) do
    facts[key] = value
  end
  return facts
end

---@param zone table
---@return table[][] objects per slot
local function objectsBySlot(zone)
  local slots = {}
  for index, area in ipairs(zone:personalSet().areas) do
    slots[index] = area.objects
  end
  return slots
end

function T.available_ids_follow_the_trainer_digit_groups_and_unlock_level()
  Assert.deepEqual(newZone(0, 1000):availableObjectIds(), {}, "unlock level zero offers no objects")
  Assert.deepEqual(
    newZone(1, 1000):availableObjectIds(),
    { 0, 1, 2, 12, 19, 20 },
    "digit zero at level one offers the first group ascending"
  )
  Assert.deepEqual(
    newZone(2, 1000):availableObjectIds(),
    { 0, 1, 2, 3, 4, 5, 12, 13, 14, 17, 19, 20 },
    "digit zero at level two adds the second group"
  )
  Assert.deepEqual(
    newZone(1, 1007):availableObjectIds(),
    { 6, 7, 8, 21, 22, 23 },
    "digit seven opens on the third group"
  )
  Assert.deepEqual(
    newZone(2, 1007):availableObjectIds(),
    { 6, 7, 8, 9, 10, 11, 15, 16, 18, 21, 22, 23 },
    "digit seven at level two adds the water group"
  )
  -- Digit boundaries 3/6/8 (gSafariDecorationTrainerGroups walks
  -- 0-2, 3-5, 6-7, 8-9): each boundary digit opens on its own group.
  Assert.deepEqual(
    newZone(1, 1003):availableObjectIds(),
    { 3, 4, 5, 13, 14, 17 },
    "digit three opens on the second group"
  )
  Assert.deepEqual(
    newZone(1, 1006):availableObjectIds(),
    { 6, 7, 8, 21, 22, 23 },
    "digit six opens on the third group"
  )
  Assert.deepEqual(
    newZone(1, 1008):availableObjectIds(),
    { 9, 10, 11, 15, 16, 18 },
    "digit eight opens on the fourth group"
  )
  Assert.deepEqual(
    newZone(2, 1003):availableObjectIds(),
    { 3, 4, 5, 6, 7, 8, 13, 14, 17, 21, 22, 23 },
    "digit three at level two adds the third group"
  )
  local all = newZone(4, 1009):availableObjectIds()
  Assert.equal(#all, 24, "the final unlock level offers every object")
  for objectId = 0, 23 do
    Assert.equal(all[objectId + 1], objectId, "the full list enumerates ascending without gaps")
  end
end

function T.object_configs_carry_the_independent_placement_bit_and_gendered_models()
  local zone = newZone(4, 1000)
  local puddle = zone:objectConfig(9)
  Assert.equal(puddle.objectType, 4, "the puddle feeds the water encounter level")
  Assert.isFalse(puddle.placementRequiresSurf, "the puddle is placed on land despite its water affinity")
  local fountain = zone:objectConfig(10)
  Assert.isTrue(fountain.placementRequiresSurf, "the fountain alone among water-affinity objects needs surf")
  Assert.isFalse(zone:objectConfig(11).placementRequiresSurf, "the water hole is placed on land")
  Assert.isFalse(zone:objectConfig(3).placementRequiresSurf, "the tree is a land object")
  Assert.deepEqual({ puddle.width, puddle.height }, { 2, 2 }, "the puddle covers two by two cells")
  Assert.isTrue(
    type(fountain.modelKey) == "string" and #fountain.modelKey > 0,
    "every object names its semantic model"
  )
  local statue = zone:objectConfig(18)
  Assert.isTrue(
    type(statue.femaleModelKey) == "string" and statue.femaleModelKey ~= statue.modelKey,
    "the statue carries a distinct female model"
  )
  local flag = zone:objectConfig(19)
  Assert.isTrue(
    type(flag.femaleModelKey) == "string" and flag.femaleModelKey ~= flag.modelKey,
    "the flag carries a distinct female model"
  )
  Assert.isNil(zone:objectConfig(0).femaleModelKey, "ungendered objects carry no female variant")
end

function T.placement_refuses_unavailable_ids_and_missing_height()
  local zone = newZone(1, 1000)
  zone:begin(0)
  Assert.throws(function()
    return zone:place(anchorFacts(), 3)
  end, "a tree is refused at unlock level one for digit zero, at the owner and not only in the list")
  Assert.equal(#objectsBySlot(zone)[1], 0, "the refused placement stores nothing")
  local noHeight = anchorFacts()
  noHeight.y = nil
  Assert.throws(function()
    return zone:place(noHeight, 0)
  end, "placement without the source height fact is refused, never defaulted")
  Assert.equal(#objectsBySlot(zone)[1], 0, "the heightless placement stores nothing")
  zone:place(anchorFacts(), 0)
  Assert.deepEqual(
    objectsBySlot(zone)[1][1],
    { id = 0, x = 5, y = 7, z = 5 },
    "the placed record keeps the exact anchor and source height"
  )
  zone:finish()
end

function T.water_affinity_objects_place_by_their_placement_bit_not_their_type()
  local zone = newZone(4, 1008)
  zone:begin(0)
  zone:place(anchorFacts({ x = 5, z = 5 }), 9)
  Assert.equal(#objectsBySlot(zone)[1], 1, "the puddle places on land from a land spot")
  Assert.throws(function()
    return zone:place(
      anchorFacts({ x = 10, z = 10, surfing = true, terrain = "water", trainerId = 1008 }),
      9
    )
  end, "the puddle refuses while surfing because its placement bit is land")
  zone:place(anchorFacts({ x = 10, z = 10, surfing = true, terrain = "water", trainerId = 1008 }), 10)
  Assert.equal(#objectsBySlot(zone)[1], 2, "the fountain places from surf on water")
  Assert.throws(function()
    return zone:place(anchorFacts({ x = 20, z = 20 }), 10)
  end, "the fountain refuses on foot")
  zone:finish()
end

function T.placement_candidates_are_detached_single_use_and_stale_checked()
  local zone = newZone(4, 1000)
  zone:begin(0)
  local candidate = zone:preparePlacement(anchorFacts(), 3)
  Assert.equal(#objectsBySlot(zone)[1], 0, "preparing a placement changes no live record")
  candidate.set.areas[2].objects[1] = { id = 23, x = 0, y = 0, z = 0 }
  Assert.equal(#objectsBySlot(zone)[1], 0, "the candidate set never aliases the live records")
  Assert.isTrue(candidate:isCurrent(), "a fresh candidate is current")
  local published = candidate:publish()
  Assert.equal(published.id, 3, "publishing reports the placed object")
  Assert.deepEqual(objectsBySlot(zone)[1][1], { id = 3, x = 5, y = 7, z = 5 }, "publishing installs exactly one record")
  Assert.throws(function()
    return candidate:publish()
  end, "a candidate publishes exactly once")
  Assert.equal(#objectsBySlot(zone)[1], 1, "the refused second publish stores no duplicate")

  local stale = zone:preparePlacement(anchorFacts({ x = 10, z = 10 }), 0)
  zone:place(anchorFacts({ x = 20, z = 20 }), 1)
  Assert.isFalse(stale:isCurrent(), "an intervening placement makes the candidate stale")
  Assert.throws(function()
    return stale:publish()
  end, "a stale candidate cannot publish")
  Assert.equal(#objectsBySlot(zone)[1], 2, "the stale publish attempt mutates nothing")
  zone:finish()
end

function T.removal_candidates_remove_exactly_one_record_and_go_stale()
  local zone = newZone(4, 1000)
  zone:begin(0)
  zone:place(anchorFacts({ x = 5, z = 5 }), 0)
  zone:place(anchorFacts({ x = 10, z = 10 }), 1)
  zone:place(anchorFacts({ x = 20, z = 20 }), 2)
  local candidate = zone:prepareRemoval(anchorFacts({ x = 10, z = 10 }), 1)
  Assert.equal(#objectsBySlot(zone)[1], 3, "preparing a removal changes nothing")
  candidate:publish()
  local objects = objectsBySlot(zone)[1]
  Assert.equal(#objects, 2, "publishing removes exactly one record")
  Assert.deepEqual(
    { objects[1].id, objects[2].id },
    { 0, 2 },
    "the surviving records compact in their original order"
  )
  Assert.throws(function()
    return candidate:publish()
  end, "a removal candidate publishes exactly once")
  zone:finish()
end

-- Removal admits on the common visit facts only (live personal-set
-- visit on a safari map with the system flag): no object unlock and
-- no elevation match, matching the native removal branch. Placement
-- at the same cell still refuses on both counts, and a foreign visit
-- or an invalid index still refuses removal with records intact.
function T.removal_needs_no_unlock_or_elevation_but_placement_does()
  local bucket = SafariZoneSave.initial(1000)
  bucket.sets[1].areas[1].objects = { { id = 0, x = 5, y = 7, z = 5 } }
  local zone = SafariZone.new({
    saved = bucket,
    encounterData = { areas = {} },
    objectData = SafariZoneCompiler.objectData(),
    trainerId = 1000,
  })
  zone:begin(0)
  Assert.throws(function()
    return zone:place(anchorFacts({ elevationMatches = false }), 1)
  end, "placement at mismatched elevation stays refused")
  Assert.throws(function()
    return zone:place(anchorFacts({ x = 10, z = 10 }), 0)
  end, "placement before the object unlock stays refused")
  local removalFacts = { areaIndex = 0, onSafariMap = true, systemActive = true, elevationMatches = false }
  local candidate = zone:prepareRemoval(removalFacts, 0)
  Assert.equal(#objectsBySlot(zone)[1], 1, "preparing the removal changes nothing")
  candidate:publish()
  Assert.equal(#objectsBySlot(zone)[1], 0, "removal at mismatched elevation and zero unlock removes the record")
  Assert.throws(function()
    return zone:prepareRemoval(removalFacts, 0)
  end, "removing an absent record stays refused")
  Assert.throws(function()
    return zone:prepareRemoval({ areaIndex = 0, onSafariMap = false, systemActive = true }, 0)
  end, "removal off a safari map stays refused")
  zone:finish()
end

function T.facing_lookup_finds_every_footprint_cell_and_absent_cells()
  local zone = newZone(4, 1000)
  local bucket = zone:capture()
  bucket.sets[1].areas[1].objects = {
    { id = 12, x = 5, y = 7, z = 10 },
    { id = 3, x = 20, y = 7, z = 20 },
  }
  local placed = SafariZone.new({
    saved = bucket,
    encounterData = { areas = {} },
    objectData = SafariZoneCompiler.objectData(),
    trainerId = 1000,
  })
  for _, cell in ipairs({ { 5, 10 }, { 6, 10 } }) do
    local id, index = placed:facingObject(0, cell[1], cell[2])
    Assert.equal(id, 12, "the bench covers cell " .. cell[1] .. "," .. cell[2])
    Assert.equal(index, 0, "the bench is the first stored record")
  end
  for _, cell in ipairs({ { 20, 20 }, { 21, 20 }, { 20, 19 }, { 21, 19 } }) do
    local id, index = placed:facingObject(0, cell[1], cell[2])
    Assert.equal(id, 3, "the tree covers cell " .. cell[1] .. "," .. cell[2])
    Assert.equal(index, 1, "the tree is the second stored record")
  end
  local missingId, missingIndex = placed:facingObject(0, 0, 0)
  Assert.equal(missingId, 255, "an uncovered cell answers the absent identity")
  Assert.isNil(missingIndex, "an uncovered cell carries no stored index")
  local edgeId = placed:facingObject(0, 22, 20)
  Assert.equal(edgeId, 255, "the cell past the footprint is uncovered")
end

-- The native record append checks only the area capacity: a one-cell
-- object stacks onto an occupied cell, and a wrapped anchor at the
-- area edge stores with its footprint spilling past the boundary
-- (the source stores spot % 32 with no bounds or overlap ruling).
function T.placement_stacks_one_cell_objects_and_spills_at_the_area_edge()
  local zone = newZone(4, 1000)
  zone:begin(0)
  zone:place(anchorFacts({ x = 5, z = 5 }), 0)
  zone:place(anchorFacts({ x = 5, z = 5 }), 0)
  Assert.equal(#objectsBySlot(zone)[1], 2, "a one-cell object stacks on an occupied cell")
  local tree = zone:objectConfig(3)
  Assert.deepEqual({ tree.width, tree.height }, { 2, 2 }, "the tree spills two cells wide")
  zone:place(anchorFacts({ x = 31, z = 5 }), 3)
  Assert.equal(#objectsBySlot(zone)[1], 3, "an edge anchor stores with its footprint spilling into the next area")
  Assert.deepEqual(
    objectsBySlot(zone)[1][3],
    { id = 3, x = 31, y = 7, z = 5 },
    "the spilling record keeps its wrapped anchor"
  )
  zone:finish()
end

return { tests = T }
