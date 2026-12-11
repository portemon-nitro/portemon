-- Current field-context adapter: live service reads become the copied
-- read-only value record the pure eligibility checks consume. Game-side
-- composition over public current-map/player/actor services; owns no
-- pointers, clocks, or graphics. Context capture owns no pointers: every
-- table it returns is freshly built from validated inputs.

local FieldMapDataCache = require("libs.assets.src.field.FieldMapDataCache")
local PlayerProgression = require("libs.hgss.src.save.PlayerProgression")

local FieldMoveContext = {}

local CARDINALS = { north = true, south = true, east = true, west = true }
local AVATAR_MODES = { walking = true, cycling = true, surfing = true, rocket = true }

-- The context copies the open badge set so eligibility checks observe a
-- detached snapshot: later awards never rewrite an admitted decision.
local function copyBadges(badges)
  assert(PlayerProgression.isBadgeSet(badges), "field context badges must be an open badge set")
  local copy = {}
  for key, owned in pairs(badges) do
    copy[key] = owned
  end
  return copy
end

local function isBool(value)
  return type(value) == "boolean"
end

-- The Alph first-room exceptions need the fixed tile (6, 3) facing north
-- (CheckUseFlashInAlphChamber / CheckUseEscapeRopeInAlphChamber).
local function alphSpot(inRoom, sources)
  return inRoom and sources.localX == 6 and sources.localZ == 3 and sources.facing == "north"
end

---@param sources table<string, unknown> live service reads (badges, map, fieldUse, avatar, flags, tiles, actor)
---@return table<string, unknown> the copied read-only context record
function FieldMoveContext.capture(sources)
  assert(type(sources) == "table", "field context capture requires service reads")
  local badges = copyBadges(sources.badges)
  assert(type(sources.mapSymbol) == "string" and sources.mapSymbol ~= "", "field context needs a map symbol")
  assert(
    type(sources.mapId) == "number" and sources.mapId % 1 == 0 and sources.mapId >= 0,
    "field context needs a map id"
  )
  assert(FieldMapDataCache.hasFieldUsePolicy(sources.fieldUse), "field context requires the generated field-use policy")
  assert(AVATAR_MODES[sources.avatarMode], "field context avatar mode is invalid")
  assert(type(sources.localX) == "number" and type(sources.localZ) == "number", "field context needs the player tile")
  assert(CARDINALS[sources.facing], "field context needs a cardinal facing")
  for _, key in ipairs({ "humanFollower", "followingMon", "rocketCostume", "safari", "palPark", "bikeLocked" }) do
    assert(isBool(sources[key]), "field context flag " .. key .. " must be a boolean")
  end
  for _, key in ipairs({
    "surfEdge",
    "facingWaterfall",
    "facingWhirlpool",
    "climbTile",
    "headbuttTree",
    "fishingWater",
    "bikeHostileGround",
  }) do
    assert(isBool(sources[key]), "field context tile " .. key .. " must be a boolean")
  end
  local policy = sources.fieldUse
  local use = {}
  for _, key in ipairs({
    "flyAllowed",
    "teleportAllowed",
    "escapeAllowed",
    "alphFlashRoom",
    "alphEscapeRopeRoom",
    "icePathB2F",
    "cave",
    "unionOrColosseum",
    "bikeAllowed",
  }) do
    use[key] = policy[key]
  end
  local actorSnapshot = nil
  local obstacle = nil
  if sources.facingActor ~= nil then
    local actor = sources.facingActor
    assert(type(actor) == "table", "facing actor must be a record")
    assert(type(actor.identity) == "string" and actor.identity ~= "", "facing actor needs an identity")
    actorSnapshot = {
      identity = actor.identity,
      obstacleKind = actor.obstacleKind,
      mapSymbol = actor.mapSymbol,
      fieldX = actor.fieldX,
      fieldZ = actor.fieldZ,
    }
    obstacle = actor.obstacleKind
  end
  return {
    badges = badges,
    unionOrColosseum = use.unionOrColosseum,
    mapSymbol = sources.mapSymbol,
    mapId = sources.mapId,
    avatarMode = sources.avatarMode,
    humanFollower = sources.humanFollower,
    followingMon = sources.followingMon,
    rocketCostume = sources.rocketCostume,
    safari = sources.safari,
    palPark = sources.palPark,
    bikeLocked = sources.bikeLocked,
    weatherId = sources.weatherId,
    facingObstacle = obstacle,
    facingActor = actorSnapshot,
    surfEdge = sources.surfEdge,
    facingWaterfall = sources.facingWaterfall,
    facingWhirlpool = sources.facingWhirlpool,
    climbTile = sources.climbTile,
    headbuttTree = sources.headbuttTree,
    fishingWater = sources.fishingWater,
    bikeHostileGround = sources.bikeHostileGround,
    alphFlashSpot = alphSpot(use.alphFlashRoom, sources),
    alphEscapeRopeSpot = alphSpot(use.alphEscapeRopeRoom, sources),
    localX = sources.localX,
    localZ = sources.localZ,
    facing = sources.facing,
    fieldUse = use,
  }
end

return FieldMoveContext
