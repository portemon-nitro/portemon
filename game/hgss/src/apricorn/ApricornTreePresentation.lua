-- Presents the source tree's ripe/depleted sprite and its temporary fruit.

local ApricornTreePresentation = {}
ApricornTreePresentation.__index = ApricornTreePresentation

---@class ApricornTreePresentation
---@field runtime table<string, unknown>
---@field sprites ApricornTreePresentation.Sprites
---@field fruit table<string, unknown>?
---@field fruitRecord table<string, unknown>
---@field _assetRevision integer
---@field _treeAvailability table<string, boolean> last presented ripe state per held tree actor
---@field assetRevision fun(self: ApricornTreePresentation): integer
---@field invalidateAssets fun(self: ApricornTreePresentation)
---@field animationSpriteIds fun(self: ApricornTreePresentation, actorId: string): integer[]
---@field animationReady fun(self: ApricornTreePresentation, actorId: string): boolean
---@field releaseAnimationSprites fun(self: ApricornTreePresentation, actorId: string)
---@field syncRegrowth fun(self: ApricornTreePresentation)
---@field noteTreeAvailability fun(self: ApricornTreePresentation, treeIndex: integer, available: boolean)
---@field spawnFruit fun(self: ApricornTreePresentation, actorId: string, apricornKey: string)
---@field advanceFruit fun(self: ApricornTreePresentation, frame: integer)
---@field clearFruit fun(self: ApricornTreePresentation)

---@class ApricornTreePresentation.Sprites
---@field depletedTreeSpriteId integer
---@field treeSpriteIdByKey table<string, integer>
---@field fruitSpriteIdByKey table<string, integer>

-- FieldActorPlacement normalizes source object/map-model coordinates at 16
-- source model units per tile; native Apricorn motion advances by FX32_ONE.
local SOURCE_MODEL_UNITS_PER_TILE = 16
local JUMP_DY = { 4, 3, 3, 2, 2, 1, 1, 0, 0, -1, -2, -3, -4, -5, -6, -7 }
local AWAY_FROM_TREE = {
  north = { x = 0, z = 1 },
  south = { x = 0, z = -1 },
  east = { x = -1, z = 0 },
  west = { x = 1, z = 0 },
}

---@param runtime table<string, unknown>
---@return ApricornTreePresentation
function ApricornTreePresentation.new(runtime)
  local actorConfig = assert(runtime.actorConfig, "field actor runtime configuration is unavailable")
  ---@type ApricornTreePresentation.Sprites
  local sprites = assert(actorConfig.apricorn, "compiled Apricorn sprite identities are unavailable")
  return setmetatable({
    runtime = runtime,
    sprites = sprites,
    fruit = nil,
    fruitRecord = {},
    _assetRevision = 0,
    _treeAvailability = {},
  }, ApricornTreePresentation)
end

function ApricornTreePresentation:assetRevision()
  return self._assetRevision
end

function ApricornTreePresentation:invalidateAssets()
  self._assetRevision = self._assetRevision + 1
end

---@param actor table<string, unknown>
---@return integer
function ApricornTreePresentation:spriteIdForTree(actor)
  local source = actor.sourceEvent.apricorn
  if source == nil then
    return actor.spriteId
  end
  local ripeTreeSpriteId =
    assert(self.sprites.treeSpriteIdByKey[source.apricornKey], "compiled ripe-tree sprite identity is unavailable")
  local available = self.runtime.martService:treeAvailable(source.treeIndex)
  -- The draw path is the continuous per-frame sighting the midnight flip
  -- compares against; syncRegrowth reads the last drawn state.
  if actor.actorId ~= nil then
    self._treeAvailability[actor.actorId] = available
  end
  local gesture = actor:presentationState().gesturePose
  if available and gesture ~= "apricorn_tree_wiggle" and gesture ~= "apricorn_tree_expel" then
    return ripeTreeSpriteId
  end
  return self.sprites.depletedTreeSpriteId
end

---@param spriteIds table<integer, boolean>
function ApricornTreePresentation:collectSpriteIds(spriteIds)
  local runtime = self.runtime
  for _, actor in ipairs(runtime.actors:heldActors()) do
    local source = actor.sourceEvent.apricorn
    if source ~= nil then
      -- The ripe sprite stays enrolled for every held tree, depleted or
      -- not, so the midnight regrowth swaps visuals without a load gap.
      spriteIds[self.sprites.treeSpriteIdByKey[source.apricornKey]] = true
      local available = runtime.martService:treeAvailable(source.treeIndex)
      if actor.actorId ~= nil then
        self._treeAvailability[actor.actorId] = available
      end
      local gesture = actor:presentationState().gesturePose
      if not available or gesture == "apricorn_tree_wiggle" or gesture == "apricorn_tree_expel" then
        spriteIds[self.sprites.depletedTreeSpriteId] = true
      end
    end
  end
  if self.fruit ~= nil then
    spriteIds[self.fruit.spriteId] = true
  end
end

-- Every sprite the shake interaction presents: the player's shake visual,
-- the depleted tree carrying the wiggle/expel gestures, and the fruit the
-- expel drops. The ripe tree is already on screen.
---@param actorId string
---@return integer[]
function ApricornTreePresentation:animationSpriteIds(actorId)
  local actor = assert(self.runtime.actors:getActor(actorId), "Apricorn tree actor is unavailable")
  local source = assert(actor.sourceEvent.apricorn, "Apricorn command targeted a non-tree actor")
  local avatar = assert(self.runtime.playerAvatar, "the avatar transition owner is unavailable")
  local fruitSpriteId =
    assert(self.sprites.fruitSpriteIdByKey[source.apricornKey], "compiled Apricorn fruit identity is unavailable")
  return {
    avatar:spriteIdForState("apricorn_shake"),
    self.sprites.depletedTreeSpriteId,
    fruitSpriteId,
  }
end

---@param actorId string
---@return boolean
function ApricornTreePresentation:animationReady(actorId)
  local presentation = self.runtime.actorPresentation
  if presentation == nil then
    -- A headless runtime presents no actors, so nothing can blink.
    return true
  end
  return presentation:requestSprites(self:animationSpriteIds(actorId))
end

---@param actorId string
function ApricornTreePresentation:releaseAnimationSprites(actorId)
  local presentation = self.runtime.actorPresentation
  if presentation ~= nil then
    presentation:releaseSpriteRequests(self:animationSpriteIds(actorId))
  end
end

-- Record the last seen ripe state for every held tree with this index.
-- The draw/collect paths sight trees continuously while presented; the
-- script service sights them on every check and harvest, which is what
-- makes the depleted state before a midnight flip known even when the
-- presentation never draws between the harvest and the flip.
---@param treeIndex integer
---@param available boolean
function ApricornTreePresentation:noteTreeAvailability(treeIndex, available)
  for _, actor in ipairs(self.runtime.actors:heldActors()) do
    local source = actor.sourceEvent.apricorn
    if source ~= nil and source.treeIndex == treeIndex and actor.actorId ~= nil then
      self._treeAvailability[actor.actorId] = available
    end
  end
end

-- The midnight pass behind the source tree object's own update: a tree
-- whose saved state flipped depleted-to-ripe while it is resident sparks
-- its regrowth effect and republishes its ripe sprite. First sight of a
-- held tree only records its state, mirroring the source billboard init.
function ApricornTreePresentation:syncRegrowth()
  local runtime = self.runtime
  local actors = runtime.actors:heldActors()
  local held = {}
  local flipped = false
  for _, actor in ipairs(actors) do
    local source = actor.sourceEvent.apricorn
    if source ~= nil then
      local actorId = assert(actor.actorId, "Apricorn tree actor has no identity")
      held[actorId] = true
      local available = runtime.martService:treeAvailable(source.treeIndex)
      local previous = self._treeAvailability[actorId]
      self._treeAvailability[actorId] = available
      if previous == false and available then
        flipped = true
        local resident = type(actor.isResident) == "function" and actor:isResident() or false
        local controller = runtime.fieldTerrainEffectController
        if resident and controller ~= nil then
          local position = assert(runtime.actors:getPosition(actorId), "regrown tree position is unavailable")
          controller:emit({
            kind = "apricorn_regrowth",
            fieldX = position.fieldX,
            fieldZ = position.fieldZ,
            worldY = position.worldY or 0,
          })
        end
      end
    end
  end
  for actorId in pairs(self._treeAvailability) do
    if not held[actorId] then
      self._treeAvailability[actorId] = nil
    end
  end
  if flipped then
    self:invalidateAssets()
  end
end

---@param actorRecords table[]
function ApricornTreePresentation:updateTreeSprites(actorRecords)
  for _, record in ipairs(actorRecords) do
    local actor = self.runtime.actors:getActor(record.actorId)
    if actor ~= nil then
      record.spriteId = self:spriteIdForTree(actor)
    end
  end
end

---@param actorId string
---@param apricornKey string
function ApricornTreePresentation:spawnFruit(actorId, apricornKey)
  assert(self.fruit == nil, "only one Apricorn fruit can be presented at a time")
  local actor = assert(self.runtime.actors:getActor(actorId), "Apricorn tree actor is unavailable")
  local position = actor:getWorldPosition()
  local facing = assert(self.runtime.player.facing, "player facing is unavailable")
  self.fruit = {
    actorId = actorId,
    spriteId = assert(self.sprites.fruitSpriteIdByKey[apricornKey], "compiled Apricorn fruit identity is unavailable"),
    x = assert(position.x),
    y = assert(position.y) + 12 / SOURCE_MODEL_UNITS_PER_TILE,
    z = assert(position.z),
    facing = facing,
    jumpFrame = nil,
    -- The source creates its jumping Apricorn with MAPOBJECTFLAG_INVISIBLE,
    -- holds it hidden through the expel interval, and reveals it when the
    -- jump starts; the first advanceFruit call below performs that reveal.
    visible = false,
  }
  self:invalidateAssets()
end

---@param frame integer
function ApricornTreePresentation:advanceFruit(frame)
  assert(self.fruit ~= nil, "Apricorn fruit has not been spawned")
  assert(frame >= 0 and frame < #JUMP_DY, "Apricorn jump frame is out of range")
  self.fruit.jumpFrame = frame
  self.fruit.visible = true
end

function ApricornTreePresentation:clearFruit()
  if self.fruit ~= nil then
    self:invalidateAssets()
  end
  self.fruit = nil
end

---@return table<string, unknown>?
function ApricornTreePresentation:drawRecord()
  local fruit = self.fruit
  if fruit == nil or fruit.visible ~= true then
    return nil
  end
  local x, y, z = fruit.x, fruit.y, fruit.z
  local frame = fruit.jumpFrame
  if frame ~= nil then
    local direction = assert(AWAY_FROM_TREE[fruit.facing], "unknown player facing")
    local deltaY = 0
    for index = 0, frame do
      deltaY = deltaY + JUMP_DY[index + 1]
    end
    local sourceUnit = 1 / SOURCE_MODEL_UNITS_PER_TILE
    x = x + direction.x * sourceUnit * (frame + 1)
    y = y + deltaY * sourceUnit
    z = z + direction.z * sourceUnit * (frame + 1)
  end
  local record = self.fruitRecord
  record.actorId = "field:apricorn-fruit"
  record.spriteId = fruit.spriteId
  record.world = record.world or {}
  record.world.x, record.world.y, record.world.z = x, y, z
  record.facing = fruit.facing
  record.pose = "idle"
  record.poseTick = 0
  record.visible = true
  return record
end

return ApricornTreePresentation
