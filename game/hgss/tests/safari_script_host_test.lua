-- Safari script-host placement facts over synthetic terrain: native
-- height units, standing-area spot boundaries, and the cheap-first
-- interaction eligibility gate. No ROM data: heights are keyed by
-- global cell in the fake terrain.

local Assert = require("tests.support.Assert")
local SafariScriptHost = require("game.hgss.src.field.SafariScriptHost")
local SafariZone = require("libs.hgss.src.field.SafariZone")
local SafariZoneSave = require("libs.hgss.src.save.SafariZoneSave")
local SafariZoneCompiler = require("romdump.src.digest.encounters.SafariZoneCompiler")

local T = {}

-- One fake field plane: every cell is walkable land whose sampled
-- surface height (in runtime tiles) comes from the heights table,
-- defaulting to the flat plane height.
local FLAT = 0.5

---@param heights table<string, number>?
---@return table fake terrain owner, fun(): integer sample count
local function terrain(heights)
  local samples = 0
  local owner = {
    candidatesAt = function(_, x, z)
      return { { id = "plate" } }
    end,
    sample = function(_, _, x, z)
      samples = samples + 1
      local key = math.floor(x) .. ":" .. math.floor(z)
      return { worldY = heights and heights[key] or FLAT }
    end,
  }
  return owner, function()
    return samples
  end
end

---@param opts { mapId?: integer, heights?: table<string, number>, player?: table, active?: boolean, activeSet?: integer }
---@return table host, table runtime, fun(): integer
local function hostWith(opts)
  opts = opts or {}
  local terrainOwner, samples = terrain(opts.heights)
  local map = {
    mapId = opts.mapId or 357,
    coordinateOrigin = { x = 0, z = 0 },
    collision = {
      containsLocal = function()
        return true
      end,
      isBlockedLocal = function()
        return false
      end,
    },
    terrain = terrainOwner,
  }
  local runtime
  local zone = {
    isActive = function()
      return opts.active ~= false
    end,
    areaIndexAt = function(_, x, z)
      local function truncDiv32(value)
        if value >= 0 then
          return math.floor(value / 32)
        end
        return math.ceil(value / 32)
      end
      local area = truncDiv32(x - 32) + truncDiv32(z - 32) * 3
      if area < 0 or area > 5 then
        return 0
      end
      return area
    end,
    facingObject = function(_, areaIndex, x, z)
      runtime._facingQuery = { areaIndex = areaIndex, x = x, z = z }
      return 255, nil
    end,
    personalSet = function()
      return { areas = { { objects = {} } } }
    end,
    capture = function()
      return { unlockLevel = 1, activeSet = opts.activeSet or 0 }
    end,
  }
  runtime = {
    _facingQuery = nil,
    safariZone = zone,
    runtimeMap = map,
    player = opts.player or { fieldX = 40, fieldZ = 40, facing = "east", worldY = FLAT },
    playerData = { profile = { trainerId = 12345 } },
    eventState = {
      isFlagSet = function()
        return true
      end,
    },
    arrivalBehavior = function()
      return 0
    end,
    publishSafariObjectCandidate = function()
      error("safari removal publication is not stubbed in this fixture", 0)
    end,
  }
  return SafariScriptHost.new(runtime), runtime, samples
end

-- A half-tile surface (native height 8) records as 8. The faced cell
-- one native unit higher mismatches elevation (the placement gate
-- fact), but the one-by-one spot itself is unconditional in the
-- native args builder and still resolves to the faced cell.
function T.placement_facts_record_native_height()
  local host = hostWith({
    heights = { ["41:40"] = 0.5 + 1 / 16 },
    player = { fieldX = 40, fieldZ = 40, facing = "east", worldY = FLAT },
  })
  local facts = host:placementFacts()
  Assert.equal(facts.height, 8, "a half-tile surface records native height 8")
  Assert.equal(facts.elevationMatches, false, "a one-native-unit-higher facing cell does not match elevation")
  Assert.isTrue(facts.spots[0].valid, "the 1x1 spot stays unconditional at mismatched elevation")
  Assert.deepEqual({ facts.spots[0].x, facts.spots[0].z }, { 41, 40 }, "the 1x1 spot is the faced cell")
  local level = hostWith({
    player = { fieldX = 40, fieldZ = 40, facing = "east", worldY = FLAT },
  })
  local levelFacts = level:placementFacts()
  Assert.isTrue(levelFacts.spots[0].valid, "a same-height faced cell accepts the 1x1 spot")
  Assert.isTrue(levelFacts.elevationMatches, "equal native heights match elevation")
end

-- Two elevations half a native unit apart truncate to the same
-- stored record height (8) but are distinct source heights: the
-- exact fixed-point comparison refuses arrangement at the gate
-- even though the saved record height would match (the spot itself
-- stays unconditional).
function T.placement_facts_compare_exact_fixed_point_elevation()
  local host = hostWith({
    heights = { ["41:40"] = FLAT + 0.5 / 16 },
    player = { fieldX = 40, fieldZ = 40, facing = "east", worldY = FLAT },
  })
  local facts = host:placementFacts()
  Assert.equal(facts.height, 8, "both elevations store as native height 8")
  Assert.isFalse(facts.elevationMatches, "8.0 and 8.5 native units are distinct elevations")
  Assert.isTrue(facts.spots[0].valid, "the 1x1 spot stays unconditional at mismatched elevation")
  local eligibility = host:interactionEligibility()
  Assert.isFalse(eligibility.placeEligible, "arrangement refuses at mismatched fixed-point elevation")
  Assert.isTrue(eligibility.removeEligible, "removal stays offered")
end

-- The native searches walk global cells with no standing-area clip:
-- facing across an area edge resolves spots in the neighbouring
-- cells, and the record wraps by modulo at publish.
function T.placement_facts_search_across_the_standing_area_edge()
  local host = hostWith({
    player = { fieldX = 63, fieldZ = 40, facing = "east", worldY = FLAT },
  })
  local facts = host:placementFacts()
  Assert.deepEqual(
    { facts.spots[0].valid, facts.spots[0].x, facts.spots[0].z },
    { true, 64, 40 },
    "the faced cell in the next area resolves the 1x1 spot"
  )
  Assert.deepEqual(
    { facts.spots[2].valid, facts.spots[2].x, facts.spots[2].z },
    { true, 64, 40 },
    "a 2x1 footprint crossing the area edge resolves in the neighbouring cells"
  )
end

-- Ordinary maps refuse eligibility without sampling terrain at all,
-- and a safari map whose facing cell sits one native unit higher
-- offers removal but never arrangement.
function T.interaction_eligibility_gates_cheaply_and_fails_closed()
  local ordinary, _, ordinarySamples = hostWith({ mapId = 61 })
  local refused = ordinary:interactionEligibility()
  Assert.isFalse(refused.placeEligible, "an ordinary map never offers arrangement")
  Assert.isFalse(refused.removeEligible, "an ordinary map never offers removal")
  Assert.equal(ordinarySamples(), 0, "an ordinary map samples no terrain for eligibility")

  local raised, _, _ = hostWith({
    heights = { ["41:40"] = FLAT + 1 / 16 },
    player = { fieldX = 40, fieldZ = 40, facing = "east", worldY = FLAT },
  })
  local raisedFacts = raised:interactionEligibility()
  Assert.isFalse(raisedFacts.placeEligible, "a mismatched elevation never offers arrangement")
  Assert.isTrue(raisedFacts.removeEligible, "removal stays offered at mismatched elevation")

  local level = hostWith({
    player = { fieldX = 40, fieldZ = 40, facing = "east", worldY = FLAT },
  })
  local levelFacts = level:interactionEligibility()
  Assert.isTrue(levelFacts.placeEligible, "a level unlocked safari cell offers arrangement")
end

-- Native placement and removal require the active personal area set
-- (SafariZone_GetActiveAreaSet == 0), not only a live visit and the
-- safari system flag.
function T.interaction_eligibility_requires_the_personal_area_set()
  local host = hostWith({ activeSet = 1 })
  local eligibility = host:interactionEligibility()
  Assert.isFalse(eligibility.placeEligible, "a non-personal active set never offers placement")
  Assert.isFalse(eligibility.removeEligible, "a non-personal active set never offers removal")
end

-- Removal publishes through the narrow removal facts against the
-- real zone owner: the faced record is confirmed, and no placement
-- spot or terrain work runs -- a mismatched elevation therefore
-- never turns an admitted removal into an error.
function T.removal_publishes_narrow_facts_without_placement_work()
  local host, runtime, samples = hostWith({
    heights = { ["41:40"] = FLAT + 1 / 16 },
    player = { fieldX = 40, fieldZ = 40, facing = "east", worldY = FLAT },
  })
  local bucket = SafariZoneSave.initial(12345)
  bucket.unlockLevel = 1
  bucket.sets[1].areas[1].objects = { { id = 0, x = 9, y = 8, z = 8 } }
  local zone = SafariZone.new({
    saved = bucket,
    encounterData = { areas = {} },
    objectData = SafariZoneCompiler.objectData(),
    trainerId = 12345,
  })
  zone:begin(0)
  runtime.safariZone = zone
  local published = nil
  runtime.publishSafariObjectCandidate = function(_, candidate)
    published = candidate
  end
  host:removeFacingObject(0)
  Assert.equal(samples(), 0, "removal runs no placement terrain sampling")
  Assert.equal(#zone:personalSet().areas[1].objects, 1, "preparing the removal changes no record")
  local candidate = assert(published, "removal publishes its prepared candidate")
  candidate:publish()
  Assert.equal(#zone:personalSet().areas[1].objects, 0, "publishing the removal drops the faced record")

  Assert.throws(function()
    host:removeFacingObject(1)
  end, "removing an index other than the faced object's refuses")
  Assert.equal(#zone:personalSet().areas[1].objects, 0, "a refused removal changes nothing")
  zone:finish()
end

-- The native facing query linearizes then modulo-reduces: facing
-- past the east edge answers from the wrapped area-local cell
-- instead of faulting, and an out-of-range object name id clamps
-- to entry zero instead of faulting the script.
function T.facing_query_wraps_and_object_names_clamp()
  local host, runtime = hostWith({
    player = { fieldX = 127, fieldZ = 40, facing = "east", worldY = FLAT },
  })
  local objectId, objectIndex = host:facingObject()
  Assert.equal(objectId, 255, "an uncovered wrapped cell answers the absent identity")
  Assert.equal(objectIndex, 0, "an absent facing query carries index zero")
  Assert.deepEqual(
    runtime._facingQuery,
    { areaIndex = 3, x = 0, z = 8 },
    "the faced cell 128,40 resolves to area three at local 0,8"
  )
  local requestedEntry = nil
  runtime.messageProvider = {
    acquireBank = function()
      return {}
    end,
    get = function(_, _, entry)
      requestedEntry = entry
      return { text = "name" }
    end,
    releaseBank = function() end,
  }
  Assert.equal(host:bufferObjectName(0, 24), "name", "an out-of-range object id still buffers a name")
  Assert.equal(requestedEntry, 14, "an out-of-range object id clamps to entry zero (14 + 0)")
end

return { tests = T }
