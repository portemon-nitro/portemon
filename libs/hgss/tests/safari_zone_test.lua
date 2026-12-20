-- Solo Safari saved areas: the source default layouts seed the personal
-- area set, swaps move whole area records with their objects while ages
-- stay keyed by area type, placement follows the native footprint, water
-- unlock and area-cap rules, and the captured bucket round-trips through
-- strict validation. Object records are the native id plus the area-local
-- anchor cell; object dimensions below mirror the source object table.

local Assert = require("tests.support.Assert")

local T = {}

local loadZoneOk, SafariZone = pcall(require, "libs.hgss.src.field.SafariZone")
local loadSaveOk, SafariZoneSave = pcall(require, "libs.hgss.src.save.SafariZoneSave")

local function zoneModule()
  Assert.isTrue(
    loadZoneOk and SafariZone ~= nil,
    "a safari zone owner exists at libs.hgss.src.field.SafariZone holding layouts, objects and ages"
  )
  return SafariZone
end

local function saveModule()
  Assert.isTrue(
    loadSaveOk and SafariZoneSave ~= nil,
    "a safari save owner exists at libs.hgss.src.save.SafariZoneSave validating the persisted bucket"
  )
  return SafariZoneSave
end

-- Source default area sets in native area numbering (plains 0, meadow 1,
-- savannah 2, peak 3, wetland 5, forest 6, swamp 7, marshland 8,
-- wasteland 9, mountain 10), transcribed from the retail default table.
local DEFAULT_SETS = {
  [0] = { 0, 7, 1, 5, 3, 6 },
  [1] = { 1, 8, 5, 6, 3, 7 },
  [2] = { 5, 9, 6, 7, 3, 8 },
  [3] = { 6, 10, 7, 8, 3, 9 },
  [4] = { 7, 2, 8, 9, 3, 10 },
  [5] = { 8, 0, 9, 10, 3, 2 },
  [6] = { 9, 1, 10, 2, 3, 0 },
  [7] = { 10, 5, 2, 0, 3, 1 },
  [8] = { 2, 6, 0, 1, 3, 5 },
  [9] = { 0, 2, 5, 7, 3, 9 },
}

local function objectData()
  return {
    [0] = { width = 1, height = 1, objectType = 1, placementRequiresSurf = false, modelKey = "saf_go01" },
    [3] = { width = 2, height = 2, objectType = 2, placementRequiresSurf = false, modelKey = "saf_to01" },
    [7] = { width = 2, height = 2, objectType = 3, placementRequiresSurf = false, modelKey = "saf_ro02" },
    [9] = { width = 2, height = 2, objectType = 4, placementRequiresSurf = false, modelKey = "saf_wo01" },
    [10] = { width = 2, height = 2, objectType = 4, placementRequiresSurf = true, modelKey = "saf_wo02" },
    [12] = { width = 2, height = 1, objectType = 0, placementRequiresSurf = false, modelKey = "saf_eo01" },
  }
end

---@param bucket table<string, unknown>
---@return table zone owner restored from the bucket with the fixture catalogs
local function newZone(bucket)
  local Zone = zoneModule()
  saveModule()
  local args = { saved = bucket, encounterData = { areas = {} }, objectData = objectData(), trainerId = 0 }
  if type(Zone.new) == "function" then
    return Zone.new(args)
  end
  Assert.isTrue(type(Zone.restore) == "function", "the safari zone owner constructs from a saved bucket")
  return Zone.restore(bucket, args)
end

---@param trainerId integer?
---@return table<string, unknown>
local function initialBucket(trainerId)
  return saveModule().initial(trainerId or 0)
end

local function fieldOf(record, names)
  for _, name in ipairs(names) do
    if record[name] ~= nil then
      return record[name]
    end
  end
  return nil
end

local function agesOf(source)
  local ages = fieldOf(source, { "ages", "areaLevels", "levels" })
  Assert.isTrue(type(ages) == "table", "ages are published keyed by area type")
  return ages
end

---@param zone table
---@return { setId: integer?, types: integer[], objects: table[][], ages: table<integer, integer> }
local function layoutOf(zone)
  local layout = zone:activeLayout()
  Assert.isTrue(type(layout) == "table", "the active layout is a detached value record")
  local rawAreas = assert(layout.areas, "the active layout publishes its six areas in position order")
  local types, objects = {}, {}
  for index, area in ipairs(rawAreas) do
    Assert.isTrue(type(area) == "table", "each layout area is a value record")
    types[index] = assert(fieldOf(area, { "areaType", "area", "type", "areaNo" }), "each area names its type")
    objects[index] = {}
    for objectIndex, object in ipairs(area.objects or {}) do
      objects[index][objectIndex] = {
        id = assert(fieldOf(object, { "id", "objectId" }), "each placed object names its id"),
        x = object.x,
        z = object.z,
      }
    end
  end
  local setId = fieldOf(layout, { "setId", "activeSet", "areaSet" })
  if setId == nil and type(layout.set) ~= "table" then
    setId = layout.activeAreaSet
  end
  return { setId = setId, types = types, objects = objects, ages = agesOf(layout) }
end

local function isRefusal(first, second)
  if first == false or first == nil then
    return true
  end
  if type(first) == "table" and (first.ok == false or first.accepted == false or first.refused == true) then
    return true
  end
  if type(second) == "string" and type(first) ~= "table" then
    return true
  end
  return false
end

local function expectRefused(fn, message)
  local ok, first, second = pcall(fn)
  if ok and not isRefusal(first, second) then
    Assert.isTrue(false, message)
  end
end

local function callOk(fn, message)
  local ok, first, second = pcall(fn)
  Assert.isTrue(ok, message .. ": " .. tostring(first))
  if isRefusal(first, second) and type(first) ~= "table" then
    Assert.isTrue(false, message)
  end
  return first, second
end

---@param overrides table<string, unknown>?
---@return table<string, unknown> placement facts for one facing cell
local function placementContext(overrides)
  local context = {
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
    context[key] = value
  end
  return context
end

local function isActive(zone)
  if type(zone.isActive) == "function" then
    return zone:isActive() == true
  end
  if type(zone:active()) == "boolean" then
    return zone:active()
  end
  local layout = layoutOf(zone)
  return layout.setId == 0 and type(zone.safariBalls) == "function" and zone:safariBalls() > 0
end

-- Every trainer seed opens a personal set of six distinct area
-- types with all twelve ages at zero, and the detached personal
-- set round-trips through capture unchanged.
function T.every_trainer_seed_opens_a_valid_personal_set()
  for trainerId = 0, 9 do
    local zone = newZone(initialBucket(trainerId))
    local personal = zone:personalSet()
    Assert.equal(#personal.areas, 6, "seed " .. trainerId .. " opens six areas")
    local seen = {}
    for _, area in ipairs(personal.areas) do
      Assert.isNil(seen[area.areaType], "seed " .. trainerId .. " repeats no area type")
      seen[area.areaType] = true
      Assert.deepEqual(area.objects, {}, "seed " .. trainerId .. " opens with no placed objects")
    end
    for areaType = 0, 11 do
      Assert.equal(personal.ages[areaType], 0, "seed " .. trainerId .. " opens every age at zero")
    end
    Assert.deepEqual(zone:capture().sets[1], personal, "seed " .. trainerId .. " personal set round-trips")
  end
end

-- The saved bucket seeds the personal set from the source default chosen by
-- the trainer seed relation, opens the personal set active with every age
-- at zero, and stays detached from every published view.
function T.initial_layout_is_the_source_default_for_the_trainer_seed()
  local bucket = initialBucket(0)
  Assert.equal(bucket.schema, "g4-safari-zone-v1", "the persisted safari bucket carries its schema")
  local zone = newZone(bucket)
  local layout = layoutOf(zone)
  Assert.deepEqual(layout.types, DEFAULT_SETS[0], "trainer seed zero opens the first source default layout")
  Assert.equal(layout.setId, 0, "the personal area set is the active set after initialization")
  for _, areaType in ipairs(DEFAULT_SETS[0]) do
    Assert.equal(layout.ages[areaType], 0, "every area type opens at age zero")
  end
  for index = 1, 6 do
    Assert.deepEqual(layout.objects[index], {}, "no area opens with placed objects")
  end

  local seeded = layoutOf(newZone(initialBucket(13)))
  Assert.deepEqual(seeded.types, DEFAULT_SETS[3], "trainer seed thirteen selects the fourth source default layout")
  for trainerId = 0, 19 do
    local seededLayout = layoutOf(newZone(initialBucket(trainerId)))
    Assert.deepEqual(
      seededLayout.types,
      DEFAULT_SETS[trainerId % 10],
      "trainer seed " .. trainerId .. " selects its exact source default layout"
    )
  end

  layout.types[1] = 99
  layout.ages[0] = 99
  local fresh = layoutOf(zone)
  Assert.deepEqual(fresh.types, DEFAULT_SETS[0], "mutating a published layout touches no live area order")
  Assert.equal(fresh.ages[0], 0, "mutating published ages touches no live age")

  local captured = zone:capture()
  captured.sets[1].areas[1].areaType = 99
  Assert.deepEqual(layoutOf(zone).types, DEFAULT_SETS[0], "mutating a captured bucket touches no live state")
end

-- Reordering commits whole slot records through the detached
-- personal set: objects travel with their complete area record,
-- ages stay keyed by type, malformed candidates publish nothing,
-- and no order changes while a visit is underway.
function T.reorder_moves_objects_with_their_area_and_keeps_type_ages()
  local bucket = initialBucket(0)
  bucket.unlockLevel = 1
  bucket.sets[1].ages[0] = 30
  bucket.sets[1].ages[6] = 40
  bucket.sets[1].areas[1].objects[1] = { id = 0, x = 5, y = 0, z = 5 }
  bucket.sets[1].areas[6].objects[1] = { id = 3, x = 10, y = 0, z = 11 }
  local zone = newZone(bucket)

  local short = zone:personalSet()
  short.areas[6] = nil
  expectRefused(function()
    return zone:commitPersonalSet(short)
  end, "a candidate missing an area is refused")
  local unknown = zone:personalSet()
  unknown.areas[6].areaType = 99
  expectRefused(function()
    return zone:commitPersonalSet(unknown)
  end, "a candidate naming an unknown area type is refused")
  Assert.deepEqual(layoutOf(zone).types, DEFAULT_SETS[0], "refused candidates publish no layout change")

  local swapped = zone:personalSet()
  swapped.areas[1], swapped.areas[6] = swapped.areas[6], swapped.areas[1]
  callOk(function()
    return zone:commitPersonalSet(swapped)
  end, "swapping the plains and forest positions succeeds")
  local layout = layoutOf(zone)
  Assert.deepEqual(layout.types, { 6, 7, 1, 5, 3, 0 }, "the proposed order becomes the layout order")
  Assert.deepEqual(
    layout.objects[6],
    { { id = 0, x = 5, z = 5 } },
    "the shrubbery travels with the plains record to its new position"
  )
  Assert.deepEqual(layout.objects[1], { { id = 3, x = 10, z = 11 } }, "the tree travels with the forest record")
  Assert.equal(layout.ages[0], 30, "the plains age stays keyed by type across the swap")
  Assert.equal(layout.ages[6], 40, "the forest age stays keyed by type across the swap")

  callOk(function()
    return zone:begin(0)
  end, "beginning a visit on the personal set succeeds")
  expectRefused(function()
    return zone:commitPersonalSet(zone:personalSet())
  end, "the layout cannot change while a visit is underway")
  Assert.deepEqual(layoutOf(zone).types, { 6, 7, 1, 5, 3, 0 }, "the refused reorder keeps the live layout")
  callOk(function()
    return zone:finish()
  end, "finishing the visit succeeds")
end

-- Placement: the decision codes name full areas, locked water and no room;
-- footprints collide per cell, water objects need water and the matching
-- trainer-digit unlock, elevation must match, and one area holds at most
-- thirty objects. Removal shifts the remaining records like the source.
function T.placement_rules_cover_footprints_water_unlock_and_the_area_cap()
  local bucket = initialBucket(0)
  bucket.unlockLevel = 4
  local zone = newZone(bucket)
  expectRefused(function()
    return zone:place(placementContext(), 0)
  end, "placement without a live personal visit is refused")
  expectRefused(function()
    return zone:place({ areaIndex = 0, x = 5, z = 5, terrain = "land", elevationMatches = true, fits = true }, 0)
  end, "placement without explicit safari-map facts is refused")
  callOk(function()
    return zone:begin(0)
  end, "beginning a personal visit succeeds")

  Assert.equal(zone:placementDecision(placementContext(), 0), 0, "an empty land cell accepts a shrubbery")
  callOk(function()
    return zone:place(placementContext(), 0)
  end, "placing into an empty cell succeeds")
  Assert.equal(zone:placementDecision(placementContext(), 12), 3, "a footprint covering an occupied cell has no room")
  Assert.equal(
    zone:placementDecision(placementContext({ x = 20, z = 20, fits = false }), 0),
    3,
    "a refused geometry fit has no room even on a free rectangle"
  )
  expectRefused(function()
    return zone:place(placementContext({ x = 20, z = 20, fits = false }), 0)
  end, "placing against a refused geometry fit stores nothing")
  expectRefused(function()
    return zone:place(placementContext({ x = 5, z = 5 }), 12)
  end, "placing over an occupied cell is refused")
  expectRefused(function()
    return zone:place(placementContext({ x = 20, z = 20 }), 24)
  end, "placing an unknown object id is refused")
  expectRefused(function()
    return zone:place(placementContext({ x = 20, z = 20, elevationMatches = false }), 0)
  end, "placing at a different elevation is refused")
  Assert.equal(#layoutOf(zone).objects[1], 1, "refused placements store no object")
  Assert.equal(
    zone:placementDecision(placementContext({ x = 20, z = 20, elevationMatches = false }), 0),
    0,
    "the per-object decision reads only placement class and spot validity"
  )

  callOk(function()
    return zone:place(placementContext({ areaIndex = 5, x = 10, z = 11 }), 3)
  end, "placing a two-by-two tree succeeds")
  callOk(function()
    return zone:place(placementContext({ areaIndex = 5, x = 11, z = 10 }), 0)
  end, "a one-cell object stacks inside the tree footprint like the native append")
  Assert.equal(#layoutOf(zone).objects[6], 2, "the stacked one-cell object stores beside the tree")

  expectRefused(function()
    return zone:place(placementContext({ x = 20, z = 20 }), 10)
  end, "a water object cannot be placed on land")
  local water = placementContext({ x = 20, z = 21, terrain = "water", surfing = true, trainerId = 1008 })
  Assert.equal(zone:placementDecision(water, 10), 0, "trainer digit eight unlocks water objects at unlock level one")
  callOk(function()
    return zone:place(water, 10)
  end, "placing the fountain on unlocked water succeeds")
  expectRefused(function()
    return zone:place(placementContext({ x = 24, z = 21, terrain = "water", surfing = true }), 3)
  end, "a land object cannot be placed while surfing")

  local lockedBucket = initialBucket(0)
  local locked = newZone(lockedBucket)
  Assert.equal(
    locked:placementDecision(placementContext({ terrain = "water", surfing = true }), 10),
    2,
    "water objects refuse while the object unlock level is zero"
  )
  local digitBucket = initialBucket(0)
  digitBucket.unlockLevel = 2
  local digitZone = newZone(digitBucket)
  Assert.equal(
    digitZone:placementDecision(placementContext({ terrain = "water", surfing = true, trainerId = 1005 }), 10),
    2,
    "trainer digit five keeps water locked below unlock level three"
  )
  Assert.equal(
    digitZone:placementDecision(placementContext({ terrain = "water", surfing = true, trainerId = 1000 }), 10),
    2,
    "trainer digit zero keeps water locked below the final unlock level"
  )

  local fullBucket = initialBucket(0)
  fullBucket.unlockLevel = 1
  local full = newZone(fullBucket)
  callOk(function()
    return full:begin(0)
  end, "beginning a personal visit on the filling zone succeeds")
  for cell = 0, 29 do
    callOk(function()
      return full:place(placementContext({ x = cell, z = 0 }), 0)
    end, "filling the area to its thirty-object cap succeeds")
  end
  Assert.equal(
    full:placementDecision(placementContext({ x = 0, z = 1 }), 0),
    1,
    "a thirtieth-object area reports full before any cell check"
  )
  expectRefused(function()
    return full:place(placementContext({ x = 0, z = 1 }), 0)
  end, "a thirty-first object is refused")

  callOk(function()
    return full:remove(0, 0, placementContext())
  end, "removing the first object succeeds")
  local afterRemoval = layoutOf(full)
  Assert.equal(#afterRemoval.objects[1], 29, "removal drops the stored count by one")
  Assert.deepEqual(
    afterRemoval.objects[1][1],
    { id = 0, x = 1, z = 0 },
    "removal shifts the remaining records toward the front"
  )
  expectRefused(function()
    return full:remove(0, 29, placementContext())
  end, "removing past the stored records is refused")
end

-- A captured bucket validates back to itself, restoring it reproduces the
-- layout, ages and objects, and malformed saved state is rejected by the
-- owning validator instead of being repaired into plausible state.
function T.capture_round_trips_and_malformed_buckets_are_rejected()
  local bucket = initialBucket(0)
  bucket.unlockLevel = 2
  bucket.unlockTime = 90
  bucket.sets[1].ages[7] = 12
  bucket.sets[1].areas[2].objects[1] = { id = 0, x = 3, y = 0, z = 4 }
  local zone = newZone(bucket)
  local captured = zone:capture()
  local Save = saveModule()
  Assert.deepEqual(Save.validate(captured), captured, "a captured bucket validates to itself")

  local restored = layoutOf(newZone(Save.validate(captured)))
  Assert.deepEqual(restored.types, DEFAULT_SETS[0], "the restored layout keeps its area order")
  Assert.equal(restored.ages[7], 12, "the restored ages keep their per-type values")
  Assert.deepEqual(restored.objects[2], { { id = 0, x = 3, z = 4 } }, "the restored objects keep their anchors")

  local function malformed(mutate, message)
    local bad = zone:capture()
    mutate(bad)
    local ok = pcall(function()
      return Save.validate(bad)
    end)
    Assert.isFalse(ok, message)
  end
  malformed(function(bad)
    bad.sets[1].areas[1].areaType = 99
  end, "an unknown area type is rejected")
  -- A repeated type is a legal arrangement (two slots of one
  -- terrain with independent records): it validates and keeps
  -- each slot's own objects.
  local repeated = zone:capture()
  repeated.sets[1].areas[2].areaType = repeated.sets[1].areas[1].areaType
  local validatedRepeated = Save.validate(repeated)
  Assert.equal(
    validatedRepeated.sets[1].areas[2].areaType,
    repeated.sets[1].areas[1].areaType,
    "a set repeating an area type validates as two independent slots"
  )
  malformed(function(bad)
    bad.sets[1].ages[0] = 256
  end, "an age past the source byte cap is rejected")
  malformed(function(bad)
    bad.unlockLevel = 5
  end, "an object unlock level past its source bound is rejected")
  malformed(function(bad)
    bad.sets[1].areas[1].objects[1] = { id = 24, x = 0, y = 0, z = 0 }
  end, "an unknown placed object is rejected")

  Assert.deepEqual(layoutOf(zone).types, DEFAULT_SETS[0], "rejected buckets publish no live change")
  Assert.isFalse(isActive(zone), "validation alone opens no visit")
end

-- After exit the saved selector parks on the second set: the inactive
-- layout reports that selector (never a hardcoded personal set), and
-- a swap returns the personal layout it actually changed.
function T.inactive_layout_reports_the_saved_selector_and_swap_returns_the_personal_layout()
  local bucket = initialBucket(0)
  bucket.unlockLevel = 1
  local zone = newZone(bucket)
  callOk(function()
    return zone:begin(0)
  end, "beginning the personal visit succeeds")
  callOk(function()
    return zone:finish()
  end, "finishing the personal visit succeeds")
  local inactive = layoutOf(zone)
  Assert.equal(inactive.setId, 1, "the inactive layout reports the parked selector")
  Assert.deepEqual(inactive.types, { 0, 0, 0, 0, 0, 0 }, "the inactive layout reads the second set")
  local returned = zone:swapAreas(0, 5)
  Assert.equal(returned.setId, 0, "the swap returns the personal set it changed")
  local types = {}
  for index, area in ipairs(returned.areas) do
    types[index] = area.areaType
  end
  Assert.deepEqual(types, { 6, 7, 1, 5, 3, 0 }, "the swap return carries the new personal order")
end

-- Native area replacement initializes a type absent from the current
-- set with cleared objects, swapping preserves decorated records, and
-- field placement/decoration runs during a personal-set visit (the
-- retail prerequisite) while a linked visit refuses.
function T.replace_initializes_new_types_swap_preserves_and_visit_placement_is_legal()
  local bucket = initialBucket(0)
  bucket.unlockLevel = 1
  bucket.sets[1].areas[6].objects[1] = { id = 3, x = 10, y = 0, z = 11 }
  local zone = newZone(bucket)
  local replaced = zone:personalSet()
  replaced.areas[1] = { areaType = 2, objects = {} }
  callOk(function()
    return zone:commitPersonalSet(replaced)
  end, "replacing in an absent area type succeeds")
  local layout = layoutOf(zone)
  Assert.deepEqual(layout.types, { 2, 7, 1, 5, 3, 6 }, "the initialized type takes the first position")
  Assert.deepEqual(layout.objects[1], {}, "an initialized area starts with cleared objects")
  Assert.deepEqual(layout.objects[6], { { id = 3, x = 10, z = 11 } }, "the untouched forest keeps its decoration")

  callOk(function()
    return zone:swapAreas(0, 5)
  end, "swapping two positions succeeds")
  local swapped = layoutOf(zone)
  Assert.deepEqual(swapped.types, { 6, 7, 1, 5, 3, 2 }, "the swap exchanges whole area records")
  Assert.deepEqual(swapped.objects[1], { { id = 3, x = 10, z = 11 } }, "the decoration travels with the swapped record")

  local restored = zone:personalSet()
  restored.areas[6] = { areaType = 6, objects = {} }
  -- The slot now holding type 2 still validates beside its peers;
  -- re-initializing the swapped forest slot clears its objects.
  callOk(function()
    return zone:commitPersonalSet(restored)
  end, "replacing back succeeds")
  Assert.deepEqual(layoutOf(zone).objects[6], {}, "a re-initialized area clears its stored objects again")

  callOk(function()
    return zone:begin(0)
  end, "beginning a personal-set visit succeeds")
  callOk(function()
    return zone:place(placementContext({ areaIndex = 0, x = 3, z = 3 }), 0)
  end, "placement during a personal visit is legal once unlocked")
  zone:noteSteps(7)
  Assert.equal(zone:visitSteps(), 7, "the visit step counter tracks committed steps")
  callOk(function()
    return zone:finish()
  end, "finishing the personal visit succeeds")
  Assert.equal(zone:visitSteps(), 0, "finish resets the visit step counter")

  callOk(function()
    return zone:begin(1)
  end, "beginning a linked visit succeeds")
  expectRefused(function()
    return zone:place(placementContext({ areaIndex = 0, x = 4, z = 4 }), 0)
  end, "placement during a linked visit refuses")
  expectRefused(function()
    return zone:remove(0, 0, placementContext())
  end, "removal during a linked visit refuses")
  expectRefused(function()
    return zone:remove(0, 0)
  end, "removal without facing-cell facts refuses")
  callOk(function()
    return zone:finish()
  end, "finishing the linked visit succeeds")
end

-- Area resolution linearizes truncating division over the whole
-- grid (native SafariZone_GetAreaIndexAt): a coordinate one cell past
-- the east edge linearizes into the next row's first position, a
-- coordinate just west of the origin truncates into column zero, and
-- only a linear result outside 0..5 falls back to position zero. The
-- unlock level saturates at the native cap, with negative amounts
-- wrapping through u8 before the cap applies.
function T.area_index_validates_axes_and_unlock_level_caps()
  local zone = newZone(initialBucket(0))
  Assert.equal(zone:areaIndexAt(32, 32), 0, "the origin cell resolves to position zero")
  Assert.equal(zone:areaIndexAt(64, 32), 1, "the second column resolves to position one")
  Assert.equal(zone:areaIndexAt(32, 64), 3, "the second row resolves to position three")
  Assert.equal(zone:areaIndexAt(127, 95), 5, "the far corner resolves to position five")
  Assert.equal(zone:areaIndexAt(128, 32), 3, "past the east edge linearizes into the next row")
  Assert.equal(zone:areaIndexAt(31, 64), 3, "just west of the grid truncates into column zero of the next row")
  Assert.equal(zone:areaIndexAt(32, 96), 0, "past the south edge falls back to position zero")
  Assert.equal(zone:addUnlockLevel(1), 1, "the unlock level raises by one")
  Assert.equal(zone:addUnlockLevel(4), 4, "the unlock level saturates at the native cap")
  Assert.equal(zone:capture().unlockLevel, 4, "the capped unlock level persists")
  local wrapping = newZone(initialBucket(0))
  Assert.equal(wrapping:addUnlockLevel(-1), 4, "a negative unlock amount wraps through u8 into the cap")
end

-- Visit entry and exit are unconditional resets at the domain seam
-- (native ScrCmd_SafariZoneAction): a duplicate begin re-arms the
-- same visit, a finish without a live visit re-applies the exit
-- state, and the step counter wraps at the native u16 width.
function T.visit_actions_are_idempotent_resets()
  local zone = newZone(initialBucket(0))
  zone:begin(0)
  local visitId = zone:admitBattle().sessionId
  zone:noteSteps(5)
  local rebegun = zone:begin(0)
  Assert.equal(rebegun.visitId, visitId, "a duplicate begin keeps the live visit identity")
  Assert.equal(zone:safariBalls(), 30, "a duplicate begin re-arms thirty balls")
  Assert.equal(zone:visitSteps(), 0, "a duplicate begin zeroes the step counter")
  Assert.equal(zone:noteSteps(65537), 1, "the step counter wraps at u16 width")
  zone:finish()
  local again = zone:finish()
  Assert.equal(again.kind, "finished", "a second finish re-applies the exit state without faulting")
  Assert.equal(zone:capture().activeSet, 1, "a second finish keeps the inactive selector")
  Assert.equal(zone:safariBalls(), 0, "a second finish keeps zero balls")
end

-- The detached personal set is the editor transaction boundary: the
-- snapshot carries the full areas and type-keyed ages with no alias into
-- the live bucket, a commit publishes a validated replacement without
-- touching the second set, the active selector, or unlock state, and
-- malformed or mid-visit commits publish nothing.
function T.personal_set_snapshot_and_commit_are_detached_and_atomic()
  local bucket = initialBucket(0)
  bucket.unlockLevel = 2
  bucket.unlockTime = 900
  bucket.sets[1].ages[0] = 21
  bucket.sets[1].areas[2].objects[1] = { id = 3, x = 4, y = 0, z = 6 }
  local zone = newZone(bucket)
  Assert.isTrue(
    type(zone.personalSet) == "function",
    "the zone owner publishes a detached personal set for editors"
  )
  Assert.isTrue(
    type(zone.commitPersonalSet) == "function",
    "the zone owner commits a detached personal set atomically"
  )

  local snapshot = zone:personalSet()
  Assert.deepEqual(snapshot.areas, zone:capture().sets[1].areas, "the snapshot carries the full personal areas")
  Assert.deepEqual(snapshot.ages, zone:capture().sets[1].ages, "the snapshot carries every type-keyed age")
  snapshot.areas[1].areaType = 11
  snapshot.areas[2].objects[1].x = 31
  snapshot.ages[0] = 99
  Assert.deepEqual(
    zone:capture().sets[1].areas,
    bucket.sets[1].areas,
    "mutating the snapshot touches no live area record"
  )
  Assert.equal(zone:capture().sets[1].ages[0], 21, "mutating snapshot ages touches no live age")

  local candidate = zone:personalSet()
  candidate.areas[1], candidate.areas[6] = candidate.areas[6], candidate.areas[1]
  candidate.areas[1].objects[1] = { id = 0, x = 1, y = 0, z = 2 }
  candidate.ages[6] = 55
  local committed = callOk(function()
    return zone:commitPersonalSet(candidate)
  end, "committing a valid detached personal set succeeds")
  Assert.isTrue(type(committed) == "table", "the commit publishes the committed set")
  Assert.deepEqual(
    zone:capture().sets[1].areas,
    candidate.areas,
    "the committed areas replace the personal set wholesale"
  )
  Assert.equal(zone:capture().sets[1].ages[6], 55, "the committed type-keyed age persists")
  Assert.deepEqual(zone:capture().sets[2], bucket.sets[2], "the second set is untouched by a personal commit")
  Assert.equal(zone:capture().activeSet, bucket.activeSet, "a personal commit never moves the active selector")
  Assert.equal(zone:capture().unlockLevel, 2, "a personal commit never moves the unlock level")
  Assert.equal(zone:capture().unlockTime, 900, "a personal commit never moves the unlock snapshot")
  candidate.areas[1].areaType = 4
  Assert.isTrue(
    zone:capture().sets[1].areas[1].areaType ~= 4,
    "mutating the candidate after commit touches no live record"
  )

  local before = zone:capture()
  -- A repeated type commits as two independent slots (native
  -- replacement initializes only the chosen slot); the untouched
  -- sibling keeps its own record.
  local duplicate = zone:personalSet()
  duplicate.areas[2].areaType = duplicate.areas[1].areaType
  duplicate.areas[2].objects = {}
  callOk(function()
    return zone:commitPersonalSet(duplicate)
  end, "a commit repeating an area type succeeds as independent slots")
  local afterDuplicate = zone:capture()
  Assert.equal(
    afterDuplicate.sets[1].areas[2].areaType,
    afterDuplicate.sets[1].areas[1].areaType,
    "both slots carry the repeated type after commit"
  )
  Assert.deepEqual(
    afterDuplicate.sets[1].areas[1].objects,
    before.sets[1].areas[1].objects,
    "the sibling slot keeps its own objects through the repeated-type commit"
  )
  before = afterDuplicate

  local unknownType = zone:personalSet()
  unknownType.areas[2].areaType = 99
  expectRefused(function()
    return zone:commitPersonalSet(unknownType)
  end, "a commit naming an unknown area type is refused")
  Assert.deepEqual(zone:capture(), before, "the refused unknown-type commit publishes nothing")

  local incomplete = zone:personalSet()
  incomplete.ages = nil
  expectRefused(function()
    return zone:commitPersonalSet(incomplete)
  end, "a commit without every type-keyed age is refused")
  Assert.deepEqual(zone:capture(), before, "the refused incomplete commit publishes nothing")

  callOk(function()
    return zone:begin(0)
  end, "beginning a visit succeeds")
  expectRefused(function()
    return zone:commitPersonalSet(zone:personalSet())
  end, "a personal commit during a live visit is refused")
  Assert.deepEqual(zone:capture().sets[1].areas, before.sets[1].areas, "the live layout survives the refused commit")
  callOk(function()
    return zone:finish()
  end, "finishing the visit succeeds")
end

return { tests = T }
